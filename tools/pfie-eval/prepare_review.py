#!/usr/bin/env python3
"""Generate a local blind outfit review using both committed versions of the Swift engine."""

import argparse
import copy
import csv
import hashlib
import html
import io
import json
from pathlib import Path
import re
import secrets
import subprocess
import tarfile
import tempfile

from PIL import Image, ImageOps

REPO = Path(__file__).resolve().parents[2]
BASELINE = "cafb6f77cbe0a7d0599ceabf3eba90fd046da6a7"
SOURCES = (
    "Garment.swift", "GarmentImages.swift", "Outfit.swift", "OfficeCalendar.swift", "OutfitRecommender.swift", "WearHistory.swift",
    *("Fashion/" + name + ".swift" for name in (
        "FashionCLIPInput", "FashionColor", "FashionDomain", "FashionEnrichment", "FashionFeatures",
        "FashionRecommendation", "FashionScoring", "FashionTaste", "RecommendationCache",
    )),
)
VARIANTS = {"pfie_v1", "pfie_v1_1", "color_formality", "random_eligible"}
RATINGS = ["reviewer", "card", "would_wear", "context_fit", "color", "style", "usefulness", "hard_violations"]
CONDITIONS = {"allSeasons": False, "rain": False, "exposure": "mixed", "strictDressCode": False}
OCCASIONS = {"office": "Birou", "errands": "Cumpărături", "goingOut": "Ieșire", "event": "Eveniment", "vacation": "Vacanță"}
WEATHER = {"hot": "cald", "mild": "blând", "cool": "răcoros", "cold": "rece"}
EXPOSURES = {"mixed": "interior și exterior", "indoor": "interior", "outdoor": "exterior"}
SEASONS = {"spring": "primăvară", "summer": "vară", "autumn": "toamnă", "winter": "iarnă"}
DRESS_CODES = {"casual": "casual", "smartCasual": "smart casual", "businessFormal": "business formal", "event": "eveniment", "sport": "sport"}
V11_TYPES = {"straightSkirt", "flowySkirt", "casualDress", "tailoredDress", "eveningDress", "jumpsuit"}


def build_and_run(source, data, temporary, legacy):
    sources = [source / "WearThis" / name for name in SOURCES]
    options = ["-D", "PFIE_V1"] if legacy else []
    if not legacy:
        fashion = source / "WearThis/Fashion"
        sources.append(fashion / "FashionCompatibility.swift")
        sources.extend(sorted((fashion / "ExpertKnowledge").glob("*.swift")))
        sources.extend(sorted((fashion / "Taxonomy").glob("*.swift")))
    binary = temporary / ("pfie-v1" if legacy else "pfie-v1-1")
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-O", *options, *map(str, sources),
                    str(Path(__file__).with_name("export_candidates.swift")), "-o", str(binary)], check=True)
    return json.loads(subprocess.check_output([str(binary), str(data)]))


def opaque(*parts):
    return hashlib.sha256("\0".join(parts).encode()).hexdigest()[:20]


def normalize(study):
    wardrobes = {w["id"]: w for w in study["wardrobes"]}
    cases = {c["id"]: c for c in study["cases"]}
    if len(wardrobes) != len(study["wardrobes"]) or len(cases) != len(study["cases"]):
        raise ValueError("Wardrobe IDs and case IDs must each be unique")
    if not wardrobes or not cases or not all(re.fullmatch(r"[a-zA-Z0-9_-]{1,32}", value) for value in (*wardrobes, *cases)):
        raise ValueError("Give each wardrobe and case a short pseudonymous ID")
    for case in cases.values():
        if case["wardrobe"] not in wardrobes:
            raise ValueError("A case refers to an unknown wardrobe")
        context = case["context"]
        context.setdefault("timeZoneID", "Europe/Bucharest")
        context.setdefault("occasion", None)
        context["conditions"] = {**CONDITIONS, **context.get("conditions", {})}
        case["strictSeason"] = context["conditions"].get("strictSeason")
    return wardrobes, cases


def legacy_input(study):
    baseline = copy.deepcopy(study)
    baseline.pop("holdout", None)
    for wardrobe in baseline["wardrobes"]:
        wardrobe.pop("taste", None)
        profiles = wardrobe.get("profiles") or []
        if isinstance(profiles, list):
            profiles = profiles[1::2]
        else:
            profiles = profiles.values()
        for profile in profiles:
            profile.pop("semanticHints", None)
        for garment in wardrobe["garments"]:
            attributes = garment.get("fashionAttributes")
            if attributes:
                if attributes.get("pattern") not in (None, "solid", "patterned"):
                    attributes["pattern"] = "patterned"
                if attributes.get("subtype") in V11_TYPES:
                    attributes.pop("subtype")
    return baseline


def image_path(source_dir, path):
    resolved = (source_dir / path).resolve()
    if not resolved.is_relative_to(source_dir) or not resolved.is_file():
        raise ValueError("Use photo paths relative to the approved fixture directory")
    return resolved


def conditions_text(scenario):
    context = scenario["context"]
    conditions = context["conditions"]
    occasion = OCCASIONS.get(context.get("occasion"), "Ocazie nespecificată")
    month = context["day"]["month"]
    inferred = "winter" if month in (12, 1, 2) else ("spring" if month <= 5 else ("summer" if month <= 8 else "autumn"))
    season = "toate sezoanele" if conditions["allSeasons"] else SEASONS[conditions.get("seasonOverride") or inferred]
    temperature = conditions.get("temperatureCelsius")
    weather = f"{temperature} °C" if temperature is not None else WEATHER.get(conditions.get("temperature"), "")
    dress = DRESS_CODES.get(conditions.get("dressCode"), "")
    parts = [occasion, season, EXPOSURES[conditions["exposure"]], weather, dress]
    if conditions["rain"]:
        parts.append("ploaie")
    if conditions.get("strictSeason"):
        parts.append("sezon strict")
    if conditions.get("strictDressCode"):
        parts.append("cod vestimentar strict")
    return " · ".join(part for part in parts if part)


