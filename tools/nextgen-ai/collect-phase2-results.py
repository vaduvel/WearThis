#!/usr/bin/env python3
"""Read private hosted XCTest attachments; emit development-only measurements."""
import argparse
import collections
import csv
import json
import math
import statistics
from pathlib import Path

def stats(xs):
    a=sorted(xs)
    return {"n":len(a),"median":round(statistics.median(a),4),"p95_nearest_rank":round(a[math.ceil(0.95*len(a))-1],4)} if a else {}

def attachment(folder,prefix):
    dest=folder/"attachments"
    manifest=dest/"manifest.json"
    if not manifest.is_file():
        return None
    files=[a["exportedFileName"] for t in json.loads(manifest.read_text()) for a in t["attachments"]
           if a["suggestedHumanReadableName"].startswith(prefix)]
    if not files:
        return None
    [f]=files
    return json.loads((dest/f).read_text())

def parity(doc):
    return {"n":len(doc["rows"]),"failed":doc["violations"],"compute_request":doc["computeRequest"],
            "tensor_exact":sum(r["tensorByteExact"] for r in doc["rows"]),
            "min_frozen_cosine":min(r["exactInputCosine"] for r in doc["rows"]),
            "min_native_cosine":min(r["nativeInputCosine"] for r in doc["rows"]),
            "load_ms":doc["loadMs"],"lifetime_peak_rss_bytes":doc["lifetimePeakRSSBytes"],
            "failed_rows":[r for r in doc["rows"] if r["id"] in doc["violations"]]}

def axes(rows, labels):
    out={}
    for score,ref in [("rawCategory","category"),("acceptedCategory","category"),
                      ("rawEligibleSubtype","subtype"),("acceptedSubtype","subtype"),
                      ("proposedPrimaryColor","primaryColor"),("proposedSecondaryColors","secondaryColors")]:
        counts=collections.Counter()
        wrong=[]
        by_label=collections.defaultdict(collections.Counter)
        for row in rows:
            expected=labels[row["id"]][ref]
            value=row[score]
            if not expected:
                counts["ungraded"]+=1
                continue
            if score=="proposedSecondaryColors":
                wanted=set() if expected=="none" else set(expected.split(","))
                good=set(value)==wanted
            else:
                good=value==expected
            key="correct" if good else "wrong" if value else "abstained"
            by_label[expected][key]+=1
            counts[key]+=1
            if not good:
                wrong.append({"id":row["id"],"expected":expected,"actual":value,"result":key})
        out[score]={"counts":counts,"by_label":by_label,"wrong_or_abstained":wrong}
    return out

def summarize_full(doc,labels,sustained):
    result={k:v for k,v in doc.items() if k != "rows"}
    rows=doc["rows"]
    result["observed_thermal_states"]=sorted({r["thermal"] for r in rows})
    result["row_count"]=len(rows)
    result["measured_first"]={k:rows[0][k] for k in ["prepareMs","recognitionAndRankingMs","endToProposalMs","footprintBytes"]} if rows else {}
    for key in ["prepareMs","recognitionAndRankingMs","decisionMs","endToProposalMs","nativePreprocessMs","encoderMs"]:
        result["warm_"+key]=stats([r[key] for r in rows[1:] if key in r])
    if not sustained:
        result["axes"]=axes(rows,labels)
    return result

def summarize_matched(doc,anchors):
    out={}
    for r in doc["rows"]:
        method,stage=r["method"],r["stage"]
        block=out.setdefault(method+"/"+stage,{"n":0,"success":0,"footwear_pair":stage=="two-positive-pair","unavailable":[],
                                            "complete_ms":[],"prompt_ms":[],"cache_hits":0,"probes":[]})
        block["n"]+=1
        if not (a:=r.get("reviewAlpha")):
            block["unavailable"].append({"id":r["id"],"reason":r["unavailable"]})
            continue
        block["success"]+=1
        block["complete_ms"].append(r.get("endToEndMs",r.get("sessionPlusRenderMs"))+
            (r.get("sourceDecodeOnceMs",0) if method=="sam" and stage=="initial" else 0))
        if "promptMs" in r:block["prompt_ms"].append(r["promptMs"])
        block["cache_hits"]+=r.get("reusedEmbedding",False)
        f,b=(anchors[r["id"]][k] for k in ["fg","bg"])
        px=[(p["x"],p["y"]) for p in r["marks"]]
        keep=[i for i,p in enumerate(f+b) if all(math.dist(p,q)>=.03 for q in px)]
        fg=[a[i] for i in keep if i<len(f)]
        bg=[a[i] for i in keep if i>=len(f)]
        block["probes"].append({"id":r["id"],"fg":len(fg),"fg_kept":sum(x>=.5 for x in fg),
                                  "bg":len(bg),"bg_retained":sum(x>=.5 for x in bg)})
    for block in out.values():
        for key in ["prompt_ms","complete_ms"]:block[key]=stats(block[key])
        for key in ["fg","fg_kept","bg","bg_retained"]:block[key]=sum(x[key] for x in block["probes"])
    return out

