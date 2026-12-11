# WearThis Visual Outfit Intelligence · rezultatele experimentului

11 decembrie 2026

**Marqo a îmbunătățit recuperarea articolelor. Avantajul nu s-a păstrat în evaluarea stilistică pe garderoba nouă.** Modelul vizual a obținut 46,04% Recall@10 față de 24,98% pentru metadate. Hibridul a recuperat cel mai des ținuta completă documentată în primele opt propuneri. La evaluarea oarbă a 12 cerințe, metadatele au obținut 30/48, hibridul 29/48 și vizualul 28/48.

## Fotografii și partiții

Am identificat 15.271 de produse pentru cohortă și rezervele de test. Am descărcat 15.270 de fotografii de produs, aproximativ 434 MB, direct de la Mytheresa, folosind numele fotografiilor marcate drept imagini integrale de produs în cele două JSON-uri. Un fișier JPEG cu un nume în afara regulii de recuperare a rămas fără fotografie. Solicitarea individuală a imaginilor a evitat descărcarea arhivelor de imagini. Am descărcat separat cele 58 de fotografii ale garderobei noi. [Garments2Look v1.1](https://huggingface.co/datasets/ArtmeScienceLab/Garments2Look)

Am extras câte **768 de valori Marqo FashionSigLIP** pentru **15.328 de fotografii**. Am verificat hashurile fișierelor și ale pixelilor normalizați. Pentru candidații apropiați la hashurile perceptuale, am cerut și acord la nivelul pixelilor din prim-plan și similitudine Marqo de minimum 0,975. Prima verificare grupa produse distincte cu aceeași siluetă, în special cizme. Am corectat filtrul înaintea rulării finale. Un control cu o fotografie re-decodificată și redimensionată proporțional a trecut, iar două produse din aceeași familie vizuală au rămas distincte. Cu aceste criterii, auditul final a găsit zero suprapuneri foto confirmate între partiții. Auditul acoperă fotografia selectată pentru fiecare produs. Alte unghiuri sau editări puternice pot scăpa verificării. [Marqo FashionSigLIP](https://huggingface.co/Marqo/marqo-fashionSigLIP)

| Partiție | Pregătite | Ținute cu fotografii curate |
| --- | ---: | ---: |
| Antrenare | 8.384 | **8.383** |
| Validare | 400 | **400** |
| Test independent | 375 | **375** |
| Garderobă nouă, articole | 58 | **58** |

Registrul privat leagă fotografiile și hashurile de produs, metadate și ținuta sursă. În antrenare rămân **29.871 ținte de completare**, **1.587 relații de stratificare** și **3.496 de acțiuni de purtare**. Relațiile și acțiunile sunt păstrate ca adnotări pentru o etapă ulterioară. În această etapă modelul a fost antrenat să recupereze piese din ținute parțiale.

## Testul celor 375 de ținute oficiale

Am antrenat trei reprezentări, fiecare cu seedurile 23 și 71, cu șase epoci per rulare. Toți candidații au fost evaluați în rolul cerut pe același inventar rece. Condițiile și rolul lipsă au fost comune. Cea mai bună epocă a fost aleasă exclusiv din validare, după media Recall@10 la completare și la prefix scurt. Tabelul arată media celor două seeduri.

| Metrică | Metadate | Vizual | Hibrid |
| --- | ---: | ---: | ---: |
| Completare Recall@1 | 3,89% | 11,00% | **11,55%** |
| Completare Recall@5 | 14,89% | 31,92% | **32,23%** |
| Completare Recall@10 | 24,98% | **46,04%** | 45,80% |
| Completare MRR | 0,112 | 0,222 | **0,225** |
| Prefix scurt Recall@10 | 23,28% | 39,90% | **41,12%** |
| Cel puțin o piesă lipsă în prima ținută completată | 8,40% | **21,73%** | 21,33% |
| Fracția medie a pieselor recuperate în prima ținută completată | 3,58% | 9,33% | **9,82%** |
| Set exact în prima ținută completată | 0,27% | 0,40% | **1,33%** |
| Set exact între primele 8 ținute completate | 1,07% | 3,33% | **4,00%** |

Pentru construcția în mai mulți pași, rolurile lipsă au fost date și două sau trei piese au fost mascate. Măsurarea recuperării se raportează la ținuta documentată și punctează o țintă precisă chiar când alte combinații sunt stilistic corecte. Seedurile vizuale au obținut **44,90% și 47,19%** Recall@10 la completare. Modelul hibrid a obținut **46,98% și 44,62%**. Diferența medie sub un punct procentual între vizual și hibrid la completarea Top 10 variază în direcție între seeduri. Checkpointurile capetelor ocupă aproximativ 465 KB, 262 KB și 681 KB. Encoderul Marqo folosit pentru extragere este separat.

## Garderoba nouă

Am ales 58 de produse absente din corpusul experimentului. Fotografiile provin tot din catalogul Mytheresa. Proba măsoară ținute noi dintr-o garderobă nouă din același domeniu. Cele 12 cerințe au fost scrise separat, iar două piese de pornire au fost adaptate în timpul pregătirii garderobei, înainte de inferența finală. Am notat **35 de alternative distincte** din colaje anonimizate, cu aceeași piesă de pornire și aceleași roluri pentru fiecare cerință. Pentru proba practică am folosit checkpointul seed 23 al fiecărei variante.

| Variantă | Punctaj din 48 | Câștig / egal / pierdere față de metadate |
| --- | ---: | ---: |
| Metadate | **30** | — |
| Vizual | 28 | 4 / 1 / 7 |
| Hibrid | 29 | 3 / 5 / 4 |

Modelul vizual a produs cea mai coerentă ținută de gală printr-o geantă neagră și cercei care susțin rochia și pantofii cu volum. Vizualul și hibridul au ales aceeași variantă de streetwear, cu denim și o geantă simplă, potrivită scenariului. Metadatele au avut ținuta mai bună pentru călătoria cu trenul și la întâlnirea cu un client. La 1 °C, toate variantele au avut rezerve. Două au ales fuste fără un strat pentru picioare, iar combinația cu pantaloni subțiri a rămas incertă ca izolație. Scala de la 0 la 4 acoperă de la incompatibilă la complet rezolvată, pe criterii de context, funcționalitate și coerență. Proba are un singur evaluator și nu confirmă potrivirea fizică a straturilor.

Datele susțin rolul Marqo în căutarea candidaților. Pentru decizia finală din G06, proba nu justifică înlocuirea evaluatorului contextual. Posibilele suprapuneri cu datele istorice de preantrenare Marqo nu sunt verificabile din acest experiment. Nu am testat fotografii făcute acasă sau alegerea autonomă a rolurilor.

Rezultatele complete pe seeduri și epoci sunt în [results.json](results.json). Această ramură conține numai cod, documentație și rezultate agregate. Beta 14 a rămas intactă.
