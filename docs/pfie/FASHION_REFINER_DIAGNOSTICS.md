# Fashion Refiner diagnostics — personal release

## Admission funnel

Each proposed edit is a bounded single unlocked substitution, optional removal, or eligible layer consideration. The refiner now counts: attempted, invalid, duplicate, newly triggering an existing diagnostic, insufficient quality, insufficient gain, and accepted before the result cap. Acceptance requires a fully valid candidate and either a sufficient existing PFIE gain or a known hit becoming an explicit no-hit with nonnegative personal rank gain, within quality thresholds. An uncertain or conflicting after-state cannot establish resolution.

The separate user-facing Compare preview is stricter: only accepted edits with a positively recorded resolution can be surfaced, and they must not be a current or already-shown result. Duplicate recipes and edits are removed. A quality improvement in scores does not by itself guarantee a better outfit, so no change was made to ordinary ranking or automatically saved outfits. Trace counts are local aggregates; no photo, garment ID, or outfit is logged.

## Why attempts can correctly produce no edit

- Occupied or locked roles, unavailable garments, seasonal/dress-code restrictions, repeat results, and incompatible roles are hard gates.
- Existing qualitative rules may reject a change that introduces a different known problem. Many critics must abstain because wearer reactions, intent, or pairwise fit are genuinely unavailable.
- The readiness quality floor and the relative quality/gain guard prevent forced acceptance.
- A zero figure is valid evidence of abstention under these constraints, not justification for adding rules or loosening thresholds.
