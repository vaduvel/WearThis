# WearThis PFIE v1 implementation report

Implemented and verified the offline integration in the existing application. The iPhone captures multiple seasons with each garment, filters suggestions by the local target date, and permits manual choices and locked pieces. The simulator tests cover the original flows alongside the new paths. FashionCLIP is evaluated separately and remains disabled in the app.

## Phase results and release size

| Phase | Result | Evidence |
|---|---|---|
| P0 Audit | PASS | Canonical identity and storage map, baseline Release build and 22 existing tests. [Integration map](INTEGRATION_MAP.md) |
| P1 Offline core | PASS | 30 tests at the phase gate. MobAI selected two batch seasons, applied an independent season pair to the second of two native Photos selections, and saved both. Today, editor and Plan use the same local scorer. |
| P2 Personal style | PASS | 35 tests at the phase gate. Explicit votes, confirmed wear, committed swaps, undo/replay and controls teach a real sparse logistic ranker. Style Evolution reports observed evidence. |
| P3 Wardrobe tools | PASS | 41 tests at the phase gate. The additional flows use owned garments, temporary purchase sessions, bounded packing and explicit conflict-aware calendar saves. |
| P4 Optional model | PASS for conversion and Mac smoke. Model release gate NOT RUN. | Pinned safetensors verified. Reproducible FP16 and INT8 packages, text prototypes and a Swift inference/parity runner. No iPhone 17 Pro hardware or 100 approved fixtures available for the completed run. |
| P4 Optional forecast | NOT RUN | No WeatherKit capability/entitlement or approved provider existed. Manual conditions remain available offline. |
| Final integration | PASS | **51 of 51** tests on the iPhone 17 Pro simulator with iOS 26.5 in dark appearance, including 48 Swift Testing cases and 3 XCTest UI cases. The unsigned generic iOS Release build succeeded. |

The on-disk unsigned app grew from **5,572 KiB** to **7,924 KiB** on the same host, an increase of **2,352 KiB (2.30 MiB)** with no bundled FashionCLIP assets. The compressed optional artifact occupies 88,305,422 bytes and is outside the app. Its eight-image Mac smoke measured 0.999478 median cosine and 8/8 subtype top-1 agreement against the PyTorch image encoder. See [model and licenses](MODEL_AND_LICENSES.md).

## Acceptance criteria

