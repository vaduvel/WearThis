"""Build and score a fresh wardrobe with no outfit labels from Garments2Look."""
import argparse
import json
from pathlib import Path
import random

from PIL import Image, ImageDraw, ImageFont, ImageOps
import torch
from torch.nn.functional import normalize

from dedup import metadata_key
from intake import download
from learn import ARMS, TEMPERATURE, Retrieval, project_catalog, read_catalog
from prepare import ROLES, context, role
from rollout import beam_search

# A separate mix of neutrals, saturated colors, garment cuts, and accessories.
WARDROBE_PLAN = {
    "top": (("white", "t-shirt"), ("beige", "sweaters"), ("blue", "shirt"),
            ("black", "sleeveless"), ("brown", "sweaters"), ("red", "blouse"), ("black", "shirt"),
            ("white", "blouse"), ("pink", "short-sleeved tops"), ("grey", "sweaters")),
    "bottom": (("black", "pants"), ("beige", "pants"), ("blue", "jeans"), ("blue", "jeans"),
               ("black", "skirts"), ("beige", "skirts"), ("brown", "pants"), ("grey", "skirts")),
    "onePiece": (("black", "maxi dresses"), ("blue", "midi dresses"), ("burgundy", "dresses"),
                 ("brown", "dresses"), ("beige", "dresses"), ("green", "dresses")),
    "midLayer": (("black", "blazers"), ("beige", "blazers"), ("grey", "cardigans"),
                 ("beige", "cardigans"), ("brown", "vest"), ("blue", "blazers")),
    "outerwear": (("black", "puffer"), ("beige", "coat"), ("brown", "coat"),
                  ("blue", "coat"), ("blue", "jacket"), ("green", "jacket")),
    "footwear": (("white", "sneakers"), ("black", "flat boots"), ("brown", "flat boots"),
                 ("black", "pumps"), ("black", "flats"), ("brown", "loafers"),
                 ("black", "loafers"), ("beige", "sandals"), ("beige", "sneakers"),
                 ("black", "sandals"), ("red", "pumps")),
    "bag": (("black", ""), ("brown", ""), ("beige", ""), ("red", ""), ("blue", "")),
    "belt": (("brown", ""), ("black", "")),
    "scarf": (("brown", ""), ("beige", "")),
    "accessory": (("gold", "earrings"), ("silver", "necklace")),
}

# Each case specifies a real request independently of any dataset outfit.
CASES = (
    ("office", "Primăvară, 17 °C. Ținută îngrijită pentru o prezentare la birou, cu pantofi comozi.",
     ("spring", "classic tailored", "office work"), "top", "blue", ("bottom", "footwear", "midLayer", "bag"), "office"),
    ("gala", "Toamnă, sală încălzită. Compune o ținută de gală coerentă în jurul rochiei negre.",
     ("autumn", "formal elegant", "formal gala"), "onePiece", "black", ("footwear", "bag", "accessory"), "evening"),
    ("museum", "Toamnă, 15 °C. Muzeu și cafea, mult mers. Păstrează blugii albaștri.",
     ("autumn", "casual relaxed", "casual daily"), "bottom", "blue", ("top", "footwear", "midLayer", "bag"), "walk"),
    ("cold", "Iarnă, 1 °C. Mai multe opriri afară. Păstrează ghetele maro, adaugă straturi calde.",
     ("winter", "casual", "outdoor"), "footwear", "brown", ("bottom", "top", "outerwear", "scarf"), "cold"),
    ("lunch", "Vară, 28 °C. Prânz pe terasă. Pornește de la tricoul roz, cu o ținută lejeră.",
     ("summer", "casual", "casual daytime"), "top", "pink", ("bottom", "footwear", "bag"), "warm"),
    ("travel", "Primăvară, 16 °C. Călătorie cu trenul. Păstrează geanta maro și alege pantofi comozi.",
     ("spring", "casual", "travel"), "bag", "brown", ("bottom", "top", "footwear", "midLayer"), "walk"),
    ("dinner", "Toamnă, cină în interior. Păstrează bluza roșie ca accent într-o ținută bine legată.",
     ("autumn", "elegant", "evening dinner"), "top", "red", ("bottom", "footwear", "bag"), "evening"),
    ("minimal", "Primăvară, 19 °C. Ținută minimalistă de zi în jurul pantalonilor bej.",
     ("spring", "minimalist", "casual daytime"), "bottom", "beige", ("top", "footwear", "bag"), "day"),
    ("street", "Toamnă, 16 °C. Streetwear cu volum controlat. Păstrează sneakerșii albi.",
     ("autumn", "street urban", "casual street"), "footwear", "white", ("bottom", "top", "outerwear", "bag"), "walk"),
    ("meeting", "Iarnă, birou încălzit. Ținută pentru întâlnirea cu un client, pornind de la sacoul negru.",
     ("winter", "business tailored", "office work"), "midLayer", "black", ("bottom", "top", "footwear", "bag"), "office"),
    ("resort", "Vară, 29 °C. Vacanță la mare. Păstrează rochia albastră, cu accesorii discrete.",
     ("summer", "resort coastal", "travel beach"), "onePiece", "blue", ("footwear", "bag", "accessory"), "warm"),
    ("belt", "Toamnă, 14 °C. Prânz în oraș. Folosește cureaua maro și un strat ușor.",
     ("autumn", "classic", "casual daytime"), "belt", "brown", ("bottom", "top", "footwear", "midLayer"), "day"),
)


