"""Bounded progressive search with optional experimental guidance on partial outfits."""
from collections import Counter, defaultdict
from dataclasses import dataclass
import math
import unicodedata

BASES = (("top", "bottom", "footwear"), ("onePiece", "footwear"))
LAYERS = ((), ("midLayer",), ("outerwear",), ("midLayer", "outerwear"))
ACCESSORY = "accessory"
NEUTRALS = {"white", "black", "gray", "beige", "navy", "brown"}
LONG_BOTTOMS = {"jeans", "tailoredTrousers", "wideLegTrousers", "chinos", "leggings", "trousers"}
KNITS = {"sweater", "cardigan", "hoodie"}
CLOSED_SHOES = {"ankleBoots", "boots", "sneakers", "loafers"}
HIGH_COVERAGE = {"ankleBoots", "boots"}
OUTSIDE_EXPOSURE = {"indoor": 0.0, "mixed": 0.55, "outdoor": 1.0}


def normalized(value):
    return "".join(ch for ch in unicodedata.normalize("NFKD", value.casefold()) if not unicodedata.combining(ch))


@dataclass(frozen=True)
class Item:
    alias: str
    content_hash: str
    data: dict

    @property
    def key(self):
        # The hash resolves otherwise identical visual descriptions, not technical IDs.
        return (normalized(self.data["name"]), self.data["role"], self.data["color"], self.content_hash)

    @property
    def closed(self):
        coverage = self.data.get("foot_coverage")
        if coverage is not None:
            return coverage
        description = normalized(self.data["name"])
        if any(s in description for s in ("calcai deschis", "varf deschis", "open toe", "open heel")):
            return False
        return True if self.data.get("subtype") in CLOSED_SHOES else None

    @property
    def lower_coverage(self):
        length = self.data.get("length")
        if length in ("short", "mini", "cropped"):
            return 0.0
        if length in ("midi", "knee", "regular"):
            return 0.55
        if length in ("full", "maxi", "long", "ankle", "longline"):
            return 1.0
        if self.data.get("subtype") in LONG_BOTTOMS:
            return 1.0
        description = normalized(self.data["name"])
        if any(term in description for term in ("midi", "mijlocul gambei")):
            return 0.55
        if any(term in description for term in ("maxi", "pana la glezna")):
            return 1.0
        if "mini" in description or self.data.get("subtype") == "shorts":
            return 0.0
        return None


def distance(value, low, high):
    return max(0.0, low - value, value - high)


