#!/usr/bin/env python3
"""Compare baseline/candidate run receipts without reading ground-truth labels."""
import argparse
import json
import sys
from pathlib import Path
from intake import need, sha_ok

REQUIRED_GUARDS = {
    "non_destructive_originals": True,
    "no_manual_attribute_overwrite": True,
    "pair_requires_explicit_review": True,
    "no_silent_fallback": True,
    "no_silent_drop": True,
    "local_only": True,
}
STATUSES = {"prediction","abstained","unavailable","error"}
METADATA = ("device_class","os_build","execution_environment_id","path_profile","warmup_policy",
            "abstention_policy_id","scorer_revision","protocol_revision","safety_policy_sha256")

def check(manifest, policy, policy_hash, receipts, input_hash):
    need(manifest.get("purpose") == "product_evaluation", "not a verified product manifest contract")
    need(manifest.get("policy_sha256") == policy_hash, "manifest and exact policy file differ")
    for key, value in REQUIRED_GUARDS.items():
        need(policy.get("guards", {}).get(key) is value, f"unsafe/missing policy guard: {key}")
    ids = {x["sample_id"]:x["original"]["sha256"] for x in manifest["samples"] if x["split"]=="holdout"}
    need(len(ids) == 60, "expected exactly 60 distinct holdout samples")
    expected = manifest.get("expected_case_count")
    need(expected in (None, 60), "unexpected case count in manifest metadata")
    common, revision_ids, aggregate = None,set(),{}
    for role, run in zip(("baseline","candidate"),receipts):
        need(run.get("role") == role, f"expected {role} receipt")
        need(run.get("manifest_file_sha256") == input_hash, f"{role} ran against different manifest bytes")
        need(run.get("safety_policy_sha256") == policy_hash, f"{role} did not use frozen policy")
        metadata = tuple(run.get(key) for key in METADATA)
        need(all(isinstance(x,str) and x for x in metadata), f"{role}: incomplete common run metadata")
        need(common is None or metadata == common, "baseline and candidate evaluation configuration differs")
        common=metadata
        revision=run.get("model_configuration_sha256")
        need(sha_ok(revision) and revision not in revision_ids, "missing or duplicate frozen model configuration")
        revision_ids.add(revision)
        need(sha_ok(run.get("prediction_file_sha256")), f"{role}: no pre-scoring prediction commitment")
        need(run.get("prediction_committed_before_label_access") is True, f"{role}: labels opened before commitment")
        outcomes = run.get("outcomes")
        need(isinstance(outcomes,list) and len(outcomes)==60,"run silently omitted or repeated cases")
        seen=set(); counters={key:0 for key in sorted(STATUSES)}
        for row in outcomes:
            sid=row.get("sample_id")
            need(sid in ids and sid not in seen and row.get("original_sha256")==ids[sid],"input identity differs")
            seen.add(sid)
            status=row.get("status")
            need(status in STATUSES,"missing explicit case outcome")
            for key in ("original_modified","manual_attribute_overwritten","automatic_pair_applied","external_upload","silent_fallback"):
                need(row.get(key) is False,f"{role}: prohibited, missing or non-boolean guard event {key}")
            if row.get("fallback_used") is True:
                need(isinstance(row.get("fallback_reason"),str) and bool(row["fallback_reason"].strip()),
                     "fallback used without explicit reason")
            else:
                need(row.get("fallback_used") is False,"missing fallback status")
            counters[status]+=1
        aggregate[role]=counters
    return {"same_holdout_inputs_and_policy": True, "cases_per_run":60,
            "safety_policy_sha256":policy_hash, "receipt_coverage":aggregate,
            "notes":"Checks submitted evidence contracts, not correctness or actual runtime guards; pair calibration is separate."}

def main(argv=None):
    parser=argparse.ArgumentParser(description=__doc__)
    for key in ("manifest","policy","baseline_receipt","candidate_receipt"):
        parser.add_argument(key,type=Path)
    args=parser.parse_args(argv)
    try:
        # Parse immutable snapshots once so checked bytes match the returned hashes.
        manifest=args.manifest.read_bytes()
        policy=args.policy.read_bytes()
        import hashlib
        digest=lambda b:hashlib.sha256(b).hexdigest()
        result=check(json.loads(manifest),json.loads(policy),digest(policy),
                     [json.loads(p.read_bytes()) for p in (args.baseline_receipt,args.candidate_receipt)],digest(manifest))
        print(json.dumps(result,sort_keys=True))
    except (OSError,ValueError,TypeError,KeyError) as err:
        print("RUN_RECEIPTS_REJECTED:",err,file=sys.stderr)
        return 2
    return 0
if __name__=="__main__":
    sys.exit(main())
