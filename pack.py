"""Run from this branch: python3 pack.py /path/to/patched/concord [output-directory]."""
from pathlib import Path
import hashlib, io, json, re, sys, urllib.request, zipfile
from urllib.parse import urlparse

def fetch(url):
    with urllib.request.urlopen(url, timeout=60) as response:
        return response.read()

def digest(blob):
    return hashlib.sha256(blob).hexdigest()

def require(ok, message):
    if not ok:
        raise ValueError(message)

base = "https://github.com/Zephyruso/zashboard/releases/"
with urllib.request.urlopen(base + "latest", timeout=45) as r:
    tag = r.url.rsplit("/", 1)[1]
require(re.fullmatch(r"v?[0-9]+[.][0-9]+[.][0-9]+", tag), "unexpected release tag")
asset = base + "download/" + tag + "/dist.zip"
page = fetch(base + "expanded_assets/" + tag).decode()
row = page.split('href="' + urlparse(asset).path + '"', 1)[1].split("<li", 1)[0]
expected = re.search(r"sha256:([0-9a-f]{64})", row)[1]
blob = fetch(asset)
require(digest(blob) == expected, "official distribution digest mismatch")
source = zipfile.ZipFile(io.BytesIO(blob))
prefix = next(n[:-10] for n in source.namelist() if n in ("index.html", "dist/index.html"))
ui = {}
for entry in source.infolist():
    if entry.is_dir():
        continue
    n = entry.filename.removeprefix(prefix)
    require(entry.filename.startswith(prefix) and n not in ui and "\\" not in n
            and not set(n.split("/")) & {"", ".", ".."}, "unsafe or duplicate path")
    ui[n] = source.read(entry)
for ref in re.findall(r'(?:src|href)="([^"?#]+)', ui["index.html"].decode()):
    if not ref.startswith(("http", "data:", "//")):
        require(ref.removeprefix("./") in ui, ref)
license_data = fetch("https://raw.githubusercontent.com/Zephyruso/zashboard/" + tag + "/LICENSE")
require(b"Permission is hereby granted" in license_data, "check Zashboard license")

update = json.loads(Path("update.json").read_text())
version = update["version"].removeprefix("v")
name = f"Concord-Root-{version}-arm64.zip"
require(update["zipUrl"] == f"https://github.com/fallenleave0620/concord/releases/download/module-v{version}/{name}", "zipUrl")
root = Path("module")
paths = ["action.sh", "ctl.sh", "customize.sh", "service.sh", "uninstall.sh", "skip_mount",
         "module.prop", "README.md", "config.yaml", "root-tun.patch", "webroot/control.js",
         "webroot/index.html", "licenses/Concord-LICENSE", "licenses/Concord-THIRD_PARTY_NOTICES.md",
         "META-INF/com/google/android/update-binary", "META-INF/com/google/android/updater-script"]
files = {n: (root/n).read_bytes() for n in paths}
import os, subprocess, tempfile
env = dict(os.environ, GOOS="android", GOARCH="arm64", CGO_ENABLED="0")
with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp)/"subctl"
    subprocess.run(["go","build","-mod=readonly","-trimpath","-ldflags=-s -w -buildid=","-o",str(exe),"."], cwd="subscriptions", env=env, check=True)
    files["subctl"] = exe.read_bytes()
    dep = subprocess.check_output(["go","list","-m","-f","{{.Dir}}","gopkg.in/yaml.v3"],cwd="subscriptions",env=env,text=True).strip()
    for key in ("LICENSE", "NOTICE"):
        files["licenses/yaml-"+key] = (Path(dep)/key).read_bytes()
    go_license = Path(subprocess.check_output(["go", "env", "GOROOT"], text=True).strip()) / "LICENSE"
    files["licenses/Go-LICENSE"] = (go_license if go_license.is_file() else Path("/usr/share/licenses/go/LICENSE")).read_bytes()
import ipaddress, datetime
for family, source_name in [(4, "china.txt"), (6, "china6.txt")]:
    raw = fetch("https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/" + source_name)
    nets = [ipaddress.ip_network(s) for s in raw.decode("ascii").splitlines()]
    require((1000 if family == 4 else 300) <= len(nets) <= 20000 and len(set(nets)) == len(nets), "bad list size")
    require(all(n.version == family and n.prefixlen >= (8 if family == 4 else 16) for n in nets), "bad prefix")
    files[f"cn/ipv{family}-cn-ip"] = ("\n".join(map(str, nets)) + "\n").encode()
    print(f"IPv{family}: {len(nets)}")
# Ship text data only. Refuse truncated or malformed upstream lists.
for key, source_name, floor, probe in [("cc-cn", "cn", 50000, "+.baidu.com"), ("cc-global", "geolocation-!cn", 12000, "+.github.com")]:
    url = "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/" + source_name + ".list"
    entries = fetch(url).decode("ascii").splitlines()
    require(floor <= len(entries) <= 400000 and probe in entries, "incomplete " + key)
    require(all(re.fullmatch(r"(?:[+][.])?[A-Za-z0-9_.-]{1,253}", d) for d in entries), "invalid domain list")
    files[f"cn/{key}.txt"] = ("\n".join(entries)+"\n").encode()
    print(key, len(entries), digest(files[f"cn/{key}.txt"]))
files["cn/stamp"] = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ\n").encode()
props = dict(line.split("=", 1) for line in files["module.prop"].decode().splitlines())
require(props["id"] == "concord_root" and props["version"].split()[0] == version
        and int(props["versionCode"]) == update["versionCode"], "module version mismatch")
require(props["updateJson"] == update["changelog"].removesuffix("CHANGELOG.md") + "update.json", "feed mismatch")
files["concord"] = Path(sys.argv[1]).read_bytes()
require(digest(files["concord"]) == "c0d2c907a1e5854d16b381b6f802de00ec4761f85c98b0945124da00e5dbcfc8", "wrong Root TUN core")
files["licenses/Zashboard.txt"] = license_data
files["Zashboard.source"] = (asset + "\nsha256:" + expected + "\n").encode()
files.update({"ui/" + n: b for n,b in ui.items()})
out = io.BytesIO()
with zipfile.ZipFile(out, "w") as z:
    for n,b in sorted(files.items()):
        meta = zipfile.ZipInfo(n)
        meta.external_attr = (0o100755 if n.endswith((".sh", "/update-binary")) or n in ("concord", "subctl") else 0o100644) << 16
        z.writestr(meta, b, zipfile.ZIP_DEFLATED)
with zipfile.ZipFile(out) as z:
    require({n:z.read(n) for n in z.namelist()} == files, "ZIP round-trip failed")
dest = Path(sys.argv[2] if len(sys.argv) > 2 else ".") / name
with dest.open("xb") as fp:
    fp.write(out.getvalue())
print(tag, expected, len(ui), "files", digest(out.getvalue()), name)
