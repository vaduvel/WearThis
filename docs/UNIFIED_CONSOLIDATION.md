# WearThis Unified

## Motorul folosit în aplicație

| Etapă | Implementare în Unified |
| --- | --- |
| Datele articolului | GarmentIntelligence reconciliază taxonomia, atributele existente, estimările vizuale și culorile. Câmpurile contradictorii rămân semnalate. Datele de protecție, căldură și croială folosite la verificări practice depind de dovezile disponibile. |
| Cerința de ținută | RecommendationContext și RecommendationRequest transmit condițiile, ocazia, stilul, ancorele, excluderile, disponibilitatea și istoricul relevant. Condițiile meteo adoptate pentru azi expiră la schimbarea zilei. |
| Construcție | UnifiedStylist explorează structuri diferite, formule Academy aplicabile și recuperare progresivă. Checkpointurile vizual și hibrid din PR #12 oferă propuneri în căutare. Ansamblul parțial influențează alegerea următoarei piese. |
| Compatibilitate | StyleLayering verifică ordinea și croiul. UnifiedStylist verifică inclusiv încălțămintea, acoperirea, anotimpul, vremea, preferința termică, formalitatea și cerințele obligatorii. Un pulover închis peste un alt pulover închis are nevoie de capacitate confirmată a stratului exterior. |
| Critică și selecție | FashionCompatibility, analiza cromatică, regulile declarative și corecțiile Academy participă la verdictul Unified. Contextul și funcționalitatea au prioritate. Un rezultat cu dovezi stilistice insuficiente este marcat în aplicație. |
| Personalizare | Fashion Taste folosește alegeri confirmate și purtări reale. Un snapshot aplicabil rămâne disponibil pe durata completării istoricului. Revocarea sau resetarea îl invalidează. |
| Traseele de produs | Today, Plan, Packing, Optimizer, Before You Buy, Timeless, Signature și fluxul manual consumă evaluatorul prin OutfitRecommender. Scopurile suplimentare, inclusiv numărul de piese și reutilizarea în bagaj, se aplică după eligibilitate. |
| Gemini opțional | Gemini poate propune combinații din articole eligibile pe baza cerinței, metadatelor și decupajelor permise. Unified verifică propunerile, unește candidații și elimină dublurile înainte de selecție. |

FashionSearch, HolisticStylist, NeuralAppRuntime și AppleOutfitChoice își păstrează traseele anterioare. Recomandările din bundle-ul Unified folosesc UnifiedStylist. [Intrările motorului](../WearThis/OutfitRecommender.swift) · [Evaluator și căutare](../WearThis/Fashion/UnifiedStylist.swift)

## Build și capacități

| Capacitate | UnifiedDebug | UnifiedRelease |
| --- | --- | --- |
| Identitate | ro.wearthis.ios.unified | ro.wearthis.ios.unified |
| Unified, Taxonomy V2, Marqo, Semantic Color | Active când resursele sunt valide | Aceeași inițializare |
| Academy și recuperare vizuală și hibridă | Staging separat cu validare. Stare degradată explicită la runtime | Același staging și aceeași politică |
| Diagnostic de lucru și fixture-uri | În Debug, prin condițiile de test existente | Fluxurile aprobate de produs |
| Gemini | Opțional, Keychain și consimțământ separat pentru propuneri de ținute | Aceleași condiții |
| Apple Weather | Disponibil când buildul include configurarea WeatherKit pentru Unified | Aceleași condiții |
| Beta 14 | Aplicație și container separat | Aplicație și container separat |

Schema **WearThis Unified** folosește UnifiedDebug pentru testare și UnifiedRelease pentru arhivare. Staging-ul local include pachetul Academy cu 105 formule, 25 de corecții și 8 acțiuni, Taxonomy V2, pachetul Marqo aprobat și cele două head-uri existente. Corpusurile și fotografiile private rămân în spațiile de lucru locale. [Configurație](../project.yml) · [Validarea asseturilor](../tools/beta/copy-bundle-assets.sh)

