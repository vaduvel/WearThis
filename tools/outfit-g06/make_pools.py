"""Create private candidate pools from wardrobe and scenario inputs only."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import random
import re
import subprocess
import time
import uuid

from generator import Item, Search, normalized


def records(path):
    with path.open() as stream:
        return [json.loads(line) for line in stream if line.strip()]


def read(path):
    return json.loads(path.read_text())


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def write_line(stream, data):
    stream.write(json.dumps(data, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n")
    stream.flush()


def wardrobe_media(wardrobe):
    media = {}
    for folder in ("pinterest", "controlat_chatgpt"):
        for row in records(wardrobe / folder / "manifest.jsonl"):
            path = wardrobe / folder / row["file"]
            if row["split"] != "test" or row["usage"] != "evaluation_only" or sha(path) != row["sha256"]:
                raise ValueError(f"Wardrobe provenance mismatch: {path.name}")
            media[row["id"]] = dict(row, path=str(path))
    return media


def perturb(study, media):
    rng = random.Random(23)
    alias_map = {}
    uuid_map = {}
    for item in study["wardrobe"]:
        alias = item["id"]
        alias_map[alias] = "ID-" + f"{rng.getrandbits(64):016x}"
        previous = item["garment"]["id"]
        uuid_map[previous] = str(uuid.UUID(int=rng.getrandbits(128), version=4))
        item["id"] = alias_map[alias]
        item["garment"]["id"] = uuid_map[previous]
    for scene in study["scenarios"]:
        for key in ("required", "previous"):
            scene[key] = [uuid_map[value] for value in scene[key]]
    rng.shuffle(study["wardrobe"])
    return {alias_map[alias]: row for alias, row in media.items()}


def build(study, scenario_docs, media, native, target, width):
    target.mkdir(mode=0o700, parents=True, exist_ok=True)
    native_input = target / "host_input.json"
    native_input.write_text(json.dumps(study))
    uuid_alias = {item["garment"]["id"]: item["id"] for item in study["wardrobe"]}
    if media.keys() != set(uuid_alias.values()):
        raise ValueError("Native wardrobe and media catalog differ")
    started = time.monotonic()
    with (target / "pools.jsonl").open("x") as stream, subprocess.Popen(
        [str(native), str(native_input)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1
    ) as host:
        projection = json.loads(host.stdout.readline())
        items = {alias: Item(alias, media[alias]["sha256"], row) for alias, row in projection["catalog"].items()}
        (target / "projection.json").write_text(json.dumps(projection, ensure_ascii=False))
        for index, scene in enumerate(study["scenarios"], 1):
            ident = scene["id"]
            context = projection["contexts"][ident]
            locks = [uuid_alias[value] for value in scene["required"]]
            previous = [uuid_alias[value] for value in scene["previous"]]
            brief = normalized(scenario_docs[ident].get("cerinta", ""))
            # The frozen input has a generic layering Boolean. Forward a distinct
            # request for a layer under another garment when the prompt says so.
            requires_mid = bool(scene["layering"] and re.search(r"\bstrat\w*\s+(?:\w+\s+){0,2}sub\b", brief))
            search = Search(items, scene | {"requiresMidLayer": requires_mid}, context, locks, previous)
            candidates, trace = search.generate(width=width)
            write_line(host.stdin, {"scenario": ident, "candidates": candidates})
            evaluated = json.loads(host.stdout.readline())
            if evaluated["scenario"] != ident:
                raise RuntimeError("Native response did not match request")
            results, rejections = [], Counter()
            for candidate, result in zip(candidates, evaluated["rows"], strict=True):
                if isinstance(result, str):
                    rejections[result] += 1
                else:
                    results.append(search.evaluate(candidate, result))
            # The protected group uses exactly the same hard eligibility and
            # prioritizes known functional conflicts/directional corrections in every arm.
            best = min((row["protected"] for row in results), default=None)
            for row in results:
                row["rankable"] = row["protected"] == best
                row["signature"] = [[role, list(key)] for role, key in search.signature(row["placements"])]
            digest = hashlib.sha256(json.dumps([row["signature"] for row in results], sort_keys=True).encode()).hexdigest()
            write_line(stream, {"scenario": ident, "theme": scenario_docs[ident]["tema"],
                                "required": locks, "previous": previous, "requires_mid": requires_mid, "trace": trace,
                                "native_rejections": rejections, "candidate_signature": digest, "candidates": results})
            if index % 12 == 0:
                print(index, ident, len(results), round(time.monotonic() - started, 1), flush=True)
        host.stdin.close()
        if host.wait():
            raise RuntimeError("Native projection failed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wardrobe", type=Path, required=True)
    parser.add_argument("--native", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--width", type=int, default=28)
    parser.add_argument("--relabel", action="store_true")
    replay = parser.add_mutually_exclusive_group()
    replay.add_argument("--weather-replays", action="store_true")
    replay.add_argument("--intent-replays", action="store_true")
    args = parser.parse_args()
    protocol = args.wardrobe / "protocol"
    study = read(protocol / "frozen_study.json")
    docs = {row["id"]: row for row in records(protocol / "scenarios.jsonl")}
    media = wardrobe_media(args.wardrobe)
    if args.relabel:
        media = perturb(study, media)
    if args.weather_replays:
        weather_request = next(row for row in study["scenarios"] if row["id"] == "EP003")
        study["scenarios"] = []
        for temperature in (5, 20, 30):
            for rain in (False, True):
                ident = f"CF_{temperature}_{'rain' if rain else 'dry'}"
                scene = json.loads(json.dumps(weather_request))
                scene["id"] = ident
                scene["context"]["conditions"].update(temperatureCelsius=temperature, rain=rain, exposure="outdoor")
                docs[ident] = {"tema": "contrafactual"}
                study["scenarios"].append(scene)
    if args.intent_replays:
        reference = next(row for row in study["scenarios"] if row["id"] == "EP003")
        study["scenarios"] = []
        profiles = [
            ("office", "office", "business", "businessFormal", "office"),
            ("evening", "event", "formal", "event", None),
            ("walk", "vacation", "casual", "casual", "longWalk"),
            ("minimal", "goingOut", "minimalist", "smartCasual", None),
            ("urban", "goingOut", "streetwear", "smartCasual", None),
        ]
        for label, occasion, style, dress, activity in profiles:
            scene = json.loads(json.dumps(reference))
            ident = f"CF_{label}"
            scene["id"] = ident
            scene["context"]["occasion"] = occasion
            scene["context"]["conditions"].update(
                temperatureCelsius=20, rain=False, exposure="indoor",
                styleDirection=style, dressCode=dress, activity=activity
            )
            docs[ident] = {"tema": "contrafactual"}
            study["scenarios"].append(scene)
    build(study, docs, media, args.native, args.output, args.width)


if __name__ == "__main__":
    main()
