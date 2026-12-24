"""Verify two identical source archives and execute the extracted consumer."""
import hashlib
from pathlib import Path
import subprocess
import tempfile
import unittest
from zipfile import ZipFile

from package_candidate import build, FILES


class CandidateTest(unittest.TestCase):
    def test_candidate(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            a, b = root / "a.zip", root / "b.zip"
            digest = build(a)
            self.assertEqual(digest, build(b))
            self.assertEqual(a.read_bytes(), b.read_bytes())
            with self.assertRaises(FileExistsError):
                build(a)
            clean = root / "clean"
            with ZipFile(a) as archive:
                self.assertIsNone(archive.testzip())
                self.assertEqual(set(archive.namelist()), set(FILES) | {"SHA256SUMS"})
                for line in archive.read("SHA256SUMS").decode().splitlines():
                    expected, name = line.split("  ", 1)
                    self.assertEqual(expected, hashlib.sha256(archive.read(name)).hexdigest())
                archive.extractall(clean)
            subprocess.run(["ruby", "examples/verificar_candidato.rb"], cwd=clean, check=True)
            print(f"Candidato interno 2x: {a.stat().st_size} bytes SHA256 {digest}")


if __name__ == "__main__":
    unittest.main()
