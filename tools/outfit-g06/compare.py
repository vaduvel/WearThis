"""Compare frozen rankers on identical candidates and export a private blind review."""
import argparse
from collections import Counter
import json
import math
from pathlib import Path
import random
from statistics import median
import textwrap

from make_pools import read, records, wardrobe_media, write_line

DIAGNOSTIC = ("EP001", "EP002", "EP003", "EP004", "EP015", "EP022", "EP036", "EP044", "EP062", "EP082", "EP092", "EP094")
MODELS = tuple(f"E{index:02}" for index in range(1, 7))


def logistic(score):
    return 1 / (1 + math.exp(-max(-60, min(60, score))))


def variants(run):
    scored = [run / name for name in ("transformer.jsonl", "metadata.jsonl", "visual.jsonl")]
    pools = records(run / "pools.jsonl")
    for scene, transformer, metadata, visual in zip(pools, *(records(p) for p in scored), strict=True):
        candidate_ids = {row["candidate_signature"] for row in (scene, transformer, metadata, visual)}
        requested = {row["scenario"] for row in (scene, transformer, metadata, visual)}
        if len(candidate_ids) != 1 or len(requested) != 1:
            raise ValueError("Pool/model receipt mismatch")
        options = [row for row in scene["candidates"] if row["rankable"]]
        learned = metadata["scores"] | visual["scores"]
        if len(transformer["scores"]) != len(options) or any(len(learned[name]) != len(options) for name in MODELS):
            raise ValueError(f"{scene['scenario']} incomplete shared ranking pool")
        base = [row["baseline"] for row in options]
        pretrained = [value + score["delta"] for value, score in zip(base, transformer["scores"], strict=True)]
        columns = {"Context": base, "G06": pretrained}
        # CP-only and CIR-only are diagnostic separations within OutfitTransformer.
        columns["G06_CP"] = [s + .14 * (r["cp"] - .5) for s, r in zip(base, transformer["scores"], strict=True)]
        columns["G06_CIR"] = [s + .08 * (.5 - r["cir"] / 2) for s, r in zip(base, transformer["scores"], strict=True)]
        for model in MODELS:
            for label, inputs in ((model, base), ("G06+" + model, pretrained)):
                columns[label] = [s + .14 * (logistic(prediction[0]) - .5) for s, prediction in zip(inputs, learned[model], strict=True)]
        selected = {}
        for label, scores in columns.items():
            if not all(math.isfinite(value) for value in scores):
                raise ArithmeticError(f"{scene['scenario']}: nonfinite {label} score")
            index = min(range(len(options)), key=lambda i: (-round(scores[i], 8), options[i]["signature"]))
            selected[label] = options[index] | {"ranking_score": scores[index], "ranker_index": index,
                                                "cp": transformer["scores"][index]["cp"],
                                                "cir": transformer["scores"][index]["cir"]}
        yield scene, selected


def selection_stats(variants_by_scene, key, trench):
    rows = [options[key] for _, options in variants_by_scene]
    frequency = Counter(code for row in rows for code in row["items"])
    categories = Counter(note for row in rows for note in row["notes"])
    total_occurrences = sum(frequency.values())
    top1 = frequency.most_common(1)[0]
    return {"scenarios": len(rows), "unique_outfits": len({frozenset(row["items"]) for row in rows}),
            "unique_arrangements": len({tuple(tuple(x) for x in row["placements"]) for row in rows}),
            "wardrobe_used": len(frequency), "most_used": frequency.most_common(10),
            "trench": frequency[trench], "max_frequency": top1,
            "concentration_hhi": round(sum((value / total_occurrences) ** 2 for value in frequency.values()), 6),
            "minimum_adjustment_verified": sum("refinement_gain" in row["native"] for row in rows),
            "notes": dict(categories), "median_weather_cost": median(row["weather_cost"] for row in rows)}


def changed(variants_by_scene, left, right):
    counts, totals, arrangements = Counter(), Counter(), Counter()
    for scene, options in variants_by_scene:
        theme = scene["theme"]
        a, b = options[left], options[right]
        counts[theme] += set(a["items"]) != set(b["items"])
        arrangements[theme] += a["placements"] != b["placements"]
        totals[theme] += 1
    return {"changed": sum(counts.values()), "changed_arrangements": sum(arrangements.values()),
            "themes": {name: {"n": totals[name], "changed": counts[name], "arrangements_changed": arrangements[name]}
                       for name in sorted(totals)}}


