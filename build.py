"""Run from this branch: python3 build.py concord-android-arm64 [output-directory]."""
from pathlib import Path
import hashlib, io, json, re, sys, urllib.request, zipfile
from urllib.parse import urlparse
from tools.release_core import verify_core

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

update = json.loads(Path("release.json").read_text())
version = update["version"].removeprefix("v")
name = f"Concord-Root-{version}-arm64.zip"
require(update["zipUrl"] == f"https://github.com/fallenleave0620/Concord-for-Android/releases/download/module-v{version}/{name}", "zipUrl")
root = Path("module")
paths = ["action.sh", "ctl.sh", "customize.sh", "service.sh", "uninstall.sh", "skip_mount",
         "module.prop", "README.md", "META-INF/com/google/android/update-binary",
         "META-INF/com/google/android/updater-script"]
files = {n: (root/n).read_bytes() for n in paths}
files["internal/default-profile.yaml"] = Path("concord/defaults/config.yaml").read_bytes()
files["META-INF/root-tun.patch"] = Path("tools/patches/root-tun.patch").read_bytes()
for license_name in ("Concord-LICENSE", "Concord-THIRD_PARTY_NOTICES.md"):
    files["META-INF/licenses/" + license_name] = (root/"licenses"/license_name).read_bytes()
for resource in ("index.html", "control.js", "style.css"):
    files["webroot/" + resource] = (Path("webui")/resource).read_bytes()
for part in ("apps", "config", "network", "rules", "service", "upgrade", "diagnostics", "dns", "pressure", "core"):
    files[f"internal/scripts/{part}.sh"] = Path(f"concord/scripts/{part}.sh").read_bytes()
import os, subprocess, tempfile
env = dict(os.environ, GOOS="android", GOARCH="arm64", CGO_ENABLED="0")
def build_labels(tmp):
    sdk = Path(os.environ.get("ANDROID_HOME") or os.environ["ANDROID_SDK_ROOT"])
    android = sorted(sdk.glob("platforms/android-*/android.jar"))[-1]
    d8 = sorted(sdk.glob("build-tools/*/d8"))[-1]
    subprocess.run(["javac", "--release", "8", "-cp", android, "-d", tmp, "tools/app-labels/AppLabels.java"], check=True)
    subprocess.run([d8, "--min-api", "26", "--lib", android, "--output", tmp,
                    *sorted(Path(tmp).glob("AppLabels*.class"))], check=True)
    return (Path(tmp)/"classes.dex").read_bytes()

with tempfile.TemporaryDirectory() as tmp:
    files["internal/bin/app-labels.dex"] = build_labels(tmp)
    exe = Path(tmp)/"subctl"
    subprocess.run(["go","build","-mod=readonly","-trimpath","-ldflags=-s -w -buildid=","-o",str(exe),"."], cwd="tools/subctl", env=env, check=True)
    files["internal/bin/subctl"] = exe.read_bytes()
    dep = subprocess.check_output(["go","list","-m","-f","{{.Dir}}","gopkg.in/yaml.v3"],cwd="tools/subctl",env=env,text=True).strip()
    for key in ("LICENSE", "NOTICE"):
        files["META-INF/licenses/yaml-"+key] = (Path(dep)/key).read_bytes()
    go_license = Path(subprocess.check_output(["go", "env", "GOROOT"], text=True).strip()) / "LICENSE"
    files["META-INF/licenses/Go-LICENSE"] = (go_license if go_license.is_file() else Path("/usr/share/licenses/go/LICENSE")).read_bytes()
import ipaddress, datetime
resources = {}
for family, source_name in [(4, "china.txt"), (6, "china6.txt")]:
    url = "https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/" + source_name
    raw = fetch(url)
    nets = [ipaddress.ip_network(s) for s in raw.decode("ascii").splitlines()]
    require((1000 if family == 4 else 300) <= len(nets) <= 20000 and len(set(nets)) == len(nets), "bad list size")
    require(all(n.version == family and n.prefixlen >= (8 if family == 4 else 16) for n in nets), "bad prefix")
    files[f"internal/rules/ipv{family}-cn-ip"] = ("\n".join(map(str, nets)) + "\n").encode()
    path = f"internal/rules/ipv{family}-cn-ip"
    resources[path] = {"url": url, "source_sha256": digest(raw), "sha256": digest(files[path])}
    print(f"IPv{family}: {len(nets)}")
# Verify offline GeoSite and MMDB assets.
geo_base = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/"
for remote, local in [("geosite.dat", "GeoSite.dat"), ("geoip.metadb", "geoip.metadb")]:
    data = fetch(geo_base + remote)
    require(100000 <= len(data) <= 64 << 20, "unexpected size: " + remote)
    if remote == "geosite.dat":
        categories = data.upper()
        require(data.startswith(b"\x0a") and b"\x0a\x02CN" in categories and b"GEOLOCATION-!CN" in categories,
                "missing GeoSite categories")
    else:
        require(b"\xab\xcd\xefMaxMind.com" in data[-131072:], "not an MMDB")
    files["internal/rules/" + local] = data
    resources["internal/rules/" + local] = {"url": geo_base + remote, "sha256": digest(data)}
    print(local, len(data), digest(data))
files["META-INF/rules.json"] = json.dumps(resources, sort_keys=True, indent=2).encode()
files["internal/rules/stamp"] = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ\n").encode()
props = dict(line.split("=", 1) for line in files["module.prop"].decode().splitlines())
require(props["id"] == "concord_root" and props["version"].split()[0] == version
        and int(props["versionCode"]) == update["versionCode"], "module version mismatch")
require(props["updateJson"] == update["changelog"].removesuffix("CHANGELOG.md") + "update.json", "feed mismatch")
files["internal/bin/concord"] = Path(sys.argv[1]).read_bytes()
verify_core(files["internal/bin/concord"])
files["META-INF/licenses/Zashboard.txt"] = license_data
files["META-INF/Zashboard.source"] = (asset + "\nsha256:" + expected + "\n").encode()
files.update({"internal/dashboard/" + n: b for n,b in ui.items()})
out = io.BytesIO()
with zipfile.ZipFile(out, "w") as z:
    for n,b in sorted(files.items()):
        meta = zipfile.ZipInfo(n)
        meta.external_attr = (0o100755 if n.endswith((".sh", "/update-binary")) or n in ("internal/bin/concord", "internal/bin/subctl") else 0o100644) << 16
        z.writestr(meta, b, zipfile.ZIP_DEFLATED)
with zipfile.ZipFile(out) as z:
    require({n:z.read(n) for n in z.namelist()} == files, "ZIP round-trip failed")
dest = Path(sys.argv[2] if len(sys.argv) > 2 else ".") / name
with dest.open("xb") as fp:
    fp.write(out.getvalue())
print(tag, expected, len(ui), "files", digest(out.getvalue()), name)
