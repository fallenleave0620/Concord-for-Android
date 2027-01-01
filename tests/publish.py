"""Offline checks; no credentials, network or Git writes."""
import hashlib
import io
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, "tools")
import publish as p


class Gate(unittest.TestCase):
    def setUp(self):
        self.new = json.loads(Path("release.json").read_bytes())
        code = self.new["versionCode"]
        self.old = {"version": "v0.0.0", "versionCode": code - 1}
        self.title = "release: module-" + self.new["version"]

    def test_version_labels(self):
        version = self.new["version"]
        html = Path("webui/index.html").read_text(encoding="utf-8")
        self.assertIn(f"模块 {version} · 内置核心", html)
        self.assertIn(f"<footer>Concord for Android　·　{version}</footer>", html)
        title = Path("module/README.md").read_text(encoding="utf-8").splitlines()[0]
        self.assertTrue(title.startswith(f"# Concord for Android {version} ·"))

    def test_candidate(self):
        p.candidate(self.new, self.old, self.title)
        for change in ({"zipUrl": "https://example.invalid"}, {"versionCode": self.old["versionCode"]}, {"unexpected": True}):
            with self.assertRaises(ValueError):
                p.candidate(self.new | change, self.old, self.title)
        with self.assertRaises(ValueError):
            p.candidate(self.new, self.old, "ordinary commit")
        with self.assertRaises(ValueError):
            p.candidate(self.new, self.new, self.title)

    def test_zip(self):
        out = io.BytesIO()
        with zipfile.ZipFile(out, "w") as z:
            z.write("module/module.prop", "module.prop")
            for name in ("internal/bin/concord", "internal/bin/subctl", "ctl.sh", "service.sh"):
                entry = zipfile.ZipInfo(name)
                entry.external_attr = 0o100755 << 16
                z.writestr(entry, b"fixture")
        blob = out.getvalue()
        digest = hashlib.sha256(blob).hexdigest()
        p.verify(blob, digest, self.new)
        with self.assertRaises(ValueError):
            p.verify(blob + b"changed", digest, self.new)
        with self.assertRaises(ValueError):
            p.verify(blob, digest, self.old)

    def test_public_mismatch(self):
        with patch.object(p.urllib.request, "urlopen", return_value=io.BytesIO(b"wrong")):
            with self.assertRaises(ValueError):
                p.public("https://example.invalid", b"right", 1)


if __name__ == "__main__":
    unittest.main()
