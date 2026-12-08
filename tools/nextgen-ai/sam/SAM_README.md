# SAM 2.1 Hiera Tiny / Apple Core ML research runner

The three Apple-published FP16 package revisions are frozen at [39ae0a8a83e5e6cd196e804bf7cccc5f8171f306](https://huggingface.co/apple/coreml-sam2.1-tiny/tree/39ae0a8a83e5e6cd196e804bf7cccc5f8171f306), marked Apache-2.0 on the [Apple model card](https://huggingface.co/apple/coreml-sam2.1-tiny); the [original SAM2 project license](https://github.com/facebookresearch/sam2/blob/main/LICENSE) is also Apache-2.0. No weights are committed. The initial fetch checked SHA-256 against every upstream LFS entry and the Git blob object IDs for the three smaller manifests. `SHA256SUMS` pins the SHA-256 of all nine files for reproducibility. The raw three packages contain **79,644,968 bytes**; the three compiled directories contained **79,707,212 bytes** on the iMac, excluding filesystem allocation overhead and not measuring installation size or RAM.

```sh
python3 fetch.py /tmp/wearthis-sam-models
mkdir -p /tmp/wearthis-sam-compiled
for package in /tmp/wearthis-sam-models/*.mlpackage; do
  xcrun coremlcompiler compile "$package" /tmp/wearthis-sam-compiled
done
xcrun swiftc -O WearThisSAM2Tiny.swift SAMSmoke.swift -o /tmp/wearthis-sam-smoke
/tmp/wearthis-sam-smoke /tmp/wearthis-sam-compiled
```

Local code uses the observed tiny triplet, equivalent full-frame 1024 × 1024 resize and top-left prompt mapping to the [model-linked reference](https://github.com/huggingface/sam2-studio/blob/0dd708d0162e8e0b8c1e447123465b4b027e8b12/SAM2-Demo/Common/SAM2.swift). Points and labels in the exported Tiny models are FP16; use labels 1 and 0, not FashionCLIP encodings. The prompt and decoder accepted 1, 2 and 3 points on macOS. The host checks cancellation before/after each model call, validates finite output and selects the largest of three model scores. The API does not expose a prior-mask input; repeated refinements reuse image embeddings and replay all current points. Logits are resized bilinearly before applying the 0 threshold in oriented original coordinates. This is a hard binary segmentation, not a transparency matte. Repeated prompt result matching is a determinism check, not a correctness benchmark.

The synthetic non-square iMac smoke asserts separate positive locations, negative exclusion, dual-point recovery, background exclusion, and unchanged replay. Example warm macOS CPU+GPU prompt 19.8 ms for three points (after first request of that arity); this is not iPhone performance. The iOS XCTest source type-checks against the arm64 iPhoneOS SDK; physical metrics must come from the separately signed scratch harness.

Stage the compiled triplet in the hosted test bundle resource root or its `SAM2TinyModels/` child. The device test requires the private `MatrixFixtures/` and expected `hashes.json` map; no photographs are in this source. Treat center-seed rows as runtime and mask-availability observations only, not garment labels. The seven disclosed manually seeded development comparisons are assisted rather than equivalent to automatic Vision; score only independent unprompted anchors, and exclude the 27 from independent holdout. Validate with new garment/session-disjoint masks, compare like-for-like E2E and phase timings separately, and collect sustained thermals and energy on the target separately before promotion. `.cpuAndGPU` explicitly requests no Neural Engine; this code does not infer operation-level placement or physical offline state.
