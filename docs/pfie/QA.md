# WearThis PFIE verification

## v1.1 run and artifact locations

The final local dark-mode run covers 69 Swift tests and four XCTest UI flows on iPhone 17 Pro Simulator, iOS 26.5. The test target covers the search regression, scoped dislike reasons, 10,000-event replay, compatibility and photo migration, all wardrobe tools, manual weather and canonical calendar writes. Large-text checks use the same simulator with `accessibility-medium` content size.

| Phase | Result bundle or local evidence |
|---|---|
| 0 audit | `P0-baseline.xcresult` and `P0-search-repro-suite.xcresult`. The latter contains the intentionally reproduced original failure. |
| 1 correctness | `P1-regression.xcresult` |
| 2 learning | `P2-learning.xcresult`, `P2-isolated-replay.xcresult` |
| 3 role and palette compatibility | `P3-regression.xcresult` |
| 4 model fallbacks and migration | `P4-model-regression.xcresult`, `int8-category-parity.json` |
| 5 wardrobe tools | `P5-tools-regression.xcresult`, including packing editor toggle and calendar review |
| 6 manual weather | `P6-manual-weather.xcresult` |
| 7 physical offline | `phone13/mobai-evidence.json` and signed installation evidence for build 5. Build 7 installation and launch are logged in `phone13/build7/`. |
| 8 release validation | `P8-release-candidate.xcresult`, `P8-accessibility-recheck.xcresult` and `P8-release-candidate-build.log`. The GitHub workflow is local and manually guarded for this private repository. |

[Acceptance matrix](ACCEPTANCE_MATRIX.md), [phone and simulator evidence](DEVICE_BENCHMARKS.md), [evaluation protocol](QUALITY_EVALUATION.md).

## Reproduce the build and automated tests

Run from the repository root with Xcode 27.2 and XcodeGen. Select a bootable iPhone simulator with iOS 26 or later. These commands use the iPhone 17 Pro simulator on iOS 26.5 from the recorded run. Use a fresh result bundle path for each execution.

```sh
xcodegen generate
xcodebuild -project WearThis.xcodeproj -scheme WearThis -showdestinations

PFIE_SIM=1441C02B-6800-43C8-B418-537091ECB2F5
PFIE_QA=.build/validation/pfie/v1_1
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

The XCTest UI target exercises an empty and populated wardrobe through the app's normal views with a new temporary directory for each launch. Debug launch arguments seed these fixtures through the real store. Release excludes the fixture branch. The generated simulator evidence and larger local build artifacts are ignored by Git. Original v1.0 evidence remains under `.build/validation/pfie/`, including `PFIE-final.xcresult`.

The workflow uses the GitHub-hosted Xcode 27 image and requires the `WEARTHIS_HOSTED_CI` repository variable before allocating a runner. The workflow was parsed locally and the equivalent Xcode commands were run on this Mac. Hosted execution remains unevaluated. [GitHub runner reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).

## Smoke test on an authorized iPhone

1. Install an approved build over an existing WearThis installation. Verify the count, thumbnails, schedule, confirmed wear history and the current saved outfit.
2. With two locally available photos, choose `Dulap → Adaugă haine → categorie → Sezoanele lotului`. Choose Vară and Toamnă together. In the review of the second image, set Toamnă and Iarnă. Save, relaunch and open each garment to verify the two combinations independently. Repeat with the camera, photos previously imported on the phone and one ambiguous image with a patterned background.
3. Use Airplane Mode with Wi-Fi off. Start from an exact planned day, then try a date with no plan. Check current season and switch to a different manual season or temperature. Anchor a bag or shoes, keep multiple pieces and regenerate. Confirm that locks remain. Open alternatives for the saved day and return to it.
4. Choose several dates in Plan and generate. Edit and save one date, check the other days, then publish. Set a temporary office reminder on the authorized test setup and verify that tapping it opens the correct date.
5. From Today, like a combination, reverse the vote, confirm wear once, and undo it. Open the profile and verify the evidence count, disabled personalization and reset. Confirm that ordinary wear history still works with personalization disabled.
6. In `Stilul tău` compare a potential purchase from Photos, close the preview, and verify that the wardrobe count is unchanged. Repeat and explicitly add it once. Check a bag limit that covers every day and a limit that leaves days uncovered. Review a clash with an existing date before confirming the free dates.
7. Repeat key Today, import, feedback and packing actions in dark mode, with larger text and VoiceOver. Check the switch state announcements, selected seasons, garment actions and confirmations.

The v1.1 physical iPhone 13 Pro covered the end-to-end offline paths described in the device report. The earlier simulator covered native photo selection and per-photo import overrides. The latest physical smoke used existing locally stored test photos. Camera capture, physical notification delivery, VoiceOver and sustained performance require dedicated follow-up runs. [Physical smoke](DEVICE_BENCHMARKS.md).

## Real quality evaluation

The local protocol compiles two real Swift engines alongside two reference strategies and scores anonymous, blinded ratings. The packet tools passed an end-to-end smoke on synthetic test inputs. Approval and reviewers are pending for the human trial. [Run the study](QUALITY_EVALUATION.md).
