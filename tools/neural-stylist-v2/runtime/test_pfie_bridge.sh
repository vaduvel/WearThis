#!/bin/bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/../../.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
# The model types share a file with an iOS-only SwiftUI view; compile its logic on the host.
awk '/^struct WearThisEnhancedSettingsCard: View/ { found=1; exit } { print } END { if (!found) exit 1 }' \
    WearThis/Fashion/WearThisEnhancedSettings.swift > "$out/HostEnhancedSettings.swift"
xcrun swiftc -swift-version 6 -D PFIE_EVALUATION -module-name NeuralStylistV2PFIEBridge \
    WearThis/{Garment,GarmentImages,OfficeCalendar,Outfit,WearHistory,OutfitRecommender}.swift \
    WearThis/Fashion/{FashionCLIPInput,FashionColor,FashionCompatibility,FashionDomain,FashionDrafts,FashionEnrichment,FashionFeatures,FashionRecommendation,FashionScoring,FashionTaste,GarmentAttributeDraft,GarmentCorrectionEngine,GarmentPhotoAssessment,RecommendationCache,TasteReplay,HolisticStylist,MarqoBetaProvider,WearThisEnhancedImport,WearThisGeminiTransport}.swift \
    WearThis/Fashion/SmartLabel/GarmentLabelEvidence.swift WearThis/Fashion/ExpertKnowledge/*.swift WearThis/Fashion/Taxonomy/*.swift \
    "$here/../swift/NeuralStylistFeatureEncoder.swift" "$here/PFIECheckpoint.swift" \
    "$out/HostEnhancedSettings.swift" "$here/PFIENeuralReranker.swift" "$here/PFIEBridge.swift" "$here/PFIEBridgeTests.swift" -o "$out/bridge"
if [[ $# -eq 1 ]]; then
    schema="$here/../feature_schema.json"
    hash="$(python3 - "$schema" <<'PYHASH'
import hashlib, json, sys
with open(sys.argv[1]) as f:
    o=json.load(f)
print(hashlib.sha256(json.dumps(o,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()).hexdigest())
PYHASH
)"
    sandbox-exec -p '(version 1) (allow default) (deny network*)' "$out/bridge" "$1" "$schema" "$hash"
elif [[ $# -eq 0 ]]; then
    sandbox-exec -p '(version 1) (allow default) (deny network*)' "$out/bridge"
else
    echo "Usage: $0 [experimental-CoreML.mlmodelc]" >&2
    exit 2
fi
