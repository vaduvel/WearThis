# WearThis branch reconciliation audit

Snapshot: 2026-12-08 UTC. Candidate source: [`0c63cb940d693a520521aa4e1705ba482bc04439`](https://github.com/vaduvel/WearThis/commit/0c63cb940d693a520521aa4e1705ba482bc04439), the verified head of private `vaduvel/WearThis` branch `codex/wearthis-adaptive-photo-studio`. Physically validated prior Lab reference: `336ed41d78fcbddf9442c116f572ac7fe2f835bb`; Adaptive is precisely two subsequent commits (opt-in Studio, then coordinate alignment). They are not equivalent app revisions. Both reference histories are retained. The audit is planning only: no rebase, merge, cherry-pick, flag change, or device/data mutation was performed for this report.

## Conclusion

**Use the pinned Adaptive commit as the consolidation source after the owner accepts the Adaptive checkpoint; do not merge any existing PR into it just to make GitHub show a green ancestry indicator.** PRs #1, #2, #3, #5 and #6 heads are direct ancestors. PR #4 is commit-divergent but all three right-only patches are already carried forward. The committed local-only implementation branches and visual harness are also patch-equivalent to carried commits. Main is a deliberately older source base, not the integration candidate; it remains untouched. GitHub reported that main is not branch-protected at audit time, which is not approval to modify it.

## Remote branch inventory

Counts are `git rev-list --left-right --count <candidate>...<ref>` (candidate-only / other-only commit IDs, **not** feature counts). The authenticated live remote advertised 11 personal repo branch heads and six PR head refs; reported SHAs matched the local objects inspected. No advertised remote tags were returned.

| Remote branch | Head | Candidate-only / other-only | Relationship and treatment |
|---|---|---:|---|
| `main` | `cafb6f7` | 123 / 0 | Direct ancestor; leave unchanged. |
| `codex/pfie-v1-1` | `0015a50` | 113 / 0 | Direct ancestor; PFIE v1.1 audit, feedback/evaluation/CI history. |
| `codex/smart-import` | `624d977` | 112 / 0 | Direct ancestor; offline Smart Import and garment correction learning. |
| `chatgpt/editorial-2027` | `5012dba` | 77 / 0 | Direct ancestor through Editorial integration. |
| `codex/wearthis-2027-integration` | `afc108f` | 58 / 0 | Direct ancestor; integrated Editorial, PFIE feedback and visual routes. |
| `chatgpt/product-refinement` | `e403d7b` | 47 / 0 | Direct ancestor; first quality refinement. |
| `chatgpt/contextual-ux-refinement` | `b8700cc` | 41 / 3 | Six PR commits shared by ancestry and all three later patches carried by different IDs. |
| `chatgpt/fashion-intelligence-2027-3` | `e872b88` | 12 / 0 | Direct ancestor; taxonomy, photo diagnostics and import target fixes. |
| `chatgpt/wearthis-lab-v3` | `5046372` | 4 / 0 | Direct ancestor; distinct, experimental v3 Lab. |
| `codex/wearthis-lab-stability-color` | `336ed41` | 2 / 0 | Direct ancestor; native selector fixes and separated-color experiment, older physical checkpoint. |
| `codex/wearthis-adaptive-photo-studio` | `0c63cb9` | 0 / 0 | Verified live source of the audit; do not modify it as part of this audit. |

## All visible PRs

GitHub listed six PRs, all open, with no merge SHA. The base column is the historical comparison chain; none is based on main directly. In particular, PR #4 remains open and is equivalent by patches, not by using its head as an ancestor.

| PR | GitHub base ← head | Commits / changed files | Candidate disposition |
|---|---|---:|---|
| [#1 Editorial redesign](https://github.com/vaduvel/WearThis/pull/1) | `codex/smart-import` ← `chatgpt/editorial-2027` | 35 / 14 | `5012dba` ancestor; keep native acceptance gaps, not a second UI port. |
| [#2 Native Editorial integration](https://github.com/vaduvel/WearThis/pull/2) | `codex/smart-import` ← `codex/wearthis-2027-integration` | 54 / 42 | `afc108f` ancestor and already includes #1; no duplicate merge. |
| [#3 First quality refinement](https://github.com/vaduvel/WearThis/pull/3) | `codex/wearthis-2027-integration` ← `chatgpt/product-refinement` | 11 / 9 | `e403d7b` ancestor; preserve candidate qualification and UX acceptance. |
| [#4 Contextual native UX](https://github.com/vaduvel/WearThis/pull/4) | `chatgpt/product-refinement` ← `chatgpt/contextual-ux-refinement` | 9 / 6 | `b8700cc` diverged; precise patch mapping below. |
| [#5 Garment/photo intelligence](https://github.com/vaduvel/WearThis/pull/5) | `chatgpt/contextual-ux-refinement` ← `chatgpt/fashion-intelligence-2027-3` | 29 / 21 | `e872b88` ancestor; delta can reflect divergent IDs in its GitHub base. Do not copy the apparent #4 duplicates. |
| [#6 Isolated Lab v3](https://github.com/vaduvel/WearThis/pull/6) | `chatgpt/fashion-intelligence-2027-3` ← `chatgpt/wearthis-lab-v3` | 8 / 8 | `5046372` ancestor; staged diagnostics do not imply release enablement. |

## PR #4: exact three divergent commits

Merge-base is `e513ab6d17de2282e2963d36986e1fda9f32c6c4`. Its first six PR commits are common ancestry (`be3fc02`, `7f8c468`, `6d9237e`, `ee5d588`, `7012b47`, `e513ab6`). The following three pairs match independent `git patch-id --stable` values.

| PR head-side SHA | Carried ancestor SHA | Stable patch ID | Verified meaning |
|---|---|---|---|
| `01f20d5a56816bbb8734711b9f5c08fb5df4ff91` | `fbb2a4a76eacbe1f4d5b1fbf4ba29ee520b6ae0b` | `108f44c2dcc5eacc5edc83a1bfa94a798a675f68` | Today scroll and wear controls occupy separate layout regions; comparison is surfaced; empty and incomplete states route to Wardrobe. |
| `3461bb265b9cea5131f10b15bdf0db819c43c8b8` | `c2e1d060b44c91042e1e7a9ad18a649654216cf4` | `89f556422eba3d6f18f81d8fc3d29aa72b04521b` | Stable `today-choose-alternative` navigation/test identifier retained. |
| `b8700cca8e362da8f86dd76f647bdf6fb160d1b0` | `f92c233864bcd4ada596a56ad30df898eda55710` | `99c37bdb60b62569716cb55e61d68f1490d742bf` | Regression covers locked-trouser comparison exit and selection without wear, checks targets fully visible above wear and tab bars, verifies empty wear history, and strengthens empty-state Wardrobe navigation. |

Candidate still contains `today-scroll`, `today-choose-alternative` and both `today-open-wardrobe` routes in `WearThis/TodayView.swift`, plus `testComparisonWithLockedTrousersCannotRecordWear` and the visibility helper in `WearThisUITests/FashionFlowTests.swift`. The diff from carried `f92c233` to candidate in those two files changes occasion selection from a menu to a native single-choice sheet and extends corresponding assertions; it does not remove the PR #4 protections. The original source doc's native acceptance caveat cannot be closed by patch equality. Run the exact regression test and a physical native comparison with locked trousers in the final consolidated candidate.

## Local history and duplicate-port hazards

Read-only local ref/worktree inventory found the following named branches not represented by separate live remote heads. Local copies of remote-named branches point at the same SHAs. The audit-only branch started at the same candidate SHA; detached accessible worktrees resolved to ancestors or the PR #4 patch-equivalent head. No stash entries existed at inspection. Some unrelated historical clones or deleted refs may not be discoverable.

| Local-only ref | Right-only commits | Patch-equivalent carried copies | Decision |
|---|---|---|---|
| `codex/editorial-2027` | None (`0015a50`) | Same SHA as the published PFIE tip. | Branch label does not represent a second Editorial implementation. |
| `codex/pfie-integration` | None (`624d977`) | Ref equals Smart Import. Its live worktree has seven unstaged files; review below. | Do not stash, overwrite or silently incorporate. |
| `codex/wearthis-collections` | `6945bff`, `7e9dd61` | `1f12126`, `0397f12` | Personal collections/Favorites and layout haptics already carried. |
| `codex/wearthis-dot-intent` | `5b55629` | `69c362a` | Outfit intent/quick locks already carried. |
| `codex/wearthis-dot-photo` | `b3d89d5`, `e6061b6` | `86f374c`, `7b61460` | Non-destructive Photo Studio and original fallback already carried. |
| `codex/wearthis-model-qa` | `9d1906f`, `db49c2c` | `811ad7f`, `4849c26` | Reproducible staging and hybrid comparison already carried. Do not treat offline hybrid as shipped. |
| `dot/visual-xctest-harness` | `adcf826` | `832babc` | Opt-in capture routes already carried and later expanded; do not restore an outdated visual harness. |
| `codex/wearthis-product-completion-audit` | None when created | Same Adaptive starting SHA. | Documentation-only output branch, not an app consolidation. |

### Dirty PFIE worktree

`git status` showed seven tracked unstaged paths in the older `codex/pfie-integration` worktree. Four live file blobs match the candidate exactly: the PFIE workflow, `FashionTaste.swift`, `FashionTasteTests.swift`, and the v1.1 report. The live `FashionTasteViews.swift`, `OutfitEditor.swift`, and `FashionFlowTests.swift` differ from the candidate because its newer Editorial/Today surfaces are not part of that older checkout. `0154a7f` records the integration of local feedback fixes; the candidate still has contextual-event migration, separate preference/rejection behavior, and corresponding unit and UI regression test names. A wholesale copy of the dirty files would risk reintroducing older navigation, grid and UI routing. Leave the dirty worktree intact; ask the owner to identify any remaining intentional local delta before a fresh, surgical reconciliation of those three files. This is not a claim that every line of an uncommitted draft is equivalent.

## Documentation conflicts and release risks

- `editorial/IMPLEMENTATION_REPORT.md` records source-only PR #1. `editorial/INTEGRATION_VALIDATION.md` records historical simulator/unsigned Release and an isolated QA launch; neither validates the current Adaptive commit.
- `editorial/CONTEXTUAL_UX_REFINEMENT.md` contains a dated pending native handoff. The current branch contains the fixes and regression source, but exact end-to-end reruns remain a gate. Keep the dated caveat, point use of current status to the completion registry.
- `editorial/LAB_V3_REAL_PHOTO_QA.md` and `editorial/LAB_STABILITY_COLOR_QA.md` end in then-current physical validation handoffs. Later 27-image runs on `336ed41` and corrected Adaptive `0c63cb9` are newer evidence, limited to specific flows on an iPhone 13 Pro with Lab configuration. They do not promote flags or supply independent holdout/quality validation.
- `editorial/VISUAL_CAPTURE.md` records 24 entry screenshots and generated Plan/Packing result states. Purchase capture remained entry-only at that checkpoint; Style/Journal and Optimizer remain fixture-sensitive. Do not interpret contact sheets as full coverage.
- No committed branch-only feature gaps were identified in the enumerated refs. That does not resolve product gaps noted in the feature registry, stale screenshots, test failures in a later candidate, or intent in uncommitted work. Diff equivalence is not a runtime test. A truncated/deleted/local-on-another-machine branch is outside inspected scope.
- Keep existing flags and data boundaries. No harvesting private local photos, no benchmark corpus publication, no main merges, and no closing/rebasing PRs as administrative cleanup without owner direction.

## Consolidation order

1. Keep Adaptive and the dirty PFIE worktree unchanged, and freeze a new, owner-accepted consolidation point based on the verified Adaptive SHA after its open evidence gates have explicit dispositions.
2. Review the three differing PFIE live files surgically only if the owner identifies additional work; otherwise do not re-port historical branches. Keep PR #4's carried copies and add/execute regressions before proposing any code remediation.
3. On the consolidated commit, run full Debug/Release and no-model/verified isolated Lab packaging checks, migrate/relaunch non-owner fixtures, and exercise Today locked comparison, replacement/occasion, wardrobe/import and each advanced tool through the real entry point. Tie artifacts to the exact SHA/configuration and preserve before/after hashes.
4. Freeze candidates before held-out photos and human outfit evaluation; obtain the independent evidence called out in the completion backlog. Any flag promotion, PR cutoff/closure, merge into main, or release requires owner approval.

Method: authenticated GitHub `gh pr list/view` and `git ls-remote`; matching local refs/objects; `git merge-base`, `git rev-list`, `git cherry`, stable patch IDs, direct diff and candidate symbol inspection, and non-writing worktree status/blob comparisons. No new build, test, merge, or QA claim is made by this branch report.
