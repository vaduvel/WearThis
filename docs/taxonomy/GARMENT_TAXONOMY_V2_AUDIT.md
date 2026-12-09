# Garment Taxonomy 2.0: Phase A decision record

## Pinned baseline and rollback

- Remote main and HEAD: `7e575032a527b25aa1a4fa7d74718ab4f8bb1725`; remote Private Beta: `50ca9f823e31241e8160446fb8f2a312c83208d`. Read-only remote refs, no push.
- Local Private Beta: `cf50a66`; authorized experimental PFIE source `37cabfc`, docs checkpoint `020fc64`. Taxonomy work starts from that last checkpoint on a new branch. Lab, Original, existing Beta and main are not destinations for these source edits.
- Device Beta 11 reports an independent release blocker: after a partial bulk save, primary review opens an edit-mode sheet. Reproduced on physical iPhone 13 Pro with both a controlled lot and a real mixed lot; physical title **Editează piesa** confirms edit mode. Expected review title and the actual **Confirmă și adaugă** / **Verifică mai târziu** actions must both be asserted. Keep this release-gate fix separate from taxonomy changes.

## Source inventory

| Layer | Baseline fact | Compatibility requirement |
|---|---|---|
| Garment.swift | Eight visible import categories, older broad top/bottom/layer values still decodable, eleven named colors plus Other. | Preserve wire values and localized labels; do not reinterpret Other as a confident identity. |
| FashionDomain / attribute draft / fields | 42 subtype values; outerwear and knitwear both offer cardigan; shared old labels encode some fit or function, e.g. wide-leg trousers and heavy outerwear. | Canonical type, construction, silhouette, fit and contextual role must be distinct. Map precise identities only. |
| Marqo + Semantic Color | Candidate artifacts and embedding dimension independently pinned. Old categories and color authorities must remain usable without downloading assets. | Add a separately versioned checked vocabulary or abstain; never mutate validated defaults solely because labels exist. |
| Triple Intelligence | Advanced recognition, selective decisions and user-source protection already exist. | Accept contextual enrichment only on opt-in; normalized canonical labels, proven legacy compatibility and no overwrite of user values. |
| PFIE + Fashion Knowledge | Legacy recommendation ranking is active; expert diagnosis is a shadow report with zero score contribution. Unknown fields in whole-outfit fixtures often prevent diagnostics from applying. | Bridge only supported observations; don't conflate unavailable facts with incompatibility; leave rank promotion gated. |
| Timeless / Signature labels | No feature by these names exists in tracked app source or docs at the pinned local baseline. Existing taste, plan, optimizer, packing, and wear-history implementations do exist. | Preserve those implementations. Do not report nonexistent product features as validated or expand scope silently. |

## Ontology decisions

- Retain stable persisted wardrobe grouping for navigation and history; add canonical type/family IDs separate from display labels. Use original Romanian/English labels and aliases, not external taxonomies or dataset labels imported wholesale.
- Treat sleeve length, trouser cut, dress length, closure, neckline, shoe shape and fabric composition as separately applicable attributes. Do not guess body fit, fiber composition, warmth performance, or limitations from a photograph.
- Additive, idempotent legacy projection: no UUID, original/cutout image, wardrobe list, calendar reference, outfit relationship or user-confirmed attribute is replaced merely to fill a new field. Missing or ambiguous categories remain recoverable.
- Keep existing validated PFIE candidates whenever new role evidence is unknown. A canonical type can support contextual roles, but a feasibility claim requires evidence; uncertain private/specialized garments avoid default outfit selection. Linked references expose sets without dissolving the individual garments.
- Coverage is not image accuracy. Evaluate guided photography separately from legacy Vinted and hold out new locked ground truth from prompt and threshold design. Numeric results require actual provenance, eligibility, scope and measured run.

The [source registry](TAXONOMY_SOURCE_REGISTRY.json) records official professional references and which information was not imported. This is a private experimental branch, not permission to redistribute dataset material or activate new online inference.
