#!/bin/bash
set -euo pipefail
SWIFT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
ROOT="$(dirname -- "$SWIFT_DIR")"
PYTHON="${PYTHON:-python3}"
TEMP="$(mktemp -d)"
trap 'rm -rf -- "$TEMP"' EXIT
if (( $# > 2 )); then
  echo 'usage: verify_feature_parity.sh [INPUT_JSONL [RECEIPT_JSON]]' >&2
  exit 2
fi
if (( $# == 0 )); then
  "$PYTHON" "$SWIFT_DIR/make_fixtures.py" "$TEMP/fixtures.jsonl"
  INPUT="$TEMP/fixtures.jsonl"
else
  INPUT="$1"
fi
swiftc -warnings-as-errors -O "$SWIFT_DIR/NeuralStylistFeatureEncoder.swift" "$SWIFT_DIR/main.swift" -o "$TEMP/encoder"
"$TEMP/encoder" "$ROOT/feature_schema.json" "$INPUT" > "$TEMP/swift.jsonl"
"$PYTHON" "$ROOT/features.py" "$INPUT" > "$TEMP/python.jsonl"
if (( $# == 2 )); then
  "$PYTHON" "$SWIFT_DIR/compare_parity.py" "$TEMP/python.jsonl" "$TEMP/swift.jsonl" --receipt "$2"
else
  "$PYTHON" "$SWIFT_DIR/compare_parity.py" "$TEMP/python.jsonl" "$TEMP/swift.jsonl"
fi
