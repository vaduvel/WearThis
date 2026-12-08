#!/usr/bin/env python3
"""Aggregate private normalized XCTest attachments; export counts, no media."""
import argparse
import collections
import csv
import json
import math
import statistics
from pathlib import Path

def stats(values):
    xs=sorted(values)
    return {"n":len(xs),"median":round(statistics.median(xs),4),
            "p95_nearest_rank":round(xs[math.ceil(0.95*len(xs))-1],4)} if xs else {}

def raw_outcome(rows, truth, key, label):
    counts=collections.Counter()
    exceptions=[]
    per_label=collections.defaultdict(collections.Counter)
    for row in rows:
        wanted=truth[row["id"]][label]
        value=row[key]
        status="unscored" if not wanted else "abstained" if not value else "correct" if value==wanted else "wrong"
        counts[status]+=1
        if wanted:
            per_label[wanted][status]+=1
        if status in {"abstained","wrong"}:
            exceptions.append({"id":row["id"],"expected":wanted,"observed":value,"status":status})
    return {"counts":dict(counts),"by_expected_label":dict(per_label),"exceptions":exceptions}

def load_attachment(stage,slug):
    folder=stage/"attachments"
    manifest=json.loads((folder/"manifest.json").read_text())
    matches=[a["exportedFileName"] for test in manifest for a in test["attachments"]
             if a["suggestedHumanReadableName"].startswith(slug)]
    [file]=matches
    return json.loads((folder/file).read_text())

def main(a):
    with a.labels.open(newline="") as stream:
        truth={r["id"]:r for r in csv.DictReader(stream)}
    out={}
    if a.baseline:
        src=load_attachment(a.baseline,"fashion-vision-device-results")
        raw={}
        for v in [2,3]:
            rows=[dict(r,categoryTop1=r["categoryScores"][0]["label"] if r["categoryScores"] else "") for r in src["rows"] if r["version"]==v]
            raw[str(v)]={"category":raw_outcome(rows,truth,"categoryTop1","category")}
            if all("rawSubtypeTop1" in row for row in rows):
                raw[str(v)]["subtypeGivenRawPredictedCategory"]=raw_outcome(rows,truth,"rawSubtypeTop1","subtype")
        out["baselineRawTop1"]=raw
    if a.marqo:
        src=load_attachment(a.marqo,"marqo-device")
        out["marqo"]={"thermal":[src["thermalStart"],src["thermalEnd"]],"controls":src["controls"],"results":{}}
        for flavor in ["FP16","INT8Weights"]:
            rows=[r for r in src["rows"] if r["flavor"]==flavor]
            out["marqo"]["results"][flavor]={"rawCategory":raw_outcome(rows,truth,"categoryTop1","category"),
                "rawSubtypeGivenRawPredictedCategory":raw_outcome(rows,truth,"subtypeTop1GivenPredictedCategory","subtype"),
                "warmPredictMs":stats([r["predictionMs"] for r in rows[1:]]),
                "warmTensorLoadMS":stats([r["tensorLoadMs"] for r in rows[1:]]),
                "warmDotRankMs":stats([r["classifyMs"] for r in rows[1:]]),
                "firstPredictMs":rows[0]["predictionMs"],"modelLoadMs":rows[0]["loadMs"]}
    if a.marqo_diagnostic:
        out["marqoDiagnostic"]=load_attachment(a.marqo_diagnostic,"marqo-compute-reference-diagnostic")
    if a.sam:
        rows=load_attachment(a.sam,"SAM2TinyMeasurements")
        warm=rows[1:]
        metric=lambda key:stats([r["measurement"][key] for r in warm])
        assist=[r for r in rows if r["finalCount"]>1]
        out["sam"]={"n":len(rows),"cold":rows[0]["measurement"],"coldWith3PromptsMs":rows[0]["elapsedMS"],
                    "warmDecodeMs":metric("imageDecodeMS"),"warmPreprocessMs":metric("preprocessMS"),
                    "warmEncodeMs":metric("encodeMS"),"warmMaskRenderMs":metric("maskRenderMS"),
                    "warmFirstTapMs":stats([r["measurement"]["promptMS"][0] for r in warm]),
                    "warmRepeatedSamePromptsMs":stats([r["measurement"]["promptMS"][2] for r in warm]),
                    "sevenAssistFirstMultiTapMs":stats([r["measurement"]["promptMS"][1] for r in assist]),
                    "sevenAssistRepeatMultiTapMs":stats([r["measurement"]["promptMS"][2] for r in assist]),
                    "warmThreeTapE2EMs":stats([r["elapsedMS"] for r in warm]),
                    "peakMeasuredFootprintMiB":max(r["processLifetimePeakMiB"] for r in rows),
                    "thermalStates":sorted({r["thermalStateRaw"] for r in rows})}
    if a.adaptive:
        rows=load_attachment(a.adaptive,"adaptive-priority-device")["rows"]
        out["adaptive"]={}
        for method in ["highResolution","iterative","pair"]:
            rx=[r for r in rows if r["method"]==method]
            accepted=[r for r in rx if "reviewAlpha" in r]
            out["adaptive"][method]={"attempted":len(rx),"success":len(accepted),"e2eMs":stats([r["elapsedMs"] for r in accepted]),
                "missing":[{"id":r["id"],"reason":r["reason"]} for r in rx if "reason" in r]}
    if a.biref:
        s=load_attachment(a.biref,"birefnet-CPU_ONLY-benchmark")
        rows=s["rows"]
        out["biref"]={k:v for k,v in s.items() if k not in ["rows","warmup"]}
        out["biref"]["n"]=len(rows)
        out["biref"]["warmE2EMs"]=stats([r["e2eMS"] for r in rows])
    return out

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("labels",type=Path)
    p.add_argument("output",type=Path)
    for k in ["baseline","marqo","marqo-diagnostic","sam","biref","adaptive"]:
        p.add_argument("--"+k,type=Path)
    a=p.parse_args()
    a.output.write_text(json.dumps(main(a),indent=2,sort_keys=True)+"\n")
