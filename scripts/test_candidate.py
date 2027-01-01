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

    def test_change_to_previously_read_source_aborts_publication(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            first = root / "README.md"
            second = root / "notes.md"
            first.write_bytes(b"synthetic v1")
            second.write_bytes(b"paired v1")
            output = root / "candidate.zip"
            real_open = os.open

            def open_with_revision(path, flags, *args, **kwargs):
                if Path(path) == second:
                    # A deterministic stand-in for an editor changing an
                    # already collected source while the next one is opened.
                    first.write_bytes(b"synthetic revised v2")
                    second.write_bytes(b"paired revised v2")
                return real_open(path, flags, *args, **kwargs)

            with patch("package_candidate.ROOT", root), patch(
                "package_candidate.FILES", ("README.md", "notes.md")
            ), patch("package_candidate.os.open", side_effect=open_with_revision):
                with self.assertRaises(ValueError):
                    build(output)
            self.assertFalse(output.exists())
            self.assertEqual(first.read_bytes(), b"synthetic revised v2")
            self.assertEqual(second.read_bytes(), b"paired revised v2")

    def test_source_replaced_before_open_is_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "README.md"
            replacement = root / "replacement"
            source.write_bytes(b"synthetic v1")
            replacement.write_bytes(b"synthetic v2")
            output = root / "candidate.zip"
            real_open = os.open

            def replace_before_open(path, flags, *args, **kwargs):
                if Path(path) == source:
                    replacement.replace(source)
                return real_open(path, flags, *args, **kwargs)

            with patch("package_candidate.ROOT", root), patch(
                "package_candidate.FILES", ("README.md",)
            ), patch("package_candidate.os.open", side_effect=replace_before_open):
                with self.assertRaises(ValueError):
                    build(output)
            self.assertFalse(output.exists())
            self.assertEqual(source.read_bytes(), b"synthetic v2")

    def test_source_growth_during_read_is_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "README.md"
            source.write_bytes(b"synthetic v1")
            output = root / "candidate.zip"
            real_fstat = os.fstat
            injected = False

            def grow_after_stat(fd):
                nonlocal injected
                info = real_fstat(fd)
                if not injected:
                    injected = True
                    with source.open("ab") as opened:
                        opened.write(b" extra")
                return info

            with patch("package_candidate.ROOT", root), patch(
                "package_candidate.FILES", ("README.md",)
            ), patch("package_candidate.os.fstat", side_effect=grow_after_stat):
                with self.assertRaises(ValueError):
                    build(output)
            self.assertFalse(output.exists())
            self.assertEqual(source.read_bytes(), b"synthetic v1 extra")

    def test_oversized_source_is_refused_before_creating_archive(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "README.md"
            with source.open("wb") as opened:
                opened.truncate(5 * 1024 * 1024 + 1)
            output = root / "candidate.zip"
            with patch("package_candidate.ROOT", root), patch(
                "package_candidate.FILES", ("README.md",)
            ):
                with self.assertRaises(ValueError):
                    build(output)
            self.assertFalse(output.exists())
            self.assertEqual(source.stat().st_size, 5 * 1024 * 1024 + 1)

            # The exact limit is supported, not rounded down.
            with source.open("r+b") as opened:
                opened.truncate(5 * 1024 * 1024)
            with patch("package_candidate.ROOT", root), patch(
                "package_candidate.FILES", ("README.md",)
            ):
                build(output)
            with ZipFile(output) as archive:
                self.assertEqual(archive.getinfo("README.md").file_size, 5 * 1024 * 1024)

    def test_write_failure_leaves_no_partial_archive(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            output = root / "candidate.zip"
            real_write = ZipFile.writestr

            def interrupt(archive, name, data, *args, **kwargs):
                real_write(archive, name, data, *args, **kwargs)
                raise OSError("synthetic disk failure")

            with patch("package_candidate.ZipFile.writestr", new=interrupt):
                with self.assertRaises(OSError):
                    build(output)
            self.assertEqual(list(root.iterdir()), [])

    def test_source_change_during_archive_aborts_publication(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / "README.md"
            source.write_bytes(b"synthetic v1")
            output = root / "candidate.zip"
            real_write = ZipFile.writestr

            def revise(archive, name, data, *args, **kwargs):
                real_write(archive, name, data, *args, **kwargs)
                source.write_bytes(b"synthetic v2")

            with patch("package_candidate.ROOT", root), patch(
                "package_candidate.FILES", ("README.md",)
            ), patch("package_candidate.ZipFile.writestr", new=revise):
                with self.assertRaises(ValueError):
                    build(output)
            self.assertEqual(list(root.iterdir()), [source])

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
            print(f"Candidato interno 2x: {a.stat().st_size} bytes SHA256 {digest}")

    def test_extracted_ruby_consumer(self):
        # Remains mandatory in the full CI suite.
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            output = root / "candidate.zip"
            build(output)
            clean = root / "clean"
            with ZipFile(output) as archive:
                archive.extractall(clean)
            subprocess.run(["ruby", "-Ilib", "-Itest", "-e",
                            'Dir["test/test_*.rb"].sort.each { |file| require_relative file }'],
                           cwd=clean, check=True)
            subprocess.run(["ruby", "examples/verificar_candidato.rb"], cwd=clean, check=True)


if __name__ == "__main__":
    unittest.main()
