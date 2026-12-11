# WearThis G06 · reproducere experimentală

Acest instrument macOS citește o garderobă și cerințe înghețate. Aplicația iOS și schema Neural Stylist rămân la commitul de bază. Intrările de evaluare, imaginile, ieșirile și ponderile sunt stocate în folderul privat al studiului.

## Comportament

- `Project.swift` folosește tipurile PFIE reale pentru disponibilitate, cod vestimentar strict, filtre sezoniere explicite, structură, compatibilitatea pozițiilor, scoruri stilistice și direcția unei corectări. El exportă declarațiile și contextul cu schema certificată înainte de inferența E01–E06.
- `generator.py` explorează roluri reale, cu baze separate, straturi și accesorii. Un buget per pas păstrează reprezentanți pe articol și candidați buni global. Poziția unui pulover poate fi bază sau strat dacă PFIE o permite. Piesele obligatorii sunt păstrate, inclusiv în rafinări. Costurile contextuale folosesc acoperirea, expunerea, temperatura și activitatea. O clasificare sau un nume poate susține o estimare de acoperire. Numai un câmp verificat de ploaie susține protecția confirmată. Grosimea și spațiul necunoscut sub strat generează incertitudine. Istoricul este opțional și modifică blând scorul fără cote pe articole. Istoricul pornește gol în rularea principală.
- `make_pools.py` construiește o singură dată candidații pentru fiecare cerință, fără scoruri preantrenate. Păstrează toate alternativele validate și identifică grupa comparabilă după riscurile funcționale și direcția corectării. O amprentă a candidaților asigură că ablația folosește aceleași ținute și aceleași poziții.
- `score_outfit_transformer.py` adaugă compatibilitatea pe ținuta completă și distanța pentru fiecare pas de completare. Prefixele sunt evaluate pe traiectoriile deja înghețate, astfel încât efectul modelului să poată fi izolat. Variantele CP și CIR separat folosesc același bazin.
- `score_neural.py` rulează checkpointurile originale E01–E06. E04 vede panouri compuse din fotografiile articolelor individuale cu preprocesarea originală ResNet18. Aceasta diferă de fotografia sau ilustrația de ținută purtată din educația profesorului. E05 și E06 sunt studenții pe metadate deja distilați.
- `compare.py` validează amprentele, piesele obligatorii și invarianța la permutarea garderobei și schimbarea atât a UUID-urilor cât și a codurilor publice. Păstrează scorurile și selecțiile nominale în folderul privat. Colajele și indexul permit o comparație separată A/B.

## Rulare

Sunt necesare Xcode, Python 3.11 cu PyTorch și Pillow, directoarele private ale investigației anterioare, rezultatele antrenării experimentale și garderoba pentru evaluare. Modelul și schema se încarcă cu ponderile existente. Evaluatorii citesc exclusiv candidații, cerințele, fotografiile și caracteristicile permise.

```bash
umask 077
export PYTHONDONTWRITEBYTECODE=1 HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1
project_data="$HOME/WearThis-Corpus-Intake-Private"
wardrobe="$project_data/WearThis_Exam_Wardrobe_V1"
prior="$project_data/WearThis_Outfit_Intelligence_Investigation_2026-12-11"
stage="$project_data/WearThis_Experimental_Training_Stage_01"
runtime="$project_data/intelligence-v42/work/torch-venv/bin/python"
result="$(mktemp -d "$project_data/WearThis-G06-replay.XXXXXXXX")"

bash tools/outfit-g06/build.sh "$PWD/.build/G06Host"
host="$PWD/.build/G06Host/G06.app/Contents/MacOS/G06"
python3 -m unittest discover -s tools/outfit-g06 -v
python3 tools/outfit-g06/make_pools.py --wardrobe "$wardrobe" --native "$host" --output "$result/principal"
python3 tools/outfit-g06/make_pools.py --wardrobe "$wardrobe" --native "$host" --output "$result/relabel" --relabel
python3 tools/outfit-g06/make_pools.py --wardrobe "$wardrobe" --native "$host" --output "$result/weather" --weather-replays
python3 tools/outfit-g06/make_pools.py --wardrobe "$wardrobe" --native "$host" --output "$result/intent" --intent-replays

PYTHONPATH="$prior/external/deps_legacy:$prior/external/deps" "$runtime" tools/outfit-g06/score_outfit_transformer.py \
    --prior-study "$prior" --pool "$result/principal/pools.jsonl" --output "$result/principal/transformer.jsonl"
PYTHONPATH="$prior/external/deps" "$runtime" tools/outfit-g06/score_neural.py \
    --training "$stage" --wardrobe "$wardrobe" --run "$result/principal"
PYTHONPATH="$prior/external/deps" "$runtime" tools/outfit-g06/score_neural.py \
    --training "$stage" --wardrobe "$wardrobe" --run "$result/principal" --visual
"$runtime" tools/outfit-g06/compare.py --wardrobe "$wardrobe" --result "$result"
"$runtime" tools/outfit-g06/compare.py --wardrobe "$wardrobe" --result "$result" --neural-gallery
```

## Model fix și Core ML

Rularea separată `probe_coreml.py` folosește PyTorch 2.7.0 și coremltools 9.0. Pentru trasarea acestei surse, NumPy 1.26.4 în director separat a evitat eroarea de conversie cu versiunea mai nouă. Sursa și ponderile OutfitTransformer sunt cele fixate de manifestul studiului anterior. Fișierele exportate sunt un artefact privat de cercetare.

```bash
uv pip install --no-deps --only-binary=:all: --python "$runtime" --target "$result/coreml-deps" 'numpy==1.26.4'
PYTHONPATH="$result/coreml-deps:$prior/external/deps_legacy:$prior/external/deps" "$runtime" \
    tools/outfit-g06/probe_coreml.py --prior-study "$prior" --pool "$result/principal/pools.jsonl" --output "$result/coreml"
```

Modelul exportat consumă vectorii FashionCLIP normalizați ai garderobei și masca de padding. Testul verifică compatibilitatea CP și interogarea CIR. Vectorii catalogului CIR rămân calculați cu modelul original. Timpii sunt obținuți pe CPU-ul Macului. [Conversia PyTorch în Core ML](https://apple.github.io/coremltools/docs-guides/source/convert-pytorch-workflow.html) · [Cuantizarea ponderilor](https://apple.github.io/coremltools/docs-guides/source/opt-quantization-api.html)
