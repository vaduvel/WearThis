# WearThis Unified Outfit Intelligence

`WearThis Unified` runs the experimental stylist in `UnifiedDebug`. The app uses `ro.wearthis.ios.unified`, its own wardrobe directory and its own Marqo cache. Launch it alongside the installed Beta. The existing Beta scheme and store keep their original bundle ID. The development build starts with an empty wardrobe and accepts photos through the existing import flow.

The planner derives dress and separates structures from the available wardrobe, required items, requested layers and exposure. The existing visual and hybrid PR #12 heads retrieve complementary items while building partial outfits. Each scan considers all eligible items for its role. The heads propose combinations independently. The final decision ranks contextual and functional evidence before aesthetic evidence and uses Fashion Academy diagnostics to try replacements, additions and removals. Unknown protection, warmth, comfort and layer fit stay visible as uncertainty. The system proposes only documented, applicable wear actions.

## Reproduction

Stage the pinned Marqo assets and native library using `tools/beta`. Run `export_heads.py` with the directory containing the existing validation-selected `visual-23.pt` and `hybrid-23.pt`, targeting `.build/unified`. The export records the source checkpoint hashes and ships a checksum for the Swift loader. No optimizer or training data is used. Xcode provides the `WearThis Unified` scheme for the independent app.

Build the Mac host with `tools/outfit-g06/build.sh` and point `benchmark.py` at the private probe and its existing Marqo shards. The host calls the same Swift `UnifiedStylist` used on iOS. The legacy contextual G06 branch uses the original Python G06 search and its native scoring projection. The additional context-only Unified arm isolates removal of the frozen retrieval lanes. The common ceiling charges one admissible successor considered and one complete candidate evaluated. Beam setup, quality checks and inference can incur different compute costs per operation. The comparison records actual use of the ceiling.

`prepare_probe.py`, `qwen_reference.py` and `collages.py` operate on local-only photos and data. The Qwen reference generates its own proposals from the photos and a catalog. It never scores the approaches or supplies replacements. The collage script shows final choices and sampled alternatives for both engines. The samples cannot establish the best outfit in a full pool. The review key is stored outside the collage folder.

## Final selection and local assets

Unified keeps full-precision values and orders missing evidence explicitly. Thermal review reconciles confirmed wardrobe values with verified ontology attributes. It reports uncertainty when the range of possible warmth spans both adequate and inadequate values. Rain protection, foot and body coverage, and ventilation are separate evidence. A category label or fabric name does not assert an insulation rating or waterproofness.

Calendar, repair, replacements, purchase, packing, and guided previews reuse the Unified engine or its evaluator. Synchronous requests read validated local embedding records. Asynchronous recommendations can also prepare missing records through the existing encoder. This preserves a contextual path for wardrobes with partial photo coverage.

For the private release build, stage the reviewed `.build/fashion-academy/FashionAcademy.json` from the existing Fashion Academy integration. Both the iOS build and replay host pick up the same file. The packaged rules and actions remain separate from the raw lessons, photos and training sets. In Unified debug logs, `academyRecipes` reports how many recipes the validated bundle exposes.