def make_wardrobe(source, data):
    inventory = json.loads((data / "plan.private.json").read_text())["products"]
    used = {metadata_key(row) for row in inventory.values()}
    raw = json.loads((source / "source/mytheresa_image_v1.0_2512.json").read_text())
    eligible = [(code, row) for code, row in raw.items()
                if code not in inventory and row["gender"] == "women" and row["images"]["product"]["full"]]
    rng = random.Random(390)
    rng.shuffle(eligible)
    photos = data / "photos"
    photos.mkdir(mode=0o700, exist_ok=True)
    records, kept = [], {}
    for kind, choices in WARDROBE_PLAN.items():
        for color, subtype in choices:
            alternatives = [(code, row) for code, row in eligible if code not in kept and role(row) == kind
                            and subtype in (row["type"] + " " + row["name"]).lower() and color == row["color"].lower()
                            and metadata_key(row) not in used]
            if not alternatives:
                raise ValueError(f"No candidates: {kind}, {color}, {subtype}")
            for code, row in alternatives[:12]:
                receipt = download((code, row), photos)
                if receipt["status"] == "ok":
                    records.append(receipt)
                    kept[code] = row
                    used.add(metadata_key(row))
                    break
            else:
                raise ValueError(f"No available photos: {kind}, {color}, {subtype}")
    (data / "wardrobe.private.json").write_text(json.dumps(kept, separators=(",", ":")) + "\n")
    (data / "wardrobe_photos.private.jsonl").write_text("".join(json.dumps(r) + "\n" for r in records))
    print("New wardrobe", len(records), "products", flush=True)


def suitable(meta, exposure, kind):
    photo_type = meta["type"].lower()
    name = meta["name"].lower()
    if kind == "footwear":
        allowed = {"office": ("flats", "loafers", "boots"), "walk": ("sneakers", "loafers", "boots"),
                   "evening": ("pumps", "sandals"), "warm": ("sandals", "flats", "loafers", "sneakers")}
        return exposure not in allowed or any(tag in photo_type for tag in allowed[exposure])
    if exposure == "cold" and kind == "outerwear":
        return any(tag in photo_type or tag in name for tag in ("puffer", "wool", "shearling", "down"))
    if exposure == "warm" and kind == "top":
        return "sweater" not in photo_type
    return True