def summarize_sam_thermals(doc):
    rows=doc["rows"]
    o={k:v for k,v in doc.items() if k!="rows"}
    o["state_and_footprint_samples"]=len(rows)
    o["embedding_reuse_count"]=sum(r["embeddingReused"] for r in rows)
    o["iteration_ms"]=stats([r["iterationMs"] for r in rows])
    o["prompt_ms"]=stats([r["promptMs"] for r in rows])
    o["before_iteration_footprint_mib_max"]=max((r["footprintMiB"] for r in rows),default=None)
    o["observed_thermal_states"]=sorted({r["thermalRaw"] for r in rows})
    return o

def main(a):
    with a.labels.open(newline="") as stream:
        labels={r["id"]:r for r in csv.DictReader(stream)}
    anchors=json.loads(a.anchors.read_text())
    root=a.scratch
    results={"parity":{},"photo_to_proposal":{},"sustained":{}}
    full_docs={}
    def add(group,name,prefix):
        d=attachment(root/f"staged-{group}"/name,prefix)
        if d is not None and a.raw_output:
            (a.raw_output/(name+".json")).write_text(json.dumps(d,indent=2,sort_keys=True)+"\n")
        return d
    for group,suffix in [("fp16","MarqoFP16"),("mixed","MarqoMixed"),("fashion","FashionV3")]:
        for op,slot in [("testFullImport","photo_to_proposal"),("testSustained","sustained")]:
            data=add(group+"-cooled",op+suffix,"marqo-phase2-") if slot=="sustained" else None
            if data is None:
                data=add(group+"-repaired",op+suffix,"marqo-phase2-")
            if data is None:
                data=add(group,op+suffix,"marqo-phase2-")
            if data is not None:
                results[slot][suffix]=summarize_full(data,labels,slot=="sustained")
                if slot=="photo_to_proposal" and len(data["rows"])==27:
                    full_docs[suffix]=data["rows"]
        for compute in ["GPU","CPU"]:
            test={"fp16":"testParityFP16","mixed":"testParityMixed"}.get(group)
            if test and (data:=add(group,test+compute,"marqo-phase2-parity-")):
                results["parity"][suffix+"/"+compute]=parity(data)
    if len(full_docs)==3:
        keys=["originalSHA256","canonicalInputSHA256","proposedPrimaryColor","proposedSecondaryColors","paletteEstimated"]
        matrices={m:{r["id"]:r for r in rows} for m,rows in full_docs.items()}
        ids=set(matrices["FashionV3"])
        assert len(ids)==27 and all(set(rows)==ids for rows in matrices.values())
        results["same_input_color_equality"]={k:sum(
            matrices["FashionV3"][i][k]==matrices["MarqoFP16"][i][k]==matrices["MarqoMixed"][i][k]
            for i in ids) for k in keys}
    if p3:=add("fp16-repaired","testPreparedDisplayP3Colorants","marqo-phase2-prepared-p3-layout"):
        results["prepared_p3_layout"]=p3
    if data:=add("sam","testMatchedGuidedWorkload","phase2-matched-guided"):
        results["matched_guided"]=summarize_matched(data,anchors)
    if data:=add("sam","testBoundedSustainedRefinement","phase2-sustained-sam"):
        results["sustained"]["SAM"]=summarize_sam_thermals(data)
    return results

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for key in ["scratch","labels","anchors","output"]:p.add_argument(key,type=Path)
    p.add_argument("--raw-output",type=Path)
    a=p.parse_args()
    if a.raw_output:a.raw_output.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps(main(a),indent=2,sort_keys=True)+"\n")