def verify_invariance(left, right):
    totals = Counter()
    for scene, renamed in zip(records(left), records(right), strict=True):
        if scene["scenario"] != renamed["scenario"] or scene["candidate_signature"] != renamed["candidate_signature"]:
            raise ValueError("Candidate pool changes with identifiers")
        for a, b in zip(scene["candidates"], renamed["candidates"], strict=True):
            if (a["signature"], a["protected"], a["baseline"], a["native"]) != (b["signature"], b["protected"], b["baseline"], b["native"]):
                # Native floating point accumulation can differ if a helper sees a
                # different role order. Require numerical parity far below rank precision.
                if (a["signature"], a["protected"], a["baseline"], a["native"].keys()) != (b["signature"], b["protected"], b["baseline"], b["native"].keys()):
                    raise ValueError("Context or score changes with identifiers")
                if any(abs(a["native"][key] - b["native"][key]) > 1e-8 for key in a["native"]):
                    raise ValueError("Native score changes with identifiers")
            totals["candidates"] += 1
        totals["scenarios"] += 1
        first = max((x for x in scene["candidates"] if x["rankable"]), key=lambda x: x["baseline"])
        second = max((x for x in renamed["candidates"] if x["rankable"]), key=lambda x: x["baseline"])
        totals["unchanged_selection"] += first["signature"] == second["signature"]
    return dict(totals)


