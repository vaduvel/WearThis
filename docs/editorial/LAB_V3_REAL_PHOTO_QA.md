# WearThis Lab v3 — real-photo QA checkpoint

Base: e872b88dc01251d97a5b209abf7cc175d818c7fb (2027.3). The standard QA and production bundles remain on v2. No merge.

## Evidence and diagnosis

Owner-provided 16-page exploratory QA report: 27 images (14 hanger, 7 household, 6 difficult), independent visual reference before predictions, rights not confirmed, not representative. Mac: category 22 correct/5 abstentions for both; subtype v2 9 correct/5 wrong/8 abstentions, v3 16/0/6 out of 22 labeled; primary color 6/11/3 out of 20; secondary 17/4/1 out of 22. Device v2: 27 prepared, 22 saved/reopened, 24 mask outputs (not necessarily acceptable); median 222 ms, first 7.883 s. 20 complete outfits, seven distinct, WT021 used in 16 of 20. No native picker traversal or full app relaunch certified. Original QA hashes unchanged.

Observed cases: WT001/005/007/015 color becomes gray despite apparently usable masks; WT016–019 retain varying amounts of household background; WT021–023 have no mask. The source suppresses hue below OKLab chroma 0.045 and uses strict black/white lightness limits. Sampling pixels from the resized images embedded in the PDF supports the low-chroma hypothesis, not a calibrated original-image result. The specific cause of each missing footwear mask has not yet been measured. No report photographs, URLs or private data are committed.

## Source changes

- Debug Lab only: compile flag WEARTHIS_LAB AND exact bundle id ro.wearthis.ios.lab are required for v3. Normal Debug/QA/Release still use pinned prototype version 2. Lab default import provider is enabled. Same INT8 image encoder; expanded text prototypes only, not a new trained FashionCLIP model.
- Lab persistent wardrobe directory is isolated by color/pair experiment flags within the distinct app sandbox. Never copy or replace personal/QA data.
- Color candidate: optional low-chroma labeling for muted blue, beige, black, white; independent of v3 classification. Baseline remains unchanged. This is exploratory, especially under warm lighting. Does not change saved labels in existing QA/production.
- Pair candidate: optional review-only union of exactly two Vision instances when mask sanity passes. Original remains selected; no color proposals from the union. Two instances are not proof of two matching shoes. Does not solve no-mask or textured bedding failures.
- New synthetic regression test for baseline vs candidate labels and isolation.
- Separate staging script verifies the existing pinned INT8/v2 pair, candidate v3 metadata, vocabulary, normalized vectors, and independently recorded candidate SHA-256. It accepts only separate compiled Debug Lab identity and flags. No mutation of QA lock, no signing, no installation.

## Native execution (Dot only)

First finish the existing 2027.3 retest at e872b88. Fetch this branch in an isolated worktree. Run standard full unit/UI suite and unsigned Release without Lab flags. Record exact diagnostics.

Then build the distinct Lab app, using actual scratch paths and available Xcode/device signing configuration:
```sh
xcodebuild -project WearThis.xcodeproj -scheme WearThis -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$SCRATCH/lab-derived" \
  PRODUCT_BUNDLE_IDENTIFIER=ro.wearthis.ios.lab \
  INFOPLIST_KEY_CFBundleDisplayName='WearThis Lab' \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG WEARTHIS_LAB' \
  CODE_SIGNING_ALLOWED=NO build
```
Check the generated Info.plist and ensure the executable is an actual Lab compile, not a renamed QA app. Verify that the existing candidate was generated from the verified checkpoint and record its SHA-256 independently before staging. Use actual paths:
```sh
python3 tools/pfie-model/stage_lab_v3.py "$MODEL" "$BASELINE" "$CANDIDATE" \
  "$CANDIDATE_SHA256" "$CLEAN_LAB_APP" "$SCRATCH/WearThisLab.app"
```
Sign and install only the separate Lab bundle if existing authorized provisioning permits it. Do not uninstall or overwrite QA/personal apps, modify lock hashes, or download new models without permission. Report a blocker if signing for the new id is unavailable. Verify SHA-256 of all existing QA files before/after. Record exact candidate hash and active prototype version using actual inference, not mere presence of a JSON file.

### Paired experimental runs

Use the same 27 privately held photographs and established references. Do not redistribute photographs. Treat this lot as development evidence (not holdout). Standard v2 QA remains reference.
- Run A: Lab v3 no experimental arguments. Compare subtype/category and timings against v2 with baseline colors.
- Run B: launch Lab with -wearthis-lab-color-candidate. Separate wardrobe. Compare primary and secondary color per case; record actual RGB/OKLab and palette mass where available. Record true gray false positives/negatives and missing values.
- Run C: launch Lab with -wearthis-lab-paired-mask only. Separate wardrobe. Record Vision instance counts and outcomes for WT020–023 and other scenes. Confirm original stays selected and explicit selection required, no union palette inferred. If count is zero or not two, do not claim the pair policy fixes it.
- Run D optional combined flags only after independent A/B/C results.

Use real Photos picker on physical iPhone, with permission, in the Lab sandbox; select photos in batches of at most 24, inspect review, record actual automatic category/subtype/colors before corrections, save and fully relaunch. Capture Light/Dark review and garment details; distinguish manual confirmations and abstentions. Compare timings, memory, mask quality independently. Use the same photo set for comparisons; do not make further source changes or bypass safeguards. The user must approve permission/signing actions when needed.

### Remaining gates

The 27-image lot is now development data; any promotion to normal QA requires independently labeled new held-out photos. Compare exact accuracy/precision/coverage for all attributes, independently rate cutouts (retained background, lost garment pixels, hanger), investigate multi-instance/no-mask diagnostics, and validate human outfit preference with a more diverse wardrobe. Color candidate can still fail on pale textiles or confusing illumination. The new pair preview is not a segmentation model. No evidence yet of 95% quality. No personal learning changes in this checkpoint.

**Status: source published, native builds, unit/UI execution, signing, installation, comparative Lab experiments and holdout validation pending.**
