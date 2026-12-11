#!/bin/bash
set -euo pipefail
# The owner may stage the reviewed private pack locally. No corpus is in Git.
academy="${SRCROOT:?}/.build/fashion-academy/FashionAcademy.json"
resource="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}/FashionAcademy.json"
if [[ -f "$academy" && ! -L "$academy" ]]; then
  test "$(/usr/bin/stat -f %z "$academy")" -le 1048576
  /usr/bin/ditto "$academy" "$resource"
elif [[ -f "$resource" ]]; then
  /bin/rm -f "$resource"
fi
if [[ "${CONFIGURATION:?}" == UnifiedDebug || "$CONFIGURATION" == UnifiedRelease ]]; then
  test "${PRODUCT_BUNDLE_IDENTIFIER:?}" = ro.wearthis.ios.unified
  if [[ ! -s "$resource" ]]; then
    echo "error: $CONFIGURATION requires the reviewed FashionAcademy.json in .build/fashion-academy/" >&2
    exit 1
  fi
  src="$SRCROOT/.build/beta-assets"
  dst="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
  /usr/bin/python3 "$SRCROOT/tools/beta/verify-assets.py" "$SRCROOT/tools/beta/model-lock.json" "$src"
  for name in MarqoFashionSigLIP-FP16.mlmodelc MarqoFashionSigLIP-prototypes.json MarqoColor-v2-candidate.json WearThisModelNotices; do
    /usr/bin/ditto "$src/$name" "$dst/$name"
  done
  if [[ "$(/usr/bin/shasum -a 256 "$SRCROOT/.build/unified/UnifiedRetrieval.json" | /usr/bin/cut -d ' ' -f 1)" != "$(/usr/bin/tr -d '[:space:]' < "$SRCROOT/.build/unified/UnifiedRetrieval.sha256")" ]]; then
    echo "error: Unified retrieval checkpoint checksum mismatch" >&2
    exit 1
  fi
  for name in UnifiedRetrieval.json UnifiedRetrieval.sha256; do
    /usr/bin/ditto "$SRCROOT/.build/unified/$name" "$dst/$name"
  done
  shadow="$SRCROOT/.build/taxonomy-shadow"
  if [[ -f "$shadow/MarqoTaxonomy-v2-shadow.json" ]]; then
    /usr/bin/python3 "$SRCROOT/tools/beta/verify-assets.py" "$SRCROOT/tools/beta/taxonomy-v2-shadow-lock.json" "$shadow"
    /usr/bin/ditto "$shadow/MarqoTaxonomy-v2-shadow.json" "$dst/MarqoTaxonomy-v2-shadow.json"
  else
    /bin/rm -f "$dst/MarqoTaxonomy-v2-shadow.json"
  fi
  exit 0
fi
case "${CONFIGURATION:?}" in Beta|BetaDebug) ;; *) exit 0 ;; esac
test "${PRODUCT_BUNDLE_IDENTIFIER:?}" = ro.wearthis.ios.beta
src="${SRCROOT:?}/.build/beta-assets"
dst="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}"
/usr/bin/python3 "$SRCROOT/tools/beta/verify-assets.py" "$SRCROOT/tools/beta/model-lock.json" "$src"
for name in MarqoFashionSigLIP-FP16.mlmodelc MarqoFashionSigLIP-prototypes.json MarqoColor-v2-candidate.json WearThisModelNotices; do
  /usr/bin/ditto "$src/$name" "$dst/$name"
done
# An incremental Beta build must not retain the retired runtime catalog.
old="$dst/MarqoColor-v1.json"
if [[ -f "$old" || -L "$old" ]]; then /bin/rm -f "$old"; fi
cmp -s "$src/MarqoColor-v2-candidate.json" "$dst/MarqoColor-v2-candidate.json"
# Taxonomy 2.0 is a non-authoritative, opt-in BetaDebug experiment. Its
# additional text bank is mechanically locked and never changes shipping banks.
shadow=MarqoTaxonomy-v2-shadow.json
if [[ "$CONFIGURATION" == BetaDebug && "${WEARTHIS_STAGE_TAXONOMY_SHADOW:-0}" == 1 ]]; then
  overlay="$SRCROOT/.build/taxonomy-shadow"
  /usr/bin/python3 "$SRCROOT/tools/beta/verify-assets.py" "$SRCROOT/tools/beta/taxonomy-v2-shadow-lock.json" "$overlay"
  /usr/bin/ditto "$overlay/$shadow" "$dst/$shadow"
  cmp -s "$overlay/$shadow" "$dst/$shadow"
else
  old_shadow="$dst/$shadow"
  if [[ -f "$old_shadow" || -L "$old_shadow" ]]; then /bin/rm -f "$old_shadow"; fi
fi


# Optional local attribute head candidate; never ship in Beta release.
attribute_bank=MarqoAttributeHeads.json
attribute_receipt=MarqoAttributeHeads.sha256
if [[ "$CONFIGURATION" == BetaDebug && "${WEARTHIS_STAGE_ATTRIBUTE_HEADS:-0}" == 1 ]]; then
  overlay="$SRCROOT/.build/attribute-heads"
  /usr/bin/python3 - "$overlay" <<'PY'
import hashlib, pathlib, sys
root = pathlib.Path(sys.argv[1])
data = (root / "MarqoAttributeHeads.json").read_bytes()
expected = (root / "MarqoAttributeHeads.sha256").read_text().strip()
if not 0 < len(data) <= 16_000_000 or hashlib.sha256(data).hexdigest() != expected:
    raise SystemExit("Attribute bank checksum/size mismatch")
PY
  /usr/bin/ditto "$overlay/$attribute_bank" "$dst/$attribute_bank"
  /usr/bin/ditto "$overlay/$attribute_receipt" "$dst/$attribute_receipt"
else
  /bin/rm -f "$dst/$attribute_bank" "$dst/$attribute_receipt"
fi


# Optional validation-selected neural checkpoint, isolated from all release builds.
neural="$dst/WearThisNeuralExperimental"
if [[ "$CONFIGURATION" == BetaDebug && "${WEARTHIS_STAGE_NEURAL_STYLIST:-0}" == 1 ]]; then
  candidate="$SRCROOT/.build/neural-stylist-v2"
  /usr/bin/python3 "$SRCROOT/tools/neural-stylist-v2/runtime_assets.py" "$candidate"
  /bin/rm -rf "$neural"
  /bin/mkdir -p "$neural"
  for name in NeuralStylistV2.mlmodelc feature_schema.json runtime_receipt.json; do
    /usr/bin/ditto "$candidate/$name" "$neural/$name"
  done
  /usr/bin/python3 "$SRCROOT/tools/neural-stylist-v2/runtime_assets.py" "$neural"
else
  /bin/rm -rf "$neural"
fi
