"""Render anonymous variants from the original photos and aggregate fixed judgments."""
import argparse
from collections import Counter
import json
from pathlib import Path
import random
import sys
import textwrap

from PIL import Image, ImageDraw, ImageFont, ImageOps

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from compare import DIAGNOSTIC
from make_pools import records, wardrobe_media

ACTIONS = {"closure=open": "deschis", "closure=closed": "închis", "tuck=tucked": "în talie",
           "tuck=half_tucked": "prins parțial", "tuck=untucked": "liber"}


def signature(row):
    return (tuple(sorted(tuple(x) for x in row["placements"])),
            tuple(sorted((code, tuple(actions)) for code, actions in row["wearing"].items())))


def render(result, wardrobe, output, proxy_only, scenario_ids=DIAGNOSTIC):
    output.mkdir(mode=0o700, parents=True, exist_ok=False)
    images = wardrobe_media(wardrobe)
    prompts = {row["id"]: row for row in records(wardrobe / "protocol/scenarios.jsonl")}
    rng = random.Random(1991)
    key = {}
    font_path = "/System/Library/Fonts/Supplemental/Arial.ttf"
    title = ImageFont.truetype(font_path, 31)
    brief = ImageFont.truetype(font_path, 22)
    description = ImageFont.truetype(font_path, 16)
    for row in records(result):
        sid = row["scenario"]
        if sid not in scenario_ids:
            continue
        grouped = {}
        for arm, option in row["selections"].items():
            if proxy_only and arm != "Context" and not arm.startswith("Proxy"):
                continue
            grouped.setdefault(signature(option), []).append((arm, option))
        entries = list(grouped.values())
        rng.shuffle(entries)
        key[sid] = {chr(65+i): [arm for arm, _ in group] for i, group in enumerate(entries)}
        canvas = Image.new("RGB", (1480, 149 + ((len(entries) + 1) // 2) * 211), "#f7f4ed")
        draw = ImageDraw.Draw(canvas)
        draw.text((34, 20), f"{sid} · {prompts[sid]['context']}", fill="#73223a", font=title)
        for i, line in enumerate(textwrap.wrap(prompts[sid]["cerinta"], width=114, break_long_words=False)):
            draw.text((34, 64 + i * 27), line, fill="#241c1b", font=brief)
        for i, group in enumerate(entries):
            arm, option = group[0]
            x = 33 + (i % 2) * 734
            y = 131 + (i // 2) * 211
            draw.text((x, y), chr(65+i), fill="#73223a", font=title)
            for j, code in enumerate(option["items"]):
                left = x + j * 101
                top = y + 39
                draw.rectangle((left, top, left + 94, top + 157), fill="white", outline="#e5ded2")
                with Image.open(images[code]["path"]) as original:
                    tile = ImageOps.contain(ImageOps.exif_transpose(original).convert("RGB"), (89, 113))
                    canvas.paste(tile, (left + (94 - tile.width) // 2, top + 3 + (113 - tile.height) // 2))
                draw.text((left+5, top+119), code, fill="#241c1b", font=description)
                labels = [ACTIONS[t] for t in option["wearing"].get(code, []) if t in ACTIONS]
                if labels:
                    draw.text((left+5, top+137), ", ".join(labels), fill="#73223a", font=description)
        canvas.save(output / (sid + ".jpg"), quality=90)
    (output.parent / (output.name + "_key_private.json")).write_text(json.dumps(key, indent=2) + "\n")
    (output / "INDEX.md").write_text("# Comparație de styling anonimizată\n\n"
                                     + "\n".join(f"- [{sid}]({sid}.jpg) · {prompts[sid]['cerinta']}" for sid in key) + "\n")


def aggregate(key_path, scores, output, baseline='Context'):
    key, notes = (json.loads(path.read_text()) for path in (key_path, scores))
    assert key.keys() == notes.keys()
    results = {}
    for sid, options in key.items():
        assert options.keys() == notes[sid].keys()
        ratings = {arm: notes[sid][letter] for letter, arms in options.items() for arm in arms}
        base = ratings[baseline]
        for arm, score in ratings.items():
            entry = results.setdefault(arm, Counter())
            entry["n"] += 1
            entry["points"] += score
            entry["wins"] += score > base
            entry["ties"] += score == base
            entry["losses"] += score < base
    output.write_text(json.dumps({arm: dict(values) | {"mean": values["points"] / values["n"]}
                                  for arm, values in results.items()}, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wardrobe", type=Path)
    parser.add_argument("--selections", type=Path)
    parser.add_argument("--key", type=Path)
    parser.add_argument("--scores", type=Path)
    parser.add_argument("--proxy-only", action="store_true")
    parser.add_argument("--baseline", default="Context")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.key and args.scores:
        aggregate(args.key, args.scores, args.output, args.baseline)
    else:
        render(args.selections, args.wardrobe, args.output, args.proxy_only)


if __name__ == "__main__":
    main()
