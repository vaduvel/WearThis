#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
PYTHON="${PYTHON:-python3}"
out="${1:?pass an output directory}"
mkdir -p "$out"; out="$(cd "$out" && pwd)"
"$PYTHON" "$here/trace_contract.py" --out "$out"
if command -v swiftc >/dev/null; then
  swiftc "$here/swift/NeuralStylistFeatureEncoder.swift" "$here/swift/main.swift" -o "$out/swift_encoder"
  "$out/swift_encoder" "$here/feature_schema.json" "$out/golden_inputs.jsonl" > "$out/golden_swift.jsonl"
  "$PYTHON" "$here/swift/compare_parity.py" "$out/golden_python.jsonl" "$out/golden_swift.jsonl" > "$out/swift_parity.json"
fi
