"""Create a deterministic source-only internal validation candidate."""
import argparse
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
)

def build(destination):
    entries = {}
    for name in FILES:
        source = ROOT / name
        if not source.is_file() or source.resolve() != source:
            raise ValueError("candidate source missing or not regular")
        entries[name] = source.read_bytes()
    entries["SHA256SUMS"] = "".join(
        f"{sha256(data).hexdigest()}  {name}\n" for name, data in sorted(entries.items())
    ).encode("utf-8")
    with ZipFile(destination, "x") as archive:
        for name, data in sorted(entries.items()):
            entry = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, data)
    return sha256(destination.read_bytes()).hexdigest()

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    print(build(parser.parse_args().output))
