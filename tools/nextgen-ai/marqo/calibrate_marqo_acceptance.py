#!/usr/bin/env python3
"""Separate, consented calibration and holdout acceptance for raw device ranks.

Not app runtime, not a way to tune on the sealed 27. See MARQO_PHASE_2.md.
Requires two privacy-preserving JSON arrays whose records independently carry
id, imageSHA256, garmentGroup, sessionGroup, provenance (must be
"independent-consented"), category, and nullable subtype. Groups are stable
opaque aliases, not owner identifiers. Device JSON is the XCTest exported
photo-to-proposal shape, staged with matching new corpus identifiers.
"""
import argparse
import hashlib
import json
import math
import re
from pathlib import Path

Z = 1.6448536269514722  # one-sided 95% Wilson
MIN_ACCEPTS = 30
MIN_LOWER_PRECISION = 0.90
MIN_OBSERVED_PRECISION = 0.95
PROTOCOL = "wearthis-marqo-acceptance-v1"
SHA = re.compile(r"[0-9a-f]{64}")
FIELDS = ("category", "subtype")


def h(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(path):
    return json.loads(path.read_text())


def put(path, data):
    if path.exists():
        raise ValueError(f"Refusing to overwrite immutable output: {path.name}")
    path.write_text(json.dumps(data, sort_keys=True, indent=2, allow_nan=False) + "\n")


def corpus(path):
    rows = read(path)
    if not isinstance(rows, list) or not rows:
        raise ValueError("Missing independent consented rows")
    answer = {}
    seen = set()
    for r in rows:
        for key in ["id","imageSHA256","garmentGroup","sessionGroup","category","provenance"]:
            if not isinstance(r.get(key), str) or not r[key]:
                raise ValueError(f"Missing field {key}")
        if (r["provenance"] != "independent-consented" or re.fullmatch(r"WT\d{3}|mx\d{2}", r["id"])
            or not SHA.fullmatch(r["imageSHA256"]) or r["id"] in answer or r["imageSHA256"] in seen):
            raise ValueError("Development/synthetic/unconsented/duplicate reference not admissible")
        if r.get("subtype") is not None and not isinstance(r["subtype"],str):
            raise ValueError("Subtype must be label or null when not eligible")
        answer[r["id"]] = r
        seen.add(r["imageSHA256"])
    return answer


def disjoint(a,b):
    for k in ["id","imageSHA256","garmentGroup","sessionGroup"]:
        if {r[k] for r in a.values()} & {r[k] for r in b.values()}:
            raise ValueError(f"Calibration/holdout leakage: {k}")


def ranks(x):
    if not x:
        return []
    if not isinstance(x,list):
        raise ValueError("Invalid rank list")
    result=[]
    names=set()
    for p in x:
        label,score=p["label"],float(p["score"])
        if not isinstance(label,str) or not label or label in names or not math.isfinite(score) or abs(score)>1.0001:
            raise ValueError("Invalid category/subtype rank")
        names.add(label); result.append((label,score))
    if result != sorted(result,key=lambda p:(-p[1],p[0])):
        raise ValueError("Rank order must match frozen score-descending/label-ascending policy")
    return result


def predictions(path,data,flavor):
    exported=read(path)
    if exported.get("flavor")!=flavor or exported.get("requestedSustainSeconds")!=0:
        raise ValueError("Wrong model flavor or non-corpus device metrics")
    results={}
    for r in exported["rows"]:
        key=r["id"]
        if key in results or key not in data or data[key]["imageSHA256"] != r.get("originalSHA256"):
            raise ValueError("Predictions do not match exact corpus identity or image hashes")
        cat=ranks(r["categoryRanks"])
        by={group:ranks(xs) for group,xs in r["subtypeRanksByCategory"].items()}
        if set(by) != {label for label,_ in cat}:
            raise ValueError("Missing subtype ranking for some predicted-category scope")
        results[key]=(cat,by)
    if set(results)!=set(data):
        raise ValueError("Missing prediction rows must be explicit empty ranks, not absent")
    return results


def features(rank):
    return (rank[0][1],rank[0][1]-rank[1][1]) if len(rank)>=2 else None


def accept(rank,gate):
    v=features(rank)
    return bool(v and gate and v[0]>=gate["minimumCosine"] and v[1]>=gate["minimumMargin"])


def wilson(good,total):
    if not total:
        return 0.0
    p=good/total
    return (p+Z*Z/(2*total)-Z*math.sqrt((p*(1-p)+Z*Z/(4*total))/total))/(1+Z*Z/total)


def choose(samples):
    events=[]
    for rank,expected,can in samples:
        v=features(rank)
        if can and v:
            events.append((v[0],v[1],rank[0][0]==expected))
    if len(events)<MIN_ACCEPTS:
        return None
    # Finite operating-point search, constrained by a one-sided precision
    # bound. Sort score cuts and suffix-aggregate margin counts in O(n^2).
    cuts=sorted({m for _,m,_ in events},reverse=True)
    mi={m:i for i,m in enumerate(cuts)}
    true=[0]*len(cuts); count=[0]*len(cuts)
    events.sort(key=lambda e:-e[0])
    cursor=0; best=None; best_key=None
    while cursor<len(events):
        s=events[cursor][0]
        while cursor<len(events) and events[cursor][0]==s:
            _,margin,right=events[cursor]; i=mi[margin]; true[i]+=right; count[i]+=1; cursor+=1
        g,n=0,0
        for i,m in enumerate(cuts):
            g+=true[i]; n+=count[i]
            if n<MIN_ACCEPTS or g/n<MIN_OBSERVED_PRECISION or wilson(g,n)<MIN_LOWER_PRECISION: continue
            key=n,g,s,m  # deterministic high-coverage, then precision/conservatism
            if best_key is None or key>best_key:
                best_key=key
                best={"minimumCosine":s,"minimumMargin":m,"calibrationAccepted":n,"calibrationCorrect":g,
                      "calibrationWilsonPrecisionLowerBound":wilson(g,n)}
    return best


def samples(data,outputs,category_gate):
    category,subtype=[],[]
    for key,label in sorted(data.items()):
        cat,subs=outputs[key]
        category.append((cat,label["category"],True))
        if label.get("subtype") is not None:
            scope=cat[0][0] if cat else ""
            conditioned=[(scope+"/"+name,score) for name,score in subs.get(scope,[])]
            subtype.append((conditioned,label["category"]+"/"+label["subtype"],accept(cat,category_gate)))
    return category,subtype


def counts(rows,gate):
    accepted=[pred[0][0]==goal for pred,goal,eligible in rows if eligible and accept(pred,gate)]
    top1=sum(bool(pred and pred[0][0]==goal) for pred,goal,_ in rows)
    right=sum(accepted); n=len(accepted)
    return {"eligible":len(rows),"rawTop1Correct":top1,"acceptedCorrect":right,"acceptedWrong":n-right,
            "abstained":len(rows)-n,"coverage":n/len(rows) if rows else None,
            "acceptedPrecision":right/n if n else None,"acceptedPrecisionLowerBound":wilson(right,n) if n else None}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage",required=True,choices=["calibrate","seal-predictions","evaluate"])
    for k in ("calibration-labels","holdout-labels","predictions","freeze","prediction-seal","artifacts","output"):
        parser.add_argument("--"+k,type=Path)
    parser.add_argument("--flavor",choices=["FP16","INT8MixedDiagnostic","FashionCLIP-v3"])
    a=parser.parse_args()
    if not a.output: parser.error("output required")
    if a.stage=="calibrate":
        if not (a.calibration_labels and a.predictions and a.artifacts and a.flavor):
            parser.error("calibrate requires genuine calibration labels, predictions, artifacts and flavor")
        calibration=corpus(a.calibration_labels)
        out=predictions(a.predictions,calibration,a.flavor)
        cats,_=samples(calibration,out,None)
        cat_gate=choose(cats)
        _,subs=samples(calibration,out,cat_gate)
        sub_gate=choose(subs)
        put(a.output,{"protocol":PROTOCOL,"flavor":a.flavor,"artifactLockSHA256":h(a.artifacts),
            "calibrationLabelSHA256":h(a.calibration_labels),"calibrationPredictionSHA256":h(a.predictions),
            "categoryGate":cat_gate,"subtypeGate":sub_gate,
            "constraints":{"minimumAccepted":MIN_ACCEPTS,"minimumObservedPrecision":MIN_OBSERVED_PRECISION,
                           "minimumWilsonPrecisionLowerBound":MIN_LOWER_PRECISION,"oneSided95Z":Z},
            "policy":"No threshold means abstain; subtype requires accepted category; protocol is research-only.",
            "calibrationResults":{"category":counts(cats,cat_gate),"subtype":counts(subs,sub_gate)}})
    elif a.stage=="seal-predictions":
        if not (a.freeze and a.predictions and a.artifacts):
            parser.error("seal-predictions requires freeze, predictions and artifact lock")
        frost=read(a.freeze)
        if frost.get("protocol")!=PROTOCOL or frost["artifactLockSHA256"]!=h(a.artifacts):
            raise ValueError("Changed artifact or calibration protocol")
        if read(a.predictions).get("flavor")!=frost["flavor"]:
            raise ValueError("Wrong holdout flavor")
        put(a.output,{"protocol":PROTOCOL,"freezeSHA256":h(a.freeze),"predictionSHA256":h(a.predictions),
                      "artifactLockSHA256":h(a.artifacts)})
    else:
        if not (a.freeze and a.prediction_seal and a.predictions and a.artifacts and a.calibration_labels and a.holdout_labels):
            parser.error("evaluate requires both independent corpora, freeze, pre-label prediction seal, predictions and artifact lock")
        f=read(a.freeze); s=read(a.prediction_seal)
        if f.get("protocol")!=PROTOCOL or s!={"protocol":PROTOCOL,"freezeSHA256":h(a.freeze),
                "predictionSHA256":h(a.predictions),"artifactLockSHA256":h(a.artifacts)}:
            raise ValueError("Holdout prediction seal invalid")
        if f["artifactLockSHA256"]!=h(a.artifacts) or f["calibrationLabelSHA256"]!=h(a.calibration_labels):
            raise ValueError("Changed artifact or calibration labels")
        cal=corpus(a.calibration_labels); hold=corpus(a.holdout_labels); disjoint(cal,hold)
        out=predictions(a.predictions,hold,f["flavor"])
        cats,subs=samples(hold,out,f["categoryGate"])
        put(a.output,{"protocol":PROTOCOL,"flavor":f["flavor"],"category":counts(cats,f["categoryGate"]),
            "subtype":counts(subs,f["subtypeGate"]),"freezeSHA256":h(a.freeze),
            "holdoutLabelSHA256":h(a.holdout_labels),"predictionSealSHA256":h(a.prediction_seal),
            "limitation":"Hashes detect changed files; do not establish consent, blinding or chronology by themselves."})


if __name__=="__main__":
    main()
