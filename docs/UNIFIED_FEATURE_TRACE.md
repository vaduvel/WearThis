# Trasabilitate WearThis Unified

Registrul păstrează 105 identificatori stabili. Ultima coloană descrie traseul din această ramură. Dovezile istorice și limitele fiecărui ID rămân în registrul inițial. Asocierea cu un ecran nu reprezintă acceptare fizică.

## Cerințele de produs

| ID | Intrare existentă | Integrarea în Unified |
| --- | --- | --- |
| WT-WARD-01 | WardrobeView → Adaugă haine → WardrobeImportView / GarmentImport | Persistență și inventar comun |
| WT-WARD-02 | WardrobeImportView / GarmentImportBatch → Review batch | Persistență și inventar comun |
| WT-WARD-03 | WardrobeImportView / WardrobeView.GarmentEditor → Alege din Fotografii | Persistență și inventar comun |
| WT-WARD-04 | WardrobeImportView and WardrobeView.GarmentCamera → Deschide camera / Fotografiază din nou | Persistență și inventar comun |
| WT-WARD-05 | WardrobeView search bar and category, season, wear and collection controls | Persistență și inventar comun |
| WT-WARD-06 | WardrobeView.GalleryLayout, order picker, cards and rows | Persistență și inventar comun |
| WT-WARD-07 | WardrobeView favorite control and collections sheet / PersonalGarmentCollections | Colecții partajate de Dulap, ținutele mele și capsulă |
| WT-WARD-08 | WardrobeView / GarmentEditor controls → Disponibilă, Vândută / Nepurtate | Persistență și inventar comun |
| WT-WARD-09 | WearHistory / WearHistoryView and WardrobeView garment detail | Persistență și inventar comun |
| WT-WARD-10 | WardrobeView.GarmentEditor → Salvează / WardrobeStore | Persistență și inventar comun |
| WT-WARD-11 | GarmentImportBatch → duplicate warning / GarmentImages fingerprint | Persistență și inventar comun |
| WT-WARD-12 | WardrobeStore manifest + GarmentImages revisions | Atribute și copii verificate înainte de îmbogățire |
| WT-IMP-01 | MarqoBetaProvider → WardrobeStore assessment → SmartImportEntryReview optional category alternatives / existing category sheet | Import cu proveniență și atribute canonice |
| WT-IMP-02 | MarqoBetaProvider → category-filtered assessment → SmartImportEntryReview alternatives / Tip selector | Import cu proveniență și atribute canonice |
| WT-IMP-03 | GarmentAttributeDraft / GarmentAttributeFields → Nume | Import cu proveniență și atribute canonice |
| WT-IMP-04 | GarmentPhotoAssessment / FashionColor → primary chooser and explicit Marqo semantic-color alternatives | Import cu proveniență și atribute canonice |
| WT-IMP-05 | FashionColor + GarmentPhotoAssessment → Culori secundare | Import cu proveniență și atribute canonice |
| WT-IMP-06 | FashionEnrichment / GarmentAttributeDraft / GarmentAttributeFields → Detalii | Import cu proveniență și atribute canonice |
| WT-IMP-07 | GarmentAttributeDraft / GarmentAttributeFields → field disclosures | Import cu proveniență și atribute canonice |
| WT-IMP-08 | GarmentAttributeDraft + FashionDomain → Sezoane | Import cu proveniență și atribute canonice |
| WT-IMP-09 | WardrobeImportView + GarmentAttributeFields + WardrobeView.GarmentEditor → Detalii / Reanalizează | Import cu proveniență și atribute canonice |
| WT-IMP-10 | WardrobeImportView → bulk selection and confirmation / GarmentImportBatch | Import cu proveniență și atribute canonice |
| WT-IMP-11 | GarmentCorrectionEngine / ClassificationSettings → Stilul tău → Clasificare inteligentă | Import cu proveniență și atribute canonice |
| WT-PHOTO-01 | GarmentImages / GarmentPhotoAssessment → import preview | Photo Studio și revizii păstrate |
| WT-PHOTO-02 | GarmentImages / WardrobeStore → Decupată | Photo Studio și revizii păstrate |
| WT-PHOTO-03 | GarmentImages / WardrobeStore → Original choice | Photo Studio și revizii păstrate |
| WT-PHOTO-04 | WardrobeView.GarmentEditor photo presentation and framing / WardrobeStore | Photo Studio și revizii păstrate |
| WT-PHOTO-05 | AdaptivePhotoStudio.swift → Compară cu Subject Lift | Photo Studio și revizii păstrate |
| WT-PHOTO-06 | AdaptivePhotoStudio.vision → Compară cu Vision | Photo Studio și revizii păstrate |
| WT-PHOTO-07 | AdaptivePhotoStudioSheet → Selectează haina | Photo Studio și revizii păstrate |
| WT-PHOTO-08 | GarmentImages legacy preview / AdaptivePhotoStudio → Selectează perechea de încălțăminte | Photo Studio și revizii păstrate |
| WT-PHOTO-09 | AdaptivePhotoStudio.iterative → Adaugă zonă / Elimină zonă | Photo Studio și revizii păstrate |
| WT-PHOTO-10 | AdaptivePhotoStudio.Diagnostics + sheet | Photo Studio și revizii păstrate |
| WT-PHOTO-11 | WardrobeView.GarmentEditor photo options / WardrobeStore.save… → Îmbunătățește decupajul | Photo Studio și revizii păstrate |
| WT-PHOTO-12 | AdaptivePhotoStudioSheet controls / WardrobeStore and GarmentImportBatch | Photo Studio și revizii păstrate |
| WT-PHOTO-13 | GarmentImportBatch.applyCutout / AdaptivePhotoStudio.Candidate / WardrobeStore | Photo Studio și revizii păstrate |
| WT-PHOTO-14 | WardrobeImportView → Încadrează haina / guide tiles | Photo Studio și revizii păstrate |
| WT-PHOTO-15 | GarmentImages.flatBackgroundCutout → original-first review preview | Photo Studio și revizii păstrate |
| WT-PHOTO-16 | AdaptivePhotoStudioSheet → Îmbunătățește decupajul /  positive, negative and explicit footwear pair | Photo Studio și revizii păstrate |
| WT-PFIE-01 | FashionRecommendation.swift, FashionScoring.swift → Today and Plan | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-02 | FashionCompatibility.swift, FashionScoring.swift, FashionColor.swift → recommendation rank and reasons | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-03 | FashionControls.swift, FashionRecommendation.swift, TodayView.swift → occasion/season selectors and generated looks | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-04 | FashionControls.swift, FashionScoring.swift → manual Today/Plan conditions | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-05 | FashionRecommendation.swift, OutfitRecommender.swift, OutfitEditor.swift, TodayView.swift → alternative/regenerate | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-06 | OutfitEditor.swift, OutfitRecommender.swift, FashionRecommendation.swift → Canvas garment keep/release | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-07 | OutfitEditor.swift, FashionRecommendation.swift → canvas and adjustments | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-08 | OutfitEditor.swift, TodayView.swift → alternatives/compare | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-09 | OutfitEditor.swift, FashionControls.swift, FashionRecommendation.swift → Ajustează | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-10 | FashionRecommendation.swift, FashionTaste.swift → alternative generation and Plan | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-11 | FashionTaste.swift, WearHistory.swift, WardrobeStore.swift → Today + wear history | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-12 | FashionRecommendation.swift, FashionScoring.swift, TodayView.swift, OutfitEditor.swift → Today/Alternatives reasons | Verdictul Unified prin OutfitRecommender |
| WT-PFIE-13 | AppleOutfitChoice.swift, OutfitEditor.swift → conditional Apple choice action | Izolat pentru versiunile anterioare |
| WT-PFIE-14 | FashionEnrichment.swift, FashionScoring.swift/RecommendationCache.swift → optional semantic hints and rank | Experiment separat. Unified utilizează Marqo și PR #12 |
| WT-PFIE-15 | FashionFeatures.weatherIntegrationEnabled declared in FashionFeatures.swift /  no provider/network or WeatherKit entitlement verified | Implementat la cerere. Activarea necesită profilul WeatherKit |
| WT-PI-01 | FashionTasteViews.swift, FashionTaste.swift, WardrobeStore.swift → Today feedback | Evenimente locale confirmate și snapshoturi de preferințe |
| WT-PI-02 | FashionTaste.swift, FashionTasteViews.swift → Today context feedback | Evenimente locale confirmate și snapshoturi de preferințe |
| WT-PI-03 | FashionTaste.swift, WearHistory.swift, WardrobeStore.swift → wear button/undo | Evenimente locale confirmate și snapshoturi de preferințe |
| WT-PI-04 | FashionTasteViews.swift, FashionTaste.swift, FashionToolbox.swift → Stilul tău and Journal | Evenimente locale confirmate și snapshoturi de preferințe |
| WT-PI-05 | TasteReplay.swift, FashionTaste.swift, WardrobeStore.swift → initialization, history edit and restart | Evenimente locale confirmate și snapshoturi de preferințe |
| WT-PI-06 | FashionTasteViews.swift, FashionTaste.swift, TasteReplay.swift, WardrobeStore.swift → style tools settings | Evenimente locale confirmate și snapshoturi de preferințe |
| WT-PI-07 | tools/pfie-eval/export_candidates.swift, prepare_review.py, score_reviews.py → offline evaluator | Evenimente locale confirmate și snapshoturi de preferințe |
| WT-TOOL-01 | FashionToolViews.swift, FashionToolbox.swift → Stilul tău › Optimizer | Traseu păstrat cu obiectivul funcțional propriu |
| WT-TOOL-02 | FashionToolViews.swift, FashionToolbox.swift, WardrobeStore.swift → Stilul tău › Înainte să cumperi | Traseu păstrat cu obiectivul funcțional propriu |
| WT-TOOL-03 | FashionPacking.swift, FashionPackingView.swift, FashionToolbox.swift → Stilul tău › Bagaj | Traseu păstrat cu obiectivul funcțional propriu |
| WT-TOOL-04 | WardrobeView.swift, TodayView.swift, FashionRecommendation.swift → wardrobe detail style action | Traseu păstrat cu obiectivul funcțional propriu |
| WT-TOOL-05 | PlanView.swift, OfficeCalendar.swift, WardrobeStore.swift → Plan tab/draft/editor | Traseu păstrat cu obiectivul funcțional propriu |
| WT-TOOL-06 | OfficeCalendar.swift, OfficeReminders.swift, PlanView.swift → office schedule/reminder toggle | Traseu păstrat cu obiectivul funcțional propriu |
| WT-UX-01 | Appearance.swift and shared Wear components, Today/Wardrobe/Plan/Stil views | Componentele SwiftUI Editorial păstrate |
| WT-UX-02 | Appearance.swift, WearThisApp.swift → system appearance and in-app surfaces | Opțiunile de aspect sunt disponibile în Unified |
| WT-UX-03 | TodayView.swift, OutfitEditor.swift, GarmentImages.swift → Today/editor/alternatives photo boards | Componentele SwiftUI Editorial păstrate |
| WT-UX-04 | TodayView.swift, WardrobeImportView.swift → starter roles and direct import | Componentele SwiftUI Editorial păstrate |
| WT-UX-05 | WardrobeImportView.swift, TodayView.swift → import review confirm and wear banner | Componentele SwiftUI Editorial păstrate |
| WT-UX-06 | TodayView.swift, WardrobeView.swift, FashionTasteViews.swift, FashionToolViews.swift, FashionPackingView.swift → all tabs/tools | Componentele SwiftUI Editorial păstrate |
| WT-UX-07 | project.yml developmentLanguage ro /  Romanian labels in SwiftUI views, locale time/calendar logic in OfficeCalendar.swift | Componentele SwiftUI Editorial păstrate |
| WT-UX-08 | Appearance.swift, FashionControls.swift, OutfitEditor.swift, Smart Import and Studio views → native accessibility controls | Controale SwiftUI integrate. Acceptarea fizică rămâne deschisă |
| WT-UX-09 | Appearance.swift shared press motion and system Reduce Motion /  no custom swipe browser/device haptic flow verified | Tranzițiile existente. Validarea completă rămâne deschisă |
| WT-UX-10 | TodayView.swift, OutfitEditor.swift, WardrobeImportView.swift, WardrobeView.swift, PlanView.swift → representative task study | Studiu uman în așteptare |
| WT-REL-01 | tools/beta/model-lock.json and staging → WearThis Private Beta → MarqoBetaProvider /  historic FashionCLIP evaluation retained | Verificare separată în raport |
| WT-REL-02 | docs/pfie/MODEL_AND_LICENSES.md, tools/pfie-model/LICENSES and locks → distribution gate | Drepturile de distribuție comercială au validare separată |
| WT-REL-03 | project.yml, .github workflow, WearThis/Fashion/FashionFeatures.swift → Xcode app targets and build | UnifiedDebug și UnifiedRelease au aceeași rută aprobată |
| WT-REL-04 | project.yml and Lab staging docs/scripts → signed physical install /  release/archive checklist | Identitate separată pentru semnare internă |
| WT-REL-05 | WardrobeStore.swift, TasteReplay.swift, OfficeReminders.swift and feature gates → runtime defaults and data policy | Verificare separată în raport |
| WT-REL-06 | project.yml, AppleOutfitChoice.swift, AdaptivePhotoStudio.swift → hardware/SDK-dependent flows | Verificare separată în raport |
| WT-REL-07 | WardrobeStore.swift, GarmentImages.swift, TasteReplay.swift, OfficeCalendar.swift → launch, load/save, migration | Verificare separată în raport |
| WT-REL-08 | FashionRuntimeTests.swift, FashionRecommendation.swift, FashionPacking.swift, photo diagnostics → Instruments and bench | Măsurători în simulator. Validarea fizică rămâne deschisă |
| WT-REL-09 | docs/pfie/QUALITY_EVALUATION.md and tools/pfie-eval → blind local review and independent labels | Pragurile umane rămân de măsurat |
| WT-REL-10 | project.yml, .github gated CI, V1.1 QA, editorial release docs → archive/release checklist | Build intern. TestFlight rămâne separat |
| WT-REL-11 | No Supabase/backend verified in app path /  WardrobeStore local canonical persistence | Persistență locală în această versiune |
| WT-CAP-01 | WardrobeImportView → photo step / expandable guidance /  existing symbol-based examples | Traseul de captură existent |
| WT-CAP-02 | Native Camera or native picker → photo preview /  app photo-step composition tips | Traseul de captură existent |
| WT-CAP-03 | CaptureQualitySignal and SmartImportEntryReview → nonblocking original-preview advice | Traseul de captură existent |
| WT-CAP-04 | WardrobeImportView/SmartImportEntryReview and existing WardrobeView photo editor → retake/replace | Traseul de captură existent |
| WT-CAP-05 | Photo entry, tips and review /  see WT-UX-08 | Traseul de captură existent |
| WT-PER-01 | Baseline pinned /  clean combined simulator build reproduced | Scheme Unified separate |
| WT-PER-02 | Explicit local comparison path validated on simulator /  rank unchanged | Critic și corecții Academy în comparație |
| WT-PER-03 | Simulator verified: multi-anchor and native layer order | Ancore și straturi validate împreună |
| WT-PER-04 | Owner archive verified /  real PFIE route and sparse refusal validated on simulator | Timeless folosește verdictul comun |
| WT-PER-05 | Simulator verified: complete owned-garment result /  persistence covered by tests | Signature include ținutele personale și purtările repetate |
| WT-PER-06 | Simulator verified: save, browse, explicit wear, remove | Favoritele păstrează modelul Outfit |
| WT-PER-07 | Simulator verified: confirm wear and save journal without a photo | Jurnal local și analiză opțională a articolelor |
| WT-PER-08 | Simulator verified: overlapping care and mark ready /  delivery still unproven | Stările de îngrijire impun disponibilitatea |
| WT-PER-09 | Local Vision review implemented and focused tests passed /  no catalog lookup | Scanare și confirmare manuală existente |
| WT-PER-10 | Implemented and captured with real reference photos in Light and Dark | Panoul nativ păstrează fotografiile articolelor |
| WT-PER-11 | Archive logic and physical pre/post data preservation passed /  interactive restore and full acceptance pending | Formatul arhivei include ținutele manuale |
| WT-PER-12 | Deferred separate lane | Păstrat separat de lansarea internă |