@torch.inference_mode()
def selections(data, trained, output):
    private = json.loads((data / "identities.private.json").read_text())
    wardrobe, ids = private["wardrobe"], private["product_index"]
    reverse = {index: code for code, index in ids.items()}
    bank = read_catalog(data / "catalog.npz")
    model_inputs = {}
    for arm in ARMS:
        saved = torch.load(trained / f"{arm}-23.pt", weights_only=True, map_location="cpu")
        model = Retrieval(saved["mode"]).eval()
        model.load_state_dict(saved["state"])
        item = project_catalog(model, bank)
        model_inputs[arm] = model, item, normalize(item, dim=-1)

    rng = random.Random(38409)
    anonymous, key = {}, {}
    for tag, request, condition, anchor_role, color, wanted, exposure in CASES:
        available = [code for code, meta in wardrobe.items() if role(meta) == anchor_role and color == meta["color"].lower()]
        if tag == "cold":
            available = [code for code in available if "boots" in wardrobe[code]["type"].lower()]
        if tag == "meeting":
            available = [code for code in available if "blazer" in wardrobe[code]["type"].lower()]
        if tag == "museum":
            available = [code for code in available if "straight jeans" in wardrobe[code]["name"].lower()]
        if tag == "minimal":
            available = [code for code in available if "pants" in wardrobe[code]["type"].lower()]
        if tag == "lunch":
            available = [code for code in available if "t-shirt" in (wardrobe[code]["type"] + " " + wardrobe[code]["name"]).lower()]
        if len(available) != 1:
            raise ValueError(f"Expected one anchor for {tag}, found {len(available)}")
        anchor = available[0]
        groups = {ROLES.index(kind): torch.tensor(sorted(ids[k] for k, item in wardrobe.items()
                           if role(item) == kind and suitable(item, exposure, kind))) for kind in wanted}
        assert all(len(pool) for pool in groups.values()), (tag, groups)
        context_vector = torch.tensor(context(dict(zip(("season", "style", "occasion"), condition))), dtype=torch.float32)
        alternatives = {}
        for arm, (model, item, unit) in model_inputs.items():
            def score(prefix, pool, wanted_role):
                query = model.retrieval_query(item[prefix], prefix.ne(0), torch.full((len(prefix),), wanted_role),
                                              context_vector.expand(len(prefix), -1))
                return TEMPERATURE * query @ unit[pool].T

            chosen = beam_search([ids[anchor]], [ROLES.index(k) for k in wanted], groups, score, width=8)[0]
            alternatives.setdefault(tuple(reverse[i] for i in chosen), []).append(arm)
        options = list(alternatives.items())
        rng.shuffle(options)
        anonymous[tag] = {"request": request, "options": {chr(65+i): list(codes) for i, (codes, _) in enumerate(options)}}
        key[tag] = {chr(65+i): arms for i, (_, arms) in enumerate(options)}
    (output.parent / f"{output.name}_key.private.json").write_text(json.dumps(key, indent=2) + "\n")
    return anonymous, private["photos"]


def gallery(photo_root, output, cases, photos):
    font_file = "/System/Library/Fonts/Supplemental/Arial.ttf"
    title = ImageFont.truetype(font_file, 27)
    labels = ImageFont.truetype(font_file, 24)
    index = ["# WearThis · Garderobă nouă", ""]
    for code, case in cases.items():
        canvas = Image.new("RGB", (1320, 76 + len(case["options"]) * 174), "#f8f4ed")
        draw = ImageDraw.Draw(canvas)
        draw.text((20, 20), case["request"], font=title, fill="#291a19")
        for row, (letter, parts) in enumerate(case["options"].items()):
            y = 68 + row * 174
            draw.text((22, y + 50), letter, font=labels, fill="#741d35")
            for j, part in enumerate(parts):
                x = 68 + 245 * j
                with Image.open(photo_root / photos[part]["photo"]) as photo:
                    tile = ImageOps.contain(photo.convert("RGB"), (220, 156))
                    canvas.paste(tile, (x + (220 - tile.width) // 2, y))
        canvas.save(output / (code + ".jpg"), quality=88)
        index.append(f"- [{code}]({code}.jpg) · {case['request']}")
    (output / "INDEX.md").write_text("\n".join(index) + "\n")


def aggregate(scores_path, key_path, output):
    scores = json.loads(scores_path.read_text())
    key = json.loads(key_path.read_text())
    if scores.keys() != key.keys() or any(scores[c].keys() != letters.keys() for c, letters in key.items()):
        raise ValueError("Anonymous scores must cover every reviewed alternative")
    values = {arm: [] for arm in ARMS}
    for case, letters in key.items():
        by_arm = {}
        for letter, arms in letters.items():
            score = scores[case][letter]
            if type(score) is not int or not 0 <= score <= 4:
                raise ValueError("Expected integer scores between 0 and 4")
            by_arm.update({arm: score for arm in arms})
        for arm in ARMS:
            values[arm].append(by_arm[arm])
    scores = {}
    for arm, ratings in values.items():
        base = values["metadata"]
        scores[arm] = {"cases": len(ratings), "points": sum(ratings),
                       "wins_vs_metadata": sum(x > y for x, y in zip(ratings, base, strict=True)),
                       "ties_vs_metadata": sum(x == y for x, y in zip(ratings, base, strict=True)),
                       "losses_vs_metadata": sum(x < y for x, y in zip(ratings, base, strict=True))}
    output.write_text(json.dumps(scores, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path)
    parser.add_argument("--scores", type=Path)
    parser.add_argument("--key", type=Path)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--frozen", type=Path)
    parser.add_argument("--trained", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.scores and args.key:
        aggregate(args.scores, args.key, args.output)
    elif args.source:
        make_wardrobe(args.source, args.data)
    else:
        args.output.mkdir(mode=0o700, exist_ok=False)
        cases, photos = selections(args.frozen, args.trained, args.output)
        gallery(args.data / "photos", args.output, cases, photos)


if __name__ == "__main__":
    main()
