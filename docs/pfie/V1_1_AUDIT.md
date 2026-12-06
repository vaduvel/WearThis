# WearThis PFIE v1.1 independent audit

The original specification and the v1.1 brief were reviewed against audited commit `cafb6f77cbe0a7d0599ceabf3eba90fd046da6a7`. The only post-audit working changes were the physical iPhone Today editor fix and its UI regression. They were preserved in `b68bc8e` before the engine changes. No repository or ancestor AGENTS file applied. The branch is `codex/pfie-v1-1`.

The app is Swift 6, SwiftUI, minimum iOS 26, with no external app dependency. Xcode 27.2 built the generic unsigned Release app at 7,940 KiB. All 52 baseline tests passed on iPhone 17 Pro Simulator, iOS 26.5, including the Today hotfix. The baseline p95 values for 100 and 500 garments were 105 and 402 ms, and the 100-item packing p95 was 1,179 ms on the simulator. The concurrent Release build also ran on the host. See `.build/validation/pfie/v1_1/P0-baseline.xcresult`, `P0-baseline.log` and `P0-release.log`.

## Confirmed findings

| Area | Finding and evidence |
|---|---|
| Recommendation eligibility | `FashionSearch.rate` computed the minimum casual count before removing the current and shown sets. The new regression returned zero candidates with a valid casual alternative. The `P0-search-repro-suite.xcresult` run executed 11 tests with exactly this failure. |
| Search budget | Beam, base and optional expansions used one undivided counter. Large pools were truncated before calculating whether a small product could be enumerated. Previously shown results could take the only sampled combination and there was no recovery attempt. |
| Seasonality | Automatically inferred seasons filtered every unlocked item before scoring. A calendar date could hide an otherwise suitable outfit, even with manual weather available. |
| Feedback | Optional context and rejection reasons were absent from the log. Every dislike updated global and occasion scopes with every feature, including individual item IDs. |
| Learning | Each manifest load and taste edit replayed the full sorted log on the store actor. There were no checkpoints and no separate evidence for contextual-only feedback. |
| Outfit compatibility | The scorer used direct style overlap, formality coherence and color harmony. It had limited knowledge of role pairings, silhouette, material and complementary adjacent styles. |
| Calendar integrity | Calendar and wardrobe still share one manifest and an established notification path. Generation uses date-scoped snapshots. Explicit editor repair still needs to preserve existing conditions. |
| Photo enrichment | Revision checks cover photo replacements/deletion. Semantic results also depend on category, while existing profiles are indexed only by photo and schema version. The disabled provider cannot supply those results in the current app. |
| SwiftUI bindings | The Today crash was confirmed on physical iPhone 13 Pro. Packing day controls contain the same optional projection pattern when the override is cleared. |
| Dress code labels | The v1 engine enforced a hard office-casual preference even with an ordinary office context. Manual replacement was ranked against the context but did not check confirmed strict constraints. |
| Production gates | Only a physical iPhone 13 Pro was visible in MobAI. The physical offline anchor smoke ran on the prior build. No iPhone 17 Pro hardware, reviewed actual outfits, eligible weather capability or dataset release approval was observed. |

Garment identity, JPEG revisions, date keys, reminder schedule, app tabs, wardrobe tools and durable manifest remain in their current paths. [Integration map](INTEGRATION_MAP.md), [baseline implementation report](IMPLEMENTATION_REPORT.md), [model and license record](MODEL_AND_LICENSES.md), [QA](QA.md).