class Search:
    def __init__(self, items, request, context, locks=(), previous=(), history=()):
        self.items = items
        self.request = request
        self.context = context
        self.conditions = request["context"]["conditions"]
        self.locks = frozenset(locks)
        self.previous = frozenset(previous)
        self.history = tuple(map(frozenset, history))
        self.usage = Counter(item for outfit in self.history for item in outfit)
        self.eligible = set(context["eligible"])
        self.scope = defaultdict(list)
        self.key = {code: item.key for code, item in items.items()}
        for code in sorted(self.eligible, key=self.key.__getitem__):
            item = items[code].data
            for role in sorted({item["role"], *item.get("layer_roles", [])}):
                self.scope[role].append((code, role))
        self.temperature = context.get("temperature")
        self.exposure = OUTSIDE_EXPOSURE[self.conditions.get("exposure", "mixed")]
        self.raining = self.exposure > 0 and self.conditions.get("rain", False)
        self.refine = request.get("refine")
        self.terrain = self.conditions.get("activity")
        self.style = self.conditions.get("styleDirection")
        self.target_formality = context.get("target_formality")
        self.layering = request["layering"]
        self.requires_mid = request.get("requiresMidLayer", False)
        self.expected_refine = self.refinement_measure(
            [(code, items[code].data["role"]) for code in previous]
        )

    def signature(self, choices):
        return tuple(sorted((role, self.key[code]) for code, role in choices))

    def weather(self, choices, complete):
        temperature = self.temperature
        body = {role: self.items[code] for code, role in choices if role != ACCESSORY}
        shell = body.get("outerwear")
        shoe = body.get("footwear")
        insulation = sum(self.weighted_warmth(item, role) for role, item in body.items())
        severity, cost, notes = 0, 0.0, []
        if temperature is not None:
            # A broad insulation band allows alternatives. Weight by actual exposure and
            # keep removable layers out of the indoor portion of a mixed itinerary.
            if self.exposure == 0:
                target = max(0.45, min(2.0, (25 - temperature) / 5 + 0.65))
            else:
                target = max(0.45, min(6.6, (24 - temperature) / 4.1 + 0.65))
            thermal_cost = distance(insulation, target - 0.65, target + 0.60)
            cost += .16 * (thermal_cost if complete else max(0, insulation - target - 0.6))
            foot_exposure = 0.0
            if shoe and self.exposure and temperature <= 10:
                if shoe.data.get("subtype") in HIGH_COVERAGE:
                    foot_exposure = 0.0
                elif shoe.closed is True:
                    foot_exposure = .07
                else:
                    foot_exposure = .15
                cost += foot_exposure * self.exposure * min(2.0, (14 - temperature) / 7)
            if self.exposure and temperature <= 12:
                lower = body.get("bottom", body.get("onePiece"))
                if lower is not None:
                    coverage = lower.lower_coverage
                    cold = min(1.0, (13 - temperature) / 12)
                    if coverage is None:
                        if complete:
                            notes.append("lower_coverage_unknown")
                        cost += .34 * cold * self.exposure * .60
                    else:
                        cost += .34 * cold * self.exposure * (1 - coverage)
                        if complete and coverage < .55:
                            notes.append("limited_lower_coverage_in_cold")
                if complete and shell is None and temperature <= 5:
                    notes.append("no_outer_layer_in_cold")
                    severity += int(self.exposure == 1)
                    cost += .22 * self.exposure
                if complete and insulation < target - 1.25:
                    notes.append("low_insulation_estimate")
            if complete and temperature >= 25 and insulation > target + 1.25:
                notes.append("high_insulation_estimate")
        if self.raining:
            for role, item, missing_cost in (("outer", shell, .36), ("footwear", shoe, .29)):
                if item is None:
                    if complete:
                        notes.append(f"rain_{role}_missing")
                        severity += 1
                        cost += missing_cost * (.55 + .45 * self.exposure)
                    continue
                evidence = item.data.get("rain")
                if evidence is not True:
                    notes.append(f"rain_{role}_" + ("unsuitable" if evidence is False else "unverified"))
                    cost += (.14 if evidence is False else .06) * (.55 + .45 * self.exposure)
                    severity += int(evidence is False)
            if shoe:
                if shoe.closed is False:
                    severity += 1
                    notes.append("rain_exposed_foot")
                if shoe.closed is not True:
                    cost += .17 if shoe.closed is False else .11
                elif shoe.data.get("subtype") not in HIGH_COVERAGE:
                    cost += .075 + .06 * self.exposure
        if self.terrain in {"longWalk", "travel"} and shoe:
            kind = shoe.data.get("subtype")
            if kind in {"heels", "balletFlats"}:
                cost += .14 if kind == "heels" else .075
            elif "toc" in normalized(shoe.data["name"]):
                cost += .06
        return severity, cost, insulation, notes

    def weighted_warmth(self, item, role):
        warmth = item.data.get("warmth")
        if role == "footwear":
            return 0
        # Unknown warmth is kept unknown in evidence. A neutral proxy is used
        # only for this relative thermal heuristic, never for a verified claim.
        value = float(warmth) if warmth is not None else (1.0 if role != "outerwear" else 1.5)
        if role == "outerwear":
            # A selected coat is shown as worn. Discount removability only
            # for a mixed itinerary, never for a fully indoor recommendation.
            removable = .60 + .40 * self.exposure if 0 < self.exposure < 1 else 1.0
            return removable * (value + .45)
        if role == "bottom":
            return .40 + value * .40
        return .25 + value

    def refinement_measure(self, choices):
        measures_warmth = self.refine in {"warmer", "cooler"}
        entries = [(code, role) for code, role in choices if role != ACCESSORY and not (measures_warmth and role == "footwear")]
        key = "warmth" if measures_warmth else "formality"
        known = [value for code, _ in entries if (value := self.items[code].data.get(key)) is not None]
        if not known:
            return None
        return sum(known) if measures_warmth else sum(known) / len(known)

    def layer_risk(self, choices):
        pieces = {role: self.items[code].data for code, role in choices}
        base = pieces.get("top", pieces.get("onePiece", {}))
        mid = pieces.get("midLayer", {})
        inner, outer = base.get("subtype"), mid.get("subtype")
        fit = mid.get("declarations", {}).get("midLayer", {}).get("attrs", {})
        if inner not in KNITS or outer not in KNITS or fit.get("layering_capacity") == "high":
            return 0
        if (base.get("warmth") or 0) < 2:
            return 0
        # Thick pullovers compress and are harder to wear over another knit.
        # Unknown clearance is a soft cost. An open cardigan can still work.
        return .18 if outer == "sweater" else .09

    def prior(self, choices):
        _, cost, _, _ = self.weather(choices, complete=False)
        cost += self.layer_risk(choices)
        colors, directions, formalities = [], [], []
        for code, role in choices:
            item = self.items[code].data
            if role != ACCESSORY:
                colors.append(item["color"])
                if item["styles"] and self.style:
                    directions.append(self.style in item["styles"])
                if "formality" in item and self.target_formality is not None:
                    formalities.append(abs(item["formality"] - self.target_formality))
        if directions:
            cost += .12 * (1 - sum(directions) / len(directions))
        if formalities:
            cost += .32 * sum(formalities) / len(formalities)
        cost += .035 * max(0, len(set(colors) - NEUTRALS) - 1)
        if self.refine and self.expected_refine is not None:
            measure = self.refinement_measure(choices)
            if measure is not None:
                direction = 1 if self.refine in {"elegant", "warmer"} else -1
                scale = 1 / 6 if self.refine in {"warmer", "cooler"} else 1
                cost -= .13 * direction * (measure - self.expected_refine) * scale
        return cost

    def expansion_costs(self, candidates):
        return [self.prior(row) for row in candidates]

    def retain(self, candidates, width, role):
        # Allocate representation to each item in the newly added slot before
        # filling remaining capacity with the best prefixes. No item ban or cap.
        ordered = [row for row, _ in sorted(zip(candidates, self.expansion_costs(candidates), strict=True),
                                            key=lambda pair: (pair[1], self.signature(pair[0])))]
        if len(ordered) <= width:
            return ordered
        representatives = {}
        for row in ordered:
            representatives.setdefault(next(code for code, assigned in reversed(row) if role == assigned), row)
        spread = list(representatives.values())[:max(1, width * 2 // 3)]
        chosen = set(spread)
        return spread + [row for row in ordered if row not in chosen][:width - len(spread)]

    def generate(self, width=28):
        if not self.locks <= self.eligible:
            return [], {"failure": "required_item_ineligible"}
        locked_accessories = tuple((code, ACCESSORY) for code in sorted(self.locks, key=self.key.__getitem__)
                                   if self.items[code].data["role"] == ACCESSORY)
        locked_clothes = self.locks - {code for code, _ in locked_accessories}
        candidates, attempted = {}, Counter()
        for base in BASES:
            for layers in LAYERS:
                if (self.layering and not layers) or (self.requires_mid and "midLayer" not in layers):
                    continue
                template = base + layers
                choices = [self.scope[role] for role in template]
                feasible = set(code for group in choices for code, _ in group)
                if not locked_clothes <= feasible:
                    continue
                beam = [locked_accessories]
                for index, (role, options) in enumerate(zip(template, choices, strict=True)):
                    future = {code for group in choices[index + 1:] for code, _ in group}
                    expanded = []
                    for row in beam:
                        used = {code for code, _ in row}
                        for entry in options:
                            code, _ = entry
                            if code in used or not locked_clothes <= used | future | {code}:
                                continue
                            expanded.append(row + (entry,))
                    attempted[role] += len(expanded)
                    beam = self.retain(expanded, width, role)
                    if not beam:
                        break
                for row in beam:
                    if frozenset(code for code, _ in row) != self.previous:
                        candidates[self.signature(row)] = row
                # Preserve the accessory-free outfit and add optional accessory
                # variants from all available slots, with the same bounded beam.
                if len(locked_accessories) < 2:
                    occupied = {self.items[code].data.get("accessory_slot") for code, _ in locked_accessories}
                    additions = [row + (entry,) for row in beam for entry in self.scope[ACCESSORY]
                                 if entry not in locked_accessories
                                 and self.items[entry[0]].data.get("accessory_slot") not in occupied]
                    attempted[ACCESSORY] += len(additions)
                    for row in self.retain(additions, width, ACCESSORY):
                        if frozenset(code for code, _ in row) != self.previous:
                            candidates[self.signature(row)] = row
        return [candidates[key] for key in sorted(candidates)], {"expanded": dict(attempted)}

    def evaluate(self, choices, native):
        severity, weather_cost, insulation, notes = self.weather(choices, complete=True)
        codes = frozenset(code for code, _ in choices)
        # Relative correction uses the typed PFIE measurement. Crossing the
        # requested direction is preferred to generic visual compatibility.
        refinement = native.get("refinement_gain")
        correction_mismatch = int(self.refine is not None and refinement is None)
        if correction_mismatch:
            notes.append("requested_improvement_unverified")
        if any(role in ("midLayer", "outerwear") for _, role in choices):
            notes.append("layer_clearance_unverified")
        layer_risk = self.layer_risk(choices)
        if layer_risk:
            notes.append("two_knits_clearance_risk")
        # Recent wardrobe history, when supplied, changes preference softly.
        # Locked garments are exempt and independent evaluation never shares history.
        history_cost = .12 * sum(math.log1p(self.usage[code]) for code in codes - self.locks) / max(1, len(codes))
        if codes in self.history:
            history_cost += .07
        optional = sum(role == ACCESSORY and code not in self.locks for code, role in choices)
        style = .36 * native["style"] + .18 * native["color"] + .12 * native["layering"]
        occasion = .28 * native.get("occasion", .60)
        changed = len(self.previous - codes)
        retention = .03 * changed if self.refine else 0
        modest_refinement = .05 * min(1.0, refinement) if refinement is not None else 0.0
        cost = weather_cost + native["seasonal_penalty"] + retention + history_cost + layer_risk + .015 * optional
        return {"items": [code for code, _ in choices],
                "wearing": {code: [f"placement={role}"] for code, role in choices if role in {"midLayer", "outerwear"}},
                "placements": choices, "protected": [severity, correction_mismatch],
                "baseline": round(style + occasion - cost + modest_refinement, 8),
                "weather_cost": round(weather_cost, 5), "insulation": round(insulation, 4),
                "notes": notes, "native": native, "history_cost": round(history_cost, 6)}
