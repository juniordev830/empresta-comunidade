"""Verify two identical source archives and execute the extracted consumer."""
import hashlib
import os
import stat
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile
from unittest.mock import patch

from package_candidate import build, FILES


class CandidateTest(unittest.TestCase):
    @unittest.skipUnless(os.name == "posix", "POSIX permissions and links")
    def test_private_exclusive_archive(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            output = root / "candidate.zip"
            previous = os.umask(0o022)
            try:
                build(output)
            finally:
                os.umask(previous)
            self.assertEqual(stat.S_IMODE(output.stat().st_mode) & 0o077, 0)
            before = output.read_bytes()
            alias = root / "alias.zip"
            alias.symlink_to(output)
            with self.assertRaises(FileExistsError):
                build(alias)
            self.assertTrue(alias.is_symlink())
            self.assertEqual(output.read_bytes(), before)

    @unittest.skipUnless(os.name == "posix", "POSIX links")
    def test_hard_link_source_is_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            original = root / "synthetic.txt"
            original.write_bytes(b"synthetic content")
            source = root / "README.md"
            os.link(original, source)
            output = root / "candidate.zip"
            with patch("package_candidate.ROOT", root), patch("package_candidate.FILES", ("README.md",)):
                with self.assertRaises(ValueError):
                    build(output)
            self.assertFalse(output.exists())
            self.assertEqual(original.read_bytes(), b"synthetic content")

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
            self.assertEqual(set((clean / "test").glob("test_*.rb")),
                             {clean / "test" / source.name for source in (Path(__file__).resolve().parents[1] / "test").glob("test_*.rb")})
            rebuilt = root / "rebuilt.zip"
            subprocess.run([sys.executable, "scripts/package_candidate.py", str(rebuilt)],
                           cwd=clean, check=True)
            self.assertEqual(a.read_bytes(), rebuilt.read_bytes())
            subprocess.run(["ruby", "-Ilib", "-Itest", "-e",
                            'Dir["test/test_*.rb"].sort.each { |file| require_relative file }'],
                           cwd=clean, check=True)
            subprocess.run(["ruby", "examples/verificar_candidato.rb"], cwd=clean, check=True)
            print(f"Candidato interno 2x: {a.stat().st_size} bytes SHA256 {digest}")


if __name__ == "__main__":
    unittest.main()
