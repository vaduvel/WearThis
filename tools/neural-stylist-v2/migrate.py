"""Private, read-only-source migration for the Neural Stylist v2 research pilot."""
import argparse
from collections import Counter, defaultdict
from copy import deepcopy
from functools import lru_cache
import hashlib
import json
import math
from pathlib import Path
import unicodedata
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
SCHEMA = json.loads((HERE / "feature_schema.json").read_text())
FIELDS = {f["key"]: f for f in SCHEMA["item_fields"] + SCHEMA["context_fields"]}
DIMS = SCHEMA["dimensions"]
VOTES = {"a": 1, "b": 0, "left": 1, "right": 0, "tie": .5}
ROLES = dict(footwear="shoes", mid_layer="mid", outerwear="outer", layer="outer", top_or_dress="top",
             dress="one_piece", accessory_bag="bag", accessory_scarf="scarf")


def key(s):
    if not isinstance(s, str):
        return s
    s = "".join(c for c in unicodedata.normalize("NFKD", s.lower()) if not unicodedata.combining(c))
    return "_".join(s.replace("-", " ").split())


def vote(value):
    if isinstance(value, dict):
        if value.get("uncertain") or value.get("status") == "uncertain":
            return None
        value = value.get("preferred", value.get("preference", value.get("value")))
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return value if value in (0, .5, 1) else None
    return VOTES.get(key(value)) if isinstance(value, str) else None


def rows(path):
    raw = path.read_text(encoding="utf-8")
    return json.loads(raw) if raw.lstrip().startswith("[") else jsonl(raw)


def jsonl(raw):
    return [json.loads(line) for line in raw.splitlines() if line.strip()]


