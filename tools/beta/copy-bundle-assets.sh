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
