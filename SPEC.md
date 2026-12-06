# WearThis pentru iPhone

WearThis propune ținute complete pentru birou din hainele fotografiate de utilizatoare. Pozele pieselor fac parte din fiecare sugestie.

## Azi

- Ecranul arată ținuta salvată pentru azi sau propune una din dulap. Ocazia implicită este Birou. Sunt disponibile și Cumpărături, Ieșire, Eveniment și Vacanță. Când dulapul este incomplet, ecranul indică ce piese mai sunt necesare.
- Utilizatoarea poate porni de la o piesă aleasă în Azi sau prin „Fă-mi o ținută cu asta” din detaliile ei în Dulap. Generatorul fixează piesa, completează ținuta pentru ocazia selectată și arată tipurile de piese lipsă când combinația nu se poate închide.
- Poate păstra oricâte piese îi plac. Regenerarea include exact piesele marcate și caută variante pentru celelalte. Fiecare piesă liberă poate fi înlocuită și individual.
- Când toate piesele sunt libere, poate cere o combinație complet nouă. Dacă dulapul permite, generatorul schimbă toate piesele libere. În timpul ajustării, caută variante distincte și oferă revenirea la combinația precedentă.
- „Port ținuta” salvează alegerea și o înregistrează în istoricul de purtare pentru acea zi.
- Pentru Birou, propunerile automate folosesc cât mai puține piese etichetate „Casual”. Piesele casual pot fi alese explicit, iar generatorul le folosește când dulapul are nevoie de ele pentru o combinație completă.

## Plan

- Utilizatoarea poate selecta mai multe date de birou și genera ținutele dintr-o singură acțiune. Vede toate propunerile înainte de salvarea în calendar. Propunerile și modificările pe care le aplică rămân disponibile după redeschidere.
- Fiecare dată are propria ținută și propriile piese marcate pentru păstrare. Înlocuirea sau regenerarea unei ținute se aplică datei deschise.
- Poate alege zile recurente de birou, poate scoate o dată din program și poate schimba ora notificărilor. Poate muta o ținută salvată pe o dată liberă. Se mută împreună ținuta, piesele păstrate și notificarea aferentă.
- Notificarea locală deschide ținuta programată pentru data respectivă. Când data este azi, alegerea „Port ținuta” este disponibilă și în detaliile din Plan. Propunerile generează notificări după salvarea în calendar și acordarea permisiunii. Doar confirmarea purtării scrie o înregistrare în istoric.
- Dacă o ținută manuală include o piesă devenită indisponibilă, ținuta rămâne pe data ei, cu opțiunea de refacere și mesaj de ajustare la ora aleasă. La refacere aplicația păstrează piesele marcate încă disponibile și caută să păstreze cât mai multe din combinația inițială.
- Pentru zilele recurente, aplicația pregătește următoarele patru săptămâni și actualizează intervalul când revine în prim-plan.
- Dacă o piesă devine vândută, ținutele viitoare care o includ rămân pe datele lor, inclusiv cele generate prin recurență. Apar „Necesită ajustare” și acțiunea de refacere pentru data respectivă.

## Dulap și procesare locală

- În „Adaugă haine”, categoria se alege înainte de poze. Există opt categorii, de la bluze și cămăși până la accesorii. Generatorul folosește tipurile compatibile ale categoriilor, iar piesele mai vechi păstrează categoria salvată.
- O poză înseamnă o piesă. Pozele din galerie și cele făcute pe rând cu camera primesc categoria lotului. Grila permite schimbarea categoriei, înlocuirea sau scoaterea unei poze și alegerea fundalului original. Numele, culoarea și stilul se pot completa ulterior în Dulap.
- Butonul de adăugare indică numărul de piese gata. Pozele reușite se pot salva, iar cele care au eșuat rămân în lot pentru reîncercare individuală. Pozele salvate și copiile lor mici se citesc de pe iPhone, inclusiv după redeschidere offline.
- O piesă poate fi marcată temporar indisponibilă. Rămâne în dulap, iar generarea și înlocuirile folosesc piesele disponibile.
- Generatorul folosește tipul, culoarea și stilul pieselor pentru a propune combinații potrivite ocaziei. Când Apple Intelligence este disponibil, „Alege cu AI” poate selecta dintre combinațiile deja validate, folosind numai descrierile lor.
- Dulapul, pozele, ținutele și programul se păstrează pe iPhone. Supabase poate fi adăugat ulterior pentru sincronizare sau generare pe server.

## Istoric de purtare

- În detaliile unei piese și în lista „Istoric” se văd numărul de purtări și ultima dată. O ținută este identificată după setul exact de piese, indiferent de ordine sau ocazie. Aceeași combinație se numără o dată pe zi, iar o piesă se numără cel mult o dată pe zi chiar când apare în mai multe ținute purtate.
- O purtare se poate anula pentru data ei. Contoarele se actualizează pentru combinație și piesele ei. Pentru datele din versiunea anterioară se poate recupera ultima alegere care are o dată salvată.
- „Nepurtate niciodată” arată piesele fără purtări înregistrate. „Nepurtate în ultimele 90 de zile” cere cel puțin 90 de zile de la ultima purtare sau, pentru o piesă fără purtări, de la data cunoscută a adăugării. Marcarea ca vândută păstrează fotografia și istoricul piesei și o scoate din sugestiile noi.

## Verificare

1. Adaugă zece poze din trei categorii. Schimbă separat categoria și poza a două piese, apoi verifică restul lotului. Reîncearcă o poză eșuată după salvarea celor reușite și verifică dulapul după redeschidere fără conexiune.
2. Pornește de la o bluză în Dulap, schimbă pantalonii și pantofii, apoi cere o combinație cu toate piesele libere. Pregătește trei date de birou și ajustează doar propunerea din mijloc. Confirmă planul și verifică datele după redeschidere.
3. Confirmă aceeași combinație pentru aceeași zi de mai multe ori, apoi confirmă o altă dată. Verifică purtările exacte, numărătoarea pe piesă, ultima dată și efectul anulării. Marchează o piesă ca vândută și verifică istoricul, sugestiile și ținuta viitoare.
4. Verifică notificarea la ora aleasă și deschiderea ținutei datei exacte. Poveștile și parcursul sunt descrise în [Parcursul WearThis](JOURNEY.md).

## Rulare

Deschide proiectul WearThis.xcodeproj în Xcode și rulează schema WearThis pe un simulator sau pe un iPhone cu iOS 26 ori ulterior. Pentru iPhone-ul fizic, alege echipa Apple în Signing & Capabilities. Testele proiectului rulează din Product → Test.