def emit(path, items):
    with path.open("w", encoding="utf-8") as f:
        for item in items:
            f.write(json.dumps(item, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n")


@lru_cache(maxsize=None)
def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def verified(path, expected):
    if not expected or digest(path) != expected:
        raise ValueError(f"Image hash mismatch: {path.name}")
    return expected


def caches(*paths):
    out = {}
    for path in paths:
        for entry in rows(path):
            values = entry["values"]
            if len(values) != 768 or not all(math.isfinite(x) for x in values):
                raise ValueError(f"Invalid visual vector for {entry['id']}")
            if entry["id"] in out and out[entry["id"]] != entry:
                raise ValueError(f"Conflicting visual vectors for {entry['id']}")
            out[entry["id"]] = entry
    return out


TYPES = {
    "knit_top": "sweater", "v_neck_sweater": "sweater", "turtleneck": "sweater", "wide_leg_trousers": "tailored_trousers",
    "flowy_skirt": "skirt", "running_sneakers": "running_shoes", "button_up_shirt": "button_down_shirt",
    "t_shirt": "tee", "striped_t_shirt": "tee", "longsleeve": "tee", "flared_trousers": "trousers",
    "straight_trousers": "trousers", "tapered_trousers": "trousers", "pants": "trousers", "shirt": "casual_shirt",
    "casual_dress": "day_dress", "wide_leg_jeans": "jeans", "midi_skirt": "skirt",
}
COLORS = {**{k: "beige" for k in ("cream", "ivory", "camel", "taupe", "nude", "sand")},
          **{k: "gray" for k in ("grey", "charcoal", "gri", "gri_inchis")},
          **{k: "red" for k in ("burgundy", "wine", "bordeaux", "visiniu")},
          **{k: "pink" for k in ("dusty_rose", "dusty_pink", "roz_pudrat")},
          **{k: "blue" for k in ("indigo", "denim_blue", "light_blue", "medium_blue", "cobalt", "cobalt_blue", "blue_denim")},
          **{k: "green" for k in ("olive", "forest_green", "sage")},
          **{k: "brown" for k in ("chocolate", "chocolate_brown", "olive_brown", "maro")},
          "off_white": "white", "negru": "black", "alb": "white", "albastru": "blue", "crem": "beige", "bleumarin": "navy",
          "black_and_cream": "black", "pale_yellow": "yellow"}


def clean(prefix, raw):
    out = {}
    for k, v in raw.items():
        field = FIELDS.get(prefix + k)
        if not field or v is None:
            continue
        options = field.get("values")
        if field["kind"] == "multi":
            vals = v if isinstance(v, list) else [v]
            v = sorted({key(t) for t in vals if isinstance(t, str) and key(t) in options})
            if not v and vals:
                continue
        elif options is not None:
            v = key(v)
            if v not in options:
                continue
        elif field["kind"] == "bool" and not isinstance(v, bool):
            continue
        elif field["kind"] == "number" and (isinstance(v, bool) or not isinstance(v, (int, float))
                                          or not field.get("min", -math.inf) <= v <= field.get("max", math.inf)):
            continue
        out[k] = v
    return out


def attrs(source, **add):
    """Preserve all supported canonical fields; explicit values beat inferred aliases."""
    from data_contract import normalize_attrs
    return normalize_attrs(source, FIELDS, TYPES, COLORS, add)[0]


def contexts(raw):
    from data_contract import normalize_context
    return normalize_context(raw, FIELDS)[0]


def item(assets, identifier, role, state=None):
    out = deepcopy(assets[identifier])
    role = key(role)
    out["role"] = ROLES.get(role, role)
    if out["role"] == "top" and (out["attrs"].get("canonical_type", "").endswith("_dress") or out["attrs"].get("canonical_type") in {"evening_gown", "sundress", "jumpsuit", "romper", "dungarees"}):
        out["role"] = "one_piece"
    if out["role"] not in FIELDS["role"]["values"]:
        raise ValueError(f"{identifier} has unsupported role: {role}")
    out["state"] = clean("state.", state or {})
    return out


def styled(assets, outfit):
    out = []
    from data_contract import normalize_state
    for g in outfit["items"]:
        state, _ = normalize_state(g, FIELDS)
        out.append(item(assets, g["garment_id"], g["role"], state))
    return out


def dict_side(assets, d):
    return [item(assets, identifier, role) for role, identifier in d.items() if isinstance(identifier, str) and identifier]


def asset(identifier, features, source, img=None, sha=None, embed=None, embed_img=None, origin=None):
    o = {"id": identifier, "attrs": features, "provenance": {"source": source, **(origin or {})}}
    if isinstance(o["provenance"].get("source_manifest"), dict):
        from data_contract import normalize_attrs
        _, receipt = normalize_attrs(o["provenance"]["source_manifest"], FIELDS, TYPES, COLORS)
        o["provenance"]["attribute_migration"] = receipt
    o["provenance_kind"] = ("declared_synthetic" if source in {"Dot_W03-W06", "Owner_Visual_Library_W03", "Fashion_Academy_02"} else "observed_image")
    if img is not None:
        o["photo_sha256"] = verified(img, sha)
        o["provenance"]["image_path"] = str(img)
    if embed is not None:
        o["embedding_input_sha256"] = verified(embed_img or img, embed["sha256"])
        o["embedding"] = embed["values"]
    return o


def pair(identifier, group, split, modality, a, b, context, overall, dimensions, audit):
    from data_contract import normalize_context, normalize_evidence
    ctx, ctx_report = normalize_context(context, FIELDS)
    audit = {**audit, "context_migration": ctx_report}
    result = {"id": identifier, "group": group, "split": split, "modality": modality, "a": a, "b": b,
              "context": ctx, "targets": {"overall": overall, "dimensions": {k:dimensions.get(k) for k in DIMS}},
              "audit": audit}
    original = audit.get("original", {})
    for side in ("a", "b"):
        evidence, receipt = normalize_evidence(original.get(side + "_evidence"), SCHEMA["relation_fields"])
        result[side + "_evidence"] = evidence
        audit[side + "_evidence_migration"] = receipt
    return result


def dot_context(r):
    text = key(r.get("context_ro") or r.get("scenario_ro") or r.get("brief") or "")
    text = text.replace(",", "")
    code = r.get("context_code")
    d = {"occasion": code} if code and code != "autumn" else {}
    for token, label in (("birou","office"),("sedinta","client_meeting"),("weekend","weekend"),("cumparaturi","errands"),
                         ("naveta","commute"),("pranz","casual"),("cafea","casual"),("zilnic","everyday"),("plimbare","casual")):
        if token in text:
            d.setdefault("occasion", label)
    if code == "autumn" or "toamna" in text:
        d["season"] = "autumn"
    if "primavara" in text:
        d["season"] = "spring"
    if "interior" in text:
        d["exposure"] = "indoor"
    if "afara" in text:
        d["exposure"] = "outdoor"
    if "business_casual" in text:
        d["dress_code"] = "business_casual"
    if "naveta" in text:
        d["activity"] = "commute"
    if "plimbare" in text:
        d["activity"] = "walking"
    return d


# Garment-level observations only. Never copy a pair verdict into an input.
DOT_ITEMS = {
 "03": [
   "cardigan pink fabric=knit", "sweater beige fabric=knit silhouette=voluminous neckline=crew",
   "tee black neckline=crew", "button_down_shirt white", "jeans blue fabric=denim leg_cut=straight",
   "jeans blue fabric=denim leg_cut=skinny", "tailored_trousers gray leg_cut=wide_leg",
   "a_line_skirt black length=midi silhouette=a_line", "sneakers white", "loafers black", "ankle_boots black",
   "ballet_flats beige", "blazer beige", "trench_coat beige", "puffer_jacket black", "crossbody brown"],
 "05": [
   "sweater brown neckline=turtleneck fabric=knit", "tee white", "sweater red neckline=crew fabric=knit",
   "knitted_vest green neckline=v_neck fabric=knit", "jeans blue fabric=denim leg_cut=bootcut",
   "tailored_trousers beige leg_cut=straight", "tailored_trousers brown leg_cut=wide_leg",
   "a_line_skirt black length=midi surface_texture=glossy", "knee_high_boots brown shaft_height=knee_high",
   "ankle_boots beige shaft_height=ankle", "sandals beige toe_shape=open", "sneakers white secondary_colors=green",
   "blazer navy", "overcoat beige", "utility_jacket green", "scarf beige pattern=stripes"],
 "06": [
   "scarf blue", "scarf yellow", "scarf pink", "handbag red", "blazer brown pattern=plaid", "blazer beige",
   "tee white pattern=stripes secondary_colors=black", "button_down_shirt blue", "ballet_flats beige",
   "pumps red toe_shape=pointed", "ankle_boots brown shaft_height=ankle", "sneakers black"],
}
DOT_AXES = {
 "footwear_balance":"W03-P01-C1 W03-P01-C2 W05-C01 W05-C02 W05-C03 W05-C07 W05-C08 W06-C01 W06-C02 W06-C03 W06-C04",
 "visual_weight":"W03-P02-C2 W04-P02-C1",
 "volume_balance":"W03-P06-C1 W04-P03-C1 W05-C18",
 "color_placement":"W03-P03-C1 W03-P07-C2 W04-P10-C1 W05-C13 W05-C14 W05-C15 W06-C06 W06-C07 W06-C08 W06-C09 W06-C14 W06-C15",
 "focal_point":"W04-P05-C1 W05-C16 W06-C05 W06-C13",
 "texture_contrast":"W05-C10",
}


def dot(path):
    e = caches(*(path / n for n in ("embeddings.ndjson", "embeddings.w05.ndjson", "embeddings.w06.ndjson")))
    gs = {}
    for g in rows(path / "garments.all.jsonl"):
        ident = g["id"]
        lookup = DOT_ITEMS[ident[1:3]][int(ident.rsplit("G", 1)[-1])-1].split()
        raw = dict(zip(("canonical_type", "primary_color"), lookup[:2]))
        raw.update(token.split("=", 1) for token in lookup[2:])
        gs[ident] = asset(ident, clean("attrs.",raw), "Dot_W03-W06", path / g["path"], g["sha256"],
                          e[ident], path / "encoder-input" / f"{ident}.jpg",
                          {"source_manifest":g, "attrs_origin":"curated_visible_product_description"})
    for r in rows(path / "train.visual.all.jsonl"):
        preference = vote(r["preferred"])
        d = {axis:preference for axis, ids in DOT_AXES.items() if r["id"] in ids.split()}
        yield pair(r["id"], "dot_synthetic_wardrobe_W03-W06", "train", "synthetic_garment_composite",
                   dict_side(gs, r["A"]), dict_side(gs, r["B"]), dot_context(r), preference, d,
                   {"source":"Dot_W03-W06", "original":r, "dimension_label_origin":"explicit_rationale_curated" if d else None})


def library3(path):
    e = caches(path / "embeddings.ndjson")
    gs = {}
    for g in rows(path / "garments.jsonl"):
        ident = g["garment_id"]
        gs[ident] = asset(ident, attrs(g), "Owner_Visual_Library_W03", path / g["image_path"], g["image_sha256"],
                          e[ident], path / "encoder-input" / f"{ident}.jpg", {"source_manifest":g})
    outfits = {o["outfit_id"]:o for o in rows(path / "outfits.jsonl")}
    for r in rows(path / "comparisons.jsonl"):
        a = styled(gs, outfits[r["outfit_a_id"]]); b = styled(gs, outfits[r["outfit_b_id"]])
        state_change = [i["id"] for i in a] == [i["id"] for i in b]
        mode = "hypothetical_styling_state" if state_change else "synthetic_garment_composite"
        yield pair(r["comparison_id"], "owner_visual_library_W03_wardrobe", "train", mode, a, b, r["context"],
                   vote(r["preferred"]), {k:vote(v) for k,v in r.get("dimension_labels",{}).items() if k in DIMS},
                   {"source":"Owner_Visual_Library_W03", "original":r})


def academic(path):
    e = caches(path / "embeddings.private.ndjson")
    gs = {}
    for g in rows(path / "manifest.private.jsonl"):
        ident = g["id"]
        gs[ident] = asset(ident, attrs(g), "Fashion_Dataset_2027", Path(g.get("asset") or g["path"]), g["sha256"],
                          e[ident], origin={"source_manifest":g})
    for r in rows(path / "labeled.private.jsonl"):
        original = r["split"]
        is_test = original == "test"
        # One NTNU source cohort: keep all of it diagnostic rather than crossing fit partitions.
        split = "historical_test" if is_test else "diagnostic"
        group = "historical_Kader_Commons_2025" if is_test else "historical_NTNU_development"
        yield pair(r["id"], group, split, "real_garment_composite", dict_side(gs, r["A"]), dict_side(gs, r["B"]),
                   r["context"], vote(r["verdict"]), {}, {"source":"Fashion_Dataset_2027", "original":r})


def academy1(path):
    e = caches(path / "local" / "embeddings.ndjson")
    gs = {}
    for g in rows(path / "package" / "GARMENT_IMAGE_MANIFEST.jsonl"):
        ident = g["id"]
        img = path / "local" / g["path"]
        gs[ident] = asset(ident, attrs({"type":g.get("upstream_label")}), "Fashion_Academy_v1", img, g["sha256"],
                          e[ident], origin={"source_manifest":g})
    outfits = {o["id"]:o for o in rows(path / "package" / "EXPERIMENTAL_SYNTHETIC.jsonl")}
    def outfit(ident):
        o = outfits[ident]
        return [item(gs,g, role) for g,role in zip(o["garment_ids"],o["roles"],strict=True)]
    for r in rows(path / "experiment-distill" / "labeled_pairs.jsonl"):
        cohort = r["cohort"]
        yield pair(r["id"], f"academy_v1_original_{cohort}_wardrobe", "diagnostic", "real_garment_composite",
                   outfit(r["left"]), outfit(r["right"]), outfits[r["left"]].get("occasion"),
                   vote(r.get("preference")), {}, {"source":"Fashion_Academy_v1", "original":r})


def academy2_targets(raw):
    """Keep every explicitly matching objective; do not turn broad labels into narrow targets."""
    labels = raw if isinstance(raw, dict) else {}
    result = {k: vote(v) for k, v in labels.items() if k in DIMS}
    if "footwear_fit" in labels:
        alias = vote(labels["footwear_fit"])
        if "footwear_balance" not in result:
            result["footwear_balance"] = alias
        elif alias is not None and result["footwear_balance"] != alias:
            result["footwear_balance"] = None
    return result


def academy2(path):
    with ZipFile(path) as z:
        def read(name):
            return jsonl(z.read(name + ".jsonl").decode("utf-8"))
        gs = {g["garment_id"]:asset(g["garment_id"],attrs(g),"Fashion_Academy_02",
                                     origin={"image_origin":"metadata_only", "source_manifest":g}) for g in read("garments")}
        outfits = {o["outfit_id"]:o for o in read("outfits")}
        for r in read("comparisons"):
            # Explicitly matching labels are valid; broader original axes stay in audit.
            d = academy2_targets(r.get("dimension_labels"))
            yield pair(r["comparison_id"], "academy_02_single_metadata_wardrobe", "diagnostic", "metadata_only",
                       styled(gs,outfits[r["outfit_a_id"]]), styled(gs,outfits[r["outfit_b_id"]]), r["context"],
                       vote(r.get("preferred")), d, {"source":"Fashion_Academy_02","original":r})


def summarize(data):
    summary = defaultdict(list)
    for r in data:
        summary[r["audit"]["source"]].append(r)
    return {s:{"records":len(rs), "splits":dict(Counter(r["split"] for r in rs)),
               "modality":dict(Counter(r["modality"] for r in rs)),
               "decisive":sum(r["targets"]["overall"] in (0,1) for r in rs),
               "overall":sum(r["targets"]["overall"] is not None for r in rs),
               "garments":len({i["id"] for r in rs for i in r["a"]+r["b"]}),
               "visual_garments":len({i["id"] for r in rs for i in r["a"]+r["b"] if "embedding" in i}),
               "dimensions":{k:sum(r["targets"]["dimensions"][k] is not None for r in rs) for k in DIMS}}
            for s,rs in summary.items()}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("dot", "library3","academic","academy1","academy2"):
        p.add_argument("--"+name, type=Path)
    p.add_argument("--pilot2", type=Path)
    p.add_argument("--library", type=Path, action="append", default=[], help="New Academy/Visual Library directory; repeatable. Metadata is accepted without images.")
    p.add_argument("--library-cache", type=Path, action="append", default=[], help="Optional verified embedding cache for a library; see DATA_PIPELINE_V202.md.")
    p.add_argument("--out", type=Path, required=True)
    opt = p.parse_args()
    opt.out.mkdir(mode=0o700,parents=True,exist_ok=True)
    data = []
    for name in ("dot","library3","academic","academy1","academy2"):
        path = getattr(opt,name)
        if path:
            data.extend(globals()[name](path))
    from library_import import import_library
    for path in opt.library:
        data.extend(import_library(path, opt.library_cache))
    if not data:
        p.error("Supply at least one source")
    ids = [r["id"] for r in data]
    if len(set(ids)) != len(ids):
        raise ValueError("Duplicate comparison ID")
    fit = [r for r in data if r["split"] in ("train","validation")]
    held = [r for r in data if r["split"]=="historical_test"]
    for field in ("id","photo_sha256","embedding_input_sha256"):
        def values(rs):
            return {i[field] for r in rs for i in r["a"]+r["b"] if field in i}
        if values(fit) & values(held):
            raise ValueError(f"Historical benchmark leakage: {field}")
    emit(opt.out / "corpus.jsonl", fit)
    emit(opt.out / "historical_test.jsonl", held)
    emit(opt.out / "diagnostic_metadata.jsonl", [r for r in data if r["modality"]=="metadata_only" and r["split"]=="diagnostic"])
    emit(opt.out / "diagnostic_visual.jsonl", [r for r in data if r["split"]=="diagnostic" and r["modality"]!="metadata_only"])
    if opt.library3:
        emit(opt.out / "suitability_unpaired_W03.jsonl", rows(opt.library3 / "outfit_context_labels.jsonl"))
    report = summarize(data)
    from dataset_audit import audit_records
    (opt.out / "field_coverage.json").write_text(json.dumps(audit_records(data, SCHEMA), indent=2, ensure_ascii=False) + "\n")
    if opt.pilot2:
        with ZipFile(opt.pilot2) as z:
            pilot = json.loads(z.read("manifest.json"))
            for name in ("garments.jsonl","outfits.jsonl","candidate_relationships.jsonl","proposed_comparisons.jsonl"):
                emit(opt.out / f"excluded_WTV02_{name}", jsonl(z.read(name).decode("utf-8")))
            report["Owner_Visual_Pilot_W02"] = {"split":"excluded","records":0,"archive_sha256":digest(opt.pilot2),
                                               "reason":"No rendered controlled comparisons or verified identity relationships",
                                               "source_manifest":pilot}
    (opt.out / "coverage.json").write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps(report,indent=2))


if __name__ == "__main__":
    main()
