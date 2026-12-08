# WearThis product completion, Phase 1

Accepted planning baseline: `85ef292e6f30bf3d95e1631c384b537bd1964705`, with app source from `0c63cb940d693a520521aa4e1705ba482bc04439`. Results below distinguish the standard simulator suite, tested source/component and staged Lab-only test harness. They are not a signed standard release or independent review of model quality. No experiment was enabled and there is no replacement of the existing Vision or FashionCLIP pipeline.

## Evidence added in this cycle

- The carried PR #4 regression exercises the separate Today scroll and sticky-wear regions, opens/stops comparison with locked trousers, uses the stable chosen-alternative identifier, checks no implicit wear record, and reaches Wardrobe using the prior asserted visibility rules. See the [reconciliation inventory](BRANCH_RECONCILIATION_REPORT.md) for all three patch pairs.
- Data integrity: a populated fixture now exercises ready-batch transactional rollback after a missing second image, checking every existing file byte-for-byte, stable wear and plan data, and idempotent retry. Legacy dated-wear migration now tests the real file-backed store, two loads and the unchanged original and source photo revision.
- The batch-cap fixture attempts 25 distinct photos, processes at most 24, saves 23 good images, retries the one simulated failed input once, and checks all 24 unique IDs after relaunch. A test of stored failure recovery is not a physical 24-photo throughput measurement.
- Native refined NEW item: on physical iPhone 13 Pro an isolated, model-free Lab scratch host opened the actual Photo Studio component directly with one approved fixture, applied a Vision candidate, saved via the real batch/store, and reopened after process termination. The fixture's unchanged delivered SHA-256, canonical original, RGBA PNG and thumbnail, and selected derivative were checked. The scratch host is not distributed, does not turn on the Adaptive launch flag, and exposes only isolated test data.
- Gesture investigation: with pair selection active, a swipe starting on the image moved the image and its one marker upward 360 screenshot pixels. Marker area stayed exactly 708 pixels, no second marker was created and no inference/failure message appeared in this attempt. That does not prove the old post-Undo sequence is impossible. Do not claim a fix from a non-reproduction.
- The [next-generation AI research registry](NEXT_GENERATION_AI_RESEARCH.md) contains nine research-only candidates; no candidate was acquired or tested.

## Release gates and observed results, 8 December 2026

| Tier | Result | Scope |
|---|---|---|
| Standard scheme, iPhone 17 Pro simulator, iOS 26.5 | **132 passed, 0 failed, 28 skipped** | 115 baseline units plus 17 enabled UI tests. The 28 opt-in editorial screenshot tests were not run. |
| Standard unit target after adding Phase 1 tests | **118 passed, 0 failed** | All unit tests including the three additions above. |
| Standard generic iOS Release | **Build succeeded** | Unsigned compile, standard bundle identity, no compiled model added. Not installed. |
| Physical iPhone 13 Pro, iOS 27.2.1, isolated Lab harness | **New refined garment saved/reopened; populated workflows exercised** | Actual component and store using isolated approved/synthetic inputs; not a standard distribution build or a fresh model/cutout benchmark. |

### PR #4 and populated Today

Three changes were carried forward without a new port: separate Today scroll and sticky wear layout and its empty Wardrobe route; the stable `today-choose-alternative` identifier; and the locked-trousers/no-wear regression. `testComparisonWithLockedTrousersCannotRecordWear` passed (31.624 s), including full visible hit frames, comparison dismissal, candidate choice, retained lock, and no wear history. `testEmptyWardrobeAndAccessibleMultiseasonImport` also passed (21.620 s). Physical populated Today also dismissed comparison, reopened it and selected an alternative while retaining the trousers lock and showing no wear record. It changed Office → Shopping → Event → Office, opened a nonempty replacement sheet, and selected a different shoe while retaining one locked piece.

### Import and permissions

Single manual correction/save in Light appearance, mixed-batch bulk selection and Dark appearance, and accessible Category/Save at XXXL all passed in the standard simulator suite. The 25-input unit fixture is a capacity and recovery check, not a sensor or operating-system Photos test. On iPhone, the actual system Camera preview opened and the native Photos picker displayed private access (only selected items). No new OS permission grant/denial was forced; user decisions and the Photos library were not modified. No physical asset was selected from that library in this run because an approved fixture was not identified in the displayed gallery. Fresh Camera capture, native Photos selection/confirmation and physical 24-image processing remain open.

### Device and promotion safeguards

Only Lab was temporarily restaged. Guarded teardown removed the isolated test namespace, then the prior signed Adaptive Lab build 3 was restored. Original and QA were neither launched nor replaced. Read-only pre/post manifests matched for all 85 existing wardrobe files (13 Original, 61 QA, 11 Lab), including directory entries. Camera's read-only authorization state was authorized; the test did not change it. No model or experimental flag was enabled, no runtime source changed, and no experimental build was promoted.

**Next validation:** repeat the exact paired-selection → preview → Undo → swipe sequence with a suitable approved fixture and assistive settings; repeat native Photos selection and Camera capture/permissions with approved fixtures; validate physical 24-image performance, signed upgrade/downgrade and interruption recovery, and representative physical field trials. Track every closure against the registry and backlog. The present evidence does not establish release readiness.
