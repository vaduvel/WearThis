"""Export the validation-selected PR #12 heads without changing their weights."""
import argparse
import hashlib
import json
from pathlib import Path
import sys

import torch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "synthesis"))
from replay import SUBTYPE_PATH, garment_metadata
from prepare import feature_tokens, role

COLORS = "black white gray blue navy green red pink purple yellow brown beige other".split()
ROLES = ("top", "bottom", "onePiece", "footwear", "midLayer", "outerwear", "accessory")
EXTRAS = "shorts rainShell boots sandals vest bag belt scarf earring necklace bracelet other".split()
MATERIALS = "linen denim wool satin leather cotton knit".split()
PATTERNS = "solid stripes plaid floral geometric animal dots graphic check abstract".split()


def tensor_records(state):
    return {key: value.flatten().tolist() for key, value in state.items()}


def build_lookup():
    lookup = {}
    for physical in ROLES:
        for subtype in set(SUBTYPE_PATH) | set(EXTRAS) | {physical}:
            for color in COLORS:
                slot = subtype if physical == "accessory" else None
                if physical == "accessory" and subtype not in ("bag", "belt", "scarf", "accessory", "other",
                                                                  "earring", "necklace", "bracelet"):
                    continue
                attrs = {}
                meta = garment_metadata(dict(role=physical, subtype=subtype, accessory_slot=slot, color=color,
                                             declarations={physical: {"attrs": attrs}}))
                lookup["|".join((physical, subtype, color))] = [x for x in feature_tokens(meta) if x]
    return lookup


def additional(prefix, label):
    return 1 + int.from_bytes(hashlib.blake2b(f"{prefix}:{label}".encode(), digest_size=4).digest(), "big") % 4095


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoints", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=True)
    models = {}
    for mode in ("visual", "hybrid"):
        path = args.checkpoints / f"{mode}-23.pt"
        saved = torch.load(path, weights_only=True, map_location="cpu")
        if (saved["mode"], saved["seed"]) != (mode, 23):
            raise ValueError(f"Unexpected checkpoint {mode}")
        models[mode] = {"weights": tensor_records(saved["state"]), "source": hashlib.sha256(path.read_bytes()).hexdigest()}
    target = args.output / "UnifiedRetrieval.json"
    target.write_text(json.dumps({"schema": 1, "models": models, "tokens": build_lookup(),
                                 "patterns": {x: additional("name", x) for x in PATTERNS},
                                 "materials": {x: additional("attr", x) for x in ["material", *MATERIALS]}},
                                separators=(",", ":"), allow_nan=False))
    (args.output / "UnifiedRetrieval.sha256").write_text(hashlib.sha256(target.read_bytes()).hexdigest() + "\n")


if __name__ == "__main__":
    main()
