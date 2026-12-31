from pathlib import Path
import hashlib, io, urllib.request, zipfile

url = "https://github.com/fallenleave0620/concord/releases/download/module-v0.8.0/Concord-Root-0.8.0-arm64.zip"
with urllib.request.urlopen(url, timeout=90) as response:
    data = response.read()
if hashlib.sha256(data).hexdigest() != "236eb7c6a97c65d45208895b7a8b2b054fd9e33f5b6577ffdd6db0202636f036":
    raise ValueError("unexpected v0.8.0 archive")
with zipfile.ZipFile(io.BytesIO(data)) as archive:
    core = archive.read("concord")
if hashlib.sha256(core).hexdigest() != "c0d2c907a1e5854d16b381b6f802de00ec4761f85c98b0945124da00e5dbcfc8":
    raise ValueError("unexpected Root TUN binary")
with Path("concord-android-arm64").open("xb") as out:
    out.write(core)
