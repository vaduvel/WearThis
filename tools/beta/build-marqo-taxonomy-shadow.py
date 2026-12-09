#!/usr/bin/env python3
"""Build a versioned, offline Marqo text-bank overlay; never alter runtime defaults."""
import argparse
import hashlib
import importlib.util
import json
import os
import re
import tempfile
import time
from pathlib import Path

os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_DATASETS_OFFLINE="1",
                  TOKENIZERS_PARALLELISM="false")
BASE = Path(__file__).with_name("build-marqo-yellow-candidate.py")
spec = importlib.util.spec_from_file_location("yellow_contract", BASE)
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)
TYPE_KEY = re.compile(r"[A-Za-z][A-Za-z0-9_]{0,63}\Z")
RECOGNITION_HASH = "1471fbba213c3d6d073e749b5220de272cdad36b72578f348bc390da99766776"
COLOR_HASH = "2e29e1eae2476c59a6607e4359e96dad6305bb35f589ffe0c0bac3b791a4a610"
LEGACY_MODEL = "marqo-fashionSigLIP-c56244c"
LEGACY_PREPROCESSING = "marqo-squash-bicubic-normalized-r1"
SCHEMA = "wearthis-marqo-taxonomy-shadow-v2"
PROJECTION_CATEGORIES = {"shirts", "sweaters", "trousers", "skirts", "dress", "outerwear", "shoes", "accessory"}
TYPE_TEMPLATES = (
    "a product photograph of {item}",
    "a fashion e-commerce product image showing {item}",
    "the clothing item shown is {item}",
    "a clear photograph of {item} as the main article",
)
COLOR_TEMPLATES = (
    "a product photograph of a garment with a predominantly {color} main material",
    "a photo of a garment. the clothing itself is {color}",
    "a garment whose dominant color is {color}",
    "a product view of a garment in {color}",
)


def verified_banks(args):
    paths = [(args.recognition, RECOGNITION_HASH, 67), (args.color_bank, COLOR_HASH, 110)]
    for path, digest, count in paths:
        if base.sha(path) != digest:
            raise ValueError(f"Existing pinned bank mismatch: {path.name}")
        doc = json.loads(path.read_bytes())
        if (doc["modelVersion"], doc["preprocessing"], doc["dimension"], len(doc["entries"])) != (
            LEGACY_MODEL, LEGACY_PREPROCESSING, 768, count
        ):
            raise ValueError("Existing bank contract mismatch")
    return [json.loads(p.read_bytes()) for p, _, _ in paths]


def guarded_id(value):
    if not isinstance(value, str) or not TYPE_KEY.fullmatch(value):
        raise ValueError(f"Invalid canonical identifier {value!r}")
    return value


def guarded_label(value):
    if not isinstance(value, str) or not value.strip() or len(value) > 90 or any(not c.isprintable() for c in value):
        raise ValueError("Invalid English label")
    return value.strip()


def catalog_specs(taxonomy, color):
    """Adapt only the canonical source; resource hashes seal the contract."""
    types = taxonomy["types"]
    families = color["families"]
    shades = [dict(shade, family=family["id"]) for family in families for shade in family["shades"]]
    specs = []
    for row in types:
        typ = guarded_id(row["id"])
        label = guarded_label(row["labels"]["en"])
        projection = row.get("displayCategory")
        if projection is not None and projection not in PROJECTION_CATEGORIES:
            raise ValueError(f"Invalid legacy category projection {projection!r}")
        item = ("an " if label[0].lower() in "aeiou" else "a ") + label.lower()
        specs.append({"group": "taxonomy_type", "label": typ, "scope": projection,
                      "prompts": [p.format(item=item) for p in TYPE_TEMPLATES]})
    for row in families:
        id_ = guarded_id(row["id"])
        label = guarded_label(row["labels"]["en"])
        specs.append({"group": "taxonomy_family", "label": id_, "scope": None,
                      "prompts": [p.format(color=label.lower()) for p in COLOR_TEMPLATES]})
    names = {row["id"]: row["labels"]["en"] for row in families}
    for row in shades:
        id_ = guarded_id(row["id"])
        family = guarded_id(row["family"])
        if family not in names:
            raise ValueError(f"Unknown shade family {family!r}")
        name = guarded_label(row["labels"]["en"]).lower()
        specs.append({"group": "taxonomy_shade", "label": id_, "scope": family,
                      "prompts": [p.format(color=name) for p in COLOR_TEMPLATES]})
    if not specs or len(specs) > 512 or len({(s["group"], s["label"]) for s in specs}) != len(specs):
        raise ValueError("Invalid candidate spec count or duplicate IDs")
    return sorted(specs, key=lambda x: (x["group"], x["label"]))


