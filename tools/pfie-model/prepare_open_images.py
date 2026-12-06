#!/usr/bin/env python3
"""Prepare a deterministic, attributed, out-of-domain garment benchmark from Open Images V7."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import hashlib
import io
import json
from pathlib import Path
import re
import shutil
from urllib.request import urlopen

from PIL import Image, ImageOps

ANNOTATIONS = {
    "classes.csv": "https://storage.googleapis.com/openimages/v7/oidv7-class-descriptions-boxable.csv",
    "boxes.csv": "https://storage.googleapis.com/openimages/v5/validation-annotations-bbox.csv",
    "metadata.csv": "https://storage.googleapis.com/openimages/2018_04/validation/validation-images-with-rotation.csv",
}
LABELS = {
    "Shirt": ("shirts", ()),
    "Dress": ("dress", ()),
    "Skirt": ("skirts", ()),
    "Jacket": ("outerwear", ()),
    "Coat": ("outerwear", ("coat",)),
    "Jeans": ("trousers", ("jeans",)),
    "Shorts": ("trousers", ("shorts",)),
    "Boot": ("shoes", ("boots",)),
    "Sandal": ("shoes", ("sandals",)),
    "Handbag": ("accessory", ("bag",)),
    "Scarf": ("accessory", ("scarf",)),
    "Hat": ("accessory", ("hat",)),
    "Belt": ("accessory", ("belt",)),
}


def read_bounded(url, limit):
    with urlopen(url, timeout=16) as response:
        body = response.read(limit + 1)
    if len(body) > limit:
        raise ValueError("Download exceeded the expected size")
    return body


def save_crop(record, output):
    image_id, name, photo, coords = record
    category, subtypes = LABELS[name]
    source = f"https://open-images-dataset.s3.amazonaws.com/validation/{image_id}.jpg"
    filename = f"{image_id}-{category}.jpg"
    target = output / "crops" / filename
    try:
        if not target.is_file():
            contents = read_bounded(source, 8_000_000)
            with Image.open(io.BytesIO(contents)) as original:
                image = ImageOps.exif_transpose(original).convert("RGB")
            x1, x2, y1, y2 = coords
            width, height = image.size
            crop = (round(max(0, x1 - 0.035) * width), round(max(0, y1 - 0.035) * height),
                    round(min(1, x2 + 0.035) * width), round(min(1, y2 + 0.035) * height))
            crop = image.crop(crop)
            if min(crop.size) < 70:
                return None
            crop.save(target, quality=92)
    except (OSError, ValueError):
        return None
    return {
        "filename": filename, "dataset_image_id": image_id, "category": category, "annotated_label": name,
        "accepted_subtypes": subtypes, "author": photo["Author"], "title": photo["Title"],
        "original": photo["OriginalLandingURL"], "license": photo["License"], "mirror": source,
        "crop_xyxy_normalized": [coords[0], coords[2], coords[1], coords[3]],
        "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
    }


def prepare(output, per_label):
    for local_name, source in ANNOTATIONS.items():
        path = output / local_name
        if not path.is_file():
            path.write_bytes(read_bounded(source, 30_000_000))
    with (output / "classes.csv").open(newline="", encoding="utf-8") as handle:
        class_names = {identifier: label for identifier, label in csv.reader(handle) if label in LABELS}
    with (output / "metadata.csv").open(newline="", encoding="utf-8") as handle:
        metadata = {row["ImageID"]: row for row in csv.DictReader(handle)
                    if "creativecommons.org/licenses/by/2.0" in row["License"] and row["Author"]
                    and row["OriginalLandingURL"] and row["Rotation"] in ("", "0", "0.0")}
    groups = {label: [] for label in LABELS}
    with (output / "boxes.csv").open(newline="", encoding="utf-8") as handle:
        for row in csv.DictReader(handle):
            name, image_id = class_names.get(row["LabelName"]), row["ImageID"]
            if name is None or image_id not in metadata or not re.fullmatch(r"[a-f0-9]{16}", image_id):
                continue
            if any(row[key] != "0" for key in ("IsTruncated", "IsGroupOf", "IsDepiction")):
                continue
            coords = tuple(float(row[key]) for key in ("XMin", "XMax", "YMin", "YMax"))
            if min(coords[1] - coords[0], coords[3] - coords[2]) >= 0.12:
                groups[name].append((image_id, name, metadata[image_id], coords))
    result, used = [], set()
    with ThreadPoolExecutor(max_workers=10) as pool:
        for name, entries in groups.items():
            order = sorted(entries, key=lambda row: hashlib.sha256(f"pfie-1.1/{row[0]}".encode()).digest())
            chosen = []
            while order and len(chosen) < per_label:
                pending = []
                for _ in range(min(len(order), per_label - len(chosen) + 2)):
                    record = order.pop()
                    if record[0] not in used:
                        used.add(record[0])
                        pending.append(record)
                chosen.extend(item for item in pool.map(lambda row: save_crop(row, output), pending) if item)
            if len(chosen) < per_label:
                print(f"{name} yielded {len(chosen)} of {per_label} requested files.")
            result.extend(chosen[:per_label])
    if len(result) < 100:
        raise ValueError(f"Only {len(result)} candidate images met the criteria")
    for record in result:
        filename = record["filename"]
        shutil.copyfile(output / "crops" / filename, output / "images" / filename)
    report = {"source": "Open Images V7 validation, single annotated crops", "count": len(result), "images": result}
    (output / "manifest.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"Prepared {len(result)} cropped photographs across {len(groups)} annotated labels.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--per-label", type=int, default=8, choices=range(5, 11))
    args = parser.parse_args()
    (args.output / "images").mkdir(parents=True, exist_ok=True)
    (args.output / "crops").mkdir(exist_ok=True)
    prepare(args.output, args.per_label)


if __name__ == "__main__":
    main()
