"""Blindly review equally sampled preselection pools and the G06 finalists."""
import argparse
import hashlib
import json
from pathlib import Path
import random
import sys
import textwrap

from PIL import Image, ImageDraw, ImageFont, ImageOps

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from make_pools import records, wardrobe_media

ARMS = ("Context", "Visual", "Hybrid")
# Covers all nine benchmark themes and the three documented failure cases.
CASES = ("EP006", "EP008", "EP016", "EP025", "EP031", "EP040",
         "EP050", "EP064", "EP071", "EP079", "EP088", "EP105")
STRESS = {"EP025", "EP064", "EP071"}
SAMPLE_PER_ARM = 2


def signature(row):
    return tuple(sorted(tuple(choice) for choice in row["placements"]))


def random_rank(sid, row, kind):
    material = [81437, sid, kind, row["signature"]]
    return hashlib.sha256(json.dumps(material, sort_keys=True).encode()).hexdigest()


def stress_shape(sid, row, items):
    roles = {role: items[code]["fashionAttributes"] for code, role in row["placements"] if role != "accessory"}
    subtype = lambda role: roles.get(role, {}).get("subtype")
    if sid == "EP025":
        cloth_color = {role: items[code]["color"] for code, role in row["placements"]}
        shoes = subtype("footwear") in ("heels", "loafers", "balletFlats")
        tailored = subtype("bottom") == "tailoredTrousers" and cloth_color.get("bottom") in ("black", "navy", "gray")
        formal_base = (subtype("top") == "dressShirt" and tailored) or (
            subtype("onePiece") == "tailoredDress" and cloth_color.get("onePiece") in ("black", "navy"))
        return shoes and subtype("midLayer") == "blazer" and formal_base
    if sid == "EP064":
        return subtype("midLayer") == "cardigan" and "outerwear" not in roles
    return (subtype("midLayer") == "cardigan" and subtype("outerwear") == "pufferJacket"
            and subtype("footwear") in ("ankleBoots", "boots"))


def review_options(scene, catalog):
    sid = scene["scenario"]
    combined = {}
    stress_counts = {}
    for arm in ARMS:
        pool = scene["arms"][arm]["candidates"]
        probes = {}
        if sid in STRESS:
            matching = [row for row in pool if row["rankable"] and stress_shape(sid, row, catalog)]
            stress_counts[arm] = len(matching)
            if matching:
                candidate = min(matching, key=lambda row: random_rank(sid, row, "stress"))
                probes["stress"] = [candidate]
        uniform = sorted(pool, key=lambda row: random_rank(sid, row, "uniform"))[:SAMPLE_PER_ARM]
        batches = {"final": [scene["selected"][arm]], "uniform": uniform} | probes
        for kind, rows in batches.items():
            for row in rows:
                _, memberships = combined.setdefault(signature(row), (row, []))
                memberships.append({"arm": arm, "kind": kind, "rankable": row["rankable"]})
    return list(combined.values()), stress_counts


