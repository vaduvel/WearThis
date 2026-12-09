# WearThis Editorial V2: Smart Import P0

**Status:** Owner requirements recorded. The P0 flow described here is not yet validated on the physical iPhone 13 Pro. Reuse the approved Editorial 2027 design system. This is a review and confirmation redesign, not an AI model or segmentation change.

**Traceability:** [Master Feature Registry](../MASTER_FEATURE_REGISTRY.md) (`WT-WARD-02`, `WT-WARD-12`, `WT-IMP-01/02/04/09/10`, `WT-UX-01/02/05/08`); [earlier Smart Import P0](../PRIVATE_BETA_SMART_IMPORT_P0.md) describes the preceding editable draft, not this flow's acceptance.

## 1. Batch review overview

Give each photo one visible state. Keep states disjoint and counts consistent, including after relaunch.

| State | Meaning and row action |
| --- | --- |
| **Salvate** | Successfully committed. Show the persisted piece without a second Save or review action. |
| **Gata de adăugat** | No unresolved issue. Show the current values inline; the user may edit them or explicitly add the ready pieces. |
| **De verificat** | At least one real missing, uncertain or conflicting field. Show the actual row-level reason, not the same generic warning on every row. Do not silently include this piece in bulk Save. |
| **Eșuate** | Processing failed; report the real failure in concise language. Offer an applicable retry separately from review. A failed row is not a classification question or a saved piece. |

Keep one continuous two-column Editorial grid in selection order. Use **Adaugă** as the only primary action while pieces are ready; after they are saved and removed, switch to **Verifică cele X piese** if review remains. Count pieces, not individual questions. Use correct Romanian singular and plural copy. Hide the action when the count is zero. Keep the approved photo-card rhythm, consistent thumbnail aspect/fit and concise garment titles. Use short titles in the list without mutating persisted names; surface full content where the user needs it.

### Physical feedback correction (Beta 4)

Keep the original two-column, photo-first Editorial grid instead of replacing it with list rows. Add the ready pieces as the primary action; only switch to guided review when no ready pieces remain. An unresolved card can still open review directly. The navigation background is opaque so the section title does not show through it.

A usable proposed primary color or compatible subtype remains editable, but a close color/subtype ranking alone is not a mandatory review stop. Require attention for an unresolved category (including genuinely close category alternatives), a missing primary color with no user decision, or an unresolved duplicate. Do not silently drop a tentative subtype or replace a manually corrected value. Failed imports still have separate recovery. Existing draft photos, ranks and corrections survive the Beta update and the classification is not rerun.

## 2. Guided review

- Visit the pending pieces sequentially. For each piece, show the photo and ask only about fields genuinely uncertain, conflicting or missing. A field without valid choices for the selected category is not a required blank. Keep already-valid and manually confirmed fields intact; do not make high-confidence fields mandatory stops.
- Use direct choices for the relevant field. Put ranked, compatible alternatives first and allow a way to reach other valid options. Show color swatches with named labels and a visible selected state. Never present an option outside the current category's subtype taxonomy. If the category changes, recheck dependent subtype compatibility; preserve compatible manual choices and ask only about any resulting unresolved field.
- **Confirmă și adaugă** commits only the visible reviewed piece to the wardrobe and advances after the write succeeds. Leave other drafts in the same grid and never include them in this transaction. **Verific mai târziu** leaves the piece in its place and advances. Keep all other compatible attributes intact; do not silently infer new values during a focused correction. Access the complete editor through **Toate detaliile**.
- Bulk Add is an explicit action on eligible ready drafts only. Once a piece is saved, recognize its persisted identity and never save it twice. Keep questions, manual changes, skip/return state, ready/failed/saved counts and completed results across process restart. Reuse completed analysis for unchanged inputs; explicit recovery may retry only failed, cancelled or incomplete work. Never re-run analysis of a completed row merely to revisit it or redraw the UI.
- The final summary reflects actual outcomes, not attempted actions: saved, ready but unsaved, unresolved and failed. Preserve unresolved and failed work until the user resolves, retries or explicitly discards it.

## 3. Editorial and accessibility acceptance

Use the approved Editorial 2027 typography, semantic colors and reusable cards. Show complete screens in **Light and Dark**, including all four states, question/choice screens and completion. Maintain consistent image size/fit, readable short labels, and clear current position in the guided flow. Preserve top and bottom safe areas, including keyboard, the home indicator and larger text; a pinned action must never cover a row or hide the last selectable option. Swatches must also be distinguishable by labels and accessibility states, not by color alone. Verify enabled, disabled and selected states in both appearances.

## 4. Explicit non-goals

Retain **Marqo FashionSigLIP FP16 original + Marqo Semantic Color** with the existing recognition configuration and taxonomy. Keep the current segmentation pipeline and its behavior unchanged. No model research, retraining, thresholds tuned for this UX, asset replacement, or changes to color/segmentation algorithms. Existing original, QA and Lab apps and wardrobe data remain protected; use only the authorized isolated Beta.

## 5. Physical QA gate

Use **real garment photos on the physical iPhone 13 Pro**, in separate **4-, 12-, and 24-photo** batches on the exact signed Beta. Exercise actual Photos selection rather than substituting a synthetic fixture. For each size, record the candidate SHA/build, actual outcomes/counts, elapsed processing and the UI evidence; capture representative Light and Dark screenshots without publishing private photographs. Include clear and genuinely unresolved pieces. Exercise actual recoverable failures where available; if a natural failure cannot be reproduced, label separately any explicit failure-path verification and leave the physical gap open.

Verify actual row reasons; the correct review count/CTA; category-compatible choices and named swatches; only required questions; Confirm auto-advance; Skip and return; and a force quit/relaunch mid-review and after saving. Check that completed analysis is not repeated, already-saved IDs are not duplicated, and the final counts match unique persisted records plus unresolved/failed drafts. Verify ready-only saves, explicit recovery, protected data and action reachability in both appearances. A compile, simulator run, or prior Beta result cannot substitute for these physical checks.
