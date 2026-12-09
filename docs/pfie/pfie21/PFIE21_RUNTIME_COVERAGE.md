# PFIE 2.1: reachability vs verification

| Surface | Execution route with debug flag | Evidence |
|---|---|---|
| Daily Edit | `TodayView → WardrobeStore.recommender → OutfitRecommender` | Native simulator, private fixture + two focused UI cases |
| Style Builder | `OutfitEditor → OutfitRecommender` including placement-preserving intentional-layer evaluator | Unit coverage with locks, explicit placement; native comparison smoke |
| Outfit comparison | Standard request, baseline retained until explicit selection | Two native simulator UI cases, including deterministic offline-logic path with locked trousers |
| Timeless | `TimelessEngine → OutfitRecommender`; catalog identity and restrictions remain additional constraints | Reachable from code; no claim of dedicated PFIE 2.1 visual acceptance |
| Signature Looks | New generation via recommender; persisted or recurring looks remain undisturbed | Reachability verified; no claim that saved looks were rescored |
| Planner | Recommendation/calendar and explicit repair via existing recommender | Reachability; physical weekly acceptance outstanding |
| Smart Packing | Recommender proposal per day; packing selection remains separate | Reachability; multi-day style preference unverified |
| Favorites | Editor variations use recommender, archive unchanged | Editor reachability; favorite-variation device acceptance outstanding |
| Before You Buy | Existing baseline/hypothetical wardrobe evaluator calls selected runtime arm | Reachability; comparative calibration outstanding |

No change to the selected recognition engine, no external LLM in the ordinary recommendation path, no new UI or default enablement. Simulator system radios are not proof of device airplane-mode behavior. Validation evidence and outcomes are distinct from source reachability.
