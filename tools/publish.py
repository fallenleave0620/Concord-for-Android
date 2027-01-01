"""Publish a single tagged module candidate. Never execute the downloaded ZIP."""
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import time
import urllib.request
import zipfile

REPO = "fallenleave0620/Concord-for-Android"
BRANCH = "magisk-module"
RAW = f"https://raw.githubusercontent.com/{REPO}/{BRANCH}/"
FEED = RAW + "update.json"


def check(ok, message):
    if not ok:
        raise ValueError(message)


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def api(path, *args):
    return json.loads(run("gh", "api", f"repos/{REPO}/{path}", *args))


def candidate(new, old, title):
    version, code = new["version"], new["versionCode"]
    check(re.fullmatch(r"v[0-9]+[.][0-9]+[.][0-9]+", version), "Invalid version")
    tag = "module-" + version
    check(title == "release: " + tag, "Commit subject must match candidate tag")
    check(type(code) is int and code > old["versionCode"], "Not a newer versionCode")
    check(tuple(map(int, version[1:].split("."))) > tuple(map(int, old["version"][1:].split("."))), "Version rollback")
    name = f"Concord-Root-{version[1:]}-arm64.zip"
    check(new == dict(version=version, versionCode=code,
                      zipUrl=f"https://github.com/{REPO}/releases/download/{tag}/{name}",
                      changelog=RAW + "CHANGELOG.md"), "Unexpected update URL or field")
    return tag, name


def verify(blob, digest, meta):
    check(hashlib.sha256(blob).hexdigest() == digest, "Build digest mismatch")
    with zipfile.ZipFile(io.BytesIO(blob)) as z:
        check(len(z.namelist()) == len(set(z.namelist())) and z.testzip() is None, "Invalid ZIP")
        raw = z.read("module.prop")
        check(raw == Path("module/module.prop").read_bytes(), "Unexpected module.prop")
        props = dict(line.split("=", 1) for line in raw.decode().splitlines())
        check(props["id"] == "concord_root" and props["updateJson"] == FEED and
              props["version"].split()[0] == meta["version"][1:] and
              props["versionCode"] == str(meta["versionCode"]), "Module metadata mismatch")
        for path in ("internal/bin/concord", "internal/bin/subctl", "ctl.sh", "service.sh"):
            check(z.getinfo(path).external_attr >> 16 & 0o111 == 0o111, "Missing executable permissions")


def public(url, expected, attempts):
    for i in range(attempts):
        try:
            with urllib.request.urlopen(url, timeout=40) as response:
                if response.read(len(expected) + 1) == expected:
                    return
        except OSError:
            pass
        if i + 1 < attempts:
            time.sleep(10)
    raise ValueError(f"Public bytes not verified: {url}")


def main():
    sha = os.environ["GITHUB_SHA"]
    check(os.environ["GITHUB_REPOSITORY"] == REPO and os.environ["GITHUB_REF"] == f"refs/heads/{BRANCH}", "Wrong repository or branch")
    check(run("git", "rev-parse", "HEAD") == sha, "Checkout mismatch")
    def current():
        check(api("branches/" + BRANCH)["commit"]["sha"] == sha, "Superseded build")
    current()
    data = Path("release.json").read_bytes()
    meta = json.loads(data)
    tag, name = candidate(meta, json.loads(Path("update.json").read_bytes()), run("git", "log", "-1", "--format=%s"))
    digest = os.environ["ZIP_DIGEST"]
    artifact = os.environ["ARTIFACT_ID"]
    check(artifact.isdecimal(), "Missing build artifact")
    archive = subprocess.check_output(["gh", "api", f"repos/{REPO}/actions/artifacts/{artifact}/zip"])
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        blob = z.read(name)
    verify(blob, digest, meta)
    notes = Path("CHANGELOG.md").read_text().split("\n# ", 1)[0].strip()
    check(meta["version"] in notes.splitlines()[0], "Missing release notes")
    notes += f"\n\nSHA-256: `{digest}`\n\n[Source and licenses](https://github.com/{REPO}/tree/{sha})"
    title = "Concord for Android " + meta["version"] + " · arm64"
    # Resume only the same draft or identical publication. Never overwrite assets.
    found = [r for r in api("releases?per_page=100") if r["tag_name"] == tag]
    if found:
        release, = found
    else:
        check(not api("git/matching-refs/tags/" + tag), "Tag already exists")
        release = api("releases", "-f", "tag_name=" + tag, "-f", "target_commitish=" + sha,
                      "-f", "name=" + title, "-f", "body=" + notes, "-F", "draft=true", "-F", "prerelease=true")
    check(release["target_commitish"] == sha and release["prerelease"], "Release identity mismatch")
    path = "releases/" + str(release["id"])
    if release["draft"] and not release["assets"]:
        with open(name, "xb") as f:
            f.write(blob)
        run("gh", "release", "upload", tag, name, "--repo", REPO)
    asset, = api(path)["assets"]
    check(asset["name"] == name and asset["state"] == "uploaded" and asset["digest"] == "sha256:" + digest, "Remote asset mismatch")
    current()
    if release["draft"]:
        api(path, "-X", "PATCH", "-F", "draft=false", "-F", "prerelease=true", "-f", "make_latest=false")
    published = api("releases/tags/" + tag)
    check(published["id"] == release["id"] and published["prerelease"] and not published["draft"], "Not a public prerelease")
    check(api("commits/" + tag)["sha"] == sha, "Tag mismatch")
    public(meta["zipUrl"], blob, 6)
    print("Verified", tag, digest, flush=True)
    current()
    Path("update.json").write_bytes(data)
    run("git", "add", "--", "update.json")
    run("git", "-c", "user.name=github-actions[bot]", "-c", "user.email=41898282+github-actions[bot]@users.noreply.github.com",
        "commit", "-m", "feed: activate verified " + tag, "--", "update.json")
    run("git", "-c", "credential.helper=", "-c", "credential.helper=!gh auth git-credential",
        "push", "origin", "HEAD:refs/heads/" + BRANCH)
    public(FEED, data, 36)
    print("KernelSU feed verified", meta["versionCode"])


if __name__ == "__main__":
    main()
