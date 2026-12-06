# Parcursul WearThis

## Utilizatoarea și obiectivul

WearThis pornește de la o dimineață de birou în care utilizatoarea vrea să vadă rapid ce poate purta din hainele ei. Are și săptămâni cu mai multe zile la birou, pe care le poate pregăti din timp. Pornim de la aceste situații din brief. Timpul de configurare și potrivirea ținutelor cu gustul ei se măsoară cu utilizatoarea reală.

## Povești de utilizare

| Ca utilizatoare, vreau să… | Criteriu de acceptare |
|---|---|
| Adaug câteva poze și ajung la o primă ținută, ca să văd repede dacă aplicația îmi folosește. | Aleg categoria, fotografiez ori selectez mai multe piese și le verific împreună. Pot porni o ținută chiar din detaliul unei haine. Ecranul Azi spune ce piesă mai lipsește. |
| Aleg o ținută într-o dimineață aglomerată, ca să mă pot îmbrăca imediat. | Văd fotografiile înainte de „Port ținuta”. Pot porni de la o piesă, păstra oricâte, înlocui una sau mai multe și recupera ultima variantă dacă o prefer. |
| Primesc o ținută potrivită pentru birou, ca să mă pot baza pe sugestie când mă grăbesc. | Preferința pentru stilul de birou rămâne activă când cer altă variantă. Pot alege sau păstra explicit o piesă casual. |
| Scot temporar o piesă din sugestii, ca să primesc combinații pe care le pot purta. | Piesa rămâne în Dulap. Pentru o ținută salvată care o folosește, pot cere o refacere care păstrează cât mai multe piese disponibile, inclusiv piesele marcate pentru păstrare care se potrivesc în continuare. |
| Pregătesc trei zile de birou deodată, ca să îmi eliberez diminețile. | Văd toate propunerile. Dacă schimb miercuri și revin după ce închid aplicația, regăsesc schimbarea și ținutele inițiale pentru celelalte date. Notificările pentru aceste propuneri apar după salvarea lor în calendar. |
| Mut o zi de birou când se schimbă programul, ca să păstrez ținuta pregătită și ora notificării. | Mut ținuta și piesele păstrate pe o dată liberă. În calendar se eliberează data veche, inclusiv ca excepție de la recurență. O dată care are deja o ținută sau o propunere rămâne protejată. |
| Primesc sugestia la ora aleasă, ca să o găsesc fără să caut în aplicație. | Pot alege zile recurente și ora. Notificarea deschide data exactă. În ziua respectivă pot apăsa „Port ținuta” din detalii. Dacă o piesă din ținuta salvată a devenit indisponibilă, notificarea îmi cere să o ajustez. |
| Văd ce port rar, ca să decid ce păstrez în dulap. | Văd numărul de purtări și ultima dată pentru piese și combinații, pot corecta o marcare și găsesc piesele nepurtate. O piesă vândută apare în istoricul ei și cere ajustarea ținutelor viitoare care o folosesc. |

## Parcursul și deciziile luate

| Pas | Întrebarea grea | Gol observat sau verificat în cod | Rezolvare implementată |
|---|---|---|---|
| 1. Prima poză | Cum adaugă mai multe haine fără să repete aceleași alegeri? | Selectorul de poze apărea înaintea categoriei, iar salvarea trecea printr-un formular pentru fiecare piesă. | Categoria este prima alegere. Pozele intră într-o grilă, iar ajustările se fac direct pe piesa vizată. Pozele gata se pot adăuga împreună, iar o poză eșuată se poate reîncerca separat. |
| 2. Dimineața | Poate explora fără să piardă o combinație bună? | Regenerarea putea alterna între aceleași sugestii, fără revenire. Fotografia piesei păstrate se estompa, iar confirmarea era înaintea pozelor. | Piesele păstrate rămân clare. Generatorul caută alte combinații înainte să reia sugestiile. Ultima variantă se poate recupera. Confirmarea urmează fotografiilor. |
| 3. Potrivirea pentru birou | Cât valorează o alternativă dacă piesa nouă nu se potrivește la birou? | În proba cu fotografii, o rochie a primit saboți etichetați „Casual” deși existau pantofi potriviți. | Pentru Birou, alegerile versatile și elegante au prioritate față de numărul de piese schimbate. Alegerea explicită a unei piese casual rămâne disponibilă. |
| 4. Piesa la spălat | Poate salva o ținută când o piesă dispare din rotație? | Dulapul avea doar ștergere. O ținută salvată rămasă incompletă după ștergere putea pierde notificarea. | Starea de disponibilitate este reversibilă. Sugestiile exclud piesa cât lipsește. O dată salvată rămâne în calendar și poate primi un mesaj de ajustare. Pentru zilele recurente se caută întâi o înlocuire compatibilă. |
| 5. Plan pe trei zile | Ce rămâne dacă închide aplicația înainte să termine? | Cele două propuneri de probă au dispărut după închiderea și lansarea aplicației. | Propunerile și ajustările aplicate rămân pe telefon. Salvarea pune în calendar datele cu ținute complete, iar propunerile care necesită ajustare rămân în Plan. |
| 6. Schimbare de program | Ce face când miercuri devine joi? | Pentru o dată salvată exista doar scoaterea din plan. | „Mută pe altă dată” mută ținuta, păstrează selecția și programează notificarea pentru noua dată. O dată ocupată afișează un mesaj și permite alegerea alteia. |
| 7. Notificarea | Cum află când primește sugestia și ce se întâmplă dacă aplicația este oprită? | Setarea era o iconiță, iar ora afișată lângă propuneri putea sugera că erau deja în calendar. Proba cu o notificare reală a reprodus o închidere la pornire. | „Program și notificări” este vizibil, iar propunerile precizează când apar notificările. Aplicația finalizează deschiderea din notificare pe firul principal. Se deschide data exactă și, pentru azi, poate confirma ținuta direct. |

