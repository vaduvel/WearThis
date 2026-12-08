#!/usr/bin/env python3
"""Stage a separately compiled Debug WearThis Lab; never sign/install or modify QA."""
import argparse
import plistlib
import re
import shutil
import sys
from pathlib import Path

from prepare_smart_import_qa import (
    LOCK_PATH, MODEL_NAME, PROTOTYPES_NAME, VerificationError,
    file_entry, read_json_object, verify_clean_app, verify_pair,
)

LAB_ID = "ro.wearthis.ios.lab"
ADDITIONS = {
    "blouse", "camisole", "bodysuit", "leggings", "wideLegTrousers",
    "pleatedSkirt", "denimSkirt", "trenchCoat", "pufferJacket",
    "balletFlats", "heels", "ankleBoots",
}


def vocabulary(path):
    return {(e["group"], e["label"]) for e in read_json_object(path)["entries"]}


def stage(args):
    verify_clean_app(args.source, require_debug=True)
    with (args.source / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info.get("CFBundleIdentifier") != LAB_ID or info.get("CFBundleDisplayName") != "WearThis Lab":
        raise VerificationError("Compile the separate Lab identity; do not relabel an existing QA binary.")
    binary = (args.source / "WearThis").read_bytes()
    if b"@rpath/WearThis.debug.dylib\0" in binary:
        binary = (args.source / "WearThis.debug.dylib").read_bytes()
    if not all(marker in binary for marker in (LAB_ID.encode(), b"-wearthis-lab-color-candidate", b"-wearthis-lab-paired-mask")):
        raise VerificationError("Lab build markers missing. Compile Debug with WEARTHIS_LAB.")
    lock = read_json_object(LOCK_PATH)
    if lock.get("schema") != 1:
        raise VerificationError("Unrecognized model lock schema.")
    verify_pair(args.model, args.baseline, lock)
    candidate = file_entry(args.candidate)
    if not re.fullmatch(r"[a-f0-9]{64}", args.candidate_sha256) or candidate["sha256"] != args.candidate_sha256:
        raise VerificationError("Candidate SHA-256 does not match the explicitly supplied hash.")
    if candidate["bytes"] > 1_000_000:
        raise VerificationError("Candidate exceeds runtime size limit.")
    expected = vocabulary(args.baseline) | {("subtype", label) for label in ADDITIONS}
    if vocabulary(args.candidate) != expected:
        raise VerificationError("Candidate label set is not the expected expanded v3 vocabulary.")
    # This derived lock is in-memory only, for the explicit Lab candidate.
    # The reviewed v2 lock and original QA staging script remain unchanged.
    experimental_lock = {**lock, "prototypeVersion": 3, "prototypes": candidate}
    verify_pair(args.model, args.candidate, experimental_lock)
    if args.output.suffix != ".app" or args.output.resolve().is_relative_to(args.source.resolve()):
        raise VerificationError("Choose a separate new .app outside the source.")
    args.output.mkdir()  # exclusive; never replace any existing app
    try:
        shutil.copytree(args.source, args.output, symlinks=True, dirs_exist_ok=True)
        shutil.copytree(args.model, args.output / MODEL_NAME, symlinks=True)
        shutil.copyfile(args.candidate, args.output / PROTOTYPES_NAME, follow_symlinks=False)
        verify_pair(args.output / MODEL_NAME, args.output / PROTOTYPES_NAME, experimental_lock)
    except BaseException:
        shutil.rmtree(args.output)
        raise
    print("Staged separate WearThis Lab v3; unsigned/uninstalled.")
    print("Candidate SHA-256:", candidate["sha256"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("candidate_sha256")
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    try:
        stage(parser.parse_args())
        return 0
    except (OSError, ValueError, TypeError, KeyError, OverflowError) as error:
        print("Lab staging refused:", error, file=sys.stderr)
        return 65


if __name__ == "__main__":
    sys.exit(main())
