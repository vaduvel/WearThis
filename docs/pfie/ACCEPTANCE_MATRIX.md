# PFIE v1.1 acceptance matrix

This table revalidates the original A01–A30 criteria against the v1.1 branch. Automated, simulator and physical results are identified where they differ. Human outfit quality is a separate release requirement.

| ID | Status | v1.1 evidence |
|---|---|---|
| A01 | PASS | Canonical import, edit, duplicate handling, photo revision, deletion and selection tests. Multiseason import through the SwiftUI flow. The installed v1.1 build opened the six already-owned test pieces. |
| A02 | PASS | The populated v1.0 manifest fixture survives missing additive attributes and seasons. Unit tests check stable IDs, photo bytes, saved Today, plan, history, restart and idempotent migration. The physical build updated in place. |
| A03 | PASS | MobAI on physical iPhone 13 Pro with Airplane Mode on and Wi-Fi off verified stored garments, complete local recommendations, locks, feedback and undo, optimizer, purchase photo comparison and discard, packing, Calendar writes and conflicts, and restart. |
| A04 | PASS | Empty wardrobe UI, missing footwear, unknown category, explicit conflict and search-budget cases. |
| A05 | PASS | Separates and one-piece templates, optional layers, accessory subtype cardinality and unique IDs. |
| A06 | PASS | Sold, unavailable, pool/explicit exclusions and incompatible locks. Strict season and dress filters produce typed issues. |
| A07 | PASS | Exact shoe, coat, bag, belt and dress locks in the engine tests. The physical regeneration kept the same shirt while changing both remaining pieces. |
| A08 | PASS | Stable recommendation and packing outputs under repeated searches and reordered inputs. |
| A09 | PASS | OKLab reference value, hue wrap, transparent images, neutrals, secondary color and confirmed palette tests. |
| A10 | PASS | Warm winter and cold summer, outdoor versus indoor, strict filters, reported rain and actual garment metadata. |
| A11 | PASS | Unknown weather stays unknown. Estimated palettes and unknown garment attributes remain conservative. |
| A12 | PASS | Unique core sets, honest low matches, recovery beyond the beam and separate limit/exhaustion states. |
| A13 | PASS | Positive and negative numerical effects, changed top rank, reason-scoped features, occasion, warmth and rain contexts. |
| A14 | PASS | Idempotent actions and positive cap. Plan saving creates neither a wear event nor taste evidence. |
| A15 | PASS | Undo, vote replacement, reset, deterministic replay, stale and damaged checkpoints, and restart after 10,000 events. |
| A16 | PASS | Confirmed wear persists exactly once. Rotation uses past recorded wears. Editing future dates preserves history. |
| A17 | PASS | DST, time-zone boundaries, recurrence, reminder date logic and conflict tests. Physical packing confirmed only the available date with other dates preserved. v1.1 notification delivery itself was outside the physical run. |
| A18 | PASS | Saved Today outfit remains intact during alternatives. Physical entry showed the existing planned outfit. SwiftUI regression for switching populated occasions passes. |
| A19 | PASS | Photo identity, deletion, old photo revisions and unchanged-photo category edits reject stale analyzer results. |
| A20 | PASS | Sparse profile and optimizer wording, confirmed combination counts, bounded versatility and no unsupported frequency claim. |
| A21 | PASS | In-memory purchase preview and idempotent explicit add through the canonical store. Physical local photo comparison and discard left all six garments intact. |
| A22 | PASS | Unique core sets, exact matching owned IDs among found sets, lower-bound wording when capped and evidence-qualified redundancy. |
| A23 | PASS | Feasible and incomplete plans, max bag size, per-item limits, laundry periods, protected items, bounded refinement and tiny exhaustive comparison. Physical three-day plan covered three days. |
| A24 | PASS | Calendar conflict, filesystem failure, retry and idempotency tests. One permitted date was saved on the offline iPhone and removed afterward. |
| A25 | PASS | Disablement stops taste updates, falls back to baseline ranking, clears derived state and keeps wardrobe history usable. |
| A26 | PASS | Tests for absent/corrupt model, disabled Vision path, empty mask/palette and user metadata priority. |
| A27 | PARTIAL | Model integrity and original numeric thresholds passed on 114 attributed images. Mac timings, size and category-constrained subtype recognition recorded. Human style/pattern/formality utility, iPhone 17 Pro memory, thermal/energy and release approval remain open. FashionCLIP stays disabled. |
| A28 | PARTIAL | Bounded cancellation and simulator latency/RSS measured. Physical iPhone 17 Pro benchmark, memory pressure and sustained run blocked by unavailable hardware. |
| A29 | PARTIAL | Source inspection found no app-owned weather/backend/telemetry network client. Physical offline workflows passed. A separate online network trace and In-App Privacy Instruments audit were outside the completed run. |
| A30 | PASS | Native accessibility IDs, selection states and 44 pt controls verified. The dark suite passed and the wardrobe import and Today occasion flow passed at accessibility-medium text size. Physical VoiceOver remains a separate manual QA item. |

