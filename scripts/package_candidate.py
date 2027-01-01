"""Create a deterministic source-only internal validation candidate."""
import argparse
import os
import stat
import tempfile
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
FILES = (
    "README.md", "docs/CANDIDATO.md", "docs/ENGENHARIA_REVERSA.md",
    "docs/GUIA_DE_VALIDACAO.md", "docs/specs/001-limite-na-restauracao.md",
    "docs/specs/002-estrutura-dos-registros-do-backup.md",
    "docs/specs/002-identificadores-nas-consultas.md", "docs/specs/003-filtros-do-historico.md",
    "examples/primeiro_emprestimo.rb", "examples/verificar_candidato.rb",
    "lib/empresta_comunidade.rb", "lib/empresta_comunidade/gestao.rb",
    "test/test_csv_security.rb", "test/test_empresta_comunidade.rb",
    "test/test_gestao.rb", "test/test_primeiro_emprestimo.rb", "test/test_snapshot_files.rb",
    "scripts/package_candidate.py", "scripts/test_candidate.py",
)

MAX_SOURCE_BYTES = 5 * 1024 * 1024


def source_fingerprint(info):
    return (info.st_dev, info.st_ino, info.st_mode, info.st_nlink,
            info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def checked_source(path):
    try:
        if path.resolve() != path:
            raise ValueError("candidate source must not use links")
        info = path.lstat()
    except (OSError, RuntimeError):
        raise ValueError("candidate source missing or inaccessible") from None
    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
        raise ValueError("candidate source must be regular with one hard link")
    if info.st_size > MAX_SOURCE_BYTES:
        raise ValueError("candidate source exceeds 5 MiB")
    return source_fingerprint(info)


def build(destination):
    entries = {}
    fingerprints = {}
    for name in FILES:
        source = ROOT / name
        initial = checked_source(source)
        flags = os.O_RDONLY | getattr(os, "O_BINARY", 0)
        flags |= getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
        with os.fdopen(os.open(source, flags), "rb") as opened:
            info = os.fstat(opened.fileno())
            if source_fingerprint(info) != initial:
                raise ValueError("candidate source changed during collection")
            # Read at most one byte beyond the known size, even if a writer
            # extends the file after it has been opened.
            data = opened.read(info.st_size + 1)
            if (len(data) != info.st_size
                    or source_fingerprint(os.fstat(opened.fileno())) != initial
                    or checked_source(source) != initial):
                raise ValueError("candidate source changed during collection")
            entries[name] = data
            fingerprints[name] = initial
    # An earlier input may have changed while a later one was collected.
    # Check the entire set before creating the exclusive ZIP destination.
    for name, initial in fingerprints.items():
        if checked_source(ROOT / name) != initial:
            raise ValueError("candidate source changed during collection")
    entries["SHA256SUMS"] = "".join(
        f"{sha256(data).hexdigest()}  {name}\n" for name, data in sorted(entries.items())
    ).encode("utf-8")
    destination = Path(destination)
    fd, temporary = tempfile.mkstemp(prefix=".candidate-", suffix=".zip", dir=destination.parent)
    try:
        with os.fdopen(fd, "w+b") as output:
            with ZipFile(output, "w") as archive:
                for name, data in sorted(entries.items()):
                    entry = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
                    entry.create_system = 3
                    entry.external_attr = 0o100644 << 16
                    archive.writestr(entry, data)
            output.flush()
            os.fsync(output.fileno())
            output.seek(0)
            with ZipFile(output, "r") as archive:
                if archive.namelist() != sorted(entries) or archive.testzip() is not None:
                    raise ValueError("candidate archive failed integrity verification")
            output.seek(0)
            digest = sha256(output.read()).hexdigest()
        # Reconfirm the complete collection after staging, then publish without
        # replacing a destination that appeared during staging.
        for name, initial in fingerprints.items():
            if checked_source(ROOT / name) != initial:
                raise ValueError("candidate source changed during staging")
        os.link(temporary, destination)
        return digest
    finally:
        os.unlink(temporary)

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    print(build(parser.parse_args().output))
