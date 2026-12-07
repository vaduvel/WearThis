# Reproduce the optional FashionCLIP artifacts

Run on Apple Silicon with Xcode and Python 3.11 from the repository root. This development tool uses public pinned downloads with no API credential and verifies each file before loading. Keep the work directory outside the app target. The conversion script only loads the verified safetensors weights locally.

```sh
mkdir -p .build/validation/pfie/fashionclip
uv venv --python 3.11 .build/validation/pfie/fashionclip/venv
uv pip sync --python .build/validation/pfie/fashionclip/venv/bin/python \
  tools/pfie-model/requirements.lock

PFIE_DIR=.build/validation/pfie/fashionclip
"$PFIE_DIR/venv/bin/python" tools/pfie-model/convert.py \
  --checkpoint "$PFIE_DIR/checkpoint" --download --output "$PFIE_DIR/models" --int8
"$PFIE_DIR/venv/bin/python" tools/pfie-model/build_prototypes.py \
  --checkpoint "$PFIE_DIR/checkpoint" --output "$PFIE_DIR/models/FashionCLIP-prototypes.json"
xcrun swiftc -O WearThis/Fashion/FashionCLIPInput.swift tools/pfie-model/validate.swift \
  -o "$PFIE_DIR/validate-swift"
"$PFIE_DIR/venv/bin/python" tools/pfie-model/validate.py \
  --checkpoint "$PFIE_DIR/checkpoint" --model "$PFIE_DIR/models/FashionCLIP-int8.mlpackage" \
  --prototypes "$PFIE_DIR/models/FashionCLIP-prototypes.json" --runner "$PFIE_DIR/validate-swift" \
  --smoke --output "$PFIE_DIR/int8-smoke.json"
```

For a release evaluation use `--images` with at least 100 owned or approved sRGB images. Normalize orientation and cap the longest side at 1280 pixels when preparing inputs using the existing app photo path. Compare numeric parity on both formats, then calibrate subtype suggestions against independent labels. On the iPhone 17 Pro, measure startup, preprocessing plus warm inference, sustained memory during a 20-photo batch, and unload behavior. Record p95 and check the package size before enabling the model. The promotion review and permission to ship weights are separate from conversion. For a manually approved debug bundle the runtime expects the compiled `FashionCLIP.mlmodelc` and `FashionCLIP-prototypes.json`, with the same model version and preprocessing ID.

For the public diagnostic, run the commands below with `PFIE_DIR` set as above. The preparation tool selects distinct human-annotated validation images, crops annotated garments and preserves original authors, licensing URLs, crop coordinates and checksums in a local manifest. The model-side category measurement is diagnostic. The app always keeps the user's category.

```sh
PUBLIC_FIXTURES=.build/validation/pfie/v1_1/open-images
"$PFIE_DIR/venv/bin/python" tools/pfie-model/prepare_open_images.py \
  --output "$PUBLIC_FIXTURES" --per-label 9
"$PFIE_DIR/venv/bin/python" tools/pfie-model/validate.py \
  --checkpoint "$PFIE_DIR/checkpoint" --model "$PFIE_DIR/models/FashionCLIP-int8.mlpackage" \
  --prototypes "$PFIE_DIR/models/FashionCLIP-prototypes.json" --runner "$PFIE_DIR/validate-swift" \
  --images "$PUBLIC_FIXTURES/images" --labels "$PUBLIC_FIXTURES/manifest.json" \
  --output "$PFIE_DIR/int8-open-images.json"
```

The public crops are useful for parity and broad category checks. They do not measure format-specific phone performance or independently establish style, pattern and formality usefulness.

[License and measured smoke results](../../docs/pfie/MODEL_AND_LICENSES.md)

## Smart Import

The comparator uses the exact Swift classifier on the 114 public validation crops, reports broad and subtype precision, and runs five held-out folds for correction replay. It requires a generated fixture manifest and a compiled Core ML artifact.

```sh
SMART_IMPORT_MODELS=.build/smart-import/models
mkdir -p "$SMART_IMPORT_MODELS"
xcrun coremlcompiler compile "$PFIE_DIR/models/FashionCLIP-int8.mlpackage" "$SMART_IMPORT_MODELS"
tools/pfie-model/evaluate_smart_import.sh \
  "$SMART_IMPORT_MODELS/FashionCLIP-int8.mlmodelc" \
  "$PFIE_DIR/models/FashionCLIP-prototypes.json" "$PUBLIC_FIXTURES/manifest.json" \
  > .build/smart-import/evaluation.json
```

### Offline experimental ranking and paired input comparison