Capturile versiunii auditate se găsesc în directorul local `.build/validation/journey/before/`.

## Verificarea remedierilor

- Pe simulatorul iPhone 17 Pro, importul a cerut categoria pentru o poză cu pantaloni. După înlocuirea pozei curente, a doua poză a rămas în lot. A fost posibilă continuarea editării din dialogul de închidere.
- Cu 29 de piese fotografiate, am pornit de la cămașa mov, am schimbat pantalonii și încălțămintea, apoi am revenit la combinația anterioară. Cămașa a rămas aceeași la fiecare pas.
- Am închis complet aplicația după ce am ajustat a doua dintre trei propuneri. La relansare, toate au rămas, iar celelalte două aveau aceeași selecție.
- Am verificat refuzul unei date ocupate, mutarea pe o dată liberă și eliminarea cererii de notificare de pe data veche. După ce am marcat încălțămintea ca indisponibilă, cererea de pe noua dată a devenit un mesaj de ajustare, iar refacerea a păstrat rochia și vesta.
- Simulatorul a livrat notificarea cu WearThis oprit complet. După remedierea închiderii la pornire, am atins notificarea, s-a deschis data exactă și am confirmat ținuta direct. La revenirea în Azi se vedea „Ținută aleasă”.
- Au trecut toate cele 13 teste Xcode. Aplicația s-a compilat și pentru un dispozitiv iOS.

Capturile remedierilor și rezultatul Xcode `WearThis-Journey-Complete.xcresult` se găsesc în directorul local `.build/validation/journey/`.

## Verificarea importului în lot și a istoricului

- În simulatorul iPhone 17 Pro am adăugat zece fotografii în trei categorii, fără denumiri. În primul lot am modificat separat pozele și categoriile a două elemente. În lotul de încălțăminte am scos o poză înainte de salvare.
- Am pornit o ținută din Dulap și am păstrat bluza în timp ce am regenerat restul. Am modificat miercuri dintr-un plan cu trei date. La relansare, datele și fișierele locale ale celor zece fotografii au rămas identice. iOS a programat notificările pentru datele salvate.
- Am atins o notificare cu aplicația oprită complet. Aceasta a deschis data exactă, iar purtarea a fost înregistrată abia la „Port ținuta”. Anularea a șters purtarea din istoric. Am verificat filtrele și faptul că o piesă vândută rămâne în istoric, iar planul viitor oferă o înlocuire care se salvează explicit.
- Cele 21 de teste automate includ reîncercarea după o eroare simulată de conexiune, deduplicarea, purtarea la date diferite și migrarea datelor vechi. Verificarea cu radiourile oprite și proba camerei pe iPhone fizic rămân de făcut.

Capturile și rezultatul Xcode `WearThis-Import-History-Final.xcresult` se găsesc în directorul local `.build/validation/import-history/`.

## Trecerea pe iPhone

- Pentru prima probă cu utilizatoarea, pornește cu 10–15 piese pe care le poartă la birou. Măsoară timpul de la deschiderea aplicației până la apăsarea „Port ținuta” și întreabă dacă ar purta combinația în ziua respectivă. Ținta propusă este o alegere în 30 de secunde după configurarea dulapului.
- Cere pregătirea a trei date, ajustarea celei din mijloc și ieșirea din aplicație înainte de salvarea planului. Verifică dacă găsește singură propunerile la revenire și dacă înțelege când vor porni notificările.
- Pe iPhone 17 Pro, verifică livrarea cu aplicația în fundal în configurația ei normală, inclusiv setările de notificare și Concentrare. Măsoară și memoria în timpul importului unui lot de poze. Programarea recurentă se extinde la revenirea în aplicație și acoperă următoarele patru săptămâni.
