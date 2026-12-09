#!/usr/bin/env python3
"""Pair Swift-encoded live inputs with frozen PyTorch predictions from export.py."""
import argparse
import json
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("swift_encoded_jsonl", type=Path)
    parser.add_argument("pytorch_predictions_json", type=Path)
    parser.add_argument("output_json", type=Path)
    args = parser.parse_args()
    digest = json.loads(args.pytorch_predictions_json.read_text())
    feeds = digest["summary"]["actual_input_names"]
    predictions = digest["rows"]
    if not predictions or not feeds or len(feeds) != len(set(feeds)):
        raise ValueError("export parity receipt contains no usable predictions or duplicate feed names")
    encoded = {}
    for line in args.swift_encoded_jsonl.read_text().splitlines():
        if line.strip():
            item = json.loads(line)
            if item["id"] in encoded:
                raise ValueError("repeated example ID")
            encoded[item["id"]] = item
    packed = []
    for p in predictions:
        row = {"id": p["id"]}
        for side in ("a", "b"):
            row[side] = {k: encoded[p["id"]][side][k] for k in feeds}
            row[f"expected_{side}"] = p[side]["pytorch"]
        packed.append(row)
    args.output_json.write_text(json.dumps({"output": "scores", "ranking_index": 0, "rows": packed}, allow_nan=False) + "\n")


if __name__ == "__main__":
    main()
