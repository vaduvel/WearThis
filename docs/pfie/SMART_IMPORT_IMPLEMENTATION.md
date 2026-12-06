# Smart Import și corecturile locale

## Experiența de import

În Dulap → Adaugă haine, fotografiile și camera sunt disponibile imediat. Categoria opțională stabilește valoarea inițială pentru fotografiile adăugate ulterior. Revizuirea individuală folosește fotografia la dimensiune mare, categoria, tipul, culorile, stilurile și sezoanele. Câmpurile suplimentare se deschid la cerere. Există o singură acțiune de confirmare a pieselor gata.

Un lot acceptă până la 24 de fotografii și le procesează pe rând. Categoria setată în grup se aplică pieselor bifate. Pozele eșuate, categoriile lipsă și duplicatele neconfirmate rămân în lot după salvarea celorlalte piese. Fiecare poză poate fi înlocuită, reîncercată sau scoasă. Trecerea în fundal întrerupe pregătirea și lasă intrările neterminate disponibile pentru reîncercare. Dublurile exacte se identifică prin SHA-256 al JPEG-ului normalizat. Două fotografii diferite ale aceleiași haine pot necesita identificare manuală.

Detaliul unei piese folosește aceleași câmpuri. Regenerarea arată perechi de valori curente și propuse. Înlocuirea pozei păstrează detaliile confirmate și identitatea piesei, invalidează dovezile pozei vechi și oferă detaliile noi spre comparație. După schimbarea categoriei, tipurile incompatibile sunt eliminate. Clasificarea refolosește clasamentul sau vectorul disponibil și păstrează atributele independente confirmate. Planul semnalizează ținutele viitoare care au devenit incomplete și permite repararea lor explicită.

## Clasificare și date locale

- `FashionCLIPProvider` refolosește encoderul local și prototipurile PFIE. Smart Import citește categoria din prototipuri dedicate și restrânge clasificarea tipului la categoria activă. Vectorul normalizat are 512 elemente Float32. Reclasificarea unui vector existent încarcă prototipurile fără a invoca modelul de imagine. Providerul Smart Import eliberează modelul după 20 de secunde de inactivitate. Aplicația îl descarcă și la avertisment de memorie sau trecere în fundal.
- Vision și FashionColor furnizează culorile. Prototipurile semantice pot sugera imprimeu, stil și formalitate. Numele, sezoanele și grosimea se pot deduce din tipul piesei. Materialul, croiala, silueta, mărimea și potrivirea pentru ploaie se completează manual. Valorile opționale pot rămâne necunoscute. Originalul unei sugestii înregistrează sursa, versiunea disponibilă, revizia pozei și data editării sau confirmării. Scorurile de similitudine nu sunt afișate ca probabilități.
- Smart Import activează clasificarea foto când bundle-ul include perechea compatibilă `FashionCLIP.mlmodelc` și `FashionCLIP-prototypes.json`. Buildul standard din Git le exclude. Fără pereche funcțională, categoria se alege manual și analiza culorilor funcționează local. Flagul PFIE pentru folosirea modelului în recomandarea de ținute își păstrează valoarea.
- `GarmentCorrectionEngine` adaugă dovezi din categoria sau tipul corectat și salvat explicit. Filtrarea folosește revizia modelului, taxonomia, categoria tipului, identitatea pozei și similitudinea cosinus. Cere cel puțin două exemple independente și concordante. Filtrul pentru duplicate și plafonul de ajustare limitează influența unei fotografii sau a unor dovezi contradictorii. Colectarea și aplicarea predictivă sunt comenzi separate. Colectarea se poate opri din Stilul tău → Clasificare inteligentă. Utilizatoarea poate anula ultima corectură, reseta lista, goli analiza și cere o nouă analiză.
- `WardrobeStore` scrie în același manifest atomic câmpurile aditive, confirmările și istoricul de clasificare. Limitele sunt 200 de corecturi și 240 de vectori. Vectorii ocupă cel mult 480 KiB înainte de serializarea Base64, aproximativ 640 KiB în JSON, plus metadate. Datele existente pot fi deschise fără migrare distructivă. Metadatele derivate corupte se descartează separat. Resetarea domeniului clasificare păstrează dulapul, pozele, ținutele, preferințele și istoricul de purtare. Corecturile de clasificare nu generează feedback pentru PFIE.

