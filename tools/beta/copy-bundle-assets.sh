#!/bin/bash
set -euo pipefail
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