def write_packet(output, source_dir, wardrobes, cases, exports, salt):
    arms = {}
    for row in exports:
        arms.setdefault(row["scenario"], {}).setdefault(row["variant"], []).append(row)
    eligible = {case for case, variants in arms.items()
                if set(variants) == VARIANTS and all(sorted(row["rank"] for row in rows) == [1, 2, 3] for rows in variants.values())}
    if not eligible:
        raise ValueError("No case yielded three complete candidates from all four strategies")
    cards = {}
    for case in sorted(eligible):
        for rows in arms[case].values():
            for row in rows:
                # Identical looks in one scenario receive one independent rating per reviewer.
                card = opaque(salt, case, *sorted(row["outfit"]))
                cards.setdefault(card, {"case": case, "outfit": row["outfit"], "variants": []})["variants"].append(row)
    public = output / "review"
    assets = public / "photos"
    assets.mkdir(parents=True)
    used = {}
    html_cards = []
    for card, look in sorted(cards.items()):
        scenario = cases[look["case"]]
        wardrobe = wardrobes[scenario["wardrobe"]]
        photos = {key.upper(): value for key, value in wardrobe["photos"].items()}
        text = html.escape(conditions_text(scenario))
        pictures = []
        for index, garment in enumerate(look["outfit"]):
            name = opaque(salt, wardrobe["id"], garment)
            path = image_path(source_dir, photos[garment.upper()])
            if name not in used:
                with Image.open(path) as original:
                    image = ImageOps.exif_transpose(original).convert("RGB")
                    image.thumbnail((600, 600), Image.Resampling.LANCZOS)
                    image.save(assets / f"{name}.jpg", quality=88)
                used[name] = path
            pictures.append(f'<img src="photos/{name}.jpg" alt="Piesa {index + 1}">')
        html_cards.append(f'<article><h2>{card}</h2><p>{text}</p><div>{"".join(pictures)}</div></article>')
    (public / "tinute.html").write_text(
        '<!doctype html><html lang="ro"><meta charset="utf-8"><meta name="viewport" content="width=device-width">'
        '<title>Evaluare de ținute WearThis</title><style>body{font:1rem system-ui;max-width:65rem;margin:auto;padding:1rem}'
        'article{border-top:1px solid #bbb;padding:1rem 0}article div{display:flex;flex-wrap:wrap;gap:.5rem}'
        'img{width:min(28vw,10rem);height:12rem;object-fit:contain} @media(prefers-color-scheme:dark){body{background:#151515;color:#eee}}</style>'
        '<h1>Evaluare de ținute WearThis</h1><p>În tabel, notează dacă ai purta ținuta, de la 0 la 1. '
        'Pentru ocazie, culori, stil și utilitate, folosește o notă de la 1 la 5. '
        'În ultima coloană, trece câte reguli explicite încalcă ținuta.</p>'
        + "".join(html_cards) + "</html>", encoding="utf-8",
    )
    with (public / "ratings.csv").open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=RATINGS)
        writer.writeheader()
        writer.writerows({"card": card} for card in sorted(cards))
    for look in cards.values():
        for row in look["variants"]:
            row["occasion"] = cases[row["scenario"]]["context"].get("occasion") or "unspecified"
            row["coreKey"] = opaque(salt, row["wardrobe"], row["coreKey"])
    approved_sources = {image_path(source_dir, path) for wardrobe in wardrobes.values() for path in wardrobe["photos"].values()}
    return {"cards": cards, "complete_cases": len(eligible), "excluded_cases": sorted(set(cases) - eligible),
            "approved_photo_ids_in_study": len(approved_sources),
            "distinct_images_in_cards": len(set(used.values())), "wardrobes_with_cards": len({cases[case]["wardrobe"] for case in eligible})}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("study", type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("--output must be a new local directory")
    study = json.loads(args.study.read_text())
    wardrobes, cases = normalize(study)
    for wardrobe in wardrobes.values():
        for photo in wardrobe["photos"].values():
            image_path(args.study.resolve().parent, photo)
    with tempfile.TemporaryDirectory(prefix="wearthis-study-") as directory:
        temp = Path(directory)
        source = temp / "baseline"
        source.mkdir()
        archived = subprocess.check_output(["git", "-C", str(REPO), "archive", BASELINE, "WearThis"])
        with tarfile.open(fileobj=io.BytesIO(archived), mode="r:") as bundle:
            bundle.extractall(source, filter="data")
        data = temp / "study.json"
        data.write_text(json.dumps(study, ensure_ascii=False))
        legacy = temp / "baseline-study.json"
        legacy.write_text(json.dumps(legacy_input(study), ensure_ascii=False))
        older = build_and_run(source, legacy, temp, legacy=True)
        newer = build_and_run(REPO, data, temp, legacy=False)
    key = write_packet(args.output, args.study.resolve().parent, wardrobes, cases,
                       older["candidates"] + newer["candidates"], secrets.token_hex(16))
    key["holdout"] = newer["holdout"]
    (args.output / "private-key.json").write_text(json.dumps(key, indent=2) + "\n")
    print(json.dumps({key: value for key, value in key.items() if key != "cards" and key != "holdout"}, indent=2))


if __name__ == "__main__":
    main()
