#!/bin/bash
set -euo pipefail
out="${1:?usage: $0 destination-directory}"
mkdir -p "$out/tokenizer"
fetch() {
  local url="$1" path="$2" sha="$3"
  if [[ ! -f "$path" ]]; then
    curl -fLsS --retry 2 "$url" -o "$path.partial"
    printf '%s  %s\n' "$sha" "$path.partial" | shasum -c -a 256
    mv "$path.partial" "$path"
  fi
  printf '%s  %s\n' "$sha" "$path" | shasum -c -a 256
}
model=https://huggingface.co/Marqo/marqo-fashionSigLIP/resolve/c56244cc94f92419e8369fa71efdaf403b124ce8
tok=https://huggingface.co/timm/ViT-B-16-SigLIP/resolve/41f575766f40e752fdd1383e9565b7f02388c1c4
fetch "$model/open_clip_config.json" "$out/open_clip_config.json" bf024fad1091ed3280e48f8ff2dcdf68785abaa56dad02588c0feed1a6529c42
fetch "$model/open_clip_model.safetensors?download=true" "$out/open_clip_model.safetensors" 88908200434959fa3154ef79d408aac33341e8797fe5ca8ca6f0463aab32e6b3
fetch "$tok/special_tokens_map.json" "$out/tokenizer/special_tokens_map.json" 3a60d3bb0808e7e629845031c2d720d33c2aceee1a6c535255de15d45b9f1ac7
fetch "$tok/tokenizer.json" "$out/tokenizer/tokenizer.json" 83051c8005acc696637fe0c62c711ecee4b59083b4cf07ff9ad5f637eb2a3d2a
fetch "$tok/tokenizer_config.json" "$out/tokenizer/tokenizer_config.json" 8571e0cf70f7ae095c5c544ab94b7967e94c79262202d61604da10cbe426cecb
