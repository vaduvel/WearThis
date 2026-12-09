# Neural Stylist v2: offline runtime research components

These files do not join the Xcode app target. Existing PFIE selection, image analysis, and storage remain unchanged. No model, original garment photos, or cached vectors are copied into the repo.

## Embedding identity and extraction

- Key on photo identity, exact prepared opaque JPEG SHA-256, optional accepted mask SHA-256, frozen encoder revision, and native preprocessor revision. A different crop/mask, input bytes, model, or transform cannot hit the same entry. Cache vectors are private local data; treat them accordingly.
- The cache accepts only finite normalized 768-float entries. Each vector stores a content digest. An invalid entry is a miss. New entries use an atomic rename; new cache folders and files are owner-only. An actor coalesces same-key misses in a process.
- The optional host extractor verifies the actual model tree and uses the existing provider's production preprocessor code, float32 dimensions and unit-normalized output. No download or substitute encoder. The harness compiles the original libjpeg-turbo bridge and preprocessor into a private temporary executable; supply an already authorized prepared JPEG and pinned model directory. Use identical libjpeg-turbo build settings for a bit-parity study.
- A future import work item would enqueue extraction after image and mask persistence; no recomputation belongs on the ranking path. Read with `lookup` and let unavailable vectors trigger healthy fallback for rank arms that require embeddings. Cache invalidation prevents stale reads but this prototype does not implement quotas, retention, or application data deletion wiring.

## Fixed-pool rank handoff

The Swift typed bridge consumes `RecommendationResult`, `RecommendationRequest`, and the same wardrobe/profile state used to run PFIE. It validates complete base or explicitly positioned layers using existing PFIE types, strict season/dress code, availability, locks, item pools/exclusions and excluded outfits. It never searches for new outfits and never mixes neural scores into the baseline score. It reorders inside explicit priority bands only (protection for baseline practicality, taste and rotation), and preserves ties in baseline order. No scorer call when feature flag is off, or when coherent input and sufficient pool are lacking. Missing required evidence for any candidate produces a full feasible baseline fallback. Upstream omissions and candidate recall are separate from neural ranking performance.

The typed bridge builds and runs against the repository's actual engine under the host-only flag `PFIE_EVALUATION`. The default bridge test uses mock utility to prove that it can reorder an actual emitted candidate pool. An optional Core ML checkpoint smoke feeds the real Swift metadata encoder and runs the exported overall utility on PFIE’s actual fixture candidates. It verifies all outputs are finite, no candidate is added, and requiring visual vectors causes fallback when none are supplied. This is a pipeline smoke, not style-quality evidence or an iPhone run. The caller must pass an evaluated scorer and explicit protection bands; neither is added to the app.

## Run on macOS

```sh
tools/neural-stylist-v2/runtime/run_runtime_tests.sh
tools/neural-stylist-v2/runtime/test_pfie_bridge.sh
tools/neural-stylist-v2/runtime/test_pfie_bridge.sh /path/experimental-NeuralStylistV2.mlmodelc
TURBOJPEG_PREFIX=/opt/homebrew/opt/jpeg-turbo \
  tools/neural-stylist-v2/runtime/run_runtime_tests.sh /path/MarqoFashionSigLIP-FP16.mlmodelc /path/approved-opaque.jpg
# Optionally append /path/prior-embeddings.ndjson to compare an exact-input-SHA archive vector.
```

The optional model and typed-bridge runs deny network I/O in their test processes. The non-model cache test uses synthetic vectors; the model smoke separately proves actual extraction and an exact persisted cache hit, not cross-device vector agreement or cold performance across a corpus.
