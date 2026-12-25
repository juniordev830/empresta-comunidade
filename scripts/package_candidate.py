"""Create a deterministic source-only internal validation candidate."""
import argparse
import os
import stat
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

def build(destination):
    entries = {}
    for name in FILES:
        source = ROOT / name
        if not source.is_file() or source.resolve() != source:
            raise ValueError("candidate source missing or not regular")
        flags = os.O_RDONLY | getattr(os, "O_BINARY", 0)
        flags |= getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
        with os.fdopen(os.open(source, flags), "rb") as opened:
            info = os.fstat(opened.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                raise ValueError("candidate source must be regular with one hard link")
            entries[name] = opened.read()
    entries["SHA256SUMS"] = "".join(
        f"{sha256(data).hexdigest()}  {name}\n" for name, data in sorted(entries.items())
    ).encode("utf-8")
    flags = os.O_RDWR | os.O_CREAT | os.O_EXCL | getattr(os, "O_BINARY", 0)
    with os.fdopen(os.open(destination, flags, 0o600), "w+b") as output:
        with ZipFile(output, "w") as archive:
            for name, data in sorted(entries.items()):
                entry = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
                entry.create_system = 3
                entry.external_attr = 0o100644 << 16
                archive.writestr(entry, data)
        output.seek(0)
        return sha256(output.read()).hexdigest()

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    print(build(parser.parse_args().output))
