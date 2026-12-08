#!/usr/bin/env python3
"""Stage two pinned research-only Core ML packages; write only inside --output."""
import argparse
import hashlib
import pathlib
import shutil
import stat
import subprocess
import urllib.request
import zipfile

BASE = "https://huggingface.co/metaclass/birefnet-lite-coreml/resolve/"
PINS = {
    "fp16": ("519543b900332b0fd834ab7a40a17099b2d2e7cb", "fp16compute-fp32io/r1",
        "BiRefNetLite-1024-FP16Compute-FP32IO-iOS17-r1.mlpackage.zip",
        "BiRefNetLite-1024-FP16Compute-FP32IO.mlpackage", 82250830,
        "46e7f3306069d1385761c0db86d65913dc3f980bf5348eb0c3db429e3f8414b7",
        "a18cb17a18c294b849c999eabdf175da9f5a46297ec99790ed21255ff7084435"),
    "fp32": ("9d9aaa9540342ac0798f1c46626fedd67ed733f7", "fp32/r1",
        "BiRefNetLite-1024-FP32-iOS17-r1.mlpackage.zip",
        "BiRefNetLite-1024-FP32.mlpackage", 164852428,
        "c6fa3bcedc42f304c754cfc597e9c72f097fa0e3b16866166fbd76e4f2d6e11d",
        "a93f903c25bf34794a04ce3fc7a13676a9cff0ad0cc1ab0a67314f4271335d6b"),
}
NOTICES = {"LICENSE", "LICENSE-BIREFNET", "LICENSE-COREML-BIREFNET", "NOTICE"}

def tree_hash(root):
    digest = hashlib.sha256()
    for path in sorted(p for p in root.rglob("*") if p.is_file()):
        digest.update(path.relative_to(root).as_posix().encode() + b"\0")
        with path.open("rb") as file:
            for block in iter(lambda: file.read(1024 * 1024), b""):
                digest.update(block)
    return digest.hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=pathlib.Path)
    parser.add_argument("--variant", choices=PINS, default="fp16")
    parser.add_argument("--archive", type=pathlib.Path, help="Verify and unpack existing local download")
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    ref, rel, name, model, size, wanted, expected_tree = PINS[args.variant]
    archive = args.archive.resolve() if args.archive else output / name
    if not archive.exists() and not args.archive:
        partial = output / (name + ".partial")
        with urllib.request.urlopen(f"{BASE}{ref}/{rel}/{name}", timeout=60) as response, partial.open("xb") as target:
            shutil.copyfileobj(response, target, 1024*1024)
        partial.rename(archive)
    with archive.open("rb") as file:
        observed = hashlib.file_digest(file,"sha256").hexdigest()
    if archive.stat().st_size != size or observed != wanted:
        raise SystemExit(f"Archive integrity failure: {observed}")
    allowed_paths = NOTICES | {f"{model}/Manifest.json", f"{model}/Data/com.apple.CoreML/model.mlmodel", f"{model}/Data/com.apple.CoreML/weights/weight.bin"}
    with zipfile.ZipFile(archive) as source:
        entries = source.infolist()
        if len(entries) != len(allowed_paths) or {e.filename for e in entries} != allowed_paths or any(stat.S_ISLNK(e.external_attr >> 16) for e in entries):
            raise SystemExit("Unexpected archive layout")
        for entry in entries:
            target = output / entry.filename
            target.parent.mkdir(parents=True,exist_ok=True)
            with source.open(entry) as leaf, target.open("xb") as out:
                shutil.copyfileobj(leaf,out,1024*1024)
    observed_tree = tree_hash(output / model)
    if expected_tree is not None and observed_tree != expected_tree:
        raise SystemExit(f"Package tree integrity failure: {observed_tree}")
    subprocess.run(["xcrun","coremlcompiler","compile",str(output/model),str(output)],check=True)
    print(f"Verified archive {observed}; package tree {observed_tree}")
if __name__ == "__main__":
    main()