| ID | Status | Executed evidence and scope |
|---|---|---|
| A01 | PASS | Baseline import/edit/delete checks and photo retry/rollback; multiseason tests preserve JPEG bytes and IDs after reopening and editing. MobAI imported two photos with per-item overrides. |
| A02 | PASS | Populated old-format fixture preserves garment IDs, plan, exact chosen look and wear records. Reopening the re-encoded store produces the same data. MobAI opened the existing QA wardrobe through the upgrade. |
| A03 | NOT RUN | The simulator run produced complete outfits from locally stored pieces with absent model bundle, API key and network client. Physical Airplane Mode was not available. The QA simulator Settings did not expose an airplane toggle. |
| A04 | PASS | Empty UI and a missing-shoes fixture show actionable needs. Unknown stored category remains visible and receives a typed category issue if chosen as an anchor. |
| A05 | PASS | Covered separates, one-piece looks, layer and accessory slots. Every candidate passes canonical completeness and unique-ID validation. |
| A06 | PASS | Sold and unavailable options are excluded, with typed failures for unavailable or invalid locks. |
| A07 | PASS | Shoe, outerwear, mid-layer, accessories and dress locks retain their exact garment IDs. Recommending around an explicit out-of-season garment preserves it and explains the season. |
| A08 | PASS | Reversed input order produces the same scored candidates. Packing repeats deterministically on a fixed snapshot. |
| A09 | PASS | Known OKLab red and neutral vectors, hue wrap, transparent backgrounds and full opacity safeguards tested. Twenty synthetic opaque photos gave conservative fallback estimates. |
| A10 | PASS | Known warmth changes weather fit between hot and cold contexts. An incompatible strict dress-code lock is rejected and eligible looks still exist. |
| A11 | PASS | Missing metadata has neutral factors and low coverage. Unspecified weather produces no forecast or weather factor. |
| A12 | PASS | Results deduplicate core garment sets and label valid fallback matches below the quality floor. |
| A13 | PASS | Positive feedback raises preference and explicit negative feedback lowers it in the intended occasion fixture. Pairwise training also transfers to matching attributes of a new garment. |
| A14 | PASS | Repeated votes and wear actions after reopening persist once. Ordinary plan saves do not create wear or taste. Profile display does not create events. |
| A15 | PASS | Vote replacement, event revocation, weight replay, cap reallocation and reset produce verified results. Reset restores the .50 prior. |
| A16 | PASS | Moving or overwriting a future schedule does not rewrite a confirmed wear outfit. The date-scoped rotation test ignores wear on or after the target date. |
| A17 | PASS | Local midnight and DST fixtures, explicit packing calendar review and conflict-safe writes passed. No silent overwrite on retry. |
| A18 | PASS | A saved Today choice persists during alternative search. MobAI displayed the original office plan look after the upgrade. |
| A19 | PASS | Photo replacement and deletion reject obsolete enrichment and cannot resurrect a garment. |
| A20 | PASS | Sparse optimizer and profile state use recorded observations and no unsupported percentages. Known past observations enable recorded-wear labels. |
| A21 | PASS | Purchase preview cancellation kept the MobAI QA wardrobe at 17 pieces. The canonical save test adds the photo once, assigns a new UUID and writes no taste event. |
| A22 | PASS | Exact two-combination fixture produces two core sets and matching owned IDs. Real QA wardrobe preview reported a lower bound of nine combinations using six owned pieces. |
| A23 | PASS | Seven days covered with no more than eight pieces. An impossible three-piece case respected reuse limits, labeled remaining dates and matched an exhaustive tiny reference. |
| A24 | PASS | Calendar batch skips conflicts, reports actual simulated atomic-write failure and succeeds on retry. Further retry is idempotent. |
| A25 | PASS | Disabling personalization stops learning and uses the quality/rotation path. Confirmed wear and wardrobe usage still work. |
| A26 | PASS | Enabled provider with absent/corrupt resources fails softly. Failure injection for Vision keeps explicit color, warmth, pattern and seasons. |
| A27 | NOT RUN | Mac Swift/Core ML parity smoke passed on eight synthetic fixtures. Approved 100-image evaluation and physical iPhone 17 Pro inference, memory and quality gates remain pending. Optional model stays off. |
| A28 | NOT RUN | Physical performance and sustained backfill resource targets remain unverified. Simulator cancellation, candidate budgets, large wardrobes, seven-day packing and 20-photo backfill ran. Measurements below. |
| A29 | PASS | Source search found no new app transport, service URL or credential. The 36-second Mac `nettop` process sample reported no WearThis sockets during simulator preview navigation. This inspection covers the app process, with system Photos and OS traffic outside its scope. |
| A30 | PASS | Three native UI tests in dark appearance used the empty import path, multi-selection accessibility states and hit area, Today feedback and profile, and packing calendar review. MobAI additionally verified the native picker and wardrobe tools. A manual VoiceOver pass on hardware remains pending. |

## Simulator performance evidence

Timings are from the actual debug simulator run with synthetic local metadata and no neural model. The recommendation measurements exclude UI interaction and fixture construction.

| Scenario | Repetitions | p95 |
|---|---:|---:|
| Today, 100 garments | 12 | 83.5 ms |
| Style This Item, 100 garments | 12 | 87.9 ms |
| Today, 500 garments | 12 | 104.6 ms |
| Smart Packing, 100 garments and seven days | 8 | 863.7 ms |
| Local photo enrichment, 20 images | 20 | 5.8 ms |

The Vision path did not produce validated masks for the 20 schematic photos. The bounded plain-backdrop fallback produced 20 estimates. These photos exercise the fallback and not the throughput of Vision on real clothing. The simulator test samples RSS after each photo and observed no increase above its start sample. This sampling does not measure transient allocation peaks or device memory use. Simulator targets and logs do not establish device performance.

## Scope decisions and outstanding verification

- The existing store, category schema, photo selection, confirmation controls and notifications remain authoritative. See [architecture and deviations](ARCHITECTURE.md).
- `pfieEnabled` is on and the user may turn `personalizationEnabled` off. `fashionCLIPEnabled` and `weatherIntegrationEnabled` are off. FashionCLIP is a gated optional enrichment, with no automatic changes to user-entered attributes.
- No personal clothing images or reviewer choices were available for the required human evaluation. The blind-review protocol and scoring script are available, and the real-quality acceptance uplift and personalized held-out accuracy are **NOT RUN**. See [QA and reproduction](QA.md).
- Testing covered the simulator and an unsigned device build. Physical mode, camera and reminder interaction, model performance and a manual VoiceOver pass remain unverified.
