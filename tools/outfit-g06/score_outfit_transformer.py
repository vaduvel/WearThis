"""Frozen full-outfit CP and progressive CIR on the shared, immutable candidate pool."""
import argparse
import math
from pathlib import Path
import sys
import time

import torch

from make_pools import read, records, sha, write_line

ORDER = {role: index for index, role in enumerate(("top", "onePiece", "bottom", "footwear", "midLayer", "outerwear", "accessory"))}


def verified_assets(study):
    manifest = read(study / "diagnostics/provenienta_externa.json")
    reference = next(row for row in manifest if row["model"] == "OutfitTransformer CP and CIR")
    for item in reference["assets"]:
        if item["path"] in {"ot_cp.pt", "ot_cir.pt"} and sha(study / "external" / item["path"]) != item["sha256"]:
            raise ValueError(f"Frozen checkpoint mismatch: {item['path']}")
    embeddings = study / "diagnostics/fashionclip_wardrobe.pt"
    if not embeddings.is_file():
        raise FileNotFoundError("The previous study must supply its frozen wardrobe embeddings")
    return {"code_revision": reference["code_revision"], "weights_revision": reference["weights_revision"],
            "fashionclip_cache_sha256": sha(embeddings)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prior-study", type=Path, required=True)
    parser.add_argument("--pool", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    torch.set_num_threads(3)
    print("Verified artifacts", verified_assets(args.prior_study), flush=True)
    sys.path.insert(0, str(args.prior_study / "code"))
    from ot_inference import Inference, lookup
    model = Inference(torch.device("cpu"))
    print("Frozen epochs", model.epochs, flush=True)

    def inputs(row):
        # The same progressive path is evaluated in every scenario. Accessory
        # locks do not accidentally become the first visual query token.
        indexed = sorted(enumerate(row["placements"]), key=lambda pair: (ORDER[pair[1][1]], pair[0]))
        return tuple(code for _, (code, _) in indexed)

    started = time.monotonic()
    with args.output.open("x") as stream:
        for index, scene in enumerate(records(args.pool), 1):
            eligible = [row for row in scene["candidates"] if row["rankable"]]
            outfits = [inputs(row) for row in eligible]
            compounds = [(outfit[:j], outfit[j]) for outfit in outfits for j in range(1, len(outfit))]
            matrix = model.distance([prefix for prefix, _ in compounds])
            distances = iter(d[lookup[item]] for d, (_, item) in zip(matrix, compounds, strict=True))
            cp = model.cp_scores(outfits)
            scores = []
            for probability, outfit in zip(cp, outfits, strict=True):
                steps = [next(distances) for _ in outfit[1:]]
                if not all(math.isfinite(value) for value in [probability, *steps]):
                    raise ArithmeticError("Nonfinite OutfitTransformer result")
                # A bounded, contextual quality contribution. Quality bands
                # remain common to the ablation and the transformer arms.
                average_distance = sum(steps) / len(steps)
                scores.append({"cp": probability, "cir": average_distance,
                               "cir_steps": steps, "delta": .14 * (probability - .5) + .08 * (.5 - average_distance / 2)})
            write_line(stream, {"scenario": scene["scenario"], "candidate_signature": scene["candidate_signature"], "scores": scores})
            if index % 12 == 0:
                print(index, scene["scenario"], len(model.scores), len(model.query_cache),
                      round(time.monotonic() - started, 1), flush=True)


if __name__ == "__main__":
    main()
