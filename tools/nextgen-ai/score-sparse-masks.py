#!/usr/bin/env python3
"""Compare normalized, top-left sparse anchors on private full-frame mask evidence.

Use human anchors disjoint from assistance marks; report hits and contamination,
not accuracy by pixel or IoU. Never pass a cropped cutout as a full-frame mask.
"""
import argparse
import json
import math
import statistics
from pathlib import Path
from PIL import Image, ImageOps

def pixels(im,x,y):
    px = int(im.width*x)
    py = int(im.height*y)
    patch = [im.getpixel((u,v))/255 for u in range(max(0,px-1),min(im.width,px+2))
                                  for v in range(max(0,py-1),min(im.height,py+2))]
    return statistics.median(patch)

def take_mask(folder,identity):
    path = folder / (identity+".png")
    if not path.is_file():
        return None
    with Image.open(path) as src:
        im = ImageOps.exif_transpose(src).convert("L")
        return im

def score(a):
    anchors=json.loads(a.anchors.read_text())
    marks=json.loads(a.prompts.read_text())
    adaptive = {(r["method"],r["id"]):r.get("reviewAlpha") for r in
                json.loads(a.adaptive.read_text())["rows"]} if a.adaptive else {}
    output={}
    folders = {f.name:f for f in a.masks}
    methods = set(folders)
    if a.adaptive:
        methods |= {"adaptive-highResolution","adaptive-pair","adaptive-iterative"}
    for method in sorted(methods):
        report={}
        for ident, refs in anchors.items():
            ordered=refs["fg"]+refs["bg"]
            use=[i for i,p in enumerate(ordered)
                 if all(math.dist(p,q)>=0.03 for q in marks.get(ident,[]))]
            if method in folders:
                mask=take_mask(folders[method],ident)
                alpha=[pixels(mask,*p) for p in ordered] if mask else None
            else:
                alpha=adaptive.get((method.removeprefix("adaptive-"),ident))
            if alpha is None:
                report[ident]={"available":False}
                continue
            assert len(alpha)==len(ordered)
            fg=[alpha[i] for i in use if i < len(refs["fg"])]
            bg=[alpha[i] for i in use if i >= len(refs["fg"])]
            report[ident]={"available":True,"fg_hits":sum(v>=0.5 for v in fg),"fg_n":len(fg),
                           "bg_contaminated":sum(v>=0.5 for v in bg),"bg_n":len(bg),
                           "excluded_near_prompt":len(ordered)-len(use)}
        result={"reports":report}
        for key in ["fg_hits","fg_n","bg_contaminated","bg_n"]:
            result[key]=sum(x.get(key,0) for x in report.values())
        output[method]=result
    return output

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("anchors",type=Path)
    p.add_argument("prompts",type=Path,help="Map fixture IDs to normalized assisted point pairs. Shared exclusion across all methods.")
    p.add_argument("output",type=Path)
    p.add_argument("--adaptive",type=Path)
    p.add_argument("--masks",nargs="+",type=Path)
    a=p.parse_args()
    a.output.write_text(json.dumps(score(a),indent=2,sort_keys=True)+"\n")
