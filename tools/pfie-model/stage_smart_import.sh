#!/bin/bash
set -euo pipefail

if [[ $# != 4 && $# != 5 ]]; then
    echo "Usage: $0 FashionCLIP-int8.mlmodelc FashionCLIP-prototypes.json source-WearThis.app new-QA-WearThis.app [open-images/manifest.json]" >&2
    exit 64
fi
root="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$root/prepare_smart_import_qa.py" stage "$@"