Proiectele Gemini se verifică prin dovezile semnate ale provizionerului. Rezerva necesită un proiect distinct și eligibil. Unified respectă pauza transmisă la HTTP 429. Când răspunsul identifică o limită zilnică, așteaptă resetul cotei la miezul nopții în fusul Pacific. O cerere poate folosi o singură rezervă autorizată. Cheile sunt stocate în Keychain. Configurarea și revocarea invalidează cererile și cache-ul. Verificarea din setări confirmă vizibilitatea modelului în API pentru proiectul autorizat. [Cod Gemini](../WearThis/Fashion/WearThisEnhancedSettings.swift) · [Limitele Google Gemini](https://aistudio.google.com/docs/rate-limits)

În Enhanced, Unified clasifică împreună propunerile locale și Gemini. Trimite pentru comparație până la patru finaliste cu verdict practic echivalent și decupaje suficiente. Cererea transmite aliasuri temporare, rolurile, cerința de ținută și acțiunile aplicabile. Gemini primește aceleași date pentru fiecare finalistă și returnează ordinea lor. Unified păstrează prioritățile practice, alegerile explicite, pragurile de calitate și regulile specifice bagajului. Dacă ordinea lipsește ori e nevalidă, se păstrează ordinea comună calculată local. [Selecția comună](../WearThis/OutfitRecommender.swift) · [Comparația vizuală](../WearThis/Fashion/WearThisEnhancedStyling.swift)

Pentru WeatherKit, profilul de semnare trebuie să includă dreptul pentru bundle-ul Unified. Buildul respectiv poate primi `WEARTHIS_ENABLE_WEATHERKIT=YES` și `WEARTHIS_UNIFIED_ENTITLEMENTS=Config/WearThisUnifiedWeatherKit.entitlements`. Interogarea pornește din ecranul de condiții la cererea utilizatoarei. Aplicația păstrează în cerința de ținută categoria termică adoptată, iar introducerea manuală funcționează local. [Configurare WeatherKit](https://developer.apple.com/weatherkit/)

## Cum participă educația stilistică

| Dimensiune | Intrare și intervenție |
| --- | --- |
| Volume Balance | Siluetă și croială susținute de atribute, relația dintre articole și capacitatea de stratificare |
| Rule of Thirds | Lungimi documentate și structură de roluri. Raportul exact pe corp rămâne necunoscut din fotografia articolului. |
| Waist Definition | Liniile vestimentare, cureaua și tehnicile de purtare confirmate |
| Hemline Balance | Lungime, croială și construcția încălțămintei. Distanța exactă dintre tiv și pantof necesită probă. |
| Neckline Harmony | Decolteuri cunoscute și compatibilitatea straturilor alăturate |
| Visual Weight | Contrast, volum, accent confirmat și rolul piesei |
| Footwear Balance | Construcție, acoperire, proporții, ocazie și condiții de purtare |
| Layering Order | Roluri permise, ordine interior–exterior și verificarea perechilor adiacente |
| Texture Contrast | Texturi confirmate și estimări vizuale utilizabile pentru estetică |
| Color Placement | Culorile pieselor principale, accentele, repetiția și relația cu imprimeurile |
| Focal Point | Accentele dominante și elementele declarate statement |
| Styling Actions | Condiții de aplicabilitate din Academy, detalii de construcție, previzualizare și acceptare |

Formulele și corecțiile aplicabile furnizează candidați pentru evaluator. Corecțiile intră în rezultatele de rafinare când îmbunătățesc verdictul. Testele verifică utilizarea efectivă a formulelor și corecțiilor, limitele căutării și numărul de intrări din setul verificat. [Teste Academy](../WearThisTests/FashionAcademyTests.swift)

## Persistență și trasee noi

Îmbogățirea scrie în loturi atomice mici, validează copia de recuperare și recitește revizia fotografiei înainte să aplice estimările. Atributele confirmate și starea articolelor rămân ale utilizatoarei. Importul în lot păstrează diferența dintre o estimare și o confirmare individuală. [Persistență](../WearThis/WardrobeStore.swift) · [Backup](../WearThis/Backup/LocalWardrobeBackup.swift)

Ținutele mele păstrează structura Outfit și permit selectare, schimbare, ordonare, salvare, colecții, duplicare, programare și înregistrarea purtării. O variantă apare înainte de acceptare. Bagajul și capsula folosesc același calculator de plan. O capsulă salvată apare în colecțiile din Dulap. [Editor personal](../WearThis/PersonalOutfits.swift) · [Colecții capsulă](../WearThis/Fashion/FashionPackingView.swift)

## Dovezi și limite

- Pe copia garderobei proprietarului în simulator, scenariul Birou fără temperatură introdusă a arătat un pulover maro, pantaloni negri, geacă de iarnă și pantofi sport gri, cu avertisment de compromis. La −1 °C pentru interior și exterior, aplicația a explicat lipsa datelor verificate despre încălțăminte și a oferit acces la lipsurile garderobei.
- Testarea contextelor, a wear history și a ținutelor manuale se face cu fixture-uri locale. Nicio cerere reală cu datele proprietarului nu a fost trimisă către Gemini. Transportul, limitarea, autorizarea, invalidarea și validarea combinațiilor pot fi probate cu răspunsuri controlate.
- Configurarea semnată pentru proiectele Gemini și profilul WeatherKit sunt necesare pentru verificarea integrării externe pe dispozitiv. Calitatea stilistică a rezultatelor de acolo și validarea integrală a celor 64 de destinații rămân deschise.
- Obiectivele de 85% ținute purtabile și 75% atrăgătoare necesită evaluare umană independentă. Rezultatele unitare, diagnosticul și capturile nu reprezintă aceste procente.
- Suita completă UnifiedDebug a trecut 259 de intrări Swift Testing și 31 de teste XCTest, cu o reluare privată omisă. Au trecut și trei fluxuri de interfață în simulator pentru bagaj, salvarea și redeschiderea unei ciorne personale și importul selectiv în modul Întunecat.
- A doua trecere de regresie UnifiedDebug a trecut 26 de teste XCTest și 22 de intrări Swift Testing, inclusiv lotul de 24 de fotografii cu Marqo real. Buildul UnifiedRelease iOS 8 a fost semnat separat și bundle-ul a fost verificat înainte de arhivarea IPA.
- În UnifiedRelease au trecut 26 de teste XCTest și 21 de intrări Swift Testing selectate. Am reprodus în interfața Release din simulator atât alegerea cu un singur pulover, cât și mesajul de încălțăminte la −1 °C.
- Alte cinci trasee de interfață Unified au trecut în simulator. Testele au verificat previzualizarea ghidată, construcția cu mai multe ancore și straturi, refuzul garderobei insuficiente, rezultatele Timeless și Signature din piese existente și confirmarea purtării urmată de jurnal.
- Unified 9 a reprodus selecția Enhanced pe copia locală a garderobei reale, cu 25 de articole și 23 de decupaje. Trei scenarii au avut candidați combinați. În două dintre ele au intrat în comparație câte patru finaliste, cu răspunsuri controlate și fără transferul fotografiilor. Schema simplificată de generare și cea de comparație au trecut și prin Gemini 3.6 Flash live, în testul de dezvoltare pe imagini sintetice. Gemini în aplicația folosită de utilizatori păstrează verificarea proiectului autorizat. [Condiții Google Gemini](https://aistudio.google.com/docs/terms)
- După instalarea Unified 9, am reluat testul pe o copie a garderobei actualizate de pe iPhone, cu 51 de articole și 50 de decupaje. Îmbinarea a trecut în trei scenarii. În două dintre ele, a intrat în comparație câte un grup de patru finaliste, cu răspunsuri controlate. Interfața Release din simulator a propus pentru birou iarna, cu temperatură nespecificată, o bluză albă, pantaloni largi bej, geacă matlasată, eșarfă și botine, sub eticheta „Variantă cu compromis”. La −1 °C pentru interior și exterior a indicat lipsa datelor confirmate de acoperire și izolație pentru încălțăminte și a transmis aceeași lipsă în Wardrobe Optimizer.

[Trasabilitatea celor 105 cerințe și a celor 64 de rute](UNIFIED_FEATURE_TRACE.md)

## Scenariile de regresie

| Test | Dovadă disponibilă |
| --- | --- |
| T01 | Testele motorului compară evaluarea comună cu explicația, repararea, înlocuirea și Packing. Suita acoperă și evaluarea unei achiziții pentru același context de frig. |
| T02 | Test de încărcare și validare a pachetului. Test cu pachetul de bază fără Academy și verdict Unified explicit. |
| T03 | Rulare Unified fără head-uri în testele motorului. Starea de checkpoint indisponibil apare separat în UnifiedRunStatus. |
| T04 | Test al acoperirii vizuale cu cache rece și vector pregătit. |
| T05 | Test cu redenumire, UUID-uri noi și ordine inversată în garderobă. |
| T06 | Garderoba fără încălțăminte de frig verificată produce o lipsă explicită în test și în simulatorul cu copia garderobei proprietarului. |
| T07 | Test cu încălțăminte adecvată și alternativă expusă, cu excluderea variantei incompatibile. |
| T08 | Iarnă fără temperatură introdusă, verificată în motor și în interfața din simulator. |
| T09 | Test de iarnă la 18 °C cu excepție susținută de valorile verificate ale straturilor. |
| T10 | Teste comparative de birou și ieșire. Calendarul și selectorul de condiții oferă coduri vestimentare distincte. |
| T11 | Contradicții dintre câmpuri legacy și Taxonomy V2. Silueta și izolația nu sunt considerate verificate când dovezile confirmate diferă. |
| T12 | Teste de propagare a atributelor canonice și transport Gemini controlat. Apelul Gemini real rămâne deschis. |
| T13 | Confirmările manuale au prioritate la corectarea importului și la îmbogățire. Teste de mărime, categorie și culoare. |
| T14 | Garderobă mică comparată cu enumerarea independentă a combinațiilor. |
| T15 | Istoric extins, păstrarea snapshotului la adăugare și revocare la resetare. |
| T16 | Mod local cu lipsa autorizării sau cu răspuns cloud indisponibil. |
| T17 | Răspuns cu alias inexistent, apoi cu straturi incompatibile, respins prin același verdict. |
| T18 | Ciornă personală salvată și redeschisă în simulator. Planificarea și backup-ul păstrează ținuta editată de utilizatoare. |
| T19 | Configurații separate cu staging comun. Teste de motor și resurse trecute în Debug și Release. Cazul de iarnă a fost reprodus în interfața Release din simulator. |
| T20 | Validarea fizică a buildului curent este amânată. Dovada inclusă provine din simulator. |
| T21 | Fixture-uri locale de 24 de fotografii, cu duplicate, eșec parțial, corecție și persistare. |
| T22 | Ancorele și excluderile se păstrează. Candidații de regenerare trebuie să treacă de eligibilitate și pragul stilistic. |
| T23 | Teste de planificare, disponibilitate, spălare și export. Fluxul explicit Packing → Calendar a trecut în simulator. |
| T24 | Export și restaurare pentru fotografii, ținută personală, instrucțiuni, preferințe și jurnal. Teste de corupție, eșec injectat și rollback. |

[Regresii ale motorului](../WearThisTests/HolisticStylistTests.swift) · [Testele aplicației](../WearThisUITests/FashionFlowTests.swift) · [Transport și failover](../WearThisTests/WearThisGeminiTransportTests.swift) · [Arhivă și restaurare](../WearThisTests/PrivateWardrobeArchiveTests.swift)
