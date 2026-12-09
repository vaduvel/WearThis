"""Controlled intent vocabulary. Only the user's requested brief is an input.
No goal is inferred from the teacher's explanation, preferred side or target.
"""
STYLE_GOALS = (
    "defined_silhouette", "relaxed_silhouette", "defined_waist", "clean_lines",
    "restrained_focal_point", "statement_accent", "open_layers", "color_echo",
    "warm_palette", "light_palette", "dark_palette", "tonal_palette", "monochrome",
    "denim_focus", "soft_feminine", "edgy_contrast", "sporty_contrast",
    "intentional_contrast", "comfort", "practical", "floral_focus", "polished",
    "simple", "structured_silhouette", "wide_leg_focus", "straight_denim",
)


def intent_features(brief):
    """Normalize declared snake-case briefs; unrecognized phrases remain unknown.
    These are search goals, not predictions about whether an outfit meets them.
    """
    if not isinstance(brief, str):
        return None, []
    brief = brief.lower().strip().replace("-", "_").replace(" ", "_")
    words = set(brief.split("_"))
    if words & {"not", "no", "without", "avoid", "non"}:
        return None, []
    goals = set()
    word_goals = {
        "defined": "defined_silhouette", "relaxed": "relaxed_silhouette",
        "clean": "clean_lines", "quiet": "restrained_focal_point",
        "restrained": "restrained_focal_point", "understated": "restrained_focal_point",
        "statement": "statement_accent", "warm": "warm_palette",
        "light": "light_palette", "dark": "dark_palette", "tonal": "tonal_palette",
        "denim": "denim_focus", "edgy": "edgy_contrast", "comfortable": "comfort",
        "practical": "practical", "floral": "floral_focus", "polished": "polished",
        "simple": "simple", "structured": "structured_silhouette",
    }
    for word, goal in word_goals.items():
        if word in words:
            goals.add(goal)
    phrase_goals = {
        "defined_waist": "defined_waist", "open_layers": "open_layers",
        "open_tailoring": "open_layers", "color_echo": "color_echo",
        "soft_feminine": "soft_feminine", "sport_mix": "sporty_contrast",
        "high_low": "intentional_contrast", "bold_contrast": "intentional_contrast",
        "all_black": "monochrome", "all_white": "monochrome",
        "wide_leg": "wide_leg_focus", "straight_denim": "straight_denim",
        "soft_relaxed": "relaxed_silhouette",
    }
    for phrase, goal in phrase_goals.items():
        if "_"+phrase+"_" in "_"+brief+"_":
            goals.add(goal)
    if "all_black" == brief:
        goals.add("dark_palette")
    if "all_white" == brief:
        goals.add("light_palette")
    # Prefer the most specific declared aesthetic over generic classic or casual.
    aesthetic = None
    for tokens, label in (({"preppy"}, "preppy"), ({"romantic"}, "romantic"),
                          ({"sporty", "sportswear"}, "sporty"),
                          ({"minimal", "minimalism", "minimalist"}, "minimalist"),
                          ({"tailored", "tailoring"}, "tailored"),
                          ({"streetwear"}, "streetwear"), ({"bohemian"}, "bohemian"),
                          ({"classic"}, "classic")):
        if words & tokens:
            aesthetic = label
            break
    return aesthetic, [g for g in STYLE_GOALS if g in goals]
