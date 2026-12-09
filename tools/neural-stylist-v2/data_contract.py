"""Loss-aware adapters for the existing v2 feature contract. No target-derived inputs."""
import math
import unicodedata


def key(value):
    if not isinstance(value, str):
        return value
    value = "".join(c for c in unicodedata.normalize("NFKD", value.lower())
                    if not unicodedata.combining(c))
    return "_".join(value.replace("-", " ").split())


ALIASES = {
    "neckline": {"crew_neck": "crew", "round_neck": "crew", "round": "crew"},
    "collar": {"notched_lapel": "notch", "peak_lapel": "peak"},
    "leg_cut": {"wide": "wide_leg", "flared": "flare"},
    "waist_rise": {"high_rise": "high", "high_waisted": "high", "mid_rise": "mid", "low_rise": "low"},
    "primary_shade": {"dusty_rose": "dusty_pink", "bordeaux": "burgundy",
                      "visiniu": "burgundy", "roz_pudrat": "dusty_pink",
                      "chocolate_brown": "chocolate", "grey": "gray"},
    "pattern": {"striped": "stripes", "checked": "checks", "color_blocking": "colour_blocking"},
    "fit": {"loose": "relaxed", "oversize": "oversized"},
    "opening": {"pullover": "fixed"},
    "closure": {"button": "buttons", "buttoned": "buttons", "zipper": "zip"},
    "aesthetic": {"minimal": "minimalist", "old_money": "classic", "quiet_luxury": "classic",
                  "classic_elegance": "classic", "modern_tailoring": "tailored",
                  "relaxed_tailoring": "tailored", "sporty_chic": "sporty"},
    "aesthetic_intent": {"minimal": "minimalist", "old_money": "classic",
                        "quiet_luxury": "classic", "classic_elegance": "classic",
                        "modern_tailoring": "tailored", "relaxed_tailoring": "tailored",
                        "defined_tailoring": "tailored", "relaxed_tonal_tailoring": "tailored",
                        "sporty_chic": "sporty"},
    "season": {"fall": "autumn"},
    "occasion": {"business_meeting": "client_meeting", "office_work": "office",
                 "family_gathering": "event", "city_break": "travel", "coffee": "casual"},
}
LEVELS = {"warmth", "coverage", "breathability", "layering_capacity",
          "wind_protection", "rain_protection", "stretch", "mobility"}
SHADES = {"ecru": "beige", "light_gray": "gray", "light_grey": "gray",
          "cognac": "brown", "khaki": "green", "emerald": "green",
          "mint": "green", "mustard": "yellow", "rust": "orange",
          "terracotta": "orange", "coral": "pink", "fuchsia": "pink",
          "lavender": "purple", "lilac": "purple", "plum": "purple",
          "silver": "metallic", "gold": "metallic", "powder_blue": "blue",
          "royal_blue": "blue", "turquoise": "blue", "teal": "green"}


def normalize_value(field, value):
    """Return accepted value and rejected atoms. Unknown is never a negative."""
    name = field["key"].split(".")[-1]
    kind = field["kind"]
    if value is None:
        return None, []
    if kind == "number":
        if (type(value) in (int, float) and math.isfinite(value)
                and field["min"] <= value <= field["max"]):
            return value, []
        return None, [value]
    if kind == "bool":
        return (value, []) if type(value) is bool else (None, [value])
    def atom(v):
        if name in LEVELS and type(v) is int:
            # 0..3 teacher levels: zero has no faithful canonical category.
            return {1: "low", 2: "medium", 3: "high"}.get(v)
        if not isinstance(v, str):
            return None
        v = key(v)
        return ALIASES.get(name, {}).get(v, v)
    values = value if kind == "multi" and isinstance(value, list) else [value]
    accepted, rejected = [], []
    for v in values:
        mapped = atom(v)
        if mapped in field["values"]:
            if mapped not in accepted:
                accepted.append(mapped)
        else:
            rejected.append(v)
    if kind == "multi":
        return (accepted if accepted else None), rejected
    return (accepted[0] if accepted else None), rejected


