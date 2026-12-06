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

## v1.1 validation

The pinned files and INT8 checksum were verified again. The 114 distinct garment crops cover 13 labels from the public Open Images validation split. Per-image metadata records authors, source links, CC BY 2.0 license links and crop checksums. Google uses a separate CC BY 4.0 license for annotations. Crops and weights live in the ignored local validation directory. The evaluation uses assigned dataset labels for categories and for subtypes where the annotation can be mapped directly. [Open Images description and licensing](https://storage.googleapis.com/openimages/web/factsfigures_v7.html).

On the Mac, INT8 achieved 0.99727 median cosine, 0.97709 p5, 111/114 category top-1 agreements and 113/114 subtype agreements against the PyTorch reference. The custom preprocessing and upstream bicubic embeddings had 0.99184 median cosine and 0.96900 p5. Sampled Swift and custom Python tensors differed by as much as 0.27018 normalized units on these JPEG crops. The tested embedding and category parity targets passed. Cold Core ML load was 2,458 ms, preprocessing p95 was 7.91 ms and warm prediction p95 was 16.99 ms. [Validation tool](../../tools/pfie-model/validate.py).

On the same 114 images, FP16 measured 0.99756 median cosine, 0.97738 p5 and 112/114 category top-1 agreements. The 175,847,615-byte artifact exceeds the release size limit. Its recorded warm p95 was 27.69 ms. The two Mac-format samples ran with different concurrent host workloads, so the latency difference does not establish a performance ranking. The comparable inputs and output sizes make INT8 the candidate for physical evaluation.

Against the annotated labels, broad category top-1 was 91/114. The confidence filter suggested 69 categories, 60 of them correct. Category-constrained subtype was 60/78 before abstention and 50/53 among suggestions, with 25 withheld. Category recognition is a diagnostic only. Style, pattern and formality lack independent labels in this sample. Actual phone latency, memory, energy, thermal behavior and owner distribution approval remain outstanding. Model and prototype version checks cover existing photos. The optional runtime prepares revision-aware suggestions and accepts only explicit confirmations. A garment's confirmed category and attributes remain authoritative.

## Compatibility research

| Approach | What maps to WearThis | Availability and deployment decision |
|---|---|---|
| FashionCLIP | Image attributes and optional similarity between garments in the same category and role | Pinned MIT-declared vision checkpoint and measured 88.31 MB INT8 export. Numerical parity measured on macOS. No measured improvement in owner-rated outfits or iPhone inference yet. [Paper](https://www.nature.com/articles/s41598-022-23052-9). |
| Type-aware embeddings | Different comparison spaces for matching a similar garment and pairing complementary types | BSD-3-Clause PyTorch code and a public Polyvore training artifact. The reviewed project offers no verified Core ML release, phone latency or redistributable commercial weights. Polyvore image rights require separate verification. The local role table applies the architectural insight without any imported weights. [Authors' repository](https://github.com/mvasil/fashion-compatibility). |
| OutfitTransformer | Outfit-level context across several types | The paper uses separate image/text encoders and a transformer trained on Polyvore. Unofficial implementations and separate checkpoints exist. Official iOS artifact, release rights, model size and application latency were unverified. [Paper](https://arxiv.org/abs/2204.04812), [example checkpoint](https://huggingface.co/FlorindoDev/OutfitTransformer-weights). |
| Outfit graphs | Explicit role relationships with neighborhood and cross-item evidence | Graph models publish methods evaluated on Polyvore. No verified commercial Core ML checkpoints, complete training-image rights, size or latency were established for this app. [NGNN paper](https://arxiv.org/abs/1902.08009), [context-aware graph paper](https://openaccess.thecvf.com/content_CVPR_2019/html/Cucurull_Context-Aware_Visual_Compatibility_Prediction_CVPR_2019_paper.html). |
| Personalized outfit coordination | User evidence scoped to owned pieces and occasions | HFGN models relations among users, outfits and items. A redistributable mobile artifact and relevant per-user improvement on small local wardrobes were unverified. WearThis keeps a sparse local learner and evaluates chronological pairs separately. [HFGN paper](https://doi.org/10.1145/3397271.3401080). |

[Reproduction and device gates](../../tools/pfie-model/README.md)
