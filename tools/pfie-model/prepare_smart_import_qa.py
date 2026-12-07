#!/usr/bin/env python3
"""Verify the reviewed local FashionCLIP pair and stage only a separate Debug QA app."""

import argparse
from collections import defaultdict
import hashlib
import json
import math
from pathlib import Path
import plistlib
import shutil
import stat
import sys


LOCK_PATH = Path(__file__).with_name("smart_import_qa_lock.json")
MODEL_NAME = "FashionCLIP.mlmodelc"
PROTOTYPES_NAME = "FashionCLIP-prototypes.json"
FIXTURES_NAME = "SmartImport-QAFixtures"
CATEGORY_ORDER = ("trousers", "shirts", "dress", "outerwear", "shoes", "skirts", "sweaters", "accessory")
QA_FLAGS = (b"-wearthis-qa-smart-import\0", b"-wearthis-smart-import-model\0")


class VerificationError(ValueError):
    """Rejected input; no signature or installation is attempted."""


def mode(path):
    return path.lstat().st_mode


def read_json_object(path):
    value = json.loads(path.read_bytes())
    if not isinstance(value, dict):
        raise VerificationError("Expected a JSON record.")
    return value


def file_entry(path):
    if not stat.S_ISREG(mode(path)):
        raise VerificationError("Expected a regular file, not a link or special resource.")
    with path.open("rb") as stream:
        return {"bytes": path.stat().st_size, "sha256": hashlib.file_digest(stream, "sha256").hexdigest()}


def model_entries(root):
    if not stat.S_ISDIR(mode(root)):
        raise VerificationError("Expected a model directory, not a link or special resource.")
    files, directories = {}, set()

    def scan(directory):
        for entry in sorted(directory.iterdir(), key=lambda p: p.name):
            relative = entry.relative_to(root).as_posix()
            kind = mode(entry)
            if stat.S_ISDIR(kind):
                directories.add(relative)
                scan(entry)
            elif stat.S_ISREG(kind):
                files[relative] = entry
            else:
                raise VerificationError("Model contains a link or special resource.")

    scan(root)
    return files, directories


def verify_pair(model, prototypes, lock):
    files, directories = model_entries(model)
    expected = lock["compiledFiles"]
    expected_directories = {
        parent.as_posix()
        for name in expected
        for parent in Path(name).parents
        if parent != Path(".")
    }
    if files.keys() != expected.keys() or directories != expected_directories:
        raise VerificationError("Compiled model resource set differs from the reviewed lock.")
    for name in sorted(expected):
        if file_entry(files[name]) != expected[name]:
            raise VerificationError(f"Compiled model resource failed its size or SHA-256 check: {name}")
    if file_entry(prototypes) != lock["prototypes"]:
        raise VerificationError("Prototype file failed its size or SHA-256 check.")

    payload = read_json_object(prototypes)
    for key, expected_value in (
        ("modelVersion", lock["modelVersion"]),
        ("preprocessing", lock["preprocessing"]),
        ("version", lock["prototypeVersion"]),
        ("dimension", lock["embeddingDimension"]),
    ):
        if payload.get(key) != expected_value:
            raise VerificationError(f"Prototype compatibility check failed: {key}")
    entries = payload["entries"]
    if not isinstance(entries, list) or not 1 <= len(entries) <= 128:
        raise VerificationError("Prototype count is outside runtime limits.")
    labels = set()
    for entry in entries:
        group, label, vector = (entry[key] for key in ("group", "label", "vector"))
        if not isinstance(group, str) or not isinstance(label, str) or not group or not label:
            raise VerificationError("Prototype group/label is invalid.")
        if (group, label) in labels:
            raise VerificationError("Prototype group/label pair is repeated.")
        labels.add((group, label))
        if (not isinstance(vector, list) or len(vector) != lock["embeddingDimension"]
                or not all(type(value) in (float, int) and math.isfinite(value) for value in vector)
                or abs(math.fsum(value * value for value in vector) - 1) >= 0.01):
            raise VerificationError("Prototype vector is incompatible with the runtime.")
    if {label for group, label in labels if group == "category"} != set(CATEGORY_ORDER):
        raise VerificationError("Category prototype vocabulary differs from the QA runtime.")


def verify_clean_app(app, require_debug=False):
    if app.suffix != ".app" or not stat.S_ISDIR(mode(app)):
        raise VerificationError("Expected a WearThis app directory, not a link.")
    if any((app / resource).exists() or (app / resource).is_symlink()
           for resource in (MODEL_NAME, PROTOTYPES_NAME, FIXTURES_NAME)):
        raise VerificationError("Source app is not clean: model or QA resources are already present.")
    info_file = app / "Info.plist"
    if not stat.S_ISREG(mode(info_file)):
        raise VerificationError("The app Info.plist must be a regular file.")
    with info_file.open("rb") as stream:
        info = plistlib.load(stream)
    executable = app / "WearThis"
    if (not isinstance(info, dict) or info.get("CFBundleExecutable") != "WearThis"
            or not stat.S_ISREG(mode(executable))):
        raise VerificationError("The app is not a WearThis build with a regular executable.")
    bundle = info.get("CFBundleIdentifier", "")
    if not isinstance(bundle, str) or not (bundle == "ro.wearthis.ios" or bundle.startswith("ro.wearthis.ios.")):
        raise VerificationError("App does not have a WearThis application identifier.")
    if require_debug:
        binary = executable.read_bytes()
        debug_library = app / "WearThis.debug.dylib"
        if b"@rpath/WearThis.debug.dylib\0" in binary:
            if not stat.S_ISREG(mode(debug_library)):
                raise VerificationError("The Xcode Debug library must be a regular file.")
            binary = debug_library.read_bytes()
        if not all(flag in binary for flag in QA_FLAGS):
            raise VerificationError("Source lacks the Debug Smart Import QA entry point; Release app rejected.")


