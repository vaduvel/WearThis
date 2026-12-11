#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
destination="${1:?Pass an absolute output directory}"
app="$destination/G06.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cat > "$app/Info.plist" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>G06</string>
<key>CFBundleIdentifier</key><string>ro.wearthis.local.g06</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
XML
cp WearThis/Fashion/{ExpertKnowledgeAssets,TaxonomyAssets}/*.json "$app/Resources/"
academy=.build/fashion-academy/FashionAcademy.json
if [[ -f "$academy" && ! -L "$academy" ]]; then
    cp "$academy" "$app/Resources/FashionAcademy.json"
else
    rm -f "$app/Resources/FashionAcademy.json"
fi
awk '/^struct WearThisEnhancedSettingsCard: View/ { found=1; exit } { print } END { if (!found) exit 1 }' \
   WearThis/Fashion/WearThisEnhancedSettings.swift > "$destination/HostEnhancedSettings.swift"
models=tools/neural-stylist-v2
xcrun swiftc -O -swift-version 6 -D PFIE_EVALUATION -module-name WearThisG06 \
    WearThis/{Garment,GarmentImages,OfficeCalendar,Outfit,WearHistory,OutfitRecommender}.swift \
    WearThis/Fashion/{FashionCLIPInput,FashionColor,FashionCompatibility,FashionDomain,FashionDrafts,FashionEnrichment,FashionFeatures,FashionRecommendation,FashionScoring,FashionTaste,UnifiedRetrieval,UnifiedStylist,GarmentAttributeDraft,GarmentCorrectionEngine,GarmentPhotoAssessment,RecommendationCache,TasteReplay,HolisticStylist,MarqoBetaProvider,WearThisEnhancedImport,WearThisGeminiTransport}.swift \
    WearThis/Fashion/SmartLabel/GarmentLabelEvidence.swift WearThis/Fashion/ExpertKnowledge/*.swift WearThis/Fashion/Taxonomy/*.swift \
    "$models/swift/NeuralStylistFeatureEncoder.swift" "$models/runtime/PFIECheckpoint.swift" \
    "$destination/HostEnhancedSettings.swift" "$models/runtime/PFIENeuralReranker.swift" "$models/runtime/PFIEBridge.swift" \
    tools/outfit-g06/Project.swift -o "$app/MacOS/G06"
