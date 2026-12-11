"""Freeze product-disjoint metadata training and evaluation inputs."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import random
import re
import unicodedata

import numpy as np

FILES = {
    "mytheresa_image_v1.0_2512.json": "642052b2394c9e76e2848fc275c08e11647f4177f7de1f13149c8e524d8720bb",
    "mytheresa_outfit_v1.1_2512.json": "f29b82548ed873761812fa8222843faa066d20a24a6257d89c2d818c52e668af",
}
ROLES = ("top", "bottom", "onePiece", "footwear", "midLayer", "outerwear", "bag", "belt", "scarf", "accessory")
SEASONS = ("spring", "summer", "autumn", "winter")
STYLES = ("minimal", "tailored", "street", "sport", "formal", "resort", "bohemian", "romantic", "casual", "other")
OCCASIONS = ("work", "evening", "formal", "casual", "travel", "outdoors", "other")
TECHNIQUES = ("tucked", "untucked", "half_tuck", "open", "closed", "rolled", "belted", "draped")
TOKEN_WIDTH = 28
VOCABULARY = 4096
MAX_ITEMS = 12


def read_checked(root, name):
    path = root / "source" / name
    with path.open("rb") as stream:
        actual = hashlib.file_digest(stream, "sha256").hexdigest()
    if actual != FILES[name]:
        raise ValueError(f"Unexpected source digest: {name}")
    return json.loads(path.read_bytes())


def normalize(value):
    clean = unicodedata.normalize("NFKC", value).casefold()
    return " ".join(clean.split())


def role(item):
    broad = item["main_category"]
    kind = normalize(item["type"])
    if broad == "shoes":
        return "footwear"
    if broad == "bag":
        return "bag"
    if broad == "clothing::bottom":
        return "bottom"
    if broad == "clothing::top/full":
        if re.search(r"dress(?:es)?|jumpsuit|playsuit|romper", kind) and "dress shirt" not in kind:
            return "onePiece"
        if re.search(r"blazer|waistcoat|vest|cardigan|bolero|suit jacket", kind):
            return "midLayer"
        if re.search(r"coat|jacket|puffer|parka|capes|poncho|anorak", kind):
            return "outerwear"
        return "top"
    if broad == "accessory::waist" and "belt" in kind:
        return "belt"
    if "scarf" in kind or "scarves" in kind:
        return "scarf"
    return "accessory"


def context(info):
    season = normalize(str(info["season"]))
    style = normalize(str(info["style"]))
    occasion = normalize(str(info["occasion"]))
    season_vector = [int(value in season or (value == "autumn" and "fall" in season)) for value in SEASONS]
    style_patterns = (
        "minimal", "tailor|business|preppy|classic", "street|urban|y2k|grunge",
        "sport|athlei", "elegan|formal|gala|glam", "resort|beach|coastal",
        "boho|bohemian", "romantic", "casual|daily|relaxed",
    )
    style_vector = [int(bool(re.search(pat, style))) for pat in style_patterns]
    style_vector.append(int(not any(style_vector)))
    occasion_patterns = (
        "office|business|commut|work|professional", "evening|night out|dinner|cocktail|date",
        "formal|gala|wedding|ceremon", "casual|daily|daytime|street",
        "travel|resort|vacation|beach", "outdoor|hiking|sport",
    )
    occasion_vector = [int(bool(re.search(pat, occasion))) for pat in occasion_patterns]
    occasion_vector.append(int(not any(occasion_vector)))
    return season_vector + style_vector + occasion_vector


def feature_tokens(item):
    # Source product identifiers, look captions and brands as dedicated fields
    # never enter the network. Product descriptors and attributes are available.
    name = re.findall(r"[^\W\d_]+", normalize(item["name"]))
    attrs = {part for text in item["features"] if normalize(text).startswith(
        ("material:", "lining:", "closure:", "fabric:", "sole:", "toe shape:", "filling:"))
        for part in re.findall(r"[^\W\d_]+", normalize(text))}
    bits = ["role:" + role(item), "color:" + normalize(item["color"]), "type:" + normalize(item["type"])]
    bits += ["type_part:" + part for part in normalize(item["type"]).split("::")]
    bits += ["name:" + word for word in dict.fromkeys(name[:12])]
    bits += ["attr:" + word for word in sorted(attrs)]
    hashed = [1 + int.from_bytes(hashlib.blake2b(token.encode(), digest_size=4).digest(), "big") % (VOCABULARY - 1)
              for token in bits[:TOKEN_WIDTH]]
    return hashed + [0] * (TOKEN_WIDTH - len(hashed))


def technique(value):
    value = normalize(value).replace("-", " ")
    patterns = (
        r"tucked in", r"untucked|tucked out|worn untucked",
        r"partially tucked(?: in)?|half tucked(?: in)?|front tuck(?:ed)?",
        r"worn open|unbuttoned|unzipped|open", r"buttoned up|fully buttoned|fully zipped|zipped up",
        r"sleeves (?:rolled|pushed) up|rolled up sleeves", r"belted(?: at waist)?|cinched at waist",
        r"draped over shoulders|draped around neck",
    )
    return next((i for i, pattern in enumerate(patterns) if re.fullmatch(pattern, value)), None)


def levels(item):
    kind = item["type"].casefold()
    if role(item) == "outerwear":
        return 2
    if role(item) == "midLayer" or re.search("knitwear|sweater|hoodie|sweatshirt", kind):
        return 1
    return 0


def create_look(ident, row, catalog):
    known = tuple(sorted(set(row["outfit"]) & catalog.keys()))
    if len(known) < 3 or len(known) > MAX_ITEMS:
        return None
    match = re.match(r"^(P\d+)_", ident)
    anchor = match[1] if match else None
    details = row["outfit_info"]["dressing_details"]
    layers = []
    for a, b in zip(details["layering_structure"], details["layering_structure"][1:]):
        if a in known and b in known and a != b and all(
            catalog[i]["main_category"] == "clothing::top/full" for i in (a, b)
        ):
            layers.append((a, b))
    techniques = [(i, t) for i, value in details["styling_techniques"].items()
                  if i in known and (t := technique(value)) is not None]
    return {"id": ident, "items": known, "anchor": anchor, "section": row["section"],
            "synthetic": not row["is_official_outfit"],
            "context": context(row["outfit_info"]), "layers": layers, "techniques": techniques}


def group_ids(look, groups):
    return {groups[item] for item in look["items"]}


def deduplicate(rows, groups):
    result, signatures = [], set()
    for row in rows:
        signature = tuple(sorted(group_ids(row, groups)))
        if signature not in signatures:
            result.append(row)
            signatures.add(signature)
    return result


def pack(looks, item_ids, output, name):
    n = len(looks)
    outfits = np.zeros((n, MAX_ITEMS), dtype=np.int32)
    conditions = np.array([x["context"] for x in looks], dtype=np.float32)
    layer, wearing = [], []
    for i, look in enumerate(looks):
        known = [item_ids[key] for key in look["items"]]
        outfits[i, :len(known)] = known
        layer.extend((i, item_ids[a], item_ids[b]) for a, b in look["layers"])
        wearing.extend((i, item_ids[a], tech) for a, tech in look["techniques"])
    np.savez_compressed(output / f"{name}.npz", outfits=outfits, conditions=conditions,
                        layers=np.array(layer, dtype=np.int32).reshape(-1, 3),
                        styles=np.array(wearing, dtype=np.int32).reshape(-1, 3))
    return {"outfits": n, "completion_targets": int(np.count_nonzero(outfits)), "layer_pairs": len(layer),
            "wearing_actions": len(wearing), "products": int(len(np.unique(outfits)) - 1)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--seed", type=int, default=23)
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=True)
    if (args.output / "manifest.json").exists():
        raise FileExistsError(f"Choose a fresh data directory: {args.output}")
    images, source = [read_checked(args.source, name) for name in FILES]
    catalog = {key: item for key, item in images.items() if item["gender"] == "women"}
    # Exact repeated product metadata is grouped with the same product. The
    # source has no photo files, so near-duplicate imagery remains unmeasured.
    groups = {key: (normalize(x["type"]), normalize(x["name"]), normalize(x["color"]))
              for key, x in catalog.items()}
    rows = []
    for ident, row in source.items():
        if row["gender"] != "women" or type(row["is_official_outfit"]) is not bool:
            continue
        if row["is_official_outfit"] != row["is_official_look"]:
            continue
        look = create_look(ident, row, catalog)
        if look is not None:
            rows.append(look)
    # Reserve every women's upstream test product and photo anchor. The final
    # task evaluation uses only identifiable official outfits in that split.
    upstream_test_rows = [(ident, row) for ident, row in source.items()
                          if row["gender"] == "women" and row["section"] == "test"]
    test_keys = set(groups[key] for _, row in upstream_test_rows for key in row["outfit"] if key in groups)
    test_anchors = {match[1] for ident, _ in upstream_test_rows if (match := re.match(r"^(P\d+)_", ident))}
    testing = deduplicate([x for x in rows if x["section"] == "test" and not x["synthetic"]], groups)
    train = [x for x in rows if x["section"] == "train"]
    clean = [x for x in train if test_keys.isdisjoint(group_ids(x, groups)) and x["anchor"] not in test_anchors]
    rng = random.Random(args.seed)
    valid_candidates = [x for x in clean if not x["synthetic"]]
    rng.shuffle(valid_candidates)
    validate = deduplicate(valid_candidates, groups)[:400]
    val_keys = set().union(*(group_ids(x, groups) for x in validate))
    val_anchors = {x["anchor"] for x in validate if x["anchor"] is not None}
    remaining = [x for x in clean if val_keys.isdisjoint(group_ids(x, groups)) and x["anchor"] not in val_anchors]
    official = deduplicate([x for x in remaining if not x["synthetic"]], groups)
    official_signatures = {tuple(sorted(group_ids(x, groups))) for x in official}
    synthetic = [x for x in deduplicate([x for x in remaining if x["synthetic"]], groups)
                 if tuple(sorted(group_ids(x, groups))) not in official_signatures]
    splits = {"official": official, "synthetic": synthetic, "validation": validate, "test": testing}
    train_ids = set().union(*(group_ids(x, groups) for x in official + synthetic))
    assert train_ids.isdisjoint(test_keys | val_keys) and test_keys.isdisjoint(val_keys)
    assert len({x["id"] for looks in splits.values() for x in looks}) == sum(map(len, splits.values()))
    item_ids = {key: i for i, key in enumerate(sorted(catalog), 1)}
    tokens = np.zeros((len(item_ids) + 1, TOKEN_WIDTH), dtype=np.int16)
    roles = np.zeros(len(item_ids) + 1, dtype=np.int8)
    base_levels = np.zeros_like(roles)
    for key, index in item_ids.items():
        item = catalog[key]
        tokens[index] = feature_tokens(item)
        roles[index] = ROLES.index(role(item))
        base_levels[index] = levels(item)
    np.savez_compressed(args.output / "catalog.npz", tokens=tokens, roles=roles, levels=base_levels)
    stats = {split: pack(looks, item_ids, args.output, split) for split, looks in splits.items()}
    manifest = {"seed": args.seed, "sources": FILES, "splits": stats,
                "catalog_size": len(item_ids), "upstream_test_guarded_outfits": len(upstream_test_rows),
                "train_scored_min_three_before_quarantine": len(train), "after_test_quarantine": len(clean),
                "after_validation_quarantine_before_dedup": len(remaining), "cross_split_product_groups": 0}
    (args.output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (args.output / "identities.json").write_text(json.dumps({"products": item_ids,
        "outfits": {key: [row["id"] for row in value] for key, value in splits.items()}}, separators=(",", ":")) + "\n")
    print(json.dumps(manifest, indent=2), flush=True)


if __name__ == "__main__":
    main()