[Phase report](V1_1_IMPLEMENTATION_REPORT.md), [device evidence](DEVICE_BENCHMARKS.md), [quality results](QUALITY_EVALUATION.md), [owner actions](OWNER_ACTIONS_REQUIRED.md).

## Smart Import și corecturile locale

| ID | Criteriu | Dovadă și limită |
|---|---|---|
| SI01 | Import foto fără categorie | Selector nativ Fotografii pe iOS Simulator. FashionCLIP a propus o categorie într-un build local cu modelul INT8. |
| SI02 | Toate atributele editabile | Câmpuri comune înainte și după salvare. Testul `everyEditableFieldPersistsThroughConfirmationEvenWhenAProposalDisagrees` verifică toate atributele și round-trip-ul. |
| SI03 | Dependențe și prioritatea utilizatoarei | Teste de invalidare a tipului, păstrare a culorilor și sezoanelor confirmate, recalcul al detaliilor deduse și comparație la reanaliză. |
| SI04 | Corectură după salvare, o singură dată | Asserții de idempotență, anulare, persistență și separare de preferințe. Corectură observată și pe simulator în importul nativ. |
| SI05 | Revizii și recuperare | Teste de fotografie înlocuită sau ștearsă, vector de versiune incompatibilă, metadate corupte, vechi manifest și garderobă intactă. |
| SI06 | Dovezi relevante și contradictorii | Corecția activată în teste ajustează clasamentul cu două exemple independente și concordante. Dovezile slabe, opuse, duplicate sau din alt context nu îl schimbă. |
| SI07 | Resetare, dezactivare și ștergere analiză | Teste pentru întreruperea colectării, resetare independentă, undo și păstrarea garderobei, planului, feedbackului și purtărilor. |
| SI08 | Lot mixt, confirmare selectivă și duplicate | 20 de intrări în testul local, cinci categorii, ignorarea celor două incerte, selecție explicită, eroare recuperabilă și confirmarea duplicatului. |
| SI09 | Import manual și mod offline | Test local fără artefactele FashionCLIP. Culorile rămân disponibile. Runtime de import fără client de rețea, API sau cont. |
| SI10 | Consistența planului și a dulapului | O schimbare reală de categorie actualizează rolul și cache-ul. Ținuta invalidă rămâne în plan până la repararea explicită. Purtările istorice se păstrează. |
| SI11 | Evaluare reală și influență predictivă | 114 imagini, cinci folduri, categorii și tipuri, top 3, abținere, situații care cer corecție și matrici de confuzie. Niciun câștig observat. Influența predictivă este oprită. |
| SI12 | Interfață editorială și accesibilitate | Componente SwiftUI, culori și tipografie din handoff pentru import. Capturi și teste de interfață în raport. Audit VoiceOver fizic deschis. |
| SI13 | iPhone 13 Pro și 17 Pro | Blocat pe dispozitive fizice. Continuarea pe simulator a fost aleasă de utilizator. |
| SI14 | Model în build standard | Furnizarea INT8 a fost validată local. Bundle-ul standard conține fallback-ul. Activarea prin distribuție necesită verificarea pe dispozitive și decizia de includere a artefactului. |

[Raport Smart Import](SMART_IMPORT_IMPLEMENTATION.md)
