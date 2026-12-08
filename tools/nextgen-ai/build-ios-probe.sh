#!/bin/bash
set -eo pipefail
umask 077
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="${1:?pass an unused private scratch directory}"
team="${2:?pass a development Team ID authorized for WearThis Lab}"
mkdir "$out"
out="$(cd "$out" && pwd)"
mkdir "$out/source"
git -C "$root" archive HEAD | tar -xf - -C "$out/source"
cd "$out/source"
python3 - <<'PY'
from pathlib import Path
p=Path("WearThis.xcodeproj/project.pbxproj")
s=p.read_text()
needle="PRODUCT_BUNDLE_IDENTIFIER = ro.wearthis.ios;"
assert s.count(needle)==2
p.write_text(s.replace(needle,'INFOPLIST_KEY_CFBundleDisplayName = "WearThis Lab";\n\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = ro.wearthis.ios.lab;'))
# Eliminate the separate UI runner and its signing/installation surface.
from xml.etree import ElementTree as ET
scheme=Path("WearThis.xcodeproj/xcshareddata/xcschemes/WearThis.xcscheme")
tree=ET.parse(scheme)
testables=tree.find("TestAction/Testables")
for child in list(testables):
    if child.find("BuildableReference").get("BlueprintName") != "WearThisTests":
        testables.remove(child)
tree.write(scheme, encoding="utf-8", xml_declaration=True)
# No production root view, persistence initialization or app launch flags in this scratch host.
Path("WearThis/WearThisApp.swift").write_text("""
import SwiftUI
@main struct WearThisApp: App {
    var body: some Scene { WindowGroup { Text("WearThis • isolated local model probe") } }
}
""")
PY
if [ -n "${WEARTHIS_PROBE_ROOT_SOURCE:-}" ]; then
  cp "$WEARTHIS_PROBE_ROOT_SOURCE" WearThis/WearThisApp.swift
fi
cat "$root/tools/nextgen-ai/FashionVisionDeviceProbe.swift" >> WearThisTests/SmartImportTests.swift
# Optional scratch-only additions are compiled, never applied to the standard project.
if [ "$#" -gt 2 ]; then
  shift 2
  for probe in "$@"; do
    printf '\n' >> WearThisTests/SmartImportTests.swift
    cat "$probe" >> WearThisTests/SmartImportTests.swift
  done
fi
native_settings=()
if [ -n "${WEARTHIS_PROBE_SWIFT_INCLUDE:-}" ]; then
  test -n "${WEARTHIS_PROBE_LIBRARY_SEARCH:-}"
  native_settings+=("SWIFT_INCLUDE_PATHS=$WEARTHIS_PROBE_SWIFT_INCLUDE"
                    "LIBRARY_SEARCH_PATHS=$WEARTHIS_PROBE_LIBRARY_SEARCH")
fi
xcodebuild -project WearThis.xcodeproj -scheme WearThis -configuration Debug -destination generic/platform=iOS \
  -parallel-testing-enabled NO -jobs 3 -derivedDataPath "$out/derived" \
  "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG WEARTHIS_LAB PFIE_EVALUATION ${WEARTHIS_PROBE_EXTRA_CONDITIONS:-}" CURRENT_PROJECT_VERSION=3 \
  "DEVELOPMENT_TEAM=$team" CODE_SIGN_STYLE=Automatic 'CODE_SIGN_IDENTITY=Apple Development' \
  "${native_settings[@]}" '-only-testing:WearThisTests' build-for-testing > "$out/build.log" 2>&1
