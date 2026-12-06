# WearThis PFIE verification

## Reproduce the build and automated tests

Run from the repository root with Xcode 27.2 and XcodeGen. Select a bootable iPhone simulator with iOS 26 or later. These commands use the iPhone 17 Pro simulator on iOS 26.5 from the recorded run. Use a fresh result bundle path for each execution.

```sh
xcodegen generate
xcodebuild -project WearThis.xcodeproj -scheme WearThis -showdestinations

PFIE_SIM=1441C02B-6800-43C8-B418-537091ECB2F5
PFIE_QA=.build/validation/pfie
mkdir -p "$PFIE_QA"
xcrun simctl bootstatus "$PFIE_SIM" -b
xcrun simctl ui "$PFIE_SIM" appearance dark
xcodebuild -project WearThis.xcodeproj -scheme WearThis -destination "id=$PFIE_SIM" \
  -parallel-testing-enabled NO -derivedDataPath .build/validation/import-history/DerivedData \
  -resultBundlePath "$PFIE_QA/PFIE-recheck.xcresult" CODE_SIGNING_ALLOWED=NO test
xcrun xcresulttool get test-results summary --path "$PFIE_QA/PFIE-recheck.xcresult"

xcodebuild -project WearThis.xcodeproj -scheme WearThis -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PFIE_QA/ReleaseDevice" \
  CODE_SIGNING_ALLOWED=NO build
du -sk "$PFIE_QA/ReleaseDevice/Build/Products/Release-iphoneos/WearThis.app"
```

P0–P3 used the same simulator and legacy test target. The phase results are `P0-baseline.xcresult`, `P1-core-2.xcresult`, `P2-taste.xcresult` and `P3-tools.xcresult`. The final run saved `PFIE-final.xcresult` and `PFIE-final.log` in the same folder. The XCTest UI target exercises an empty and populated wardrobe through the app’s normal views with a new temporary directory for each launch. Debug launch arguments seed these fixtures through the real store. Release excludes the fixture branch. The generated simulator evidence and larger local build artifacts are ignored by Git.

## Smoke test on an authorized iPhone

1. Install an approved build over an existing WearThis installation. Verify the count, thumbnails, schedule, confirmed wear history and the current saved outfit.
2. With two locally available photos, choose `Dulap → Adaugă haine → categorie → Sezoanele lotului`. Choose Vară and Toamnă together. In the review of the second image, set Toamnă and Iarnă. Save, relaunch and open each garment to verify the two combinations independently. Repeat with the camera, photos previously imported on the phone and one ambiguous image with a patterned background.
3. Use Airplane Mode with Wi-Fi off. Start from an exact planned day, then try a date with no plan. Check current season and switch to a different manual season or temperature. Anchor a bag or shoes, keep multiple pieces and regenerate. Confirm that locks remain. Open alternatives for the saved day and return to it.
4. Choose several dates in Plan and generate. Edit and save one date, check the other days, then publish. Set a temporary office reminder on the authorized test setup and verify that tapping it opens the correct date.
5. From Today, like a combination, reverse the vote, confirm wear once, and undo it. Open the profile and verify the evidence count, disabled personalization and reset. Confirm that ordinary wear history still works with personalization disabled.
6. In `Stilul tău` compare a potential purchase from Photos, close the preview, and verify that the wardrobe count is unchanged. Repeat and explicitly add it once. Check a bag limit that covers every day and a limit that leaves days uncovered. Review a clash with an existing date before confirming the free dates.
7. Repeat key Today, import, feedback and packing actions in dark mode, with larger text and VoiceOver. Check the switch state announcements, selected seasons, garment actions and confirmations.

The final simulator run used dark appearance. MobAI verified native photo selection, import of two photos with per-photo season overrides, the preserved office look, Style Evolution and purchase preview cancellation on a dedicated QA simulator. The device inventory showed iPhone 17 Pro simulators and a disconnected physical iPhone 13 Pro. Physical-device airplane mode, alert interaction, camera and sustained resource measurements were outside the completed run.

## Real quality evaluation

Collect consented or owned photos with independent category annotations for a minimum of 100 items. Use at least five distinct wardrobes, several occasions and dates, and at least 100 complete outfit ratings. Derive a candidate set satisfying the same hard eligibility rules. Compare rule ranking, seeded random eligible selection, and a simple color/formality ranking. Present unlabeled sets of three to the reviewers in counterbalanced order. For each rank record a binary response to whether the reviewer would wear it, a usefulness rating on a consistent 1–5 scale, any hard violations, a pseudonymous core set key and the measured latency. Join the variant identifiers to the ratings after review.

Use the columns `wardrobe,case,occasion,reviewer,variant,rank,accepted,hard_violations,usefulness,latency_ms,core_key`. The reducer aggregates cases observed in all three variants. Test for zero hard violations, +10 percentage points in top-three acceptance versus random, and the difference versus color/formality. Include the number of cases and wardrobes when interpreting results. For personalization, compare the same held-out choices using a chronological split and freeze both model variants before reviewing. Optional columns in a separate file are `quality_only_correct,personalized_correct` with a binary prediction match for each pair.

```sh
python3 tools/pfie-eval/score_reviews.py /path/to/anonymous-reviews.csv \
  --held-out /path/to/held-out-choices.csv
```

The reducer passed a synthetic ratings smoke. The evaluation with owned images, blind outfit ratings or real held-out user choices is **NOT RUN**.
