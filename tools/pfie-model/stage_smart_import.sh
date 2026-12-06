#!/bin/bash
set -euo pipefail

if [[ $# != 3 && $# != 4 ]]; then
    echo "Usage: $0 FashionCLIP-int8.mlmodelc FashionCLIP-prototypes.json WearThis.app [open-images/manifest.json]" >&2
    exit 64
fi
model="$1"
prototypes="$2"
app="$3"
if [[ ! -d "$app" || "$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$app/Info.plist")" != WearThis ]]; then
    echo "Pass a built WearThis app bundle." >&2
    exit 65
fi
weights_sha="$(shasum -a 256 "$model/weights/weight.bin" | cut -d ' ' -f 1)"
if [[ "$weights_sha" != 625794ca7eddc788096e107d8583a2dcfb452c1a0bb69a3d9cd36060ba58e424 ]]; then
    echo "The compiled artifact does not contain the pinned INT8 weights." >&2
    exit 65
fi
python3 - "$prototypes" <<'PY'
import json
from pathlib import Path
import sys
entries = json.loads(Path(sys.argv[1]).read_bytes())
assert entries["modelVersion"] == "fashionclip-2.0-7e3ba62"
assert entries["preprocessing"] == "center-bilinear-srgb-v1"
assert entries["version"] == 2 and entries["dimension"] == 512
assert sum(row["group"] == "category" for row in entries["entries"]) == 8
PY

ditto "$model" "$app/FashionCLIP.mlmodelc"
cp "$prototypes" "$app/FashionCLIP-prototypes.json"
if [[ $# == 4 ]]; then
    python3 - "$4" "$app/SmartImport-QAFixtures" <<'PY'
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import shutil
import sys

manifest = Path(sys.argv[1])
destination = Path(sys.argv[2])
destination.mkdir(exist_ok=True)
groups = defaultdict(list)
for row in json.loads(manifest.read_bytes())["images"]:
    groups[row["category"]].append(row)
order = ("trousers", "shirts", "dress", "outerwear", "shoes", "skirts", "sweaters", "accessory")
selection = (groups[group][rank] for rank in range(3) for group in order if len(groups[group]) > rank)
credits = []
for index, row in enumerate(selection):
    if index == 20:
        break
    image = manifest.parent / "images" / row["filename"]
    assert row["author"] and row["license"].startswith("https://creativecommons.org/")
    assert hashlib.sha256(image.read_bytes()).hexdigest() == row["sha256"]
    filename = f"{index:02d}-{image.name}"
    shutil.copyfile(image, destination / filename)
    credits.append(dict(row, filename=filename))
assert len(credits) == 20
(destination / "credits.json").write_text(json.dumps(credits, ensure_ascii=False, indent=2))
PY
fi

identity="$(codesign -dv --verbose=2 "$app" 2>&1 | awk -F= '/^Authority=Apple Development:/ {print substr($0,index($0,"=")+1)}')"
codesign --force --sign "${identity:--}" --preserve-metadata=identifier,entitlements,flags,runtime --timestamp=none "$app"
codesign --verify --deep --strict "$app"
