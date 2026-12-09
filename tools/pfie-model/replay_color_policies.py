#!/usr/bin/env python3
"""Replay labeled local Lab palettes through the app policy. Prints aggregate counts only."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def color_set(value):
    return set(re.findall(r"[A-Za-z]+", value)) - {"none"}


def require(condition, error):
    if not condition:
        raise SystemExit(error)


def compare(predictions, references):
    result = {
        "primary": dict(correct=0, wrong=0, abstained=0, false_gray=0, true_gray=0),
        "secondary": dict(exact=0, tp=0, fp=0, fn=0)
    }
    for key, reference in references.items():
        prediction = predictions[key]
        expected_primary = reference["primaryColor"]
        expected_secondary = reference["secondaryColors"]
        primary = prediction.get("primary", "")
        secondary = set(prediction["secondary"])
        if expected_primary:
            counts = result["primary"]
            disposition = "correct" if primary == expected_primary else "wrong" if primary else "abstained"
            counts[disposition] += 1
            counts["false_gray"] += primary == "gray" and expected_primary != "gray"
            counts["true_gray"] += primary == expected_primary == "gray"
        if expected_secondary:
            counts = result["secondary"]
            expected = color_set(expected_secondary)
            counts["exact"] += secondary == expected
            counts["tp"] += len(secondary & expected)
            counts["fp"] += len(secondary - expected)
            counts["fn"] += len(expected - secondary)
    return result


def replay(binary, source, references, hashes):
    captures = json.loads(source.read_text())
    baseline, candidate = captures["A"], captures["B"]
    require(set(baseline) == set(candidate) == set(references), "Capture and label IDs must match.")
    require(len(hashes) == len(references) == len({row["file"] for row in baseline.values()}),
            "Each sealed image must have one captured row.")
    for key, first in baseline.items():
        second = candidate[key]
        for row in (first, second):
            require(row["file"] in hashes and hashes[row["file"]] == row["sha256"],
                    "Palette capture does not match the sealed source images.")
        require(first["file"] == second["file"] and
                first["paletteEstimated"] == second["paletteEstimated"] and
                [(p["rgb"], p["fraction"]) for p in first["palette"]] ==
                [(p["rgb"], p["fraction"]) for p in second["palette"]],
                "Policies A and B must share the measured swatches.")
    replayed = json.loads(subprocess.run([binary], input=json.dumps(baseline), text=True,
                                         capture_output=True, check=True).stdout)
    for policy, captured in (("baseline", baseline), ("candidate", candidate)):
        for key, row in captured.items():
            prediction = replayed[policy][key]
            require(prediction.get("primary", "") == row["primary"] and
                    set(prediction["secondary"]) == color_set(row["secondary"]),
                    f"Replay disagrees with the captured {policy} policy.")
    return {policy: compare(predictions, references) for policy, predictions in replayed.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", type=Path, help="Local sealed development corpus")
    parser.add_argument("captures", nargs="+", type=Path, help="Local A/B all-rows.json files")
    args = parser.parse_args()
    pair = args.corpus / "offline-pair"
    labels = pair / "visual-labels.csv"
    require(digest(labels) == (pair / "labels-seal.txt").read_text().split()[0], "Label seal mismatch.")
    with labels.open(newline="") as stream:
        references = {row["id"]: row for row in csv.DictReader(stream)}
    hashes = json.loads((pair / "hashes.json").read_text())
    for name, expected in hashes.items():
        require(Path(name).name == name and digest(args.corpus / "images" / name) == expected,
                "Sealed development image mismatch.")
    root = Path(__file__).resolve().parents[2]
    app = root / "WearThis"
    fashion = app / "Fashion"
    sources = [app / name for name in (
        "Garment.swift", "GarmentImages.swift", "OfficeCalendar.swift", "Outfit.swift",
        "WearHistory.swift", "OutfitRecommender.swift"
    )] + [fashion / name for name in (
        "FashionCLIPInput.swift", "FashionColor.swift", "FashionCompatibility.swift", "FashionDomain.swift",
        "FashionDrafts.swift", "FashionEnrichment.swift", "FashionFeatures.swift", "FashionRecommendation.swift",
        "FashionScoring.swift", "FashionTaste.swift", "GarmentAttributeDraft.swift", "GarmentCorrectionEngine.swift",
        "GarmentPhotoAssessment.swift", "RecommendationCache.swift", "TasteReplay.swift"
    )]
    sources.extend(sorted((fashion / "ExpertKnowledge").glob("*.swift")))
    sources.extend(sorted((fashion / "Taxonomy").glob("*.swift")))
    with tempfile.TemporaryDirectory(prefix="wearthis-color-replay-") as directory:
        binary = Path(directory) / "replay"
        runner = Path(__file__).with_suffix(".swift")
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", *sources, runner, "-o", binary], check=True)
        results = [replay(binary, path, references, hashes) for path in args.captures]
    print(json.dumps(results, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
