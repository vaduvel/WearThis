#!/usr/bin/env python3
"""Deterministic encoder QA fixtures, not fashion-training data."""
import copy
import json
from pathlib import Path
import random
import sys

rng = random.Random(2179)
v = [rng.uniform(-1.0, 1.0) for _ in range(768)]
shirt = {"id": "test-shirt", "role": "top", "embedding": v,
         "attrs": {"neckline": "crew", "waist_rise": "low", "length": "regular", "visual_volume": .30,
                   "secondary_colors": ["bogus", "cream", "black"], "surface_texture": "smooth",
                   "primary_color": "gray", "indoor_suitable": False},
         "provenance_kind": "observed_image", "reliability": .75, "state": {"tuck": "untucked"}}
bottom = {"id": "test-bottom", "role": "bottom", "embedding": [3., 4.]+[0]*766,
          "attrs": {"leg_cut": "straight", "waist_rise": "mid", "hem_shape": "split"},
          "state": {"trouser_cuffs": False}}
boots = {"id": "test-boot", "role": "shoes",
         "attrs": {"toe_shape": "round", "heel_shape": "block", "heel_height_mm": 190, "shaft_height": "ankle"}}
layer = {"id": "test-coat", "role": "outer", "state": {"layer_position": 3, "closure": "closed"},
         "attrs": {"layering_capacity": "medium", "material_appearance": "leather_like"}}
dress = {"id": "test-dress", "role": "one_piece", "attrs": {"length": "midi", "surface_texture": "glossy",
          "neckline": "v_neck", "primary_shade": "ivory"}, "embedding": None}
bag = {"id": "test-bag", "role": "bag", "attrs": {"secondary_colors": []}}
scarf = {"id": "test-scarf", "role": "scarf", "attrs": {"primary_color": "blue"}}
a, b = [copy.deepcopy([shirt, bottom, boots, layer]) for _ in range(2)]
cases = []
for i in range(12):
    left, right = copy.deepcopy(a), copy.deepcopy(b)
    ae, be = {}, {}
    if i == 0: right[0]["attrs"]["visual_volume"] = .9
    if i == 1: ae["torso_fraction"], be["torso_fraction"] = .40, .56
    if i == 2: right[1]["attrs"]["waist_rise"] = "high"
    if i == 3: right[0]["attrs"]["length"] = "cropped"
    if i == 4: right[0]["attrs"]["neckline"] = "v_neck"
    if i == 5: ae["shoe_mass"], be["shoe_mass"] = .2, .8
    if i == 6: right[2]["attrs"]["shaft_height"] = "knee_high"
    if i == 7: right[3]["state"]["layer_position"] = 1
    if i == 8: right[0]["attrs"]["surface_texture"] = "glossy"
    if i == 9: ae["accent_area"], be["accent_area"] = .1, .6
    if i == 10: ae["focal_count"], be["focal_count"] = 1, 2
    if i == 11: right[0]["state"]["tuck"] = "half_tucked"
    cases.append({"id": f"parity-{i:02}", "a": left, "b": right, "a_evidence": ae, "b_evidence": be,
                  "context": {"occasion": "smart_casual", "temperature_c": -45, "rain": False, "exposure": "mixed"},
                  "targets": {"overall": 1 if i % 2 else 0}, "split": "technical_fixture"})
cases.append({"id": "one-piece-and-multi-accessories", "a": [dress, boots, bag, scarf], "b": [dress, boots],
              "context": {"preferences": ["minimalist", "not-known"], "dislikes": [], "rain": True, "temperature_c": 12.35, "style_goals": ["defined_waist", "clean_lines"]}})
cases.append({"id": "absent-vs-explicit-unknown", "a": [{"id": "t1", "role": "top", "attrs": {"neckline": "unknown"}}],
              "b": [{"id": "t2", "role": "top", "attrs": {"neckline": None}}]})
p = Path(sys.argv[1])
p.write_text("".join(json.dumps(x, separators=(",", ":"))+"\n" for x in cases))