## Evaluarea pe fotografii reale

Evaluarea pe macOS a folosit 114 decupaje Open Images din 13 etichete și opt categorii, cu 78 de etichete suficient de precise pentru evaluarea tipului. Manifestul local păstrează autorii, licențele, sursele, coordonatele și SHA-256. Instrumentul verifică exact fișierele și apelează providerul și politica Swift din aplicație. Foldurile sunt determinate de imaginea sursă. Un fold este evaluat folosind numai corecturi din celelalte patru. Corecturile sunt redate din etichete umane preexistente acolo unde clasificarea sugerată a fost greșită și eticheta permite corecția. Aceasta măsoară comportamentul unui replay controlat, cu 7–11 corecturi de antrenament pe fold. [Open Images](https://storage.googleapis.com/openimages/web/factsfigures_v7.html), [CC BY 2.0](https://creativecommons.org/licenses/by/2.0/).

| Politică | Categorie top 1 / top 3 | Categorie corectă dintre cele propuse | Categorie nepropusă | Tip top 1 / top 3 | Tip corect dintre cele propuse |
|---|---:|---:|---:|---:|---:|
| FashionCLIP cu tipuri globale, categorie derivată din tip | 90 / 112 din 114 | 75 din 85 | 29 | 57 / 69 din 78 | 47 din 51 |
| Prototipuri de categorie + tip restrâns la categorie | 91 / 109 din 114 | 60 din 69 | 45 | 54 / 66 din 78 | 28 din 33 |
| Aceeași politică + corecturi locale | 91 / 109 din 114 | 60 din 69 | 45 | 54 / 66 din 78 | 28 din 33 |

Prima linie este o referință zero-shot cu același encoder și prototipurile globale de tip. Coloanele top 1 și top 3 folosesc clasamentul forțat. Coloanele propuse aplică pragul de abținere și arată ce se poate autopopula. În politica din aplicație, 45 de categorii necesită alegere și 9 dintre cele propuse necesită corectare. La tip, 45 de exemple nu primesc propunere și 5 dintre cele 33 propuse sunt greșite. După alegerea categoriei corecte, tipul are 60/78 top 1, 77/78 top 3 și 50/53 propuneri corecte. Confuzia cea mai frecventă la categorie este rochie → fustă, 3 imagini. La tip cu categorie corectă, palton → sacou apare la 5 imagini. Diferențele dintre politici arată un compromis între acoperire și precizie.

Corecturile locale nu au modificat nicio ordine sau valoare de scor în cele 114 exemple ținute separat. Rezultatele subseturilor din categorii fără corecturi au rămas identice. Acest eșantion nu stabilește un câștig predictiv. `importCorrectionPredictionsEnabled` rămâne `false`. Atributele de stil, formalitate, imprimeu și culoare necesită etichete independente înainte de o concluzie de calitate. [Numărători și matrice de confuzie](evidence/smart-import-classification.json).

Classifierul macOS, inclusiv preprocesarea și calculul scorurilor, a avut mediană 27,46 ms și p95 de 33,63 ms după încărcare. Două clasamente cu istoricul foldului au avut p95 de 0,45 ms. Aceste măsurători provin de pe Mac. [Scriptul de reproducere](../../tools/pfie-model/README.md).

O imagine folosită și în QA are eticheta Open Images „Coat” și titlul sursei „Blue Life Preorder Shirt Dress”. Am repetat comparația fără acel exemplu, cu 113 fotografii. Categoria a rămas la 91 predicții top 1 corecte și 60/68 propuneri corecte. Corecturile locale au schimbat în continuare zero scoruri. Nu am reetichetat imaginea. [Fișa foto atribuită în manifest](https://www.flickr.com/photos/jnissa/17175315067).

## Fișiere

| Zonă | Fișiere |
|---|---|
| Atribute, dependențe și învățare | `GarmentAttributeDraft.swift`, `GarmentPhotoAssessment.swift`, `GarmentCorrectionEngine.swift`, `FashionEnrichment.swift` |
| Import, detaliu și setări | `GarmentImport.swift`, `WardrobeImportView.swift`, `GarmentAttributeFields.swift`, `WardrobeView.swift`, `ClassificationSettings.swift`, `FashionTasteViews.swift` |
| Date, migrare și calendar | `WardrobeStore.swift`, `Garment.swift`, `FashionDomain.swift`, `OfficeCalendar.swift` |
| Validare | `SmartImportTests.swift`, `SmartImportFlowTests.swift`, `SmartImportQA.swift`, `tools/pfie-model/evaluate_smart_import.*`, `tools/pfie-model/stage_smart_import.sh` |

## Validare pe dispozitive

iPhone 13 Pro a fost disponibil inițial prin USB în MobAI. iOS a respins instalarea copiei de test cu un identificator separat, după atingerea limitei de trei aplicații semnate cu profil gratuit. Telefonul s-a deconectat înainte de instalarea în loc a buildului Smart Import. Utilizatorul a ales continuarea în simulator. iPhone 17 Pro fizic nu a fost disponibil. Măsurătorile fizice, camera reală, încărcarea termică susținută și VoiceOver pe telefon rămân de verificat.

### Simulator iPhone 17 Pro, iOS 26.5

Rulare MobAI pe Apple M1 cu build Debug și modelul INT8 local. Testul a selectat o fotografie reală prin selectorul Fotografii, a observat o categorie și un tip completate, a schimbat explicit categoria, a salvat și a găsit exact o corectură după relansare. `wardrobe.json` a păstrat aceeași piesă, poza și alegerea confirmată. Reanaliza a comparat rezultatul de bază cu alegerea salvată folosind vectorul existent.

| Măsurătoare | Rezultat |
|---|---:|
| O poză aleasă din Fotografii, model rece | 7,08 s pentru import și analiză |
| Clasificare la prima poză din lot | 5,36 s cu încărcarea modelului |
| Clasificare pentru cele 19 poze următoare | mediană 118,8 ms, maxim 148,7 ms |
| Lot de 20 de fotografii reale | 8,09 s de la încărcare la revizuire |
| Reclasificare din vectorul salvat după relansare | 113 ms |
| Proces înainte de lot / vârf eșantionat | 47,1 MB / 426,8 MB |
| Stare termică raportată de simulator | nominală înainte și după lot |

Lotul real a oferit 11 categorii și a lăsat 9 să fie alese manual. Am setat categoria unei singure poze prin selecția explicită în lot și am confirmat cele 12 pregătite. Celelalte 8 au rămas în revizuire. Oferta inițială și corecția din testul individual verifică mecanismul de salvare, fără o judecată suplimentară de stil.

### QA vizual

Am comparat intrarea în import cu referințele 08 Light și Dark. Schema folosește Warm Ivory și Deep Burgundy în Light și suprafețele închise cu Dusty Rose în Dark. Titlurile folosesc serif de sistem și scalare nativă, panoul foto are contur punctat, opțiunile manuale sunt chips și acțiunea principală are înălțime de 56 pt. Ecranul nou de revizuire arată fotografia fără tăiere, cu meniuri pentru câmpuri și confirmare vizibilă. Am mutat confirmarea în afara zonei de derulare pentru a preveni atingerea ei când un câmp ajunge lângă marginea de jos. La Dynamic Type de accesibilitate, câmpurile de selecție se deschid într-o listă verticală și păstrează opțiunile accesibile.

Diferențele față de referință includ bara nativă de sheet și renunțarea la categoria preselectată. Selectorul existent pentru sezoanele lotului apare după selectarea manuală a categoriei. Capturile cu fotografii reale și creditările lor se găsesc local în `.build/smart-import/review/`. Fotografiile și modelul testat sunt în directoarele locale de validare.

### Teste automate și build

Schema `WearThis` a trecut 92/92 de teste pe Simulator iPhone 17 Pro cu iOS 26.5, fără eșecuri sau teste omise. Suita conține 85 de teste Swift și șapte teste UI. Buildul Release pentru iOS a compilat și a fost verificat fără artefactele FashionCLIP sau fotografiile de QA. Testele Smart Import rulează pe date locale și pe un dulap separat.

| Cerințe din secțiunea 15 | Dovezi automate |
|---|---|
| 1–3. Editare, dependențe și câmpuri independente | `SmartImportTests.everyEditableFieldPersistsThroughConfirmationEvenWhenAProposalDisagrees`, `categoryChangesKeepEditedColorRankCompatibleSubtypesAndRecomputeInferredSeasons` |
| 4–7. Salvare idempotentă, anulare, înlocuire și reanaliză | `correctionsCommitOnceAndPersistAcrossRestartWithoutTrainingTaste`, `cancellingAWorkingOrCorrectedDraftDoesNotSavePhotosOrLearn`, `subtypeCorrectionRequiresTheSameCategoryAndNewPhotoInvalidatesPriorEvidence`, `reanalysisComparesConfirmedInformationUntilTheUserChoosesAReplacement` |
| 8–11. Dovezi relevante, insuficiente, contradictorii sau din alt context | `boundedCosineEvidenceChangesOnlyRelevantRankingsAndRejectsConflicts`, `duplicateExamplesAndIncompatibleModelVersionsCannotCreateLearningEvidence` |
| 12–14. Reset, dezactivare și separare de preferințe | `resettingAndDisablingClassificationPreserveTheWardrobeCalendarAndTaste` |
| 15–17. Lot mixt, confirmare, duplicate | `offlineMixedBatchMakesOnlyValidMixedGarmentsAndUsesExplicitBulkSelection`, `rejectsUnreviewedDuplicatesInBatchAndAgainstTheWardrobe`, testele existente de reîncercare și rollback |
| 18–21. Versiuni, corupție, restart și operații locale | `duplicateExamplesAndIncompatibleModelVersionsCannotCreateLearningEvidence`, `corruptedSidecarIsRecoveredWithoutLossOfGarmentsOrLearningPreference`, `correctionsCommitOnceAndPersistAcrossRestartWithoutTrainingTaste`, `uncertaintyAndMissingModelLeaveCategoryBlankAndKeepColorAnalysis` |
| 22. Plan și dulap | `recategorizationFlagsAnInvalidRecurringOutfitUntilExplicitRepairAndKeepsWearHistory` |
| 23–24. Accesibilitate și scheme de culoare | `SmartImportFlowTests.testAccessibilitySizeKeepsCategoryAndSaveReachable`, `testMixedBatchBulkSelectionAndDarkAppearance`, `testSinglePhotoManualCorrectionAndSaveInLightMode` |

Rezultatul complet Xcode se află local în `.build/smart-import/final-regression.xcresult`. Directorul `review` conține capturile Light și Dark, exemplul cu Dynamic Type de accesibilitate, sumarul testelor și măsurătorile brute de simulator.

Pentru pornirea automată pe telefoanele de utilizare rămân validarea fizică și includerea explicită a artefactului INT8 în distribuție. Fotografii reprezentative din dulap, cu etichete confirmate de proprietară, ar permite o măsurare a utilității cu acoperire mai apropiată de folosirea zilnică.
