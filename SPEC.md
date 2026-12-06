# WearThis pentru iPhone

WearThis propune ținute complete pentru birou din hainele fotografiate de utilizatoare. Pozele pieselor fac parte din fiecare sugestie.

## Azi

- Ecranul arată ținuta salvată pentru azi sau propune una din dulap. Ocazia implicită este Birou. Sunt disponibile și Cumpărături, Ieșire, Eveniment și Vacanță. Când dulapul este incomplet, ecranul indică ce piese mai sunt necesare.
- Utilizatoarea poate porni de la o piesă aleasă din dulap. Generatorul include piesa și o marchează pentru păstrare.
- Poate păstra oricâte piese îi plac. Regenerarea include exact piesele marcate și caută variante pentru celelalte. Fiecare piesă liberă poate fi înlocuită și individual.
- Când toate piesele sunt libere, poate cere o combinație complet nouă. Dacă dulapul permite, generatorul schimbă toate piesele libere. În timpul ajustării, caută variante distincte și oferă revenirea la combinația precedentă.
- „Port ținuta” salvează alegerea pentru ziua respectivă.
- Pentru Birou, propunerile automate folosesc cât mai puține piese etichetate „Casual”. Piesele casual pot fi alese explicit, iar generatorul le folosește când dulapul are nevoie de ele pentru o combinație completă.

## Plan

- Utilizatoarea poate selecta mai multe date de birou și genera ținutele dintr-o singură acțiune. Vede toate propunerile înainte de salvarea în calendar. Propunerile și modificările pe care le aplică rămân disponibile după redeschidere.
- Fiecare dată are propria ținută și propriile piese marcate pentru păstrare. Înlocuirea sau regenerarea unei ținute se aplică datei deschise.
- Poate alege zile recurente de birou, poate scoate o dată din program și poate schimba ora notificărilor. Poate muta o ținută salvată pe o dată liberă. Se mută împreună ținuta, piesele păstrate și notificarea aferentă.
- Notificarea locală deschide ținuta programată pentru data respectivă. Când data este azi, alegerea „Port ținuta” este disponibilă și în detaliile din Plan. Propunerile generează notificări după salvarea în calendar și acordarea permisiunii.
- Dacă o ținută manuală include o piesă devenită indisponibilă, ținuta rămâne pe data ei, cu opțiunea de refacere și mesaj de ajustare la ora aleasă. La refacere aplicația păstrează piesele marcate încă disponibile și caută să păstreze cât mai multe din combinația inițială.
- Pentru zilele recurente, aplicația pregătește următoarele patru săptămâni și actualizează intervalul când revine în prim-plan.

## Dulap și procesare locală

- Pozele se adaugă din cameră sau în loturi din galerie. Apple Vision decupează opțional fundalul pe telefon. Utilizatoarea alege categoria pentru fiecare piesă și poate schimba culoarea și stilul.
- O piesă poate fi marcată temporar indisponibilă. Rămâne în dulap, iar generarea și înlocuirile folosesc piesele disponibile.
- Generatorul folosește tipul, culoarea și stilul pieselor pentru a propune combinații potrivite ocaziei. Când Apple Intelligence este disponibil, „Alege cu AI” poate selecta dintre combinațiile deja validate, folosind numai descrierile lor.
- Dulapul, pozele, ținutele și programul se păstrează pe iPhone. Supabase poate fi adăugat ulterior pentru sincronizare sau generare pe server.

## Verificarea primei versiuni

1. Pleacă de la o ținută de birou, marchează bluza pentru păstrare și regenerează. Dacă există variante pentru ambele, pantalonii și pantofii se schimbă, iar bluza rămâne aceeași. Salvează alegerea.
2. Selectează trei date pentru săptămâna următoare și ajustează a doua propunere. Redeschide aplicația înainte de salvarea în calendar. Verifică ajustarea, prima și a treia ținută, apoi salvează planul.
3. Marchează ca indisponibilă o piesă dintr-o ținută salvată. Refă ținuta, mut-o pe o dată liberă și verifică ținuta și data notificării.
4. Evaluează pe iPhone timpul dintre deschiderea aplicației și alegerea unei ținute pe care ar purta-o. Verifică notificarea la ora setată și consumul de memorie la încărcarea unui lot. Poveștile și parcursul sunt descrise în [Parcursul WearThis](JOURNEY.md).

## Rulare

Deschide proiectul WearThis.xcodeproj în Xcode și rulează schema WearThis pe un simulator sau pe un iPhone cu iOS 26 ori ulterior. Pentru iPhone-ul fizic, alege echipa Apple în Signing & Capabilities. Testele proiectului rulează din Product → Test.