The evaluator still reports category-first and subtype-derived baselines. It now also reports
`experimentalHybrid`, a fixed 65% category cosine + 35% highest compatible subtype cosine blend.
It omits categories without both finite signals, breaks ties by label, uses the existing absolute
score/margin rule for abstention, and then ranks subtypes in the selected category. This is not a
calibrated probability, may favor categories with more subtype prototypes, and does not change any
production ranking or correction flag. The weights and thresholds were not fitted or validated on
representative household images.

To compare prepared input variants, run the evaluator separately on attributed manifests with the
same source sample IDs and gold labels. Each manifest can declare `input_variant` as `original`,
`foreground_isolated`, `center_crop`, or `annotated_crop`. Store the variant's actual image bytes in
its sibling `images/` directory and update each file's SHA-256. The evaluator does not create,
infer, or validate the claimed crop/segmentation. Compare only reports with the same
`labeledCohortSHA256` for paired analysis, and keep the raw `manifestSHA256` for each input.
Older manifests have `unspecified_legacy` provenance. Keep threshold selection and the final
holdout separate by garment/session (preferably by wardrobe) outside this baseline tool. Its current
minimum is 100 known labeled attributed images per manifest and its grouped correction replay
remains diagnostic. It does not evaluate out-of-domain rejection or collect private household labels.

Lightweight policy-only smoke (no model, Xcode project build, simulator, or GPU required):

```sh
SMOKE="$(mktemp -t wearthis-hybrid-smoke)"
xcrun swiftc -swift-version 6 tools/pfie-model/smart_import_hybrid.swift \
  tools/pfie-model/test_smart_import_hybrid.swift -o "$SMOKE"
"$SMOKE"
rm -f "$SMOKE"
```

### Reproducible local model-enabled QA copy

The repository standard build remains model-free. The local gate uses Python 3.11+ and the checked-in
[`smart_import_qa_lock.json`](smart_import_qa_lock.json), which locks the exact evaluated compiled INT8
resource tree (relative file names, byte counts and full SHA-256 values) and the prototype file. Links,
missing/mismatched resources, extra files/directories and an incompatible prototype vocabulary or vector
format are rejected. The checks run even with Python optimizations enabled. Compare a newly converted or
compiled artifact with this lock; Core ML compiler or conversion metadata changes can legitimately
produce different bytes. Treat that as a new artifact requiring parity, compatibility, license and
performance review, not a reason to bypass the gate or automatically regenerate its expected hashes.

Use the actual inputs from the local model evaluation. Build the `WearThis` scheme in Debug for the
hardware or simulator being tested. Then run:

```sh
MODEL="$SMART_IMPORT_MODELS/FashionCLIP-int8.mlmodelc"
PROTOTYPES="$PFIE_DIR/models/FashionCLIP-prototypes.json"
# Set DEBUG_APP and RELEASE_APP to separate WearThis products from Xcode.
python3 tools/pfie-model/prepare_smart_import_qa.py verify "$MODEL" "$PROTOTYPES"
python3 tools/pfie-model/prepare_smart_import_qa.py verify-clean-app "$RELEASE_APP"

mkdir -p .build/smart-import/device-qa
tools/pfie-model/stage_smart_import.sh \
  "$MODEL" "$PROTOTYPES" "$DEBUG_APP" ".build/smart-import/device-qa/WearThis-QA.app"
```

Staging requires a clean Debug product containing the QA launch entry point, a new output bundle,
and matching model bytes after copying. It never writes to the source product, overwrites an existing
QA copy, signs, or installs. Any inherited signature is stale after staging. For device testing, arrange
an approved development signature/provisioning profile and explicit installation authorization. Prefer
a separately provisioned QA bundle ID to avoid replacing someone's app or using their wardrobe data.
Keep Release and QA outputs separate. The optional fifth staging argument is a reviewed Open Images
`manifest.json`: the gate selects 20 attributed CC BY 2.0 fixture crops and checks their digests before
and after copying. That public diagnostic is not an independent usability or household holdout set.

In an authorized provisioned Debug build, launch with `-wearthis-qa-smart-import -wearthis-smart-import-model`
for the isolated wardrobe, staged fixture button when present, and local timings. Add `-wearthis-qa-import-one`
for one fixture. `-wearthis-qa-wardrobe=<UUID>` keeps the same isolated wardrobe across QA relaunches.
Debug metrics are under the local app container at `Documents/SmartImport-QA/metrics.txt`. Confirm an
actual uncached classification and do the manual-fallback check against the clean app. Run repeated
cold/warm single and 20/24-photo trials, including interruption, model unload and thermal/memory
sampling on each physical phone. Staging and byte verification are not device, quality or performance evidence.

Keep weights, compiled outputs, sign-in/signing material and test photos out of Git and distribution.
Local test authorization is separate from permission to redistribute; review the model and upstream
notices before any model-enabled release. [Smart Import report](../../docs/pfie/SMART_IMPORT_IMPLEMENTATION.md)
