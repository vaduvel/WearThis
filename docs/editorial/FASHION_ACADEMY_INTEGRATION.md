# WearThis Fashion Academy

Ramura pornește din PR #10 la `88cde8f3016430dca81fbbe04ddb19b4ea0581eb`. Această revizie include PR #8, PR #9 și schema Neural Stylist din seria 2.0.2.

## Ce consumă aplicația

Aplicația încarcă `FashionAcademy.json` prin `ExpertKnowledgePack`. Fiecare intrare include ID-ul lecției, ID-ul imaginii, SHA-256, tipul vizual și certitudinea adnotării. Datele din tabel descriu materialul pachetului. Disponibilitatea unei sugestii depinde de garderobă și de context.

| Destinație | Intrări | Utilizare |
| --- | ---: | --- |
| Outfit Generator | 105 formule, din 87 de compoziții și 6 lecții contextuale | Selectori pentru piese din garderobă. Motorul evaluează candidații ca pe orice altă ținută. Același model de rochie are selecții distincte pentru birou, zi și cină. Ocazia, sezonul și direcția explicită sunt filtre când formula le prevede. Clasarea folosește PFIE și preferințele locale existente. |
| Fashion Critic | 12 reguli declarative | Consultă atribute introduse sau verificate, context, condiții și excepții. Se abține pentru geometria pe corp, proporțiile și relațiile fără dovezi disponibile. |
| Fashion Refiner | 25 corecții candidate | Încearcă operații pe piese disponibile și evaluate în context. Păstrează blocajele, plafonul de căutare, calitatea și verificarea că editarea nu introduce o nouă problemă. |
| Styling Actions | 8 operații | Instrucțiuni ca tuck, mâneci rulate, manșete, închiderea unui strat sau curea. Cere o purtare compatibilă confirmată ori construcție verificată și context adecvat. Selecția explicită din „Alternative stilizate” aplică instrucțiunea. |

Validarea pachetelor folosește numărul real de intrări și verifică ID-urile, rolurile, tipurile din taxonomie, predicatele, operațiile și proveniența. O extensie invalidă cade pe pachetul de bază. Bugetele de căutare și pragurile de calitate protejează funcționarea pe dispozitiv. Formulele combină roluri și substituții confirmate. Pentru o bază documentată fără încălțăminte specifică, completarea vine din selecția PFIE. Fotografiile și răspunsurile de examen rămân în corpusul privat. Buildul poate include pachetul local verificat, iar checkout-ul Git conține doar implementarea și testele.

## Acoperirea materialului

Inventarul consolidat are 1.175 de înregistrări, inclusiv cele 1.065 de înregistrări didactice de bază, 104 rânduri suplimentare de comparații și corecții, și șase excluderi documentate. 146 de înregistrări sursă duc la 150 de intrări în pachetul aplicației. Alte 103 sunt perechi din manifestele existente de antrenare. 30 de rânduri sunt asociate cu surse rezervate, șase au dovezi insuficiente, 337 necesită o reprezentare sau o dovadă suplimentară și 553 rămân cunoaștere revizuită fără o mapare executabilă.

Dintre cele 25 de corecții cu operație nativă identificată anterior, 23 au fost mapate. FT043-PC03 și FT043-PC04 depind de distincții între spălări ale denimului care nu sunt confirmabile prin atributele curente. Pachetul include două corecții suplimentare cu operații și condiții disponibile. Maparea unei corecții produce un candidat, iar motorul poate respinge candidatul după evaluare.

Datele didactice nu primesc etichete A/B suplimentare. Cele trei experimente folosesc fișierele pregătite anterior. Checkpointul poate returna scoruri finite numite și diferențe pe dimensiuni numai când evaluatorul furnizează explicit capetele validate. Clasarea Beta continuă să ceară checkpoint aprobat și folosește scorul global. Scorurile pe dimensiuni nu sunt conectate automat la Critic, Refiner sau explicațiile din aplicație.

## Integrarea corpusurilor viitoare

`tools/fashion-academy/prepare.py` cataloghează rânduri în formatele JSONL didactice existente și compilează mapările tipizate verificate în fișierul local de mapări revizuite. Acceptă mai multe corpusuri, familii de mapări și manifeste de experimente. Comparațiile deja eligibile rămân în fluxul trainerului existent. Un manifest separat cu `--reserved` blochează toate sursele de examen identificabile prin imagine, hash ori grup. Partițiile validate se propagă prin grupurile și duplicatele documentate. O lecție narativă are nevoie de o mapare explicită înainte de a ajunge în runtime.

```bash
python3 tools/fashion-academy/prepare.py \
  --corpus "$CORPUS" \
  --experiment "$CORPUS/experiments/neural_stylist.jsonl" \
  --experiment "$CORPUS/experiments/visual_teacher.jsonl" \
  --experiment "$CORPUS/experiments/neural_stylist_distilled.jsonl" \
  --review "$PRIVATE_REVIEW" \
  --out .build/fashion-academy/FashionAcademy.json \
  --audit "$PRIVATE_OUTPUT/record_routing.json"
```

Pentru un lot nou, se adaugă `--corpus`, `--review` și manifestele `--experiment` sau `--reserved` aplicabile. Nu include dataseturile istorice. Testele Swift verifică încărcarea pachetului și consumul prin motorul real. Testele Python verifică regulile de proveniență și separare înainte de build.

## Verificare

- În buildurile Debug și BetaDebug arm64, fișierul din bundle a avut același SHA-256 cu resursa din ramură. BetaDebug a verificat resursele Marqo blocate. Traseul neural pe iPhone fizic și scorurile unui checkpoint antrenat pe acest corpus rămân de evaluat.
- Rularea finală selectată pe simulatorul iPhone 17 Pro cu iOS 26.5 a trecut 18 teste Swift și un test de interfață. MobAI a confirmat independent că instrucțiunea de tuck apare pentru cămașa din garderoba de test și se aplică după selecție. Cele 15 teste Python selectate au trecut, inclusiv separarea surselor și pregătirea panourilor PR #9.
- În 12 cereri pe o garderobă de test cu 15 articole, motorul a evaluat 96 de candidați proveniți din formule. Clasamentul afișat s-a schimbat în două cazuri. Mediana în simulator a fost 25,0 ms pentru baza fără Academy și 31,8 ms cu Academy. Aceste măsurători verifică integrarea și costul pe fixture. Nu sunt evaluări stilistice independente sau măsurători pe telefon.
- Suita mai largă a rulat 236 de teste Swift Testing. Eșecul din `SmartImportTests.corruptedSidecarIsRecoveredWithoutLossOfGarmentsOrLearningPreference` are trei aserțiuni și se reproduce pe PR #10. Cele două trasee de interfață din acea rulare au trecut. Verificarea macOS `test_pfie_bridge.sh` eșuează atât pe PR #10, cât și pe această ramură la precondiția veche pentru extinderea unui singur nucleu de ținută.
- Verificarea a confirmat toate cele 561 de hash-uri ale imaginilor și cele trei fișiere ale experimentelor. Antrenarea nu a fost pornită.

Ramura cumulativă corectează cele două regresii tehnice raportate mai sus și păstrează inventarul didactic. Vezi rezultatele actuale și limitele de validare. [Raportul integrării Maximum Capacity](WEARTHIS_CAPACITY_REMEDIATION.md)
