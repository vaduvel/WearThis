# Fashion Knowledge integration — personal release

## What runs

The explicit **Today → Compară variantele → Caută alternative stilizate** action executes the native local FKE recipe seed selection and PFIE’s existing outfit/refiner validation. This is a separate preview, not a second outfit engine or an automatic reranker. The normal list remains in its existing order. The specialized list deduplicates already shown and current outfits; it can return no result. Each result identifies its recipe source or a confirmed diagnostic resolution. Applying a card still requires a tap and only updates the current outfit selection; it does not mark the outfit worn or write wardrobe data.

Verified mutually compatible garment IDs and roles feed bounded selector lookups. The adapter can provide a taxonomy-authored exact legacy-subtype mapping for a verified type without replacing an explicit old subtype, or a conservative list of directly overlapping concept IDs. This adds no inferred fit, subtype from family alone, model suggestion, alias-by-name guess, or unverified construction. FKE still checks each selector's allowable role. Expert refiner permits verified rain endpoints and warmth to qualify an eligible layer for consideration without turning them into a wearer-comfort policy. No changes were made to recognition, photo handling, outfit ranking, or the user's vault.

## Package scope

The implementation uses only the six preexisting hashed, bundled assets from the inherited baseline. It does not import the older expert research archive as a substitute for the named consolidated `WearThis_PFIE_Fashion_Knowledge_v0.2_Expert_Intelligence_Timeless.zip`. The exact consolidated archive was independently found and verified for the next phase. Timeless and Signature Looks remain a separate phase; this path does not repurpose the existing classic recipe group as evidence of implementing either feature. See [runtime coverage](PFIE2_RUNTIME_COVERAGE.md) and [predicate audit](PFIE_VERIFIED_EVIDENCE_AUDIT.md).

## Proof limits

The preexisting palette matcher expects verified worn visible-area evidence. Actual cutout color fractions are not that evidence; we do not feed them as an approximation. Visual Weight and expanded Thermal Comfort are not claimed as live knowledge engines. The purpose of this phase is to make currently justified knowledge usable under a reversible, explicit action, not to certify a stylistically superior recommendation engine. Physical validation and blinded preference comparisons have not been done for this change.

## Measured result

An optimized native Swift replay with the bundled ontology and FKE resources, under OS-level network denial, ran the 80-garment/30-scenario historical corpus and the garment-disjoint 40-garment/17-scenario holdout. The actual guided API excluded the current and ordinary displayed candidates. It admitted 36 novel recipe options across 15 of 30 historical scenarios and 10 across 4 of 17 independent holdout scenarios, with zero hard constraint violations. No refiner edit met the stricter user-preview bar in either corpus. Ordinary candidates, ordering, scores, issue text and search operation counts remained identical for all 47 scenarios, including three expected negative controls. These results establish execution, distinct candidates and guardrails, not a visual preference win.

Native iPhone simulator unit suite: 10/10 passed; a controlled fixture proved actual exposure of a complete wardrobe-only recipe, both locked items preserved, no repeated recipe after showing it, pool/exclusion filtering, and no change to ordinary results. Its separate vocabulary test confirmed exact verified type mapping and abstention for suggestions or family-only type evidence.

Native simulator UI: the focused ACF2 run opened the real “Combinații” sheet, confirmed no guided result before the explicit tap, triggered the dedicated action, observed the completed result state, dismissed it and verified that Today still offered “Port ținuta”. This validates the routed opt-in and non-selection behavior; the controlled unit fixture and frozen replay establish positive recipe generation. The first UI run tapped during a transition and never opened the comparison sheet, so it was not counted; the rerun explicitly asserted the actual sheet before interacting. No physical iPhone test or deployment was performed in this phase.
