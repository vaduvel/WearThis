# Neural Stylist v2.0.1 | Executed repair, initial research benchmark

## What the original experiment did not do
W05's ranker consumed a 768-D garment embedding, 15 broad types, role, and coarse context. Style reasons were exported for people but were not model inputs, and there was only an overall ranking target. W06 did not repair that. This branch keeps separate tensors for typed item attributes, assigned roles, styling state, structured context and observable outfit-side evidence, in addition to the frozen vector. A single shared schema is hashed against the canonical WearThis assets. Explicit unknown and known-zero are separable. The training path reads only feature structures, never explanations, preferred outfit or scores.

## Verified data→loss→inference
- Twelve named fixture traces: every intervention changes the intended model input, produces a named output delta, and gives nonzero gradient back to changed inputs. Other output losses are masked. Changing a verdict/explanation does not change any feature tensor.
- Replayed **actual migrated training records** with the validation-selected hybrid. All twelve axes had a separate supervised target and a nonzero head gradient in a chosen train record. Counts: volume 10, thirds 3, waist 5, hemline 8, neckline 5, visual weight 14, footwear 30, layering 14, texture 5, color placement 21, focal point 14, styling actions 6. Some state-only labels are explicitly hypothetical. This is coverage and execution evidence, not proof the axes generalize or labels are professional judgments.
- Feature encoder Swift/Python parity: 13/13 golden records, 449,046 numbers, max absolute difference 2.15e−8 (threshold 1e−6). Tested missing values, multiple accessories, one-piece roles, duplicate IDs and invalid vectors. Outfit state has separate normalized inputs; the ranker is not told its answer.

## Actual training and test boundaries
The final run used 132 supervised rows (118 decisive overall), 60 garment crops from two synthetic wardrobe groups, 12 supervised records from a **previously used**, garment-disjoint development group (11 decisive), and 14 historical real-garment composites (10 decisive), never used to pick weights. No new independent held-out worn-outfit cohort was available. All 24 fitting runs executed: 4 arms × 2 seeds × 3 training sizes, early stopping on development BCE only. Metadata-only Academy 02 was migrated and isolated as diagnostic rather than mixed into training to inflate scale. Unverified W02 identity links were not promoted.

| Full-size arm (seed chosen by development BCE) | Development right / 11 | Development BCE | Historical right / 10 |
|---|---:|---:|---:|
| Metadata linear | 5 | 0.67097 | 3 |
| Metadata relational | 5 | 0.65293 | 4 |
| Marqo relational | 7 | 0.66718 | 3 |
| Hybrid relational | 8 | 0.62134 | 4 |

Historical = recycled photographs of actual pieces (some folded, later recombined), evaluated by a separate AI reviewer; no new final approval and no statistical claim. Do not select by the historical column. The old 1/10 and 2/10 runs used a different pipeline; no causal claim against those results. No new recommendation engine approved.

On the Mac, batch 16 CPU vs MPS: median forward 0.331 vs 8.543 ms, training step 3.158 vs 29.427 ms, 15 forward and six train steps per device; not a universal hardware comparison. Selected hybrid exported as Core ML. Native Swift/Core ML on CPU: 188,294-byte compiled artifact, 8/8 pair ranks and 208 scores, max absolute discrepancy 2.98e−7 (limit 1e−4); 500 warm predictions, p50 0.067 ms, p95 0.104 ms, process RSS peak 22,708,224 bytes. These timings start with already encoded tensors on the Mac; no iPhone or app performance is implied.

## Scope still open
No legitimate 100-pair fresh real-photo final assessment; no approval to use the model in WearThis. Fixed-pool runtime experiments are not an end-to-end recommendation-quality comparison. The Xcode target, production source, mobile datasets/Wardrobe, production model, selected engine, and Editorial 2027 were not modified by this branch. See the runtime proof for default-off behavior and exact scope. The 16 synthetic blind boards and 14 historical real-garment boards live separately on the Mac (private); as an investigation artefact, not a task for the owner to grade.

## Native fixed-pool proof (not a visual quality benchmark)
The host test compiled the repository's actual PFIE engine, v2 feature encoder and the selected Core ML checkpoint, denied network access, and scored 2/2 feasible PFIE-generated fixture candidates; the candidate set was identical. Missing required visual evidence returned the baseline. Default disabled, unavailable lock, exclusions and priority-band fallback were tested. The positive run supplied metadata fixture features only (22.366 ms total for encoding, both scores and guards on Mac CPU, a single run, not model load). This is not a visual reranking benchmark across the six requested arms and not an end-to-end app integration.
The separately executed pinned Marqo cache extraction returned an actual normalized 768-vector. The new cache actor read the exact same persisted vector. For one exact-input archived image, current-vs-archived cosine 0.999932 and max absolute delta 0.001376; that is numerical equivalence within the preset tolerances, not exact old/new encoder bit parity or cross-device validation.
