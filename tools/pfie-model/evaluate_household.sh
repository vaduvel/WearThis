#!/bin/bash
set -euo pipefail

if [[ $# != 5 ]]; then
    echo "Usage: $0 FashionCLIP.mlmodelc pinned-v2.json candidate-v3.json household/manifest.json NEW-output-directory" >&2
    exit 64
fi
root="$(cd "$(dirname "$0")/../.." && pwd)"
python3 "$root/tools/pfie-model/prepare_smart_import_qa.py" verify "$1" "$2"
binary="$(mktemp -t wearthis-household-eval)"
trap 'rm -f "$binary"' EXIT
cd "$root"
xcrun swiftc -O -swift-version 6 -D PFIE_EVALUATION -module-name HouseholdEvaluation \
    WearThis/Garment.swift WearThis/GarmentImages.swift WearThis/OfficeCalendar.swift WearThis/Outfit.swift \
    WearThis/WearHistory.swift WearThis/OutfitRecommender.swift \
    WearThis/Fashion/FashionCLIPInput.swift WearThis/Fashion/FashionColor.swift \
    WearThis/Fashion/FashionCompatibility.swift WearThis/Fashion/FashionDomain.swift \
    WearThis/Fashion/FashionDrafts.swift WearThis/Fashion/FashionEnrichment.swift WearThis/Fashion/FashionFeatures.swift \
    WearThis/Fashion/ExpertKnowledge/*.swift \
    WearThis/Fashion/Taxonomy/*.swift \
    WearThis/Fashion/FashionRecommendation.swift WearThis/Fashion/FashionScoring.swift WearThis/Fashion/FashionTaste.swift \
    WearThis/Fashion/GarmentAttributeDraft.swift WearThis/Fashion/GarmentCorrectionEngine.swift \
    WearThis/Fashion/GarmentPhotoAssessment.swift WearThis/Fashion/RecommendationCache.swift \
    WearThis/Fashion/TasteReplay.swift \
    tools/pfie-model/evaluate_household.swift -o "$binary"
cd - >/dev/null
"$binary" "$@"
