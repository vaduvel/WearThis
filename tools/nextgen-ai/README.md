# WearThis Next Generation AI Lab

Scratch-only host for paired native comparisons. The build uses a different scheme copy and the existing development Lab identity; its app root is a label, not a wardrobe. Nothing under the shipped WearThis targets is edited. Do not use this runner on a phone without authorization and the exact installed clean Lab build available for immediate reinstatement.

1. Obtain the locked [FashionCLIP INT8](../pfie-model/smart_import_qa_lock.json), reviewed v2 and v3 prototype bytes, the private sealed 27 development originals, and the separate private label and sparse reference manifests. See the [benchmark report](../../docs/NEXT_GENERATION_AI_BENCHMARK_PHASE_1.md) for digests and evidence scope. Never commit originals, raw model weights, serialized garment tensors, or screenshots. A holdout needs newly consented, garment/session-disjoint photos.
2. Build the baseline host, optionally append the adapter sources. Set a private scratch path outside the repo and its development team (matching the signed prior Lab). The team, pairing, prior Lab and certificate are supplied by the device operator; do not rely on an arbitrary certificate.

   ```sh
   tools/nextgen-ai/build-ios-probe.sh "$SCRATCH_BUILD" "$TEAM" \
      "$PWD/tools/nextgen-ai/MarqoDeviceProbe.swift" \
      "$PWD/tools/nextgen-ai/sam/WearThisSAM2Tiny.swift" \
      "$PWD/tools/nextgen-ai/sam/SAMBenchmarkSupport.swift" \
      "$PWD/tools/nextgen-ai/sam/SAMDeviceBenchmarkTests.swift" \
      "$PWD/tools/nextgen-ai/AdaptiveDeviceProbe.swift" \
      "$PWD/tools/nextgen-ai/AdapterRecoveryDeviceProbe.swift" \
      "$PWD/tools/nextgen-ai/birefnet/BiRefNetLite.swift" \
      "$PWD/tools/nextgen-ai/birefnet/BiRefNetLiteBenchTests.swift"
   ```

3. Stage and verify the originals and both prototype files. To test a single candidate add only its model and associated JSON/tensors via repeated `--asset` options. Keep inputs private. The staged app is not a distributable product package.

   ```sh
   python3 tools/nextgen-ai/stage-ios-probe.py "$SCRATCH_BUILD/derived" "$STAGE" \
      "$MODEL_INT8" "$PROTOTYPES_V2" "$PROTOTYPES_V3" "$PRIVATE_PHOTOS" "$PRIVATE_SHA_MAP" \
      5d911678a3c05406776e9f3f042a2fac476552996e36a0d62f6beaa49a968c90
   tools/nextgen-ai/run-ios-probe.sh "$STAGE" "$AUTHORIZED_PHONE" "$EXACT_PRIOR_LAB" \
      "$SIGNED_IDENTITY" NextGenFashionVisionDeviceProbe \
      "$SCRATCH_BUILD/derived/Build/Products/Debug-iphoneos/WearThis.app"
   ```

4. Candidate setup: use [Marqo exact conversion and Pillow preprocessing](marqo/README.md), [SAM triplet and smoke](sam/SAM_README.md), and [BiRefNet Lite locked staging](birefnet/stage_birefnet_lite.py) independently. Marqo host tensors are staged as `MarqoTensors/` and verified against their own manifest and original SHA on the phone. The Adaptive priority stage needs `sparse-anchors.json`, with each fixture ID mapped to `{"fg": [[x,y],...], "bg": [[x,y],...]}`. Run one XCT test class or method at a time; each stage restores the prior signed Lab on exit. For BiRefNet, run `BiRefNetLiteBenchTests/testCPUOnlySmoke` before `testCPUOnlyMatrix`; stop for serious thermal state, high footprint or failed single-fixture smoke. Independently confirm the original, QA and Lab wardrobe manifests match before and after the entire run.
5. Export attachments with the runner. `score-baselines.py`, `collect-candidate-results.py` and `score-sparse-masks.py` accept private XCTest evidence and label manifests. No scripts fetch network inference or put images in a repository. The candidate artifact fetch scripts download only public model artifacts. Requested Core ML compute setting is not operation-level placement; package bytes are not OS installation allocation. Profile energy, sustained thermal, reference parity beyond synthetic inputs, and failure recovery separately before any product proposal.
