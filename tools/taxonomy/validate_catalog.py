#!/usr/bin/env python3
"""Independent offline catalog audit. Results are structural, not recognition measurements."""
import argparse
import collections
import json
import pathlib
import re
import unicodedata

ROOT = pathlib.Path(__file__).resolve().parents[2]
ASSETS = ROOT / "WearThis/Fashion/TaxonomyAssets"
def normalized(s):
    s = unicodedata.normalize("NFKD", s.lower())
    return "".join(c for c in s if c.isascii() and c.isalnum())
def assert_unique(ids, scope):
    assert len(set(ids)) == len(ids), f"duplicate identifier in {scope}"
    assert all(re.fullmatch(r"[a-z][a-z0-9_]*", x) for x in ids), f"invalid stable identifier in {scope}"
def bilingual(items, scope):
    ids = [row["id"] for row in items]
    assert_unique(ids, scope)
    for row in items:
        assert all(isinstance(row["labels"].get(lang), str) and row["labels"][lang].strip() for lang in ("ro", "en")), (scope,row["id"])
    return {row["id"]:row for row in items}
def load(name):
    def pairs(xs):
        result = dict(xs)
        assert len(result)==len(xs), f"duplicate JSON key in {name}"
        return result
    v = json.loads((ASSETS / (name+".json")).read_text(),object_pairs_hook=pairs)
    assert v["version"] == 2, name
    return v
def check():
    taxonomy = load("GARMENT_TAXONOMY_V2")
    families = bilingual(taxonomy["families"],"garment family")
    types = bilingual(taxonomy["types"],"garment type")
    attrs = bilingual(load("GARMENT_ATTRIBUTE_ONTOLOGY")["attributes"],"attribute")
    applicability = load("GARMENT_ATTRIBUTE_APPLICABILITY")["applicability"]
    roles = load("GARMENT_ROLE_MAPPING")["roles"]
    synonyms = load("GARMENT_SYNONYM_REGISTRY")["synonyms"]
    color = bilingual(load("COLOR_ONTOLOGY_V2")["families"],"color families")
    all_shades = [x for f in color.values() for x in f["shades"]]
    shades=bilingual(all_shades,"color shades")
    migration = load("LEGACY_TAXONOMY_MIGRATION_MAP")
    assert set(applicability)==set(roles)==set(synonyms)==set(types),"per-type map coverage differs"
    assert set(migration["exact"]).isdisjoint(migration["retainedWithoutCanonical"])
    assert set(migration["exact"].values()) <= set(types)
    catid = {"shirts","sweaters","trousers","skirts","dress","outerwear","shoes","accessory"}
    roleid = {"base_layer","primary_top","mid_layer","structured_mid_layer","outerwear","lower_body","one_piece","footwear","functional_accessory","decorative_accessory","linked_set"}
    roleid.update({"lower_body_garment","one_piece_garment","other","restricted","reference_only"})
    for t, r in types.items():
        assert r["familyID"] in families, t
        assert r["displayCategory"] in catid, t
        assert set(applicability[t]) <= set(attrs) and len(set(applicability[t]))==len(applicability[t]), t
        assert set(roles[t]) <= roleid and roles[t] and len(set(roles[t])) == len(roles[t]), (t,roles[t])
        assert all(isinstance(alias,str) and normalized(alias) for alias in synonyms[t]),t
    assert not (set(shades)&set(color)),"shade ID should not be a competing family ID"
    role_counts = collections.Counter(x for values in roles.values() for x in values)
    for item in attrs.values():
        values = item.get("values", [])
        if values: assert_unique(values,item["id"])
    amb=collections.defaultdict(set)
    for t,row in types.items():
        for alias in synonyms[t]+list(row["labels"].values()):
            amb[(row["displayCategory"],normalized(alias))].add(t)
    return {
        "validated":True,"version":2,"families":len(families),"canonical_types":len(types),
        "types_by_display_category":dict(collections.Counter(r["displayCategory"] for r in types.values())),
        "attributes":len(attrs),"color_families":len(color),"shades":len(shades),
        "roles":dict(role_counts),"exact_migration_entries":len(migration["exact"]),
        "legacy_retained_without_canonical":len(migration["retainedWithoutCanonical"]),
        "restricted_or_linked_only":sum(bool(r.get("restricted")) for r in types.values()),
        "category_conditioned_ambiguous_aliases":{f"{cat}:{alias}":sorted(v) for (cat,alias),v in amb.items() if len(v)>1},
        "scope":"Structural only. Runtime, recognition and physical-device tests are separate."
    }
if __name__=="__main__":
    cli=argparse.ArgumentParser()
    cli.add_argument("--out",type=pathlib.Path)
    options=cli.parse_args()
    report=json.dumps(check(),ensure_ascii=False,indent=2,sort_keys=True)+"\n"
    if options.out: options.out.write_text(report)
    print(report,end="")
