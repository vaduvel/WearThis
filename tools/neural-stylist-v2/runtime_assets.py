"""Stage a local validation-selected experimental Core ML package, never release weights."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile

MODEL = "NeuralStylistV2.mlmodelc"
SCHEMA = "feature_schema.json"
RECEIPT = "runtime_receipt.json"
ARMS = {"metadata_linear", "metadata_relational", "marqo_relational", "hybrid_relational"}
MAX_BYTES = 24 * 1024 * 1024


def digest(data):
    return hashlib.sha256(data).hexdigest()


def canonical_schema(data):
    schema = json.loads(data)
    if schema.get("version") != "wearthis-neural-stylist/features-v2.0.2":
        raise ValueError("unsupported experimental schema")
    return json.dumps(schema, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode()


def model_files(root):
    if root.is_symlink() or not root.is_dir():
        raise ValueError("compiled model missing or linked")
    result, total = {}, 0
    for p in sorted(root.rglob("*")):
        if p.is_symlink():
            raise ValueError("model must not contain links")
        if p.is_dir():
            continue
        if not p.is_file():
            raise ValueError("model must contain regular files only")
        total += p.stat().st_size
        if total > MAX_BYTES or len(result) >= 128:
            raise ValueError("compiled model exceeds experimental budget")
        result[p.relative_to(root).as_posix()] = digest(p.read_bytes())
    if not result or total == 0:
        raise ValueError("empty compiled model")
    return result


def create_receipt(root, schema_data, summary, arm, selected):
    """Called only after this export has run parity and compiled successfully."""
    if (arm not in ARMS or not selected or summary.get("diagnostic_only") is not False
            or summary.get("numerical_parity_passed") is not True or summary.get("rank_parity_passed") is not True):
        raise ValueError("runtime staging requires validation selection and prediction parity")
    root = Path(root)
    data = canonical_schema(schema_data)
    files = model_files(root / MODEL)
    receipt = {"version": 1, "experimental_only": True, "diagnostic": False, "arm": arm,
               "schema_sha256": digest(data), "model_files": files,
               "requires_complete_visual": arm in ("marqo_relational", "hybrid_relational")}
    (root / SCHEMA).write_bytes(data)
    (root / RECEIPT).write_text(json.dumps(receipt, sort_keys=True, indent=2) + "\n")
    return receipt


def verify(root):
    root = Path(root)
    for name in (SCHEMA, RECEIPT):
        p = root / name
        if p.is_symlink() or not p.is_file() or not 0 < p.stat().st_size <= 1024 * 1024:
            raise ValueError("invalid schema or receipt")
    r = json.loads((root / RECEIPT).read_bytes())
    schema = (root / SCHEMA).read_bytes()
    if (r.get("version") != 1 or r.get("experimental_only") is not True or r.get("diagnostic") is not False
            or r.get("arm") not in ARMS or r.get("requires_complete_visual") != (r.get("arm") in ("marqo_relational", "hybrid_relational"))
            or schema != canonical_schema(schema) or digest(schema) != r.get("schema_sha256")
            or model_files(root / MODEL) != r.get("model_files")):
        raise ValueError("runtime asset receipt mismatch")
    return r


def stage(source, destination):
    source, destination = Path(source), Path(destination)
    verify(source)
    if destination.exists() or destination.is_symlink():
        raise ValueError("destination exists; remove only the old experimental staging folder first")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        folder = Path(tmp) / "candidate"
        folder.mkdir()
        for name in (SCHEMA, RECEIPT):
            shutil.copyfile(source / name, folder / name)
        shutil.copytree(source / MODEL, folder / MODEL)
        verify(folder)
        folder.rename(destination)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("source", type=Path)
    p.add_argument("--stage", type=Path)
    a = p.parse_args()
    if a.stage:
        stage(a.source, a.stage)
    else:
        print(json.dumps(verify(a.source), sort_keys=True))


if __name__ == "__main__":
    main()
