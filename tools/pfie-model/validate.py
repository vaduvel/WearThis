#!/usr/bin/env python3
"""Compare local Swift/Core ML embeddings with PyTorch, with sample scope shown in the report."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

import numpy as np
import torch
from PIL import Image, ImageDraw, ImageOps
from transformers import CLIPImageProcessor

from model_support import ImageEncoder, get_checkpoint, load_model, preprocess

SUBTYPES = {
    "shirts": {"tee", "polo", "dressShirt", "hoodie", "sweater", "cardigan"},
    "trousers": {"jeans", "chinos", "tailoredTrousers", "shorts"},
    "skirts": {"straightSkirt", "flowySkirt"},
    "dress": {"casualDress", "tailoredDress", "eveningDress", "jumpsuit"},
    "shoes": {"sneakers", "loafers", "formalShoes", "sandals", "boots"},
    "outerwear": {"blazer", "cardigan", "lightJacket", "coat", "rainShell"},
    "accessory": {"bag", "belt", "scarf", "hat", "jewelry"},
}


def guess(vector, entries, permitted=None):
    ranked = sorted(((float(entry["vector"] @ vector), entry["label"]) for entry in entries
                     if permitted is None or entry["label"] in permitted), key=lambda row: (-row[0], row[1]))
    if len(ranked) < 2:
        return None, None
    score, label = ranked[0]
    return label, label if score >= 0.16 and score - ranked[1][0] >= 0.03 else None


def recognition(rows):
    def report(group):
        labels = [row for row in rows if row[f"{group}_expected"]]
        accepted = [row for row in labels if row[f"{group}_suggested"] is not None]
        return {
            "labeled": len(labels), "suggested": len(accepted),
            "raw_top1_correct": sum(row[f"{group}_raw"] in row[f"{group}_expected"] for row in labels),
            "suggestion_correct": sum(row[f"{group}_suggested"] in row[f"{group}_expected"] for row in accepted),
            "abstained": len(labels) - len(accepted),
        }
    return {"category_diagnostic": report("category"), "category_constrained_subtype": report("subtype")}


def smoke_images(directory):
    files = []
    # Original test drawings with varied crops, colors and geometric silhouettes.
    for index in range(8):
        width, height = 210 + index * 23, 370 - index * 19
        image = Image.new("RGB", (width, height), (235, 230 - index * 3, 224))
        draw = ImageDraw.Draw(image)
        color = (41 + index * 20, 98 + index * 7, 170 - index * 15)
        draw.polygon([(width * x, height * y) for x, y in
                      [(0.18, 0.32), (0.32, 0.18), (0.42, 0.15), (0.58, 0.15), (0.68, 0.18),
                       (0.82, 0.32), (0.67, 0.45), (0.62, 0.39), (0.65, 0.86), (0.35, 0.86), (0.38, 0.39),
                       (0.33, 0.45)]], fill=color)
        if index % 2:
            for row in range(height // 3, height * 3 // 4, 17):
                draw.line((int(width * 0.39), row, int(width * 0.61), row), fill=(40, 40, 45), width=3)
        draw.rectangle((8 + index, 9 + index, 34 + index, 26 + index), fill=(84, 138, 72))
        path = directory / f"shape-{index}.png"
        image.save(path)
        files.append(path)
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoint", required=True, type=Path)
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--prototypes", required=True, type=Path)
    parser.add_argument("--runner", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--labels", type=Path, help="Local per-image labels or the attributed Open Images manifest")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--images", type=Path, help="Use owned/approved images, sRGB and normalized to 1280 px")
    mode.add_argument("--smoke", action="store_true", help="Use eight synthetic test drawings")
    args = parser.parse_args()
    torch.set_num_threads(4)
    checkpoint = get_checkpoint(args.checkpoint)
    encoder = ImageEncoder(load_model(checkpoint)).eval()
    upstream_processor = CLIPImageProcessor.from_pretrained(checkpoint, local_files_only=True)
    prototypes = json.loads(args.prototypes.read_text())
    groups = {}
    for entry in prototypes["entries"]:
        groups.setdefault(entry["group"], []).append({**entry, "vector": np.asarray(entry["vector"])})
    subtype_array = np.asarray([entry["vector"] for entry in groups["subtype"]])
    category_array = np.asarray([entry["vector"] for entry in groups["category"]])
    labels = {}
    if args.labels:
        labels = {row["filename"]: row for row in json.loads(args.labels.read_text())["images"]}
    with tempfile.TemporaryDirectory() as directory:
        if args.smoke:
            files = smoke_images(Path(directory))
        else:
            supported = {".jpg", ".jpeg", ".png"}
            files = sorted(path for path in args.images.iterdir()
                           if path.suffix.lower() in supported and (not labels or path.name in labels))
        if not files:
            raise ValueError("No valid fixture images")
        if labels and {path.name for path in files} != set(labels):
            raise ValueError("The image set and label manifest must match exactly")
        for path in files:
            expected_hash = labels.get(path.name, {}).get("sha256")
            if expected_hash:
                if hashlib.sha256(path.read_bytes()).hexdigest() != expected_hash:
                    raise ValueError("Image checksum differs from the fixture manifest")
        complete = subprocess.run([str(args.runner.resolve()), str(args.model)] + [str(path) for path in files],
                                  check=True, stdout=subprocess.PIPE)
        coreml = json.loads(complete.stdout)
        cosines, differences, upstream_cosines, predictions = [], [], [], []
        top_agreement = 0
        category_agreement = 0
        with torch.inference_mode():
            for image, row in zip(files, coreml, strict=True):
                pixel_values = preprocess(image)
                actual = np.asarray(row["embedding"])
                expected = encoder(torch.from_numpy(pixel_values)).squeeze(0).numpy()
                with Image.open(image) as source:
                    upstream_pixels = upstream_processor(ImageOps.exif_transpose(source).convert("RGB"), return_tensors="pt")["pixel_values"]
                upstream = encoder(upstream_pixels).squeeze(0).numpy()
                upstream_cosines.append(float(np.clip(expected @ upstream, -1, 1)))
                cosines.append(float(np.clip(actual @ expected, -1, 1)))
                differences.append(float(np.max(np.abs(pixel_values.flatten()[::973] - row["tensorSamples"]))))
                top_agreement += np.argmax(subtype_array @ actual) == np.argmax(subtype_array @ expected)
                category_agreement += np.argmax(category_array @ actual) == np.argmax(category_array @ expected)
                if labels:
                    label = labels[image.name]
                    category = label.get("category")
                    category_raw, category_suggested = guess(actual, groups["category"])
                    subtype_raw, subtype_suggested = guess(actual, groups["subtype"], SUBTYPES.get(category, set()))
                    predictions.append({
                        "fixture_id": label.get("dataset_image_id", len(predictions) + 1),
                        "category_expected": [category] if category else [],
                        "category_raw": category_raw, "category_suggested": category_suggested,
                        "subtype_expected": label.get("accepted_subtypes", []),
                        "subtype_raw": subtype_raw, "subtype_suggested": subtype_suggested,
                        "style_suggested": guess(actual, groups["style"])[1],
                        "pattern_suggested": guess(actual, groups["pattern"])[1],
                        "formality_suggested": guess(actual, groups["formality"])[1],
                    })
    report = {
        "platform": "macOS Swift/Core ML",
        "fixture_kind": "synthetic smoke" if args.smoke else "local fixture files",
        "sample_count": len(files),
        "median_cosine": float(np.median(cosines)),
        "p5_cosine": float(np.percentile(cosines, 5)),
        "p5_upstream_vs_app_preprocessing_cosine": float(np.percentile(upstream_cosines, 5)),
        "median_upstream_vs_app_preprocessing_cosine": float(np.median(upstream_cosines)),
        "subtype_top1_agreement": float(top_agreement / len(files)),
        "category_top1_agreement": float(category_agreement / len(files)),
        "max_sample_tensor_difference": max(differences),
        "warm_inference_p95_ms": float(np.percentile([row["inferenceMillis"] for row in coreml[1:] or coreml], 95)),
        "model_bytes": sum(path.stat().st_size for path in args.model.rglob("*") if path.is_file()),
        "cold_model_load_ms": coreml[0].get("modelLoadMillis"),
        "preprocess_p95_ms": float(np.percentile([row["preprocessMillis"] for row in coreml], 95)),
        "minimum_release_fixture_count_met": len(files) >= 100 and not args.smoke,
    }
    if predictions:
        report["recognition"] = recognition(predictions)
        report["style_formality_and_pattern_human_review"] = "not run, no such labels in fixture manifest"
        args.output.with_suffix(".predictions.json").write_text(json.dumps(predictions, indent=2) + "\n")
    report["numeric_thresholds_met"] = (report["median_cosine"] >= 0.98 and report["p5_cosine"] >= 0.95
                                        and report["category_top1_agreement"] >= 0.95)
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(args.output.read_text())
    return 0 if report["numeric_thresholds_met"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