def build(args):
    import open_clip
    import safetensors
    import torch
    import transformers
    from open_clip.tokenizer import HFTokenizer
    from safetensors.torch import load_file

    recognition, color_bank = verified_banks(args)
    for name, digest in base.CHECKS.items():
        if base.sha(args.assets / name) != digest:
            raise ValueError(f"Unverified model/tokenizer dependency: {name}")
    if args.output == args.lock or args.output.exists() or args.lock.exists():
        raise ValueError("Refusing to overwrite an existing output or lock")
    taxonomy_bytes, color_bytes = args.taxonomy.read_bytes(), args.ontology_colors.read_bytes()
    taxonomy_hash, color_hash = [hashlib.sha256(data).hexdigest() for data in (taxonomy_bytes, color_bytes)]
    specs = catalog_specs(json.loads(taxonomy_bytes), json.loads(color_bytes))
    anchors = [next(x for x in recognition["entries"] if x["group"] == "category" and x["label"] == "shirts"),
               next(x for x in color_bank["entries"] if x["group"] == "garment" and x["label"] == "black")]
    cfg = json.loads((args.assets / "open_clip_config.json").read_text())["model_cfg"]
    tokenizer = HFTokenizer(str(args.assets / "tokenizer"), context_length=64, clean="canonicalize",
                            local_files_only=True, trust_remote_code=False)
    torch.set_num_threads(3)
    started = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="wearthis-taxonomy-v2-text-") as tmp:
        config = Path(tmp) / "WearThis-Taxonomy-Shadow-Marqo.json"
        config.write_text(json.dumps(cfg))
        open_clip.add_model_config(config)
        model = open_clip.create_model(config.stem).eval().requires_grad_(False)
        model.load_state_dict(load_file(args.assets / "open_clip_model.safetensors"), strict=True)
        if args.device == "mps":
            if not torch.backends.mps.is_available():
                raise RuntimeError("MPS unavailable; explicitly select --device cpu")
            model.text.to(args.device)
        def vector(rows):
            prompts = [s for row in rows for s in row["prompts"]]
            with torch.inference_mode():
                out = model.encode_text(tokenizer(prompts).to(args.device), normalize=True).float().cpu()
            if out.shape != (len(prompts), 768) or not bool(torch.isfinite(out).all()):
                raise ValueError("Non-finite or incorrect text encoder output")
            offset = 0
            vs = []
            for row in rows:
                n = len(row["prompts"])
                v = torch.nn.functional.normalize(out[offset:offset+n].mean(0), dim=0)
                offset += n
                vs.append(v)
            return vs
        # The black garment anchor is exactly the legacy prompt vector (its
        # scoped mixture reduces to itself when the scope is garment).
        anchor_min_cosine = min(float(torch.nn.functional.cosine_similarity(
            v.double(), torch.tensor(a["vector"], dtype=torch.float64), dim=0))
            for v, a in zip(vector(anchors), anchors))
        if anchor_min_cosine < 0.999:
            raise ValueError(f"Legacy anchor cosine failed: {anchor_min_cosine}")
        for i in range(0, len(specs), 12):
            batch = specs[i:i+12]
            for row, v in zip(batch, vector(batch)):
                row["vector"] = [round(x, 7) for x in v.tolist()]
    if (taxonomy_hash, color_hash) != (base.sha(args.taxonomy), base.sha(args.ontology_colors)):
        raise ValueError("Taxonomy changed while the overlay was being built")
    metadata = dict(schema=SCHEMA, dimension=768, sourceRevision=base.REVISION,
                    sourceSHA256=base.CHECKS["open_clip_model.safetensors"],
                    modelVersion=LEGACY_MODEL, preprocessing=LEGACY_PREPROCESSING,
                    recognitionReferenceSHA256=RECOGNITION_HASH, colorReferenceSHA256=COLOR_HASH,
                    taxonomySHA256=taxonomy_hash, colorOntologySHA256=color_hash,
                    entries=specs)
    with args.output.open("x") as f:
        f.write(json.dumps(metadata, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n")
    receipt = {"schema": 1, "overlay": SCHEMA, "files": {args.output.name: {
        "bytes": args.output.stat().st_size, "sha256": base.sha(args.output)}},
        "taxonomySHA256": metadata["taxonomySHA256"], "colorOntologySHA256": metadata["colorOntologySHA256"],
        "sourceRevision": metadata["sourceRevision"], "sourceSHA256": metadata["sourceSHA256"],
        "entries": len(specs), "anchorMinimumCosine": anchor_min_cosine, "runtimeDefault": False,
        "device": args.device, "buildElapsedSeconds": round(time.monotonic()-started, 3),
        "dependencies": {"torch": str(torch.__version__), "open_clip": open_clip.__version__,
                         "transformers": transformers.__version__, "safetensors": safetensors.__version__}}
    with args.lock.open("x") as f:
        f.write(json.dumps(receipt, indent=2) + "\n")
    print(json.dumps(receipt, indent=2), flush=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("assets", "recognition", "color-bank", "taxonomy", "ontology-colors", "output", "lock"):
        p.add_argument("--" + name, required=True, type=Path)
    p.add_argument("--device", choices=("mps", "cpu"), default="mps")
    build(p.parse_args())
