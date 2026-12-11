"""Run frozen Garments2Look heads on shared PFIE-valid G06 pools."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import random
import sys

import torch
from torch.nn.functional import normalize

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "metadata")]
from compare import changed, selection_stats
from make_pools import read, records, write_line
from model import MetadataStylist
from prepare import ROLES, TECHNIQUES, TOKEN_WIDTH, context, feature_tokens
from generator import normalized

ARMS = {
    "Context": (), "Layering": (0,), "Complementary": (1,), "Styling": (2,),
    "Accessories": (3,), "All": (0, 1, 2, 3),
}
WEIGHT = torch.tensor([.045, .12, .035, .045])
ORDER = ("top", "onePiece", "bottom", "footwear", "midLayer", "outerwear", "accessory")
ACCESSORY = {"bag", "belt", "scarf", "accessory"}
SUBTYPE_PATH = {
    "tee": "tops::short-sleeved tops", "dressShirt": "shirts", "blouse": "tops::blouses",
    "camisole": "tops::sleeveless tops", "sweater": "knitwear::sweaters", "cardigan": "knitwear::cardigans",
    "tailoredTrousers": "pants::straight-leg pants", "wideLegTrousers": "pants::wide-leg pants",
    "jeans": "jeans", "straightSkirt": "skirts", "flowySkirt": "skirts", "denimSkirt": "skirts::denim skirts",
    "pleatedSkirt": "skirts::pleated skirts", "blazer": "jackets::blazers", "coat": "coats",
    "trenchCoat": "coats::trench coats", "lightJacket": "jackets", "pufferJacket": "jackets::puffer",
    "sneakers": "sneakers", "balletFlats": "ballet flats", "loafers": "loafers",
    "ankleBoots": "boots::ankle boots", "heels": "pumps", "tailoredDress": "dresses",
    "eveningDress": "dresses::evening gowns", "casualDress": "dresses::day dresses",
    "waistcoat": "jackets::vests",
}
EXPLICIT_ACTION = {"tucked": "tuck=tucked", "untucked": "tuck=untucked", "half_tuck": "tuck=half_tucked",
                   "open": "closure=open", "closed": "closure=closed", "rolled": "sleeves_rolled=true"}
TUCKABLE = {"tee", "blouse", "dressShirt", "camisole"}
CLOSABLE = {"blazer", "cardigan", "coat", "trenchCoat", "lightJacket", "pufferJacket", "waistcoat"}
STYLE = {"smartCasual": "tailored casual", "business": "business", "classic": "classic",
         "minimalist": "minimalist", "streetwear": "street", "sporty": "sport", "formal": "formal"}


def learning_role(role, item):
    if role != "accessory":
        return role
    slot = item.get("accessory_slot")
    return slot if slot in ACCESSORY else "accessory"


def garment_metadata(item):
    role = learning_role(item["role"], item)
    subtype = item.get("subtype") or item.get("accessory_slot") or role
    broad = {"footwear": "shoes", "bag": "bag", "belt": "accessory::waist",
             "scarf": "accessory::neck", "accessory": "accessory::other",
             "bottom": "clothing::bottom"}.get(role, "clothing::top/full")
    kind = ("" if broad.startswith("accessory") or broad == "bag" else ("shoes::" if role == "footwear" else "clothing::"))
    kind += SUBTYPE_PATH.get(subtype, "belt" if role == "belt" else "scarves" if role == "scarf" else subtype)
    attrs = item["declarations"][item["role"]]["attrs"]
    # Map documented catalog categories, colors and texture only. Romanian item
    # names do not share the English vocabulary of the original product names.
    material = attrs.get("fabric")
    pattern = attrs.get("pattern")
    name = " ".join(x for x in (item["color"], SUBTYPE_PATH.get(subtype, subtype).split("::")[-1], pattern) if x)
    return {"main_category": broad, "type": kind, "name": name, "color": item["color"],
            "features": ["Material: " + material] if material else []}


def context_features(case):
    conditions = case["context"]["conditions"]
    occasion = case["context"].get("occasion", "")
    occasion_map = {"office": "office work", "errands": "casual daily", "goingOut": "casual",
                    "vacation": "travel", "event": "formal evening"}
    return torch.tensor(context({"season": conditions.get("seasonOverride", ""),
                                 "style": STYLE.get(conditions.get("styleDirection"), ""),
                                 "occasion": occasion_map.get(occasion, "")}), dtype=torch.float32)


def legal_actions(item, role, slots, flags):
    subtype = item.get("subtype") or item.get("accessory_slot")
    if role == "top" and "bottom" in slots and subtype in TUCKABLE:
        return ("tucked", "untucked", "half_tuck")
    if role in {"midLayer", "outerwear"} and subtype in CLOSABLE:
        temp = flags.get("temperatureCelsius")
        if role == "outerwear" and flags.get("exposure") != "indoor" and (
            flags.get("rain", False) or (temp is not None and temp <= 8)
        ):
            return ()
        return ("open", "closed")
    return ()


@torch.inference_mode()
def components(model, catalog, position, vectors, scenario, options, case):
    width = max(len(row["items"]) for row in options)
    padded = torch.zeros(len(options), width, dtype=torch.long)
    entry_roles = torch.zeros_like(padded)
    layer = []
    for index, row in enumerate(options):
        ordered = dict((role, code) for code, role in row["placements"] if role != "accessory")
        chain = [ordered[role] for role in ("top", "onePiece", "midLayer", "outerwear") if role in ordered]
        layer.extend((index, position[inner], position[outer]) for inner, outer in zip(chain, chain[1:]))
        for slot, (code, role) in enumerate(row["placements"]):
            padded[index, slot] = position[code]
            entry_roles[index, slot] = ROLES.index(learning_role(role, catalog[code]))

    mask = padded.ne(0)
    embeddings = vectors[padded]
    pooled = model.aggregate(embeddings, mask)
    conditions = context_features(case)
    flags = case["context"]["conditions"]
    result = torch.zeros(len(options), 4)
    if layer:
        owners, inner, outer = torch.tensor(layer).unbind(1)
        confidence = torch.tanh(model.compare_layers(vectors[inner], vectors[outer]) / 3)
        counts = torch.zeros(len(options)).index_add_(0, owners, torch.ones_like(confidence))
        result[:, 0].index_add_(0, owners, confidence)
        result[:, 0] /= counts.clamp_min(1)

    counts = torch.zeros(len(options), 2)
    norms = normalize(vectors, dim=-1)
    eligible = set(scenario["eligible"])
    for k, kind in enumerate(ROLES):
        owners, slots = (mask & entry_roles.eq(k)).nonzero().unbind(1)
        if not len(owners):
            continue
        physical_role = "accessory" if kind in ACCESSORY else kind
        peers = [position[code] for code in sorted(eligible)
                 if physical_role in {catalog[code]["role"], *catalog[code]["layer_roles"]}
                 and learning_role(physical_role, catalog[code]) == kind]
        if len(peers) <= 1:
            continue
        visible = mask[owners].clone()
        visible.scatter_(1, slots[:, None], False)
        query = model.retrieval_query(embeddings[owners], visible, entry_roles[owners, slots],
                                      conditions.expand(len(owners), -1))
        scores = query @ norms[peers].T
        gold = (query * norms[padded[owners, slots]]).sum(-1)
        # Compare with feasible alternatives of the same role. Flat scores are neutral.
        valid_peers = (~padded[owners, :, None].eq(torch.tensor(peers)).any(1)) | padded[owners, slots, None].eq(torch.tensor(peers))
        d = (scores - gold[:, None]) * valid_peers
        std = ((d - (d.sum(-1, keepdim=True) / valid_peers.sum(-1, keepdim=True))) ** 2 * valid_peers).sum(-1)
        count = valid_peers.sum(-1)
        advantage = torch.tanh(-d.sum(-1) / count / (std / count).sqrt().clamp_min(.035))
        column = int(kind in ACCESSORY)
        result[:, 1 if column == 0 else 3].index_add_(0, owners, advantage)
        counts[:, column].index_add_(0, owners, torch.ones_like(advantage))
    result[:, 1] /= counts[:, 0].clamp_min(1)
    result[:, 3] /= counts[:, 1].clamp_min(1)

    actions = [[] for _ in options]
    all_contexts = conditions.expand(*padded.shape, -1)
    logits = model.wearing(torch.cat((embeddings, pooled[:, None, :].expand_as(embeddings), all_contexts), dim=-1))
    probabilities = logits.softmax(-1)
    for i, row in enumerate(options):
        slots = {r for _, r in row["placements"]}
        for j, (code, role) in enumerate(row["placements"]):
            allowed = legal_actions(catalog[code], role, slots, flags)
            if not allowed:
                continue
            best = max(allowed, key=lambda a: float(probabilities[i, j, TECHNIQUES.index(a)]))
            confidence = float(probabilities[i, j, TECHNIQUES.index(best)])
            if confidence >= .60:
                actions[i].append((code, EXPLICIT_ACTION[best], confidence))
        if actions[i]:
            result[i, 2] = max(p - .60 for _, _, p in actions[i]) / .40
    return result, actions


def pick(options, score):
    return min(range(len(options)), key=lambda i: (-round(float(score[i]), 8), options[i]["signature"]))


def pick_proxy(options, baseline, similarities, catalog, rng, usage=None):
    template = sorted(role for _, role in baseline["placements"])
    remaining = [row for row in options if sorted(role for _, role in row["placements"]) == template]
    steps = []
    for role in ORDER:
        count = template.count(role)
        already = set()
        for _ in range(count):
            eligible = {code for row in remaining for code, assigned in row["placements"] if assigned == role} - already
            similarity = similarities.get(role, {})
            if not similarity:
                continue
            candidates = sorted(eligible, key=lambda c: (-similarity[c], normalized(catalog[c]["name"])))[:128]
            if not candidates:
                continue
            if usage is None:
                chosen = candidates[0]
            else:
                high = max(usage[i] for i in candidates)
                weights = [high - usage[i] + 1 for i in candidates]
                chosen = rng.choices(candidates, weights=weights, k=1)[0]
            remaining = [row for row in remaining if [chosen, role] in row["placements"]]
            already.add(chosen)
            steps.append({"role": role, "item": chosen, "eligible": len(eligible), "cosine": similarity[chosen]})
    selected = remaining[pick(remaining, [row["baseline"] for row in remaining])]
    return selected | {"retrieval_steps": steps}


def decorate(candidate, result, actions, arm):
    row = candidate | {"head_scores": result.tolist(), "wearing": {c: list(v) for c, v in candidate["wearing"].items()}}
    if arm in {"Styling", "All"}:
        for code, action, _ in actions:
            row["wearing"].setdefault(code, []).append(action)
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prior-run", type=Path, required=True)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--similarity", type=Path)
    args = parser.parse_args()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=True)
    torch.set_num_threads(3)
    saved = torch.load(args.checkpoint, weights_only=True, map_location="cpu")
    model = MetadataStylist(width=saved["width"]).eval()
    model.load_state_dict(saved["state_dict"], strict=True)
    projection = read(args.prior_run / "projection.json")
    catalog = projection["catalog"]
    request = {row["id"]: row for row in read(args.prior_run / "host_input.json")["scenarios"]}
    ids = sorted(catalog, key=lambda k: (normalized(catalog[k]["name"]), catalog[k]["role"], catalog[k]["color"]))
    position = {code: i for i, code in enumerate(ids, 1)}
    tokens = torch.tensor([[0] * TOKEN_WIDTH] + [feature_tokens(garment_metadata(catalog[code])) for code in ids])
    with torch.inference_mode():
        vectors = model.products(tokens)
    similarity = {row["scenario"]: row["similarity"] for row in records(args.similarity)} if args.similarity else {}
    rng, usage = random.Random(23), Counter()
    runs, proxy_runs = [], []
    with (args.output / "selections.jsonl").open("x") as stream:
        for scene in records(args.prior_run / "pools.jsonl"):
            sid = scene["scenario"]
            options = [row for row in scene["candidates"] if row["rankable"]]
            if not options:
                raise ValueError(f"No candidate for {sid}")
            result, actions = components(model, catalog, position, vectors, projection["contexts"][sid], options, request[sid])
            assert torch.isfinite(result).all()
            baseline = torch.tensor([row["baseline"] for row in options], dtype=torch.float64)
            selections = {}
            for arm, enabled in ARMS.items():
                scores = baseline + (result[:, enabled] * WEIGHT[list(enabled)]).sum(-1)
                index = pick(options, scores)
                selections[arm] = decorate(options[index], result[index], actions[index], arm)
            if sid in similarity and similarity[sid]:
                base = selections["Context"]
                greedy = pick_proxy(options, base, similarity[sid], catalog, rng)
                inverse = pick_proxy(options, base, similarity[sid], catalog, rng, usage)
                usage.update(inverse["items"])
                proxy = {"Context": base, "ProxyRank": greedy, "ProxyInverse": inverse}
                proxy_runs.append((scene, proxy))
                selections |= proxy
            assert all(set(scene["required"]) <= set(row["items"]) for row in selections.values())
            write_line(stream, {"scenario": sid, "theme": scene["theme"],
                                "candidate_signature": scene["candidate_signature"], "selections": selections})
            runs.append((scene, selections))
    summary = {"checkpoint_sha256": hashlib.sha256(args.checkpoint.read_bytes()).hexdigest(),
               "n": len(runs), "rankable_candidates": sum(sum(x["rankable"] for x in s["candidates"]) for s,_ in runs),
               "arms": {key: selection_stats(runs, key, "EW082") | changed(runs, "Context", key) |
                        {"wearing_changed": sum(val[key]["wearing"] != val["Context"]["wearing"] for _, val in runs),
                         "explicit_action_scenarios": sum(any(any(not a.startswith("placement=") for a in v)
                              for v in val[key]["wearing"].values()) for _, val in runs)}
                        for key in ARMS},
               "proxies": {key: selection_stats(proxy_runs, key, "EW082") | changed(proxy_runs, "Context", key)
                           for key in ("Context", "ProxyRank", "ProxyInverse")} if proxy_runs else {}}
    (args.output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print("verified", len(runs), "proxy", len(proxy_runs), flush=True)


if __name__ == "__main__":
    main()