def fixture_entries(manifest):
    if not stat.S_ISREG(mode(manifest)):
        raise VerificationError("Fixture manifest must be a regular file.")
    groups = defaultdict(list)
    rows = read_json_object(manifest)["images"]
    if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
        raise VerificationError("Fixture manifest images must be a list of records.")
    for row in rows:
        groups[row["category"]].append(row)
    selected = [groups[group][rank] for rank in range(3) for group in CATEGORY_ORDER if len(groups[group]) > rank][:20]
    if len(selected) != 20:
        raise VerificationError("Expected twenty reviewed Open Images QA fixtures.")
    sources = []
    used_names = set()
    fixture_dir = manifest.parent / "images"
    if not stat.S_ISDIR(mode(fixture_dir)):
        raise VerificationError("Fixture image directory must not be a symlink.")
    for index, row in enumerate(selected):
        name = row["filename"]
        if (not isinstance(name, str) or Path(name).name != name or Path(name).suffix != ".jpg"
                or name in used_names):
            raise VerificationError("Fixture name is unsafe or repeated.")
        used_names.add(name)
        original = row.get("original")
        if (not isinstance(row.get("author"), str) or not row["author"].strip()
                or not isinstance(original, str) or not original.startswith("https://")
                or row.get("license") != "https://creativecommons.org/licenses/by/2.0/"):
            raise VerificationError("Fixture is missing its public source or required CC BY 2.0 credit.")
        source = fixture_dir / name
        entry = file_entry(source)
        if entry["sha256"] != row.get("sha256"):
            raise VerificationError("Fixture failed its SHA-256 check.")
        sources.append((source, entry, {
            "filename": f"{index:02d}-{name}",
            "author": row["author"],
            "title": row.get("title"),
            "original": original,
            "license": row["license"],
            "crop_xyxy_normalized": row.get("crop_xyxy_normalized"),
            "sha256": entry["sha256"],
        }))
    return sources


def stage(model, prototypes, source, output, manifest, lock):
    verify_clean_app(source, require_debug=True)
    verify_pair(model, prototypes, lock)
    fixtures = fixture_entries(manifest) if manifest is not None else []
    if output.suffix != ".app" or output.resolve().is_relative_to(source.resolve()):
        raise VerificationError("Output must be a separate new .app outside the source bundle.")
    # mkdir is exclusive: never overwrite the reviewed source or an earlier QA build.
    try:
        output.mkdir()
    except FileExistsError as error:
        raise VerificationError("Output already exists; choose a fresh QA path.") from error
    try:
        # Keep links instead of dereferencing them while copying a trusted local app.
        shutil.copytree(source, output, symlinks=True, dirs_exist_ok=True)
        shutil.copytree(model, output / MODEL_NAME, symlinks=True)
        shutil.copyfile(prototypes, output / PROTOTYPES_NAME, follow_symlinks=False)
        verify_pair(output / MODEL_NAME, output / PROTOTYPES_NAME, lock)
        if fixtures:
            fixture_dir = output / FIXTURES_NAME
            fixture_dir.mkdir()
            for fixture, entry, credit in fixtures:
                result = fixture_dir / credit["filename"]
                shutil.copyfile(fixture, result, follow_symlinks=False)
                if file_entry(result) != entry:
                    raise VerificationError("Copied QA fixture failed its integrity check.")
            (fixture_dir / "credits.json").write_text(
                json.dumps([credit for _, _, credit in fixtures], ensure_ascii=False, indent=2) + "\n",
                encoding="utf-8",
            )
    except BaseException:
        shutil.rmtree(output)
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("verify", "stage"):
        command = commands.add_parser(name)
        command.add_argument("model", type=Path)
        command.add_argument("prototypes", type=Path)
        if name == "stage":
            command.add_argument("source", type=Path)
            command.add_argument("output", type=Path)
            command.add_argument("fixtures", type=Path, nargs="?")
    clean = commands.add_parser("verify-clean-app")
    clean.add_argument("app", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "verify-clean-app":
            verify_clean_app(args.app)
            print("WearThis app is free of model and Smart Import QA resources.")
            return 0
        lock = read_json_object(LOCK_PATH)
        if lock.get("schema") != 1:
            raise VerificationError("Unrecognized model lock schema.")
        if args.command == "verify":
            verify_pair(args.model, args.prototypes, lock)
            print("Verified the pinned FashionCLIP INT8 bundle and compatible prototypes.")
        else:
            stage(args.model, args.prototypes, args.source, args.output, args.fixtures, lock)
            print("Staged and verified a separate Debug QA copy. Not signed or installed by this tool.")
        return 0
    except VerificationError as error:
        print(f"QA packaging refused: {error}", file=sys.stderr)
    except (OSError, ValueError, TypeError, KeyError, OverflowError):
        print("QA packaging refused: missing, unreadable, malformed, or conflicting input/output.", file=sys.stderr)
    return 65


if __name__ == "__main__":
    sys.exit(main())
