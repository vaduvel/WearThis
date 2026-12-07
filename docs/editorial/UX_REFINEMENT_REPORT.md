# WearThis Editorial 2027 — Premium UX refinement

Base for this refinement: 2f22374b21d64841fb9b083e7444ffc577b49130.
Target: chatgpt/editorial-2027 (draft PR #1). No merge.

## Source changes
- **Photo Studio**: common read-only presentation for committed and staged wardrobe photos, consistent inset and fit, adaptive presentation surface, loading and missing-photo states. ImageIO thumbnail decoding is serialized off the UI actor; cache cost/count limits are configured (32 MiB/100 images, not a hard resident-memory guarantee). Cached committed photos use the revision-specific URL and size; staged images are not cached. Clear the cache on memory warnings. No image bytes are changed by the renderer.
- **Smart Import UX**: hanger and flat-lay guidance, explicit original/cutout selection for staged photos, batch preparation progress, and a first-outfit completion action when reached from the Today starter flow. Same category review, user confirmation, batch capacity and persistence.
- **Effortless onboarding**: Today derives missing garment roles from available wardrobe pieces; direct import without a preliminary visit to Wardrobe; no fictitious completion percentage. A complete category set is not a guarantee of contextual recommendation success, so existing failure and retry behavior remains.
- **Outfit Canvas**: tap an unlocked garment to open the existing replacement picker; tap a locked garment to offer release; long press or VoiceOver action to keep/release. Existing adjustment grid, recommendation constraints, comparison and undo semantics remain.
- **Wardrobe exploration**: editorial two-column, compact three-column, list modes; presentation preference stored using AppStorage, with list fallback at accessibility sizes. Derived collections for season, available pieces, casual and formal; counts from actual wardrobe data. Existing search, category, wear and season filters combine with the collection and reset together.
- **Style Journal**: actual StyleObservation records and period comparison provide conditional insights. Sparse profile shows progress toward the existing five-positive-choice threshold; no invented style percentages.
- **Motion**: shared WearButton press feedback with Reduce Motion respected.
- **QA source**: added UI regression tests for direct starter import, canvas replacement, wardrobe display modes and combined collection/search/reset. Adjusted existing tests for changed content height; wardrobe layout tests attach screenshots when run.

## Boundaries and outstanding work
- The original preparation pipeline produces an ivory-background JPEG cutout. The renderer does not pretend an opaque JPEG is transparent and does not automatically recolor it. Existing photos are unchanged; staged original/cutout can be compared before choosing what to save. A persistent archive of both variants, manual crop, true transparent presentation and editing already committed photos require a coordinated storage/photo pipeline extension. Do not silently regenerate or delete existing photos.
- Derived collections are not user-created named collections or favorites. Those need explicit persistence, migration and interaction design.
- Direct canvas gestures use the existing replacement/lock pathways. Intent-based refinements (warmer, more formal, relaxed), swipe browsing and calendar UX improvements beyond the earlier editorial branch are not implemented in this refinement.
- Haptics, transitions beyond button press feedback and full visual polish remain pending.
- No changes to PFIE algorithms, FashionCLIP configuration, canonical garment models or WardrobeStore persistence. No paid services or dependencies.

## Validation
SOURCE IMPLEMENTED; BUILD NOT RUN; UI TESTS NOT RUN; SCREENSHOTS NOT CAPTURED; PHYSICAL DEVICE NOT RUN.
The GitHub connector cannot run Xcode or access the iPhone. The previous base-branch test report does not apply to these new commits. The draft PR must remain unmerged until actual builds, regression tests and visual QA pass.

### Review on Mac / iPhone
1. Fetch this branch in an isolated worktree. Preserve Codex's unpushed remediation work.
2. Build the existing WearThis scheme and execute the full test suite. Fix any compiler errors or new UI-test failures.
3. Capture Light/Dark reference states at normal and accessibility text sizes: Today empty/ready, direct canvas, Wardrobe all three modes, photo review original/cutout, garment detail, Plan, Style Journal sparse/populated and secondary tools.
4. Test real hanger/flat-lay photos on an iPhone, including missing images, replacement, cancellation, rapid scrolling, backgrounding and memory pressure; verify no change to committed source image bytes.
5. Check VoiceOver, Reduce Motion, contrast, native safe areas, scroll reachability and 44pt touch targets.
6. Measure first-outfit completion time, import confirmation time, swap taps, search success and memory/latency on representative real devices. Research targets are not measured results.
7. Reconcile with the latest Codex branch before merge. Do not enable FashionCLIP or resolve unrelated model and PFIE blockers by assumption.
