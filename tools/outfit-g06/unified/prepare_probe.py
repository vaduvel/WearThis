"""Form a private read-only evaluation wardrobe from already available photos."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import uuid

from PIL import Image, ImageOps

# Select untrained retail inventory using category coverage. The seven originals
# come from the already available device snapshot. Neither source is modified.
RETAIL = (
    "P01079072 P00634174 P01053938 P00759182 P01016409 P01083488 "
    "P01045263 P01017156 P01112321 P01099086 P01050389 "
    "P01065194 P01075098 P01118483 P01078206 "
    "P00972126 P00919561 P01058936 P01097601 "
    "P01074024 P01066691 P01026294 "
    "P01096277 P01111211 P00948888 P01008911 P00937544 P01097546 "
    "P00702856 P00970343 P00753278 P01015831 P01023961"
).split()

# Frozen before opening engine or reference outputs.
CASES = (
    ("office", "Prezentare într-un birou conservator, 17 °C, cu navetă scurtă.", "office", 17, "mixed", "business", False, None, "businessFormal"),
    ("heat", "Drumuri în oraș la 31 °C, cu cât mai puțină încărcare.", "errands", 31, "outdoor", "casual", False, None, None),
    ("rain", "Muzeu și deplasare pe jos la 11 °C pe ploaie ușoară.", "goingOut", 11, "mixed", "smartCasual", True, None, None),
    ("gala", "Eveniment formal într-o sală încălzită, 20 °C.", "event", 20, "indoor", "formal", False, None, "event"),
    ("cold", "Opriri în aer liber la 2 °C. Păstrează cardiganul fotografiat acasă și poartă straturi.",
     "errands", 2, "outdoor", "casual", False, "homeCardigan", None),
    ("layer", "La birou, 21 °C și aer condiționat. Adaugă un strat detașabil.", "office", 21, "indoor", "smartCasual", False, None, None),
    ("walk", "Mers lung la 15 °C. Păstrează pantofii sport fotografiați acasă.",
     "vacation", 15, "outdoor", "casual", False, "homeShoes", None),
    ("pick", "Prânz informal la 18 °C cu pantalonii largi fotografiați acasă.", "goingOut", 18, "mixed", "classic", False, "homeBottom", None),
    ("resort", "Terasă la 28 °C. Ținută relaxată cu un accent discret.", "vacation", 28, "outdoor", "minimalist", False, None, None),
    ("creative", "Birou creativ la 17 °C. O bază coerentă și o piesă expresivă.", "office", 17, "mixed", "smartCasual", False, None, None),
    ("dinner", "Cină în interior, 19 °C, în jurul rochiei burgundy.", "goingOut", 19, "indoor", "formal", False, "P01118483", None),
    ("adjust", "Fă mai elegantă ținuta cu bluza și pantalonii fotografiați acasă și pantofi sport. Păstrează pantalonii.",
     "goingOut", 19, "indoor", "classic", False, "homeBottom", None),
)


def retail_attributes(meta):
    t = meta["type"]
    n = meta["name"].lower()
    if "shoes" in t:
        category = "shoes"
        kinds = {"sneakers": "sneakers", "boots": "boots", "pumps": "heels", "loafers": "loafers", "sandals": "sandals"}
    elif "onePiece" in t or "dress" in t:
        return "dress", {"subtype": "eveningDress" if any(k in n for k in ("beaded", "pleated maxi")) else "casualDress"}
    elif "bags" in t or "accessories" in t or "jewelry" in t:
        acc = "bag" if "bags" in t else "scarf" if "scarves" in t else "jewelry"
        return "accessory", {"subtype": acc}
    elif "coats" in t or any(k in t for k in ("puffer", "lightweight")):
        return "outerwear", {"subtype": "pufferJacket" if "puffer" in t else "lightJacket" if "lightweight" in t else "coat"}
    elif "skirts" in t:
        return "skirts", {"subtype": "flowySkirt"}
    elif "pants" in t or "jeans" in t:
        return "trousers", {"subtype": "jeans" if "jeans" in t else "wideLegTrousers" if any(x in n for x in ("flared", "bootcut")) else "tailoredTrousers"}
    elif "blazers" in t:
        return "outerwear", {"subtype": "blazer"}
    elif "knitwear" in t:
        return "sweaters", {"subtype": "cardigan" if "cardigan" in t else "sweater"}
    else:
        return "shirts", {"subtype": "bodysuit" if "bodysuit" in n else "tee" if "t-shirt" in n else "dressShirt" if "shirt" in n else "blouse"}
    return category, {"subtype": next((value for word, value in kinds.items() if word in t), "balletFlats")}


def prepare(home, prior, target):
    target.mkdir(mode=0o700, parents=True, exist_ok=False)
    images = target / "photos"
    images.mkdir(mode=0o700)
    docs = json.loads((prior / "wardrobe.private.json").read_text())
    photos = {row["id"]: row["photo"] for row in map(json.loads, (prior / "wardrobe_photos.private.jsonl").open())}
    garments, receipts, aliases = [], [], {}

    def add(data, source, origin, lookup, original=True):
        alias = f"W{len(garments) + 1:02d}"
        output = images / f"{alias}.jpg"
        with Image.open(source) as raw:
            image = ImageOps.exif_transpose(raw).convert("RGB")
            image.thumbnail((624, 840))
            image.save(output, quality=91)
        aliases[lookup] = data["id"]
        garments.append({"id": alias, "garment": data})
        receipts.append({"id": alias, "status": "ok", "photo": output.name,
                         "sha256": hashlib.sha256(output.read_bytes()).hexdigest(), "origin": origin,
                         "original_view": original})

    home_rows = json.loads((home / "wardrobe.json").read_text())["garments"]
    for row in home_rows:
        subtype = row.get("fashionAttributes", {}).get("subtype")
        label = {"cardigan": "homeCardigan", "sneakers": "homeShoes", "wideLegTrousers": "homeBottom",
                 "blouse": "homeBlouse"}.get(subtype, row["id"])
        source = home / (row["photoID"] + "-source-v1")
        if not source.is_file():
            raise ValueError(f"Original is missing for {label}")
        add({k: row[k] for k in ("id", "name", "category", "color", "style", "fashionAttributes",
                                 "attributeProvenance", "ontology", "seasons") if k in row}, source, "home", label)
    for code in RETAIL:
        meta = docs[code]
        category, attrs = retail_attributes(meta)
        color = {"grey": "gray", "burgundy": "red"}.get(meta["color"], meta["color"])
        if color not in "black white gray blue navy green red pink yellow brown beige other".split():
            color = "other"
        domain = uuid.UUID("383faff8-b3e6-4042-9554-1cb7cb0fae94")
        add({"id": str(uuid.uuid5(domain, code)).upper(), "name": meta["name"], "category": category,
             "color": color, "style": "versatile", "fashionAttributes": attrs},
            prior / "photos" / photos[code], "catalog", code)
    requests, briefing = [], {}
    for key, text, occasion, temp, exposure, style, rain, lock, dress in CASES:
        settings = {"seasonOverride": "summer" if temp >= 26 else "winter" if temp < 6 else "autumn",
                    "temperatureCelsius": temp, "rain": rain, "exposure": exposure, "styleDirection": style,
                    "strictDressCode": dress is not None, "allSeasons": False}
        if dress:
            settings["dressCode"] = dress
        if key == "walk":
            settings["activity"] = "longWalk"
        requests.append({"id": key, "context": {"occasion": occasion, "conditions": settings,
                    "day": {"year": 2026, "month": 12, "day": 11}, "timeZoneID": "Europe/Bucharest"},
                    "required": [aliases[lock]] if lock else [], "previous": [aliases[k] for k in
                    ("homeBlouse", "homeBottom", "homeShoes")] if key == "adjust" else [],
                    "layering": key in ("cold", "layer"), "refine": "elegant" if key == "adjust" else None})
        briefing[key] = text
    (target / "study.json").write_text(json.dumps({"wardrobe": garments, "scenarios": requests}, indent=2))
    (target / "briefs.json").write_text(json.dumps(briefing, ensure_ascii=False))
    (target / "photos.private.jsonl").write_text("".join(json.dumps(row) + "\n" for row in receipts))
    print("Probe", dict(Counter(x["origin"] for x in receipts)), len(requests))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--home", type=Path, required=True)
    parser.add_argument("--prior", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    prepare(args.home, args.prior, args.output)
