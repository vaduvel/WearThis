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
