# Neural Stylist v2: Swift parity tools (research only)

The standalone Swift encoder reads the same versioned schema as Python. It does not import the application, read stored wardrobe state, or generate visual embeddings. It preserves item order and explicit states, encodes zero-filled missing values with independent known bits, and rejects duplicate item IDs, unsupported roles, and invalid evidence vectors. It never uses supervision fields. Fixture drawings and numerical values verify feature routing, not professional styling judgments.

Run the Swift invariant tests and same-schema numeric parity on macOS:

```sh
python3 tools/neural-stylist-v2/swift/test_encoder.py
PYTHON=/path/to/project/python tools/neural-stylist-v2/swift/verify_feature_parity.sh
PYTHON=/path/to/project/python tools/neural-stylist-v2/swift/verify_feature_parity.sh /local/golden_inputs.jsonl /local/swift_parity_receipt.json
```

The Python in the parity commands must provide NumPy. Cross-check an exported Core ML package against the PyTorch source execution on the same fixtures, using Swift-produced tensors:

```sh
S=tools/neural-stylist-v2/swift
swiftc -O "$S/NeuralStylistFeatureEncoder.swift" "$S/main.swift" -o /tmp/wt-features
/tmp/wt-features tools/neural-stylist-v2/feature_schema.json /local/parity_inputs.jsonl > /local/encoded_swift.jsonl
python3 "$S/pack_prediction_parity.py" /local/encoded_swift.jsonl /local/export/prediction_parity.json /local/CoreMLParity.json
swiftc -O -parse-as-library "$S/VerifyCoreML.swift" -o /tmp/wt-verify-coreml
/tmp/wt-verify-coreml /local/export/compiled/NeuralStylistV2.mlmodelc /local/CoreMLParity.json 500 0.0001 0.0001
```

Core ML warm latencies exclude featurization, model load and compilation and are measured on CPU, not on iPhone. RSS is the whole-process high-water mark, including fixture data; it is not incremental model memory. The compiled byte count includes every regular file in the model directory. Prediction parity measures deterministic agreement, not recommendation quality.
