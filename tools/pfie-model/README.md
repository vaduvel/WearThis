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

[License and measured smoke results](../../docs/pfie/MODEL_AND_LICENSES.md)
