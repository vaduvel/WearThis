# Pilot Garments2Look pe metadate

Instrument experimental pentru G06. Intrările sunt cele două JSON-uri Mytheresa verificate. Checkpointurile și datele derivate se scriu în directorul privat, în afara aplicației și a examenului.

## Protocol

- Rezervăm produsele și prefixele de look din testul original feminin. Evaluăm ținutele oficiale eligibile. Validarea folosește un eșantion fix extras din trainul original. Ținutele rămase în train sunt filtrate față de ambele partiții.
- Identitățile egale ca produs sau ca triplet normalizat tip, nume și culoare trec în aceeași grupă. Respingem seturile identice între partiții și păstrăm o singură înregistrare per set în fiecare cohortă de antrenare. Fotografiile pot conține alte duplicate și rămân de verificat.
- Recuperarea primește piesele observate, rolul lipsă și familii de context. Nu se introduc ID-uri în model și nu se folosesc textele de ținută completă, paleta finală, imaginile sau descrierile persoanelor. Catalogul de evaluare este format din piesele partiției de test. Toate brațele văd același inventar per rol.
- La completare, mascăm o singură piesă. La predicția progresivă evaluăm aceeași piesă dintr-un prefix mai scurt, cu rolul cunoscut. Accesoriile sunt un subgrup al țintelor de completare. La rollout mascăm două sau trei piese, rulăm căutare cu lățime opt și măsurăm recuperarea articolelor originale.
- Ordinea straturilor folosește relații consecutive între articole de sus sau piese întregi rezolvate în catalog. Pentru purtare folosim opt acțiuni explicite și neambigue. Contextul este un obiectiv separat. Valorile sunt etichete de catalog și observații despre purtare.
- Comparația principală folosește 8 epoci, 328 actualizări și aceleași partiții pentru seedurile 23 și 71. Alege epoca după media Recall@10 din completare și predicție progresivă pe validare. Comparația cu `--all-per-epoch` este un control de volum cu mai multe actualizări în brațul mixt. Păstrăm rezultatele distincte.

## Reproducere

Rulează din rădăcina worktree-ului, cu Python 3.11, PyTorch 2.7 și NumPy 1.26.

```bash
set -euo pipefail
umask 077
export PYTHONDONTWRITEBYTECODE=1
corpus="$HOME/WearThis-Corpus-Intake-Private"
python_runtime="$corpus/intelligence-v42/work/torch-venv/bin/python"
result="$(mktemp -d "$corpus/WearThis-G06-metadata.XXXXXXXX")"
path=tools/outfit-g06/metadata

"$python_runtime" "$path/prepare.py" --source "$corpus/WearThis_Garments2Look_v1.1" --output "$result/data"
for arm in official mixed; do
  for seed in 23 71; do
    run="$result/controlled/$arm-s$seed"
    mkdir -p "$run"
    "$python_runtime" "$path/train.py" --arm "$arm" --seed "$seed" --epochs 8 --threads 2 \
      --data "$result/data" --output "$run" | tee "$run/training.log"
    extras=()
    if [ "$arm" = mixed ]; then extras=(--mixed); fi
    "$python_runtime" "$path/rollout.py" --data "$result/data" --checkpoint "$run/model.pt" \
      --output "$run/rollout.json" "${extras[@]}"
  done
done
```
