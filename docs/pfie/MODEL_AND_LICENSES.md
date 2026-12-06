# Model and license record

The app needs Apple system frameworks and the local recommendation engine. Current flags set `pfieEnabled` and default `personalizationEnabled` to `true`, and `fashionCLIPEnabled` and `weatherIntegrationEnabled` to `false`. Users can disable personalization from the app. WeatherKit has no configured entitlement or signing permission in this repository. Weather input is manual.

## Optional FashionCLIP

FashionCLIP 2.0 uses a ViT-B/32 image encoder and 512-dimensional projection. The pinned checkpoint revision is `7e3ba62ce16b379a1ab479346b66f192e76f51b7`. The 605,157,890-byte `model.safetensors` was downloaded and independently verified against SHA-256 `4977e3a54929eccf065ce449aeaf296f0e5cb6b28e8798c3c97d67cb2f6dafc9`. The pinned manifest also records configuration, tokenizer, model card and preprocessor hashes. [Model card](https://huggingface.co/patrickjohncyh/fashion-clip), [pinned files](https://huggingface.co/patrickjohncyh/fashion-clip/tree/7e3ba62ce16b379a1ab479346b66f192e76f51b7).

The upstream code license is MIT and the model card declares MIT for its weights. The model card identifies the LAION CLIP starting checkpoint and its separate fashion training collection. This work downloaded the model artifacts and license, with no training images or dataset redistributed. A future release that includes weights needs review of all upstream notices and the distribution terms applicable to that release. [Pinned upstream MIT license](../../tools/pfie-model/LICENSES/FashionCLIP-MIT.txt), [upstream repository](https://github.com/patrickjohncyh/fashion-clip), [base checkpoint](https://huggingface.co/laion/CLIP-ViT-B-32-laion2B-s34B-b79K).

The offline conversion used Python 3.11.14, torch 2.7.1, Transformers 4.53.3 and Core ML Tools 9.0. The converter warned that its tested torch range ends at 2.7.0. The actual conversion and local parity run completed. The [full environment lock](../../tools/pfie-model/requirements.lock) records installed versions. Conversion exports the vision encoder and projection only. The tokenizer prepares prototype vectors offline from three prompts per label set. Runtime inputs are sRGB Float32 NCHW tensors with an explicitly matched Swift/Python center-bilinear crop and the checkpoint's per-channel normalization. This crop differs from the upstream PIL bicubic processor. The app and its PyTorch parity reference both use the same custom pipeline. Optional outputs are normalized embeddings, restricted-category subtype suggestions and relative uncalibrated hints. User metadata takes precedence.

## Conversion evidence

The Mac ran the Swift/Core ML runner against PyTorch using eight synthetic drawings with varied crops, colors and patterns. Inference timing excludes preprocessing and the first prediction. This run measures Mac parity and speed on synthetic examples.

| Package | Model bytes | Median cosine | p5 cosine | Subtype top-1 agreement | Warm p95 on Mac |
|---|---:|---:|---:|---:|---:|
| FP16 | 175,847,615 | 0.999998 | 0.999997 | 8/8 | 18.8 ms |
| INT8 per-channel weights | 88,305,422 | 0.999478 | 0.999209 | 8/8 | 31.8 ms |

The samples of the preprocessing tensors matched exactly on these fixtures. FP16 exceeds the 120 MB model size target. INT8 fits the size target, with `weight.bin` SHA-256 `625794ca7eddc788096e107d8583a2dcfb452c1a0bb69a3d9cd36060ba58e424`. The smoke used eight images. The 100-image and physical-device gates are pending. The app package excludes both artifacts. Missing or corrupt artifacts and lack of a usable Vision mask fall back to manual attributes and local rules.

[Reproduction and device gates](../../tools/pfie-model/README.md)
