# Fashion Refiner diagnostics — personal release

## Admission funnel

Each proposed edit is a bounded single unlocked substitution, optional removal, or eligible layer consideration. The refiner now counts: attempted, invalid, duplicate, newly triggering an existing diagnostic, insufficient quality, insufficient gain, and accepted before the result cap. Acceptance requires a fully valid candidate and either a sufficient existing PFIE gain or a known hit becoming an explicit no-hit with nonnegative personal rank gain, within quality thresholds. An uncertain or conflicting after-state cannot establish resolution.

The separate user-facing Compare preview is stricter: only accepted edits with a positively recorded resolution can be surfaced, and they must not be a current or already-shown result. Duplicate recipes and edits are removed. A quality improvement in scores does not by itself guarantee a better outfit, so no change was made to ordinary ranking or automatically saved outfits. Trace counts are local aggregates; no photo, garment ID, or outfit is logged.

## Why attempts can correctly produce no edit

- Occupied or locked roles, unavailable garments, seasonal/dress-code restrictions, repeat results, and incompatible roles are hard gates.
- Existing qualitative rules may reject a change that introduces a different known problem. Many critics must abstain because wearer reactions, intent, or pairwise fit are genuinely unavailable.
- The readiness quality floor and the relative quality/gain guard prevent forced acceptance.
- A zero figure is valid evidence of abstention under these constraints, not justification for adding rules or loosening thresholds.

## Measured replay of the previously reported gap

| Frozen cohort | Shadow recipe alternatives / scenarios | Refiner attempts | Below quality | Insufficient gain | Introduced new finding | Accepted in shadow | Exposed as confirmed refinements |
|---|---:|---:|---:|---:|---:|---:|---:|
| Historical 30 scenarios | 176 / 22 | 540 | 407 | 131 | 1 | 1 | 0 |
| Garment-disjoint holdout 17 scenarios | 74 / 11 | 195 | 137 | 58 | 0 | 0 | 0 |

All replays had zero invalid final outputs. Historical Critic outcomes: 351 no-hits, 1,087 unknown, two hits. Holdout: 147 no-hits, 525 unknown, zero hits. The only allowed styling action in these cohorts was A15 twice in the holdout. The owner-reported 74/11 recipes and zero accepted edits refer to that holdout; the historical single shadow admission is not a promoted user-facing improvement. The cohorts do not establish aesthetic or physical fitness; no thresholds were relaxed.
