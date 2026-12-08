#!/usr/bin/env python3
"""Stage and rewrite a scratch Lab XCTest runner. No install or signing."""
import argparse
import hashlib
import pathlib
import plistlib
import re
import shutil
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/pfie-model"))
from stage_lab_v3 import ADDITIONS, vocabulary  # noqa: E402
from prepare_smart_import_qa import LOCK_PATH, file_entry, read_json_object, verify_pair  # noqa: E402

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("derived", "output", "model", "v2", "v3", "fixtures", "hashes"):
        parser.add_argument(name, type=pathlib.Path)
    parser.add_argument("v3_sha256")
    parser.add_argument("--asset", action="append", type=pathlib.Path, default=[])
    a = parser.parse_args()
    products = a.derived / "Build/Products"
    source = products / "Debug-iphoneos/WearThis.app"
    app = a.output / "WearThisLabProbe.app"
    test = app / "PlugIns/WearThisTests.xctest"
    source_info = plistlib.loads((source / "Info.plist").read_bytes())
    if source_info.get("CFBundleIdentifier") != "ro.wearthis.ios.lab":
        raise ValueError("build scratch Lab with Lab bundle identifier")
    lock = read_json_object(LOCK_PATH)
    verify_pair(a.model, a.v2, lock)
    v3 = file_entry(a.v3)
    if a.v3_sha256 != v3["sha256"] or v3["bytes"] > 1_000_000:
        raise ValueError("wrong v3 artifact")
    if vocabulary(a.v3) != vocabulary(a.v2) | {("subtype", label) for label in ADDITIONS}:
        raise ValueError("wrong v3 taxonomy")
    verify_pair(a.model, a.v3, {**lock, "prototypeVersion": 3, "prototypes": v3})
    hashes = read_json_object(a.hashes)
    if len(hashes) != 27:
        raise ValueError("wrong corpus count")
    for filename, digest in hashes.items():
        if not re.fullmatch(r"WT[0-9]{3}\.[A-Za-z0-9]+", filename):
            raise ValueError("invalid fixture name")
        contents = (a.fixtures / filename).read_bytes()
        if hashlib.sha256(contents).hexdigest() != digest:
            raise ValueError(f"unapproved fixture bytes: {filename}")
    a.output.mkdir()
    shutil.copytree(source, app, symlinks=True)
    shutil.copytree(a.model, app / "FashionCLIP.mlmodelc", symlinks=True)
    for version, path in [(2, a.v2),(3, a.v3)]:
        shutil.copyfile(path, app / f"FashionCLIP-prototypes-v{version}.json")
    fixtures = test / "MatrixFixtures"
    fixtures.mkdir()
    for filename in hashes:
        shutil.copyfile(a.fixtures / filename, fixtures / filename)
    shutil.copyfile(a.hashes, fixtures / "hashes.json")
    for asset in a.asset:
        if asset.is_dir():
            shutil.copytree(asset, app / asset.name, symlinks=True)
        else:
            assert not (app / asset.name).exists()
            shutil.copyfile(asset, app / asset.name)
    [xcrun] = list(products.glob("*.xctestrun"))
    def replace_paths(obj):
        if isinstance(obj, str):
            return obj.replace("__TESTROOT__/Debug-iphoneos/WearThis.app", str(app.resolve()))
        if isinstance(obj, dict):
            return {k: replace_paths(v) for k, v in obj.items()}
        if isinstance(obj, list):
            return [replace_paths(v) for v in obj]
        return obj
    cfg = replace_paths(plistlib.loads(xcrun.read_bytes()))
    if "TestConfigurations" in cfg:
        for co in cfg["TestConfigurations"]:
            co["TestTargets"] = [t for t in co["TestTargets"] if t.get("BlueprintName") == "WearThisTests"]
        targets = [t for co in cfg["TestConfigurations"] for t in co["TestTargets"]]
    else:
        cfg = {k:v for k,v in cfg.items() if not isinstance(v,dict) or not v.get("BlueprintName") or v["BlueprintName"] == "WearThisTests"}
        targets = [v for v in cfg.values() if isinstance(v,dict) and v.get("BlueprintName") == "WearThisTests"]
    if len(targets) != 1 or targets[0]["TestHostPath"] != str(app.resolve()):
        raise ValueError("expected exactly one hosted Lab unit-test target")
    targets[0]["DependentProductPaths"] = [v for v in targets[0].get("DependentProductPaths",[]) if "WearThisUITests-Runner.app" not in v]
    (a.output / "Probe.xctestrun").write_bytes(plistlib.dumps(cfg))
    print("Approved fixture count:", len(hashes))
    print("FashionCLIP v2:", file_entry(a.v2)["sha256"], "v3:", v3["sha256"])
    print("FashionCLIP compiled model lock verified.")

if __name__ == "__main__":
    main()
