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

## Phase 2 physical runner

Follow the same signed-Lab constraints as Phase 1. Build with the three supplied source additions below; the two SAM engine files are already connected to the research-only app target. Do not copy model files into project assets.

```sh
WEARTHIS_PROBE_ROOT_SOURCE="$PWD/tools/nextgen-ai/StudioIntegrationHost.swift" \
WEARTHIS_PROBE_EXTRA_CONDITIONS=WEARTHIS_SAM_RESEARCH \
tools/nextgen-ai/build-ios-probe.sh "$SCRATCH_BUILD" "$TEAM" \
  "$PWD/tools/nextgen-ai/marqo/MarqoNativePreprocessor.swift" \
  "$PWD/tools/nextgen-ai/marqo/MarqoPhase2Probe.swift" \
  "$PWD/tools/nextgen-ai/sam/SAMGuidedPhysicalProbe.swift"
```

Generate and verify the 56 numerical references as stated in [the Marqo notes](marqo/MARQO_PHASE_2.md); stage their directory as `MarqoPhase2/` alongside the exact prototypes and one experimental Core ML variant. Stage the SAM triplet and private original-space sparse anchors in their own probe, not with all candidates. Use [the exact compiled-artifact manifest](phase2-compiled-manifests.json) to validate files; the logical package size is not the installed OS allocation. Run [the grouped launcher](run-ios-probe-group.sh) with individual class/method names to get fresh XCTest processes, per-case statuses, attachment manifests and guaranteed clean application replacement on ordinary exit. Inspect every result, including expected failed parity gates; a completed launcher alone is not a pass. Use [the Phase 2 collector](collect-phase2-results.py) against authorized scratch evidence to score the labelled development corpus and keep actual calibration/holdout separate.

The signed UI host requires `-wearthis-lab-adaptive-photo`, `-wearthis-lab-guided-refinement`, one approved fixture (`-wearthis-phase2-studio=WT005` or `WT021`), its checked `StudioFixture-WTxxx.jpg`, and a fresh UUID supplied by `-wearthis-phase2-fixture-id=`. Its actual Photo Studio sheet invokes the ordinary draft or saved-image apply method in an isolated wardrobe. Cleanup is opt-in by that exact UUID (`-wearthis-phase2-clean=`); never pass any other namespace. Do not distribute fixture bytes, outputs or the scratch bundle.

## AI Engine Finalization runner

The previous Phase 2 recipe is unchanged; do not rerun its accepted stress work. For a fresh Finalization development probe use an exact signed scratch Lab and stage no mixed INT8 package. Build the [pinned native archive](marqo/native/build-native-marqo.sh) first, outside the repository. Supply its include and library directories with `WEARTHIS_PROBE_SWIFT_INCLUDE` / `WEARTHIS_PROBE_LIBRARY_SEARCH` to `build-ios-probe.sh`; keep the upstream notices. Use `marqo/MarqoFinalizationPreprocessor.swift` + `marqo/MarqoFinalizationProbe.swift` **instead of**, not alongside, the older Phase 2 preprocessing/probe pair. They retain the same XCTest names for compatible scoring. The optional `FinalizationColorDeviceProbe.swift` source exercises five private sealed photos with SAM, only if locally staged. See the [Finalization report](../../docs/AI_ENGINE_FINALIZATION.md) for physical metrics, scope, handback and independent evaluation blockers.
