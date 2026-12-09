#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
base=("$here/EmbeddingCache.swift" "$here/PFIENeuralReranker.swift" "$here/RuntimeTests.swift")
if [[ $# -eq 0 ]]; then
    swiftc -swift-version 6 -O -o "$out/runtime" "${base[@]}"
    exec_path="$out/runtime"
    "$exec_path"
elif [[ $# -eq 2 || $# -eq 3 ]]; then
    : "${TURBOJPEG_PREFIX:=$(brew --prefix jpeg-turbo)}"
    native="$repo/tools/nextgen-ai/marqo/native"
    python3 - "$repo/WearThis/Fashion/MarqoBetaProvider.swift" "$out/ProductionPreprocessor.swift" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
start = source.rfind("\n#if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)\n")
block = source[start:]
assert start >= 0 and "enum MarqoBetaNativePreprocessor" in block
Path(sys.argv[2]).write_text("import Foundation\nimport CoreML\nimport WTMarqoNative\n" + block)
PY
    clang -c -O3 -ffp-contract=off -fno-fast-math \
        -I "$native/include" -I "$TURBOJPEG_PREFIX/include" \
        "$native/WTMarqoNative.c" -o "$out/WTMarqoNative.o"
    swiftc -swift-version 6 -O -D WEARTHIS_PRIVATE_BETA -I "$native/include" \
        -o "$out/runtime" "${base[@]}" "$here/FrozenMarqoExtractor.swift" \
        "$out/ProductionPreprocessor.swift" "$out/WTMarqoNative.o" \
        "$TURBOJPEG_PREFIX/lib/libturbojpeg.a"
    sandbox-exec -p '(version 1) (allow default) (deny network*)' "$out/runtime" "$@"
else
    echo "Usage: $0 [pinned-model.mlmodelc prepared-authorized.jpg [prior-embeddings.ndjson]]" >&2
    exit 2
fi
