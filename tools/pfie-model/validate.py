#!/usr/bin/env python3
"""Compare local Swift/Core ML embeddings with PyTorch, with sample scope shown in the report."""

import argparse
import json
from pathlib import Path
import subprocess
import tempfile

import numpy as np
import torch
from PIL import Image, ImageDraw

from model_support import ImageEncoder, get_checkpoint, load_model, preprocess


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
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--images", type=Path, help="Use owned/approved images, sRGB and normalized to 1280 px")
    mode.add_argument("--smoke", action="store_true", help="Use eight synthetic test drawings")
    args = parser.parse_args()
    torch.set_num_threads(4)
    encoder = ImageEncoder(load_model(get_checkpoint(args.checkpoint))).eval()
    prototypes = json.loads(args.prototypes.read_text())
    array = np.array([entry["vector"] for entry in prototypes["entries"] if entry["group"] == "subtype"])
    with tempfile.TemporaryDirectory() as directory:
        if args.smoke:
            files = smoke_images(Path(directory))
        else:
            supported = {".jpg", ".jpeg", ".png"}
            files = sorted(path for path in args.images.iterdir() if path.suffix.lower() in supported)
        if not files:
            raise ValueError("No valid fixture images")
        complete = subprocess.run([str(args.runner.resolve()), str(args.model)] + [str(path) for path in files],
                                  check=True, stdout=subprocess.PIPE)
        coreml = json.loads(complete.stdout)
        cosines, differences = [], []
        top_agreement = 0
        with torch.inference_mode():
            for image, row in zip(files, coreml, strict=True):
                pixel_values = preprocess(image)
                actual = np.asarray(row["embedding"])
                expected = encoder(torch.from_numpy(pixel_values)).squeeze(0).numpy()
                cosines.append(float(np.clip(actual @ expected, -1, 1)))
                differences.append(float(np.max(np.abs(pixel_values.flatten()[::973] - row["tensorSamples"]))))
                top_agreement += np.argmax(array @ actual) == np.argmax(array @ expected)
    report = {
        "platform": "macOS Swift/Core ML",
        "fixture_kind": "synthetic smoke" if args.smoke else "local fixture files",
        "sample_count": len(files),
        "median_cosine": float(np.median(cosines)),
        "p5_cosine": float(np.percentile(cosines, 5)),
        "subtype_top1_agreement": float(top_agreement / len(files)),
        "max_sample_tensor_difference": max(differences),
        "warm_inference_p95_ms": float(np.percentile([row["inferenceMillis"] for row in coreml[1:] or coreml], 95)),
        "model_bytes": sum(path.stat().st_size for path in args.model.rglob("*") if path.is_file()),
        "minimum_release_fixture_count_met": len(files) >= 100 and not args.smoke,
    }
    report["numeric_thresholds_met"] = (report["median_cosine"] >= 0.98 and report["p5_cosine"] >= 0.95
                                        and report["subtype_top1_agreement"] >= 0.95)
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(args.output.read_text())
    return 0 if report["numeric_thresholds_met"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
