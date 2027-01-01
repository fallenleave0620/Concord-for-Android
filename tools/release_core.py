"""Pinned GitHub CLI release shared with the module packager."""
from pathlib import Path
import hashlib
import urllib.request

TAG = "android-arm64-v0.1.1+3-root-tun.1"
SHA256 = "d48a7c09a0322d57337d4e294fd3e37a1d0f09dbd000d330e14bcf2adc63d444"
ASSET = "concord-android-arm64"
URL = ("https://github.com/fallenleave0620/Concord-for-Android/releases/download/"
       + TAG.replace("+", "%2B") + "/" + ASSET)


def verify_core(core):
    if hashlib.sha256(core).hexdigest() != SHA256:
        raise ValueError(f"unexpected SHA-256 for {TAG}")
    if core[:6] != b"\x7fELF\x02\x01" or core[18:20] != b"\xb7\x00":
        raise ValueError("expected little-endian ARM64 ELF")
    if b"CONCORD_ROOT_TUN" not in core:
        raise ValueError("missing Root TUN support marker")


def fetch_core():
    with urllib.request.urlopen(URL, timeout=90) as response:
        core = response.read(64 * 1024 * 1024 + 1)
    verify_core(core)
    return core


if __name__ == "__main__":
    data = fetch_core()
    with Path(ASSET).open("xb") as out:
        out.write(data)
    print(TAG, SHA256, ASSET)