def private_blind(wardrobe, output, variants_by_scene):
    from PIL import Image, ImageDraw, ImageFont, ImageOps

    paths = wardrobe_media(wardrobe)
    scenarios = {row["id"]: row for row in records(wardrobe / "protocol/scenarios.jsonl")}
    blind = output / "colaje"
    blind.mkdir(mode=0o700, exist_ok=False)
    rng = random.Random(64496)
    key = {}
    font_path = "/System/Library/Fonts/Supplemental/Arial.ttf"
    title = ImageFont.truetype(font_path, 34)
    body = ImageFont.truetype(font_path, 24)
    label = ImageFont.truetype(font_path, 19)
    for scene, options in variants_by_scene:
        ident = scene["scenario"]
        if ident not in DIAGNOSTIC:
            continue
        keys = ["Context", "G06"]
        rng.shuffle(keys)
        key[ident] = dict(zip(("A", "B"), keys, strict=True))
        docs = scenarios[ident]
        canvas = Image.new("RGB", (1480, 770), "#f8f6f1")
        draw = ImageDraw.Draw(canvas)
        draw.text((34, 24), f"{ident} · {docs['context']}", font=title, fill="#73223a")
        for line_num, line in enumerate(textwrap.wrap(docs["cerinta"], width=105, break_long_words=False)):
            draw.text((34, 70 + 27 * line_num), line, font=body, fill="#231c1b")
        for group, (alias, engine) in enumerate(key[ident].items()):
            row = options[engine]
            dx = group * 740
            draw.text((dx + 34, 135), f"Varianta {alias}", font=title, fill="#73223a")
            display = row["items"]
            for index, code in enumerate(display):
                x = dx + 34 + (index % 4) * 171
                y = 188 + (index // 4) * 273
                draw.rectangle((x, y, x + 157, y + 252), fill="white", outline="#e5ded2", width=2)
                with Image.open(paths[code]["path"]) as photo:
                    tile = ImageOps.contain(ImageOps.exif_transpose(photo).convert("RGB"), (149, 210), Image.Resampling.LANCZOS)
                    canvas.paste(tile, (x + (157 - tile.width) // 2, y + 7 + (210 - tile.height) // 2))
                draw.text((x + 8, y + 223), code, font=label, fill="#231c1b")
        canvas.save(blind / f"{ident}.jpg", quality=91)
    (output / "cheie_comparatie_privata.json").write_text(json.dumps(key, indent=2))
    (blind / "INDEX.md").write_text("# Comparație oarbă G06\n\n" + "\n".join(f"- [{sid}]({sid}.jpg) · {scenarios[sid]['cerinta']}" for sid in DIAGNOSTIC) + "\n")


def private_neural_review(wardrobe, output, variants_by_scene):
    from PIL import Image, ImageDraw, ImageFont, ImageOps

    paths = wardrobe_media(wardrobe)
    scenarios = {row["id"]: row for row in records(wardrobe / "protocol/scenarios.jsonl")}
    blind = output / "colaje_neural"
    blind.mkdir(mode=0o700, exist_ok=False)
    subset = ("EP001", "EP036", "EP062", "EP094")
    rng = random.Random(23174)
    key = {}
    font_path = "/System/Library/Fonts/Supplemental/Arial.ttf"
    title = ImageFont.truetype(font_path, 34)
    body = ImageFont.truetype(font_path, 24)
    label = ImageFont.truetype(font_path, 16)
    for scene, options in variants_by_scene:
        ident = scene["scenario"]
        if ident not in subset:
            continue
        groups = {}
        for engine in ("G06", *("G06+" + arm for arm in MODELS)):
            row = options[engine]
            signature = tuple(sorted(tuple(placement) for placement in row["placements"]))
            groups.setdefault(signature, []).append(engine)
        matches = list(groups.items())
        rng.shuffle(matches)
        key[ident] = {}
        docs = scenarios[ident]
        canvas = Image.new("RGB", (1480, 149 + ((len(matches) + 1) // 2) * 196), "#f8f6f1")
        draw = ImageDraw.Draw(canvas)
        draw.text((34, 24), f"{ident} · {docs['context']}", font=title, fill="#73223a")
        for line_num, line in enumerate(textwrap.wrap(docs["cerinta"], width=105, break_long_words=False)):
            draw.text((34, 70 + 27 * line_num), line, font=body, fill="#231c1b")
        for index, (_, engines) in enumerate(matches):
            alias = chr(ord("A") + index)
            key[ident][alias] = engines
            left, top = 35 + (index % 2) * 735, 140 + (index // 2) * 196
            draw.text((left, top), f"Varianta {alias}", font=body, fill="#73223a")
            row = options[engines[0]]
            for position, code in enumerate(row["items"]):
                x = left + position * 99
                y = top + 32
                draw.rectangle((x, y, x + 91, y + 145), fill="white", outline="#e5ded2", width=2)
                with Image.open(paths[code]["path"]) as photo:
                    tile = ImageOps.contain(ImageOps.exif_transpose(photo).convert("RGB"), (86, 116), Image.Resampling.LANCZOS)
                    canvas.paste(tile, (x + (91 - tile.width) // 2, y + 4 + (116 - tile.height) // 2))
                draw.text((x + 5, y + 122), code, font=label, fill="#231c1b")
        canvas.save(blind / f"{ident}.jpg", quality=91)
    (output / "cheie_neural_privata.json").write_text(json.dumps(key, indent=2))
    (blind / "INDEX.md").write_text("# Comparație oarbă Neural Stylist\n\n"
                                   + "\n".join(f"- [{sid}]({sid}.jpg) · {scenarios[sid]['cerinta']}" for sid in subset) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--result", type=Path, required=True)
    parser.add_argument("--wardrobe", type=Path, required=True)
    parser.add_argument("--neural-gallery", action="store_true", help="Render just the blinded Neural Stylist gallery")
    parser.add_argument("--trench", default="EW082", help="Diagnostic lookup only, never passed to the generator")
    args = parser.parse_args()
    base = args.result / "principal"
    runs = list(variants(base))
    if len(runs) != 108:
        raise ValueError("Unexpected scenario count in the frozen benchmark")
    if args.neural_gallery:
        private_neural_review(args.wardrobe, args.result, runs)
        return
    guards = verify_invariance(base / "pools.jsonl", args.result / "relabel/pools.jsonl")
    for scene, selected in runs:
        assert all(set(scene["required"]) <= set(row["items"]) for row in selected.values())
    weather = []
    for scene in records(args.result / "weather/pools.jsonl"):
        best = min((row for row in scene["candidates"] if row["rankable"]), key=lambda x: (-x["baseline"], x["signature"]))
        weather.append({"scenario": scene["scenario"], "chosen": best})
    keys = list(runs[0][1])
    summary = {"same_rankable_pool": True,
               "pool": {"candidates": sum(len(scene["candidates"]) for scene, _ in runs),
                        "ranked": sum(c["rankable"] for scene, _ in runs for c in scene["candidates"]),
                        "distinct_sets_per_scenario": sum(len({frozenset(c["items"]) for c in scene["candidates"]}) for scene, _ in runs),
                        "native_rejections": dict(sum((Counter(scene["native_rejections"]) for scene, _ in runs), Counter()))},
               "relabel": guards,
               "strategies": {arm: selection_stats(runs, arm, args.trench) for arm in keys},
               "versus_context": {arm: changed(runs, "Context", arm) for arm in keys if arm != "Context"},
               "incremental_neural_over_g06": {arm: changed(runs, "G06", "G06+" + arm) for arm in MODELS},
               "weather_replays": weather}
    (args.result / "rezumat.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False))
    with (args.result / "selectii_private.jsonl").open("x") as stream:
        for scene, selections in runs:
            write_line(stream, {"scenario": scene["scenario"], "theme": scene["theme"],
                                "candidate_signature": scene["candidate_signature"], "selections": selections})
    private_blind(args.wardrobe, args.result, runs)
    print(json.dumps({arm: {"distinct": row["unique_outfits"], "trench": row["trench"],
                            "changes": summary["versus_context"].get(arm, {}).get("changed")}
                      for arm, row in summary["strategies"].items()}, indent=2))


if __name__ == "__main__":
    main()