def normalize_attrs(source, fields, types, colors, overrides=None):
    """Resolve canonical top-level/nested attributes; report unknown/conflicting fields."""
    valid = {k[6:]: f for k, f in fields.items() if k.startswith("attrs.")}
    out, receipt = {}, {"accepted": {}, "rejected": [], "conflicts": []}
    def offer(name, value, origin, inferred=False):
        if value is None:
            return
        if name not in valid:
            receipt["rejected"].append({"field": origin, "value": value, "reason": "not_in_schema"})
            return
        clean, rejected = normalize_value(valid[name], value)
        if rejected:
            receipt["rejected"].append({"field": origin, "value": rejected, "reason": "unsupported_value"})
        if clean is None:
            return
        if name in out and out[name] != clean:
            if not inferred:
                receipt["conflicts"].append({"field": name, "kept": out[name], "ignored": clean, "origin": origin})
            return
        out[name] = clean
        receipt["accepted"].setdefault(name, origin)

    # Explicit canonical fields, then construction aliases and inferred fields.
    for name in valid:
        if name not in {"primary_color", "secondary_colors", "primary_shade", "canonical_type"}:
            offer(name, source.get(name), name)
    for name in ("attrs", "construction_attributes"):
        nested = source.get(name)
        if not isinstance(nested, dict):
            continue
        for field, value in nested.items():
            dest = {"leg_shape": "leg_cut", "rise": "waist_rise",
                    "shoe_profile": "shaft_height", "heel_type": "heel_shape",
                    "style_tags": "aesthetic"}.get(field, field)
            if dest not in {"primary_color", "secondary_colors", "primary_shade", "canonical_type"}:
                offer(dest, value, name + "." + field)
    nested = source.get("attrs") if isinstance(source.get("attrs"), dict) else {}
    typ = key(source.get("canonical_type") or nested.get("canonical_type") or
              source.get("subtype") or source.get("garment_type") or source.get("type"))
    if isinstance(typ, str):
        offer("canonical_type", types.get(typ, typ), "type")
    col = key(source.get("primary_color") or source.get("color") or nested.get("primary_color"))
    if isinstance(col, str):
        offer("primary_color", colors.get(col, SHADES.get(col, col)), "primary_color")
    shade = source.get("primary_shade") or nested.get("primary_shade")
    if shade is None and isinstance(col, str):
        candidate = ALIASES["primary_shade"].get(col, col)
        if candidate in valid["primary_shade"]["values"]:
            shade = candidate
    offer("primary_shade", shade, "primary_shade")
    secondary = source.get("secondary_colors", nested.get("secondary_colors"))
    if isinstance(secondary, list):
        offer("secondary_colors", [colors.get(key(v), SHADES.get(key(v), key(v))) if isinstance(v, str) else v for v in secondary], "secondary_colors")
    elif secondary is not None:
        receipt["rejected"].append({"field": "secondary_colors", "value": secondary, "reason": "expected_list"})
    offer("aesthetic", source.get("style_tags"), "style_tags")
    texture = key(source.get("texture"))
    if isinstance(texture, str):
        for dest in ("fabric", "surface_texture"):
            if texture in valid[dest]["values"]:
                offer(dest, texture, "texture", inferred=True)
        if all(texture not in valid[dest]["values"] for dest in ("fabric", "surface_texture")):
            receipt["rejected"].append({"field": "texture", "value": texture, "reason": "unsupported_value"})
    material = key(source.get("material"))
    if isinstance(material, str) and material in valid["material_appearance"]["values"]:
        offer("material_appearance", material, "material", inferred=True)
    elif material is not None:
        receipt["rejected"].append({"field": "material", "value": source["material"], "reason": "fiber_or_appearance_not_encoded"})
    if typ in {"flared_trousers", "straight_trousers", "tapered_trousers", "wide_leg_trousers"}:
        cut = {"flared": "flare", "wide": "wide_leg"}.get(typ.split("_")[0], typ.split("_")[0])
        offer("leg_cut", cut, "subtype", inferred=True)
    if typ == "wide_leg_jeans":
        offer("leg_cut", "wide_leg", "subtype", inferred=True)
    if typ == "midi_skirt":
        offer("length", "midi", "subtype", inferred=True)
    if typ in {"turtleneck", "v_neck_sweater"}:
        offer("neckline", "turtleneck" if typ == "turtleneck" else "v_neck", "subtype", inferred=True)
    for name, value in (overrides or {}).items():
        offer(name, value, "override." + name)
    for name in ("color_strategy_attributes", "seasons", "allowed_roles"):
        if source.get(name) is not None:
            receipt["rejected"].append({"field": name, "value": source[name], "reason": "audit_only"})
    return out, receipt


