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

For local verification, copy the built Debug app to an ignored directory and pass the copy to the staging tool. An optional fourth argument bundles up to 20 public test photos and their credits. The tool verifies the INT8 weight checksum and re-signs the modified copy with its original development identity or an ad-hoc signature for Simulator. The app expects an Apple Development profile for physical installation.

```sh
tools/pfie-model/stage_smart_import.sh \
  "$SMART_IMPORT_MODELS/FashionCLIP-int8.mlmodelc" \
  "$PFIE_DIR/models/FashionCLIP-prototypes.json" \
  ".build/smart-import/device/WearThis.app" "$PUBLIC_FIXTURES/manifest.json"
```

In a provisioned Debug build, launch with `-wearthis-qa-smart-import -wearthis-smart-import-model` for the isolated wardrobe, actual-photo fixture button and local timings. Add `-wearthis-qa-import-one` for one fixture. `-wearthis-qa-wardrobe=<UUID>` keeps the same isolated wardrobe across QA relaunches. Debug metrics are under the local app container at `Documents/SmartImport-QA/metrics.txt`. A standard build excludes the test entry point, fixtures, and model resources. [Smart Import report](../../docs/pfie/SMART_IMPORT_IMPLEMENTATION.md).
