# WearThis 1.0: local/remote reconciliation
Date: 9 December 2026. Target: personal release, not commercial clearance.

| Ref | Exact revision | Decision |
|---|---|---|
| Existing remote Private Beta | `50ca9f823e31241e8160446fb8f2a4124c83208d` | Historical base and ancestor; leave untouched. |
| Local Private Beta | `cf50a660e0258f05280822137ef2e52b85be90be` | Adds main-path missing-piece feedback and prior owner-approved multiple-piece arbitration behavior; included. |
| PFIE 2.0 starting point | `37cabfcad2d13d9ed5c58c384a8883a6e7798f78` | Located in local Git; already in the selected ancestry. |
| PFIE 2.0 replay | `020fc64a22eec70ce00e1760481ff049770183dc` | Already included. |
| Installed Beta 13 runtime identity (prior release report) | `523029299321efec80a31d8fdfb2fbc0c26498aa` | Smart Review and first-class taxonomy baseline. Preserve its signed rollback artifact outside Git. |
| Consolidation ancestor | `384c939a64c4d435de3f46e2a38f77797a0294c7` | Includes Beta 13, its later test-harness fixes and opt-in verified ontology experiment. Rollback ref `checkpoint/wearthis-beta13-reconciled`. |
| Later recognition research head | `1cc7d06ac2c0299d8f3ccaca19e3d82a6a81e757` | Only adds comparative experiment docs and tools relative to the selected ancestor, no app differences; preserve on existing branch, do not integrate/reopen. |
| Remote main | `7e575032a527b25aa1a4fa7d74718ab4f8bb1725` | Not modified or merged. |

New isolated branch: `codex/wearthis-1-0-personal-release`. Existing repository is private; push only sanitized source/docs for this branch. Existing Editorial 2027, Adaptive Photo Studio, and prior completion phase 1 are ancestors. Side branches for collections, intent and photo restoration have patch-equivalent commits in consolidated history; deliberately not merged wholesale.

## Worktree audit
- `codex/pfie-integration` has seven local edits: CI, FashionTaste, feedback views, OutfitEditor, corresponding unit/UI tests and the implementation report. Already reconciled through `0154a7f` and later Editorial changes. Four matching files are byte-identical; copying the remaining whole files from the older checkout would regress later accessibility and locking work. Worktree untouched.
- `codex/wearthis-taxonomy-v2` had a local Enhanced import diagnostic modification and an untracked knowledge audit. The diagnostic only affects the prior paused device experiment and does not become product code. Preserve both in place. The audit can be carried as documentation after checking that it contains no credentials, private paths or user data.
- The other accessible worktrees showed no tracked/untracked edits in the initial inventory. Stale prunable worktree pointers were not deleted. Full live `ls-remote --heads` was compared with local refs; stale experiments are not release inputs.
- The exact consolidated Timeless ZIP has not been located. The older v0.2 Expert ZIP is a different artifact and is not substituted or represented as a runtime feature.

## Reproducible staging
The 11 existing Beta asset files were copied from the verified local staging store into the new checkout's ignored staging directory, then verified with the committed SHA/size lock. No binary or credential is needed in Git. A new clone without the locally staged assets is expected to fail closed. Keep originals and the experimental expanded prototype bank separate; ordinary boot uses original Marqo FP16 and Semantic Color.

## Phase 1 baseline verification
- Exact checkpoint built and tested from detached `b52d1a8143b757146946e9d0aa831dc03840f103`, iPhone 13 Pro simulator, BetaDebug. Focused on the app's complete unit/host integration target, not UI-only acceptance: result summary 189 passed, 0 failed, 0 skipped. The exact Core ML smoke and 24-image hosted native Marqo batch both executed and passed.
- A comparison run with model files but no compiled native decode shim failed two hosted Marqo tests, as intended. The correct rerun reused the previous approved simulator shim byte-for-byte, checked its public header against the unchanged source and rechecked the 11 locked assets. The new source branch contains no compiled shim or model payload.
- Experimental feature changes following this checkpoint require their own tests. The device was not updated in Phase 1. The published baseline is on the isolated private branch; the remote main ref was verified unchanged.