def export(run, wardrobe, gallery):
    gallery.mkdir(mode=0o700, parents=True, exist_ok=False)
    study = json.loads((run / "host_input.json").read_text())
    catalog = {row["id"]: row["garment"] for row in study["wardrobe"]}
    prompts = {row["id"]: row for row in records(wardrobe / "protocol/scenarios.jsonl")}
    media = wardrobe_media(wardrobe)
    rng = random.Random(33171)
    fonts = "/System/Library/Fonts/Supplemental/Arial.ttf"
    title = ImageFont.truetype(fonts, 32)
    prompt_font = ImageFont.truetype(fonts, 22)
    sub = ImageFont.truetype(fonts, 23)
    tiny = ImageFont.truetype(fonts, 13)
    key, probes = {}, {}
    for scene in records(run / "candidates.private.jsonl"):
        sid = scene["scenario"]
        if sid not in CASES:
            continue
        options, counts = review_options(scene, catalog)
        probes[sid] = counts
        rng.shuffle(options)
        key[sid] = {}
        height = 118 + 142 * ((len(options) + 1) // 2)
        canvas = Image.new("RGB", (1480, height), "#faf7ef")
        draw = ImageDraw.Draw(canvas)
        draw.text((20, 10), f"{sid} · {prompts[sid]['context']}", font=title, fill="#73223a")
        for i, line in enumerate(textwrap.wrap(prompts[sid]["cerinta"], width=114, break_long_words=False)):
            draw.text((20, 51 + 24 * i), line, font=prompt_font, fill="#241c1b")
        for i, (row, sources) in enumerate(options):
            label = chr(65 + i)
            key[sid][label] = sources
            x, y = 16 + (i % 2) * 736, 106 + (i // 2) * 142
            draw.rectangle((x, y, x + 710, y + 131), fill="#ffffff", outline="#e9e3da")
            draw.text((x + 8, y + 47), label, font=sub, fill="#73223a")
            for j, code in enumerate(row["items"]):
                left = x + 41 + j * 93
                with Image.open(media[code]["path"]) as original:
                    tile = ImageOps.contain(ImageOps.exif_transpose(original).convert("RGB"), (87, 108))
                    canvas.paste(tile, (left + (87 - tile.width) // 2, y + 4))
                draw.text((left + 6, y + 113), code, font=tiny, fill="#3c2b28")
        canvas.save(gallery / f"{sid}.jpg", quality=89)
    if set(key) != set(CASES):
        raise ValueError("Incomplete blind sample.")
    (gallery.parent / f"{gallery.name}_key.private.json").write_text(json.dumps(key, indent=2) + "\n")
    (gallery.parent / f"{gallery.name}_probes.private.json").write_text(json.dumps(probes, indent=2) + "\n")
    (gallery / "INDEX.md").write_text("# Comparație oarbă · candidați și selecții\n\n" +
                                      "\n".join(f"- [{sid}]({sid}.jpg) · {prompts[sid]['cerinta']}" for sid in key) + "\n")


def score(scores, key, output):
    expected = json.loads(key.read_text())
    rated = json.loads(scores.read_text())
    if expected.keys() != rated.keys():
        raise ValueError("Incomplete scenario scores.")
    grouped = {arm: {} for arm in ARMS}
    for sid, cards in expected.items():
        if rated[sid].keys() != cards.keys():
            raise ValueError(f"Incomplete gallery scores for {sid}.")
        for label, sources in cards.items():
            value = rated[sid][label]
            if type(value) is not int or not 0 <= value <= 4:
                raise ValueError("Expected integer scores in [0,4].")
            for source in sources:
                grouped[source["arm"]].setdefault(sid, {}).setdefault(source["kind"], []).append({
                    "rating": value, "rankable": source["rankable"], "letter": label})
    stats = {}
    for arm, items in grouped.items():
        random_pool = [r["rating"] for d in items.values() for r in d["uniform"]]
        finalists = [d["final"][0]["rating"] for d in items.values()]
        assert len(finalists) == len(CASES) and len(random_pool) == SAMPLE_PER_ARM * len(CASES)
        gaps, acceptable_unselected = [], []
        for sid, d in items.items():
            final = d["final"][0]["rating"]
            remaining = [row for name in ("uniform", "stress") for row in d.get(name, ()) if row["rankable"]]
            best = max([final, *[r["rating"] for r in remaining]])
            if best > final:
                gaps.append({"scenario": sid, "selected": final, "best_observed": best,
                             "better_letters": sorted({r["letter"] for r in remaining if r["rating"] == best})})
            if final < 3 <= best:
                acceptable_unselected.append(sid)
        stats[arm] = {"uniform_n": len(random_pool), "uniform_points": sum(random_pool),
                      "uniform_acceptable": sum(v >= 3 for v in random_pool), "final_n": len(finalists),
                      "final_points": sum(finalists), "final_acceptable": sum(v >= 3 for v in finalists),
                      "known_better_rankable": gaps, "acceptable_missed": acceptable_unselected}
    output.write_text(json.dumps(stats, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", type=Path)
    parser.add_argument("--wardrobe", type=Path)
    parser.add_argument("--gallery", type=Path)
    parser.add_argument("--scores", type=Path)
    parser.add_argument("--key", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.scores:
        score(args.scores, args.key, args.output)
    else:
        export(args.run, args.wardrobe, args.gallery)


if __name__ == "__main__":
    main()