## Cele 64 de destinații din prototip

Numele rutei corespunde documentului WearThis_Prototype_Standalone(3).html. Tabelul indică implementarea nativă sau starea comună care o acoperă. Destinațiile nu au primit toate o retestare vizuală individuală în această etapă.

| Rută | Destinație | Implementare |
| --- | --- | --- |
| `today` | Azi / daily edit | [TodayView.swift](../WearThis/TodayView.swift) |
| `compare` | Compară ținute | [TodayView.swift](../WearThis/TodayView.swift) |
| `outfit` | Detalii & explicații | [OutfitEditor.swift](../WearThis/OutfitEditor.swift) |
| `refine` | Alternative stilizate | [OutfitEditor.swift](../WearThis/OutfitEditor.swift) |
| `replace` | Înlocuiește piesa | [OutfitEditor.swift](../WearThis/OutfitEditor.swift) |
| `builder` | Style Builder | [TodayView.swift](../WearThis/TodayView.swift) |
| `anchors` | Selectează mai multe piese | [TodayView.swift](../WearThis/TodayView.swift) |
| `builderresult` | Rezultate & layering | [TodayView.swift](../WearThis/TodayView.swift) |
| `nooutfit` | Ținută imposibilă | [TodayView.swift](../WearThis/TodayView.swift) |
| `worn` | Confirmă purtarea | [OutfitEditor.swift](../WearThis/OutfitEditor.swift) |
| `wearlogged` | Purtare confirmată / undo | [WearHistoryView.swift](../WearThis/WearHistoryView.swift) |
| `wardrobe` | Dulapul meu | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `filters` | Filtre & sortare | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `collections` | Colecții din dulap | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `collectiondetail` | Detaliu colecție | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `garmentfavorites` | Piese favorite | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `detail` | Detalii articol | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `edit` | Editează articol | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `add` | Adaugă haine | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `guide` | Ghid foto | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `processing` | Analiză în lot | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `review` | Rezultat import selectiv | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `manual` | Verificare individuală | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `category` | Alege categorie / tip | [GarmentAttributeFields.swift](../WearThis/Fashion/GarmentAttributeFields.swift) |
| `color` | Culoare & nuanță | [GarmentAttributeFields.swift](../WearThis/Fashion/GarmentAttributeFields.swift) |
| `studio` | Photo Studio | [AdaptivePhotoStudio.swift](../WearThis/AdaptivePhotoStudio.swift) |
| `importdone` | Import finalizat | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `importerror` | Import întrerupt / retry | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `style` | Stilul meu | [FashionTasteViews.swift](../WearThis/Fashion/FashionTasteViews.swift) |
| `timeless` | Timeless Classics | [TimelessLooksView.swift](../WearThis/Fashion/Timeless/TimelessLooksView.swift) |
| `classic` | Colecție Timeless | [TimelessLooksView.swift](../WearThis/Fashion/Timeless/TimelessLooksView.swift) |
| `classicmissing` | Colecție incompletă | [TimelessLooksView.swift](../WearThis/Fashion/Timeless/TimelessLooksView.swift) |
| `signature` | Your Signature Looks | [TimelessLooksView.swift](../WearThis/Fashion/Timeless/TimelessLooksView.swift) |
| `favorites` | Ținute favorite | [FavoriteOutfitViews.swift](../WearThis/FavoriteOutfitViews.swift) |
| `favorite` | Detaliu favorit | [FavoriteOutfitViews.swift](../WearThis/FavoriteOutfitViews.swift) |
| `profile` | Fashion DNA | [FashionTasteViews.swift](../WearThis/Fashion/FashionTasteViews.swift) |
| `profileempty` | Profil de stil · început | [FashionTasteViews.swift](../WearThis/Fashion/FashionTasteViews.swift) |
| `archived` | Ținută favorită arhivată | [FavoriteOutfitViews.swift](../WearThis/FavoriteOutfitViews.swift) |
| `optimizer` | Redescoperă piese | [FashionToolViews.swift](../WearThis/Fashion/FashionToolViews.swift) |
| `plan` | Agenda săptămânală | [PlanView.swift](../WearThis/PlanView.swift) |
| `month` | Calendar lunar | [PlanView.swift](../WearThis/PlanView.swift) |
| `day` | Planifică o zi | [PlanView.swift](../WearThis/PlanView.swift) |
| `scheduled` | Ținută planificată | [PlanView.swift](../WearThis/PlanView.swift) |
| `conflict` | Conflict de disponibilitate | [PlanView.swift](../WearThis/PlanView.swift) |
| `notifications` | Program & notificări | [PlanView.swift](../WearThis/PlanView.swift) |
| `journal` | How I Look / jurnal | [WearJournalViews.swift](../WearThis/WearJournalViews.swift) |
| `journaladd` | Adaugă fotografie purtată | [WearJournalViews.swift](../WearThis/WearJournalViews.swift) |
| `journaldetail` | Detaliu din istoric | [WearJournalViews.swift](../WearThis/WearJournalViews.swift) |
| `care` | Wardrobe Care | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `careedit` | Starea piesei | [WardrobeView.swift](../WearThis/WardrobeView.swift) |
| `purchase` | Înainte să cumperi | [FashionToolViews.swift](../WearThis/Fashion/FashionToolViews.swift) |
| `purchaseresult` | Analiză compatibilitate | [FashionToolViews.swift](../WearThis/Fashion/FashionToolViews.swift) |
| `packing` | Bagaj de călătorie | [FashionPackingView.swift](../WearThis/Fashion/FashionPackingView.swift) |
| `packingresult` | Plan de bagaj | [FashionPackingView.swift](../WearThis/Fashion/FashionPackingView.swift) |
| `label` | Smart Label | [GarmentLabelReview.swift](../WearThis/Fashion/SmartLabel/GarmentLabelReview.swift) |
| `labelreview` | Verifică eticheta | [GarmentLabelReview.swift](../WearThis/Fashion/SmartLabel/GarmentLabelReview.swift) |
| `barcode` | Cod de bare / fără rezultat | [GarmentLabelReview.swift](../WearThis/Fashion/SmartLabel/GarmentLabelReview.swift) |
| `settings` | Setări & confidențialitate | [FashionTasteViews.swift](../WearThis/Fashion/FashionTasteViews.swift) |
| `backup` | Backup & restaurare | [WardrobeBackupView.swift](../WearThis/Backup/WardrobeBackupView.swift) |
| `restore` | Confirmare restaurare | [WardrobeBackupView.swift](../WearThis/Backup/WardrobeBackupView.swift) |
| `empty` | Dulap gol / onboarding | [TodayView.swift](../WearThis/TodayView.swift) |
| `offline` | Enhanced indisponibil | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `permissions` | Permisiuni cameră / fotografii | [WardrobeImportView.swift](../WearThis/WardrobeImportView.swift) |
| `all` | Index ecrane pe telefon | Index pentru revizuirea prototipului |

Ținutele mele, colecția capsulă și analiza opțională a combinațiilor din jurnal sunt cerințe adăugate în consolidare. Folosesc componentele SwiftUI și formatele existente.

[Registrul de produs](MASTER_FEATURE_REGISTRY.md) · [Raportul Unified](UNIFIED_CONSOLIDATION.md)
