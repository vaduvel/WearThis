# Editorial 2027: native screenshot pass

`EditorialVisualCaptureTests` has 24 entry-state routes for the 12 approved reference basenames in Light and Dark, plus four result-state captures for Plan and Packing. Tests are skipped before launching the app unless the XCTest runner receives `WEARTHIS_CAPTURE_VISUALS=1`. Run each capture against the integrated commit under review in a **dedicated non-owner simulator**. Never reuse an owner's app data or connect a physical device for this pass.

## Run

Build the test bundle from the same commit using the Debug configuration. Set `QA_UDID` to an isolated simulator and `WORK` to a new scratch directory.

```sh
xcodebuild -project WearThis.xcodeproj -scheme WearThis -configuration Debug \
  -derivedDataPath "$WORK/DerivedData" -destination "id=$QA_UDID" \
  build-for-testing

# Use the .xctestrun created by the command above. Write the opted-in copy next
# to it: __TESTROOT__ paths are relative to the location of that file.
RUN="$(find "$WORK/DerivedData/Build/Products" -maxdepth 1 -name '*.xctestrun' -print | head -n 1)"
VISUAL="${RUN%.xctestrun}-EditorialVisual.xctestrun"
python3 - "$RUN" "$VISUAL" <<'PY'
import os, plistlib, sys
source, dest = sys.argv[1:]
with open(source, "rb") as f:
    run = plistlib.load(f)
targets = (
    (target for config in run["TestConfigurations"] for target in config["TestTargets"])
    if "TestConfigurations" in run else
    (value for value in run.values() if isinstance(value, dict))
)
matched = 0
for target in targets:
    if target.get("BlueprintName") == "WearThisUITests":
        env = target.setdefault("EnvironmentVariables", {})
        env["WEARTHIS_CAPTURE_VISUALS"] = "1"
        if os.environ.get("WEARTHIS_VISUAL_XXXL") == "1":
            env["WEARTHIS_VISUAL_XXXL"] = "1"
        matched += 1
if not matched:
    raise SystemExit("WearThisUITests target not found")
with open(dest, "wb") as f:
    plistlib.dump(run, f)
PY

xcodebuild -xctestrun "$VISUAL" -destination "id=$QA_UDID" \
  -parallel-testing-enabled NO \
  -only-testing:WearThisUITests/EditorialVisualCaptureTests \
  -resultBundlePath "$WORK/EditorialVisual.xcresult" test-without-building

xcrun xcresulttool export attachments \
  --path "$WORK/EditorialVisual.xcresult" --output-path "$WORK/attachments"
```

Even if a route fails, export any successful attachments from the result bundle. Use `manifest.json` to map `exportedFileName` back to `suggestedHumanReadableName`: XCTest uses labels such as `01_today_light` and `12_packing_dark`. Compare each successful image to the matching approved `references/<name>.png`. Use a separate result bundle for an optional XXXL run and set `WEARTHIS_VISUAL_XXXL=1` when generating the opted-in plist; those attachments carry an `_axxxl` suffix.

## Scope of the evidence

- Each test launches a fresh app with a distinct DEBUG scratch wardrobe ID and a forced in-app appearance provided by the existing Smart Import QA hook. No production code is changed.
- Today, Wardrobe, Detail, Alternatives and Editor use the seven-item seasonal fixture, whose clothing metadata is real test data but whose garment photos are missing. Smart Import uses preexisting one-photo QA input (bundled fixture if present; otherwise the generated fallback).
- The original Plan and Packing routes capture their entry states. The additional result routes capture a generated Plan draft and a Packing preview with three of three days covered. They assert a visible result before taking the screenshots; no look or trip is committed. Style and Style Journal remain sparse, Optimizer depends on the fixture, and Purchase still captures the entry state. In the follow-up, the system photo picker opened, but simulator automation could not select the photo reliably enough to verify a Purchase result capture. This does not establish an import failure in the app.
- A failed route does not attach a screen with the target name. Absence of a screenshot is a coverage gap, not a match. Simulator status-bar appearance can differ from the forced in-app mode.
- This pass does not replace manual layout review, extra state captures, VoiceOver assessment, device testing, or product quality approval.