def normalize_context(raw, fields):
    raw = raw if isinstance(raw, dict) else {"occasion": raw}
    raw = dict(raw)
    if raw.get("dress_code") == "relaxed":
        raw["dress_code"] = "casual"  # coarse alias, original retained in audit
    if raw.get("aesthetic_intent") is None:
        raw["aesthetic_intent"] = raw.get("style_intent")
    from style_intent import intent_features
    brief = raw.get("style_intent") or raw.get("aesthetic_intent")
    aesthetic, goals = intent_features(brief)
    if aesthetic and key(raw.get("aesthetic_intent")) not in fields["aesthetic_intent"]["values"]:
        raw["aesthetic_intent"] = aesthetic
    if raw.get("style_goals") is None and goals:
        raw["style_goals"] = goals
    prefs = raw.get("preferences", raw.get("personal_preferences"))
    if isinstance(prefs, dict):
        raw["preferences"] = prefs.get("preferred_aesthetics", prefs.get("preferred_styles"))
        raw.setdefault("dislikes", prefs.get("disliked_aesthetics"))
    else:
        raw["preferences"] = prefs
    result, rejected = {}, []
    for name, value in raw.items():
        field = fields.get(name)
        if field is None or name.startswith(("attrs.", "state.")) or name == "role":
            if value is not None:
                rejected.append({"field": name, "reason": "audit_only_or_unsupported", "value": value})
            continue
        v, bad = normalize_value(field, value)
        if v is not None:
            result[name] = v
        if bad:
            rejected.append({"field": name, "value": bad, "reason": "unsupported_value"})
    return result, {"rejected": rejected}


def normalize_state(item, fields):
    raw = dict(item.get("state") or {})
    if item.get("layer_index") is not None:
        raw.setdefault("layer_position", item["layer_index"])
    actions = {
        "full_tuck": ("tuck", "tucked"), "tucked": ("tuck", "tucked"), "tuck": ("tuck", "tucked"),
        "untuck": ("tuck", "untucked"),
        "top_tucked": ("tuck", "tucked"), "half_tuck": ("tuck", "half_tucked"),
        "half_tucked": ("tuck", "half_tucked"), "untucked": ("tuck", "untucked"),
        "open_front": ("closure", "open"), "open": ("closure", "open"),
        "buttoned": ("closure", "closed"), "closed": ("closure", "closed"),
        "belt_tied": ("belted", True), "belted": ("belted", True),
        "unbelted": ("belted", False), "sleeves_rolled": ("sleeves_rolled", True),
        "rolled_sleeves": ("sleeves_rolled", True), "trouser_cuffs": ("trouser_cuffs", True),
        "cuffed": ("trouser_cuffs", True)
    }
    rejected = []
    for action in item.get("styling_actions") or []:
        pair = actions.get(key(action)) if isinstance(action, str) else None
        if pair is None:
            rejected.append(action)
        elif pair[0] in raw and raw[pair[0]] != pair[1]:
            rejected.append({"conflicting_action": action, "kept": raw[pair[0]]})
        else:
            raw[pair[0]] = pair[1]
    out = {}
    for name, v in raw.items():
        f = fields.get("state." + name)
        if f:
            value, bad = normalize_value(f, v)
            if value is not None:
                out[name] = value
            rejected.extend(bad)
        else:
            rejected.append(name)
    return out, {"rejected": rejected}


def normalize_evidence(raw, fields):
    """Only explicit observations, never prose, verdicts or teacher quality scores.
    Worn geometry needs an actual on-body observation. Declared garment estimates
    are restricted to garment-level quantities and retain their provenance in audit.
    """
    if raw is None:
        return {}, {"status": "missing"}
    if not isinstance(raw, dict) or not isinstance(raw.get("values"), dict):
        return {}, {"status": "rejected", "reason": "missing_evidence_kind_or_values"}
    kind = raw.get("kind")
    if kind not in {"observed_on_body", "verified_measurement", "declared_garment_estimate"}:
        return {}, {"status": "rejected", "reason": "unsupported_evidence_kind"}
    if not isinstance(raw.get("source_id"), str) or not raw["source_id"].strip():
        return {}, {"status": "rejected", "reason": "missing_source_id"}
    fields = {f["key"]: f for f in fields}
    allowed_estimates = {"top_volume", "bottom_volume", "shoe_mass"}
    result, rejected = {}, []
    for name, v in raw["values"].items():
        if name not in fields or (kind == "declared_garment_estimate" and name not in allowed_estimates):
            rejected.append(name)
            continue
        value, bad = normalize_value(fields[name], v)
        if value is not None:
            result[name] = value
        if bad:
            rejected.append(name)
    return result, {"status": "accepted", "kind": kind, "source_id": raw["source_id"], "rejected": rejected}
