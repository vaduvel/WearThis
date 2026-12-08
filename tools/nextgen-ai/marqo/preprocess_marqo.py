#!/usr/bin/env python3
"""Materialize official PIL/OpenCLIP pixel tensors for a local benchmark.

Outputs are private derived images and must not be checked into Git. EXIF
transposition, when enabled, is an explicit WearThis input canonicalization
step; OpenCLIP's reference transform does not apply EXIF itself.
"""
import argparse
import hashlib
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps

def tensor(image):
    resized = image.resize((224, 224), Image.Resampling.BICUBIC).convert("RGB")
    pixels = np.asarray(resized, dtype=np.float32) / np.float32(255)
    return ((pixels.transpose(2, 0, 1)[None] - np.float32(0.5)) / np.float32(0.5)).astype("<f4", copy=False)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", required=True, type=Path, help="Local JSON array of {id, path} rows")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--exif-transpose", action="store_true")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    records, used = [], set()
    for row in json.loads(args.list.read_text()):
        key = str(row["id"])
        if not key.isascii() or not all(c.isalnum() or c in "_-" for c in key) or not key or key in used:
            raise ValueError(f"Bad or repeated ID: {key!r}")
        used.add(key)
        source = Path(row["path"])
        with source.open("rb") as f:
            sourceSHA = hashlib.file_digest(f, "sha256").hexdigest()
        with Image.open(source) as im:
            data = tensor(ImageOps.exif_transpose(im) if args.exif_transpose else im).tobytes(order="C")
        out = args.out / (key + ".f32")
        out.write_bytes(data)
        records.append({"id": key, "inputSHA256": sourceSHA, "tensorSHA256": hashlib.sha256(data).hexdigest(),
                        "file": out.name, "shape": [1,3,224,224], "dtype": "little-endian Float32"})
    (args.out/"tensor-manifest.json").write_text(json.dumps(records, indent=2) + "\n")

if __name__ == "__main__":
    main()
