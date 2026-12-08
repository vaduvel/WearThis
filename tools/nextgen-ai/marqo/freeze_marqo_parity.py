#!/usr/bin/env python3
"""Generate and freeze generated (never garment-quality labels) Phase 2 probes."""
import argparse
import hashlib
import json
import os
from pathlib import Path

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["TRANSFORMERS_OFFLINE"] = "1"
os.environ["TOKENIZERS_PARALLELISM"] = "false"

import numpy as np
import open_clip
import torch
from PIL import Image, ImageOps
from safetensors.torch import load_file

SHA = "88908200434959fa3154ef79d408aac33341e8797fe5ca8ca6f0463aab32e6b3"
CFG = "bf024fad1091ed3280e48f8ff2dcdf68785abaa56dad02588c0feed1a6529c42"

def sha(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def array(i, w, h):
    y,x = np.mgrid[:h,:w]
    p=i%8
    if p == 0: a=np.stack(((x*0 + 29*i)%256,(y*0 + 73*i)%256,(x*0 + 57*i)%256), -1)
    if p == 1: a=np.stack(((3*x+i*y+11*i)%256,(2*y+i*x)%256,((x//8 ^ y//5)*(11+i))%256),-1)
    if p == 2: a=np.stack((((x*4)//w)*59+6,((y*3)//h)*63+13,((x*4)//w+(y*3)//h)*24+31),-1)
    if p == 3: a=np.stack(((x+y)%11+68,(2*x+y)%9+107,(x+3*y)%7+155),-1)
    if p == 4: a=np.stack(((x*255)//w,(y*255)//h,((x+y)*255)//(w+h)), -1)
    if p == 5: a=np.stack((((x//7+y//11)%2)*255,((x//13)%2)*193,((y//19)%2)*239),-1)
    if p == 6: a=np.random.Generator(np.random.PCG64(817321+i)).integers(0,256,(h,w,3),dtype=np.uint8)
    if p == 7: a=np.stack(((x//9*11)%180+20,((x+y)//13*7)%150+50,(y//15*19)%110+60),-1)
    return a.astype(np.uint8)

def generate(root):
    # Frozen recipe before inference: 40 designed RGB PNGs plus 16 JPEGs
    # (all eight EXIF orientations twice, alternating h/v geometry). No labels.
    dims = [(224,224),(173,301),(403,227),(71,43),(639,481),(1281,719),(997,1291),
            (17,523),(2,3),(801,513),(223,225),(225,223),(2049,1367),(1025,127)]
    rows=[]
    for i in range(56):
        w,h = dims[i%len(dims)]
        extension = "png" if i<40 else "jpg"
        rotation = i-39 if 40<=i<48 else i-47 if i>=48 else 1
        stem=f"mx{i:02d}"
        path=root/(stem+"."+extension)
        orientation=Image.Exif(); orientation[274]=rotation
        pic=Image.fromarray(array(i,w,h))
        if i==0: pic=Image.new("RGB",(w,h),(73,127,191))  # frozen Phase 1 control
        if extension == "png": pic.save(path,compress_level=6)
        else: pic.save(path,quality=92,subsampling=0,exif=orientation)
        rows.append({"id":stem,"image":path.name,"sourceSHA256":sha(path),"orientation":rotation,
                     "encodedWidth":w,"encodedHeight":h,"decodeKind":extension,
                     "inputFile":stem+".f32","referenceFile":stem+".embedding.f32"})
    return rows

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assets",required=True,type=Path)
    parser.add_argument("--out",required=True,type=Path)
    a=parser.parse_args()
    a.out.mkdir(parents=True,exist_ok=True)
    for name,digest in [("open_clip_model.safetensors",SHA),("open_clip_config.json",CFG)]:
        if sha(a.assets/name)!=digest: raise ValueError(f"Unverified: {name}")
    rows=generate(a.out)
    # Persist frozen source manifest before constructing or evaluating a model.
    recipe={"id":"wearthis-marqo-phase2-generated-parity-v1","generatorSHA256":sha(Path(__file__)),
             "numericalGate":{"embeddingCosineStrictlyGreaterThan":0.999,
                 "PNGNormalizedTensorMaxAbs":0.00000012,
                 "JPEGNormalizedTensorMaxAbs":0.04705883,"JPEGNormalizedTensorMeanAbs":0.00784314},
             "reference":"Untouched pinned OpenCLIP tensor transform and model; EXIF transpose before transform",
             "purpose":"Deterministic generated parity only; no quality/calibration/holdout labels","rows":rows}
    (a.out/"source-lock.json").write_text(json.dumps(recipe,sort_keys=True,indent=2)+"\n")
    cfg=json.loads((a.assets/"open_clip_config.json").read_text())
    tmp=a.out/"Marqo-FashionSigLIP-Pinned.json"
    tmp.write_text(json.dumps(cfg["model_cfg"]))
    open_clip.add_model_config(tmp)
    torch.set_num_threads(3)
    model=open_clip.create_model("Marqo-FashionSigLIP-Pinned").eval()
    model.load_state_dict(load_file(a.assets/"open_clip_model.safetensors"),strict=True)
    transform=open_clip.image_transform(224,is_train=False,**cfg["preprocess_cfg"])
    with torch.inference_mode():
        for r in rows:
            with Image.open(a.out/r["image"]) as image: inputs=transform(ImageOps.exif_transpose(image))[None]
            out=model.encode_image(inputs,normalize=True)
            inPath=a.out/r["inputFile"]; refPath=a.out/r["referenceFile"]
            inPath.write_bytes(inputs.numpy().astype("<f4").tobytes()); refPath.write_bytes(out.numpy().astype("<f4").tobytes())
            r["tensorSHA256"]=sha(inPath); r["embeddingSHA256"]=sha(refPath)
    recipe["sourceLockSHA256"]=sha(a.out/"source-lock.json")
    (a.out/"lock.json").write_text(json.dumps(recipe,sort_keys=True,indent=2)+"\n")
    tmp.unlink()

if __name__=="__main__": main()
