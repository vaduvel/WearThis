import Foundation

// Portable reference engine. Integrate with FashionPiece via the documented adapter.
// This file intentionally has no dependencies on Core ML, UIKit, network or app storage.
public enum FashionKnowledgeEngine {
    public struct Hit: Codable, Equatable {
        public let id: String
        public let group: String
        public let family: String
        public let delta: Double
        public let explanation: String
        public let tip: String
    }
    public struct Result: Codable {
        public let delta: Double
        public let groupDeltas: [String: Double]
        public let hits: [Hit]
        public let matchedRecipeIDs: [String]
    }
    public enum Failure: Error { case invalidPack, invalidInput }
    private enum Truth { case yes, no, unknown }
    private static let singletonRoles = ["top","bottom","onePiece","footwear","midLayer","outerwear"]
    private static let knownColors = Set(["black","white","gray","beige","navy","brown","blue","green","red","pink","yellow"])
    private static let neutrals = Set(["black","white","gray","beige","navy","brown"])
    private static let knownPatterns = Set(["solid","patterned","stripes","checks","floral","graphic"])
    private static let knownTextures = Set(["smooth","textured","knit","sheen"])
    private static func str(_ x: Any?) -> String? { x as? String }
    private static func num(_ x: Any?) -> Double? {
        guard let n = x as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
    private static func bool(_ x: Any?) -> Bool? {
        guard let n = x as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }
    private static func equal(_ a: Any, _ b: Any) -> Bool {
        if let x = bool(a), let y = bool(b) { return x == y }
        if let x = num(a), let y = num(b) { return x == y }
        if let x = str(a), let y = str(b) { return x == y }
        return false
    }
    private static func evaluate(_ expression: [String: Any], _ features: [String: Any]) -> Truth {
        if let children = expression["all"] as? [[String:Any]], !children.isEmpty {
            let values = children.map { evaluate($0, features) }
            return values.contains(.no) ? .no : (values.contains(.unknown) ? .unknown : .yes)
        }
        if let children = expression["any"] as? [[String:Any]], !children.isEmpty {
            let values = children.map { evaluate($0, features) }
            return values.contains(.yes) ? .yes : (values.contains(.unknown) ? .unknown : .no)
        }
        if let child = expression["not"] as? [String:Any] {
            switch evaluate(child, features) { case .yes: return .no; case .no: return .yes; case .unknown: return .unknown }
        }
        guard let path = expression["path"] as? String, let actual = features[path], !(actual is NSNull), let expected = expression["value"], let op = expression["op"] as? String else { return .unknown }
        switch op {
        case "eq": return equal(actual, expected) ? .yes : .no
        case "in": guard let a = expected as? [Any] else { return .unknown }; return a.contains { equal(actual,$0) } ? .yes : .no
        case "gte", "lte": guard let a = num(actual), let b = num(expected) else { return .unknown }; return (op == "gte" ? a >= b : a <= b) ? .yes : .no
        default: return .unknown
        }
    }
    static let outfitCapacity = 12

    /// A bag subtype identifies a function; a necklace and earrings occupy distinct slots.
    static func accessorySlot(canonical: String?, legacy: String?) -> String? {
        guard let canonical else { return legacy }
        switch canonical {
        case "sunglasses", "eyeglasses": return "eyewear"
        case "tie", "bow_tie": return "neckwear"
        default: break
        }
        if let legacy, legacy != "jewelry" { return legacy }
        return canonical
    }

    static func compatibleAccessories(_ slots: [String?]) -> Bool {
        guard slots.count > 1 else { return true }
        let identified = slots.compactMap { $0 }
        guard identified.count == slots.count, Set(identified).count == identified.count else { return false }
        let jewelry: Set<String> = ["necklace", "earrings", "bracelet", "ring", "brooch"]
        return !identified.contains("jewelry") || jewelry.isDisjoint(with: identified)
    }

    // Input consists of already eligible and structurally valid candidates; this is NOT the hard constraint validator.
    public static func features(pieces: [[String:Any]], context: [String:Any]) throws -> [String:Any] {
        let ids = pieces.compactMap { str($0["id"]) }
        guard pieces.count <= outfitCapacity, ids.count == pieces.count, Set(ids).count == ids.count, pieces.allSatisfy({ p in
            guard let r = str(p["role"]) else { return false }; return singletonRoles.contains(r) || r == "accessory"
        }) else { throw Failure.invalidInput }
        var f = [String:Any]()
        for (k,v) in context where !(v is NSNull) { f["context.\(k)"] = v }
        // Explicit no-style-intent is not a guessed aesthetic. Missing context remains unknown.
        for role in singletonRoles {
            let selected = pieces.filter { str($0["role"]) == role }
            guard selected.count <= 1 else { throw Failure.invalidInput }
            f["present.\(role)"] = !selected.isEmpty
            if let item = selected.first {
                for (k,v) in item where !(v is NSNull) { f["\(role).\(k)"] = v }
            }
        }
        let present = Set(pieces.compactMap { str($0["role"]) })
        guard present.contains("footwear"), (present.contains("onePiece") ? (!present.contains("top") && !present.contains("bottom")) : (present.contains("top") && present.contains("bottom"))) else { throw Failure.invalidInput }
        let accessories = pieces.filter { str($0["role"]) == "accessory" }
        let accessoryTypes = accessories.map { accessorySlot(canonical: str($0["canonicalType"]), legacy: str($0["subtype"])) }
        guard compatibleAccessories(accessoryTypes) else { throw Failure.invalidInput }
        // Palette and focal counts cover all visible articles including accessories. If uncertain, skip affected rule.
        let primaries = pieces.compactMap { p -> String? in guard let c = str(p["primaryColor"]), knownColors.contains(c) else { return nil }; return c }
        let primaryComplete = primaries.count == pieces.count
        let primarySet = Set(primaries)
        let secondaries: [[String]?] = pieces.map { p in
            guard let cs = p["secondaryColors"] as? [String], cs.allSatisfy({knownColors.contains($0)}) else { return nil }; return cs
        }
        let fullComplete = primaryComplete && secondaries.allSatisfy { $0 != nil }
        f["outfit.primaryPaletteComplete"] = primaryComplete
        f["outfit.fullPaletteComplete"] = fullComplete
        if primaryComplete {
            f["outfit.primaryColorCount"] = primarySet.count
            f["outfit.nonNeutralColorCount"] = primarySet.subtracting(neutrals).count
            f["outfit.allAchromatic"] = primarySet.isSubset(of:["black","white","gray"])
            f["outfit.beigeBrownOnly"] = primarySet.isSubset(of:["beige","brown"])
        }
        let fullPalettes: [Set<String>] = pieces.enumerated().map { i,p in Set(([str(p["primaryColor"])].compactMap{$0}) + (secondaries[i] ?? [])) }
        if fullComplete {
            f["outfit.fullNonNeutralColorCount"] = fullPalettes.reduce(into:Set<String>()){$0.formUnion($1)}.subtracting(neutrals).count
            f["outfit.secondaryEcho"] = pieces.indices.contains { i in (secondaries[i] ?? []).contains { color in pieces.indices.contains { j in i != j && str(pieces[j]["primaryColor"]) == color } } }
        }
        let patterns = pieces.compactMap { p -> String? in guard let x = str(p["pattern"]), knownPatterns.contains(x) else { return nil }; return x }
        let patternComplete = patterns.count == pieces.count
        f["outfit.patternComplete"] = patternComplete
        if patternComplete {
            let patterned = pieces.indices.filter { str(pieces[$0]["pattern"]) != "solid" }
            f["outfit.patternedCount"] = patterned.count
            f["outfit.solidCount"] = pieces.count - patterned.count
            // For 2+ prints, all printed pieces must share at least one family. Not a hue measurement.
            if fullComplete, patterned.count >= 2 {
                let shared = patterned.dropFirst().reduce(fullPalettes[patterned[0]]) { $0.intersection(fullPalettes[$1]) }
                f["outfit.patternEcho"] = !shared.isEmpty
            }
            let scales = patterned.compactMap { str(pieces[$0]["patternScale"]) }.filter { ["small","medium","large"].contains($0) }
            if patterned.count >= 2, scales.count == patterned.count { f["outfit.patternScaleContrast"] = Set(scales).count >= 2 }
        }
        let statements = pieces.compactMap { bool($0["statement"]) }
        f["outfit.statementComplete"] = statements.count == pieces.count
        if statements.count == pieces.count { f["outfit.statementCount"] = statements.filter{$0}.count }
        let textures = Set(pieces.compactMap{str($0["texture"])}.filter{knownTextures.contains($0)})
        // Known distinct textures form a lower bound; only gte comparisons use this feature.
        f["outfit.textureCount"] = textures.count
        f["outfit.layerCount"] = pieces.filter{["midLayer","outerwear"].contains(str($0["role"]) ?? "")}.count
        for (k,v) in v2Features(pieces,context) { f[k] = v }
        return f
    }
    public static func score(pieces: [[String:Any]], context: [String:Any], rulesData: Data, recipesData: Data) throws -> Result {
        guard let pack = try JSONSerialization.jsonObject(with: rulesData) as? [String:Any],
              num(pack["schema_version"]) == 1, let rules = pack["rules"] as? [[String:Any]],
              let caps = pack["group_caps"] as? [String:Double], let maxTotal = num(pack["max_total_delta"]),
              maxTotal > 0, maxTotal <= 0.2, !rules.isEmpty,
              let rp = try JSONSerialization.jsonObject(with: recipesData) as? [String:Any],
              num(rp["schema_version"]) == 1, let recipes = rp["recipes"] as? [[String:Any]] else { throw Failure.invalidPack }
        let f = try features(pieces: pieces, context: context)
        var winners: [String:Hit] = [:]
        var seen = Set<String>()
        for r in rules {
            guard let id = str(r["id"]), seen.insert(id).inserted, let group = str(r["group"]), let family = str(r["exclusive_family"]), let cap = caps[group], cap > 0, cap <= maxTotal, let delta = num(r["delta"]), abs(delta) <= cap, let when = r["when"] as? [String:Any], let explanation = str(r["explanation_ro"]), let tip = str(r["tip_ro"]) else { throw Failure.invalidPack }
            guard evaluate(when,f) == .yes else { continue }
            if let unless = r["unless"] as? [String:Any], evaluate(unless,f) != .no { continue }
            let hit = Hit(id:id,group:group,family:family,delta:delta,explanation:explanation,tip:tip)
            let key = group + "/" + family
            if let old = winners[key] {
                if abs(old.delta) > abs(delta) || (abs(old.delta) == abs(delta) && (old.delta < delta || (old.delta == delta && old.id < id))) { continue }
            }
            winners[key] = hit
        }
        let hits = winners.values.sorted{$0.id < $1.id}
        var groups: [String:Double] = [:]
        for h in hits { groups[h.group,default:0] += h.delta }
        for group in groups.keys.sorted() { let cap = caps[group]!; groups[group] = min(cap,max(-cap,groups[group]!)) }
        let total = groups.keys.sorted().reduce(0.0){$0 + groups[$1]!}
        let matched = recipes.compactMap { recipe -> String? in
            guard let id = str(recipe["id"]), let req = recipe["required"] as? [String:[String]], !req.isEmpty else { return nil }
            for (field,key) in [("occasion","occasions"),("season","seasons"),("dressCode","dress_codes")] {
                guard let actual = str(context[field]), let allowed = recipe[key] as? [String], allowed.contains(actual) else { return nil }
            }
            guard req.allSatisfy({ role,allowed in guard let subtype = str(f["\(role).subtype"]) else {return false}; return allowed.contains(subtype) }) else { return nil }
            return id
        }.sorted()
        return .init(delta:min(maxTotal,max(-maxTotal,total)),groupDeltas:groups,hits:hits,matchedRecipeIDs:matched)
    }
}
import CoreFoundation

// v2 extensions. All inputs are local, provenance-filtered facts, not guesses from category labels.
extension FashionKnowledgeEngine {
    private struct Sample { let l: Double; let a: Double; let b: Double; let area: Double
        var chroma: Double { hypot(a,b) }
        var hue: Double { let h = atan2(b,a)*180 / Double.pi; return h < 0 ? h+360 : h }
    }
    private static func samples(_ pieces: [[String:Any]], _ context: [String:Any]) -> [Sample]? {
        guard str(context["colorEvidence"]) == "verified_visible_area_estimate" else { return nil }
        var out = [Sample]()
        for p in pieces.sorted(by: { (str($0["id"]) ?? "") < (str($1["id"]) ?? "") }) {
            guard let list = p["visibleColors"] as? [[String:Any]], !list.isEmpty else { return nil }
            for s in list {
                guard let l = num(s["l"]), let a = num(s["a"]), let b = num(s["b"]), let w = num(s["area"]),
                      (0...100).contains(l), (-128...127).contains(a), (-128...127).contains(b), w > 0, w <= 1 else { return nil }
                out.append(.init(l:l,a:a,b:b,area:w))
            }
        }
        let sum = out.reduce(0.0){$0+$1.area}
        guard abs(sum-1) <= 0.001 else { return nil }
        return out.map{.init(l:$0.l,a:$0.a,b:$0.b,area:$0.area/sum)}
    }
    private static func hueArc(_ hues: [Double]) -> Double? {
        let h = hues.sorted(); guard !h.isEmpty else { return nil }; if h.count == 1 { return 0 }
        var gap = h[0]+360-h[h.count-1]
        for i in 1..<h.count { gap = max(gap,h[i]-h[i-1]) }
        return 360-gap
    }
    private static func v2Features(_ pieces: [[String:Any]], _ context: [String:Any]) -> [String:Any] {
        var f = [String:Any]()
        if let s = samples(pieces,context) {
            // Deliberately conservative priors, not learned thresholds or physical measurements of worn fit.
            let chrom = s.filter{$0.chroma >= 10}
            let area = chrom.reduce(0.0){$0+$1.area}
            let dominant = chrom.filter{$0.area >= 0.08}
            let dominanceCoverage = dominant.reduce(0.0){$0+$1.area}
            let strategy = str(context["paletteStrategy"])
            if area >= 0.15, dominanceCoverage >= 0.85*area, let arc = hueArc(dominant.map(\.hue)) {
                if strategy == "tonal" {
                    if arc <= 25 { f["v2.tonal"] = "positive" }
                    else if arc >= 65 && dominant.count >= 2 { f["v2.tonal"] = "negative" }
                    if arc <= 25, let minL=dominant.map(\.l).min(), let maxL=dominant.map(\.l).max(), maxL-minL >= 15 { f["v2.tonalDimension"] = "positive" }
                }
                if strategy == "analogous" {
                    if arc <= 65 { f["v2.analogous"] = "positive" }
                    else if arc >= 120 && dominant.count >= 2 { f["v2.analogous"] = "negative" }
                }
                if strategy == "neutral_accent", area <= 0.35, arc <= 25 { f["v2.neutralAccent"] = "positive" }
            }
            if let requested = str(context["requestedContrast"]), ["low","medium","high"].contains(requested) {
                let mean = s.reduce(0.0){$0+$1.l*$1.area}
                let spread = sqrt(s.reduce(0.0){$0+pow($1.l-mean,2)*$1.area})
                // Leave gaps between bands to abstain near thresholds.
                let measured: String? = spread <= 9 ? "low" : (spread >= 13 && spread <= 23 ? "medium" : (spread >= 29 ? "high" : nil))
                if let measured = measured { f["v2.valueContrast"] = measured == requested ? "positive" : "negative" }
            }
        }
        if str(context["silhouetteGoal"]) == "defined_waist", str(context["waistEvidence"]) == "confirmed_for_outfit",
           let w = str(context["waistDefinition"]), ["defined","unmarked"].contains(w) {
            f["v2.waistDefinition"] = w == "defined" ? "positive" : "negative"
        }
        if str(context["paletteStrategy"]) == "matching_set", let ids = context["matchingSetIDs"] as? [String], ids.count >= 2, Set(ids).count == ids.count {
            let sets = ids.compactMap { id in pieces.first{str($0["id"]) == id}.flatMap{str($0["verifiedSetID"])} }.filter{!$0.isEmpty}
            if sets.count == ids.count { f["v2.matchingSet"] = Set(sets).count == 1 ? "positive" : "negative" }
        }
        return f
    }
    // Palette reference distances for the UI/research only; no automatic score or label assignment.
    public struct PaletteMatch: Codable { public let id: String; public let meanDeltaE76: Double }
    public static func paletteMatches(pieces:[[String:Any]],context:[String:Any],palettesData:Data) throws -> [PaletteMatch] {
        guard let s=samples(pieces,context), let strategy=str(context["paletteStrategy"]) else { return [] }
        guard let pack=try JSONSerialization.jsonObject(with:palettesData) as? [String:Any], let colors=pack["swatches"] as? [[String:Any]], let palettes=pack["palettes"] as? [[String:Any]] else { throw Failure.invalidPack }
        var labs=[String:[Double]]()
        for c in colors {
            guard let id=str(c["id"]), let lab=c["lab_d65"] as? [Double], lab.count==3, lab.allSatisfy({$0.isFinite}), labs[id]==nil else {throw Failure.invalidPack}
            labs[id]=lab
        }
        var matches=[PaletteMatch]()
        for p in palettes where str(p["strategy"]) == strategy {
            guard let id=str(p["id"]), let anchors=p["anchor_swatches"] as? [String], let support=p["support_swatches"] as? [String], !anchors.isEmpty else {throw Failure.invalidPack}
            let ids=anchors+support; let refs=ids.compactMap{labs[$0]}; guard refs.count==ids.count else {throw Failure.invalidPack}
            let distance=s.reduce(0.0){ sum,c in sum+c.area*(refs.map{sqrt(pow(c.l-$0[0],2)+pow(c.a-$0[1],2)+pow(c.b-$0[2],2))}.min() ?? 0) }
            matches.append(.init(id:id,meanDeltaE76:distance))
        }
        return matches.sorted{$0.meanDeltaE76 == $1.meanDeltaE76 ? $0.id<$1.id : $0.meanDeltaE76<$1.meanDeltaE76}
    }
    public struct RecipeSlot: Codable { public let role: String; public let candidateIDs: [String]; public let required: Bool }
    public struct RecipeSeed: Codable { public let id: String; public let slots: [RecipeSlot]; public let style: String; public let paletteStrategy: String; public let silhouetteStrategy: String }
    // Input is the already eligible wardrobe. Optional slots do not certify fit, do not score, and need not be filled.
    public static func researchRecipeSeeds(pieces:[[String:Any]], context:[String:Any], recipesData:Data, selectorsData:Data) throws -> [RecipeSeed] {
        let ids=pieces.compactMap{str($0["id"])}
        guard ids.count==pieces.count,Set(ids).count==ids.count else{throw Failure.invalidInput}
        guard let occasion=str(context["recipeOccasion"]), let season=str(context["season"]), let level=num(context["formalityLevel"]), level.rounded()==level, (0...5).contains(level) else {return []}
        guard let pack=try JSONSerialization.jsonObject(with:recipesData) as? [String:Any], let recipes=pack["research_recipes"] as? [[String:Any]],
              let sp=try JSONSerialization.jsonObject(with:selectorsData) as? [String:Any], let selectors=sp["selectors"] as? [String:[String:Any]] else {throw Failure.invalidPack}
        let roles=["top":"top","bottom":"bottom","onepiece":"onePiece","mid":"midLayer","outer":"outerwear","footwear":"footwear","accessory":"accessory","bag":"accessory"]
        func eligible(_ piece:[String:Any],_ role:String,_ concepts:[String]) -> Bool {
            guard let canonical=roles[role],str(piece["role"])==canonical else{return false}
            return concepts.contains{ cid in
                guard let selector=selectors[cid], let allowed=selector["canonical_roles"] as? [String], allowed.contains(canonical) else{return false}
                if role=="bag" && str(piece["subtype"]) != "bag" {return false}
                if let exact=str(selector["exact_subtype"]) {return str(piece["subtype"])==exact}
                return (piece["verifiedConcepts"] as? [String])?.contains(cid) == true
            }
        }
        func assign(_ options:[[String]],_ index:Int,_ used:Set<String>) -> Bool {
            if index==options.count{return true}
            return options[index].contains{!used.contains($0) && assign(options,index+1,used.union([$0]))}
        }
        var out=[RecipeSeed]()
        for r in recipes {
            guard let id=str(r["id"]),let os=r["occasions"] as? [String],let ss=r["seasons"] as? [String],let band=r["formality_band"] as? [Double],band.count==2,let req=r["required_roles"] as? [[String:Any]],!req.isEmpty,let optional=r["optional_roles"] as? [[String:Any]],let style=str(r["style"]),let palette=str(r["color_strategy"]),let silhouette=str(r["silhouette_strategy"]) else{throw Failure.invalidPack}
            guard os.contains(occasion),(ss.contains("all") || ss.contains(season)),level>=band[0],level<=band[1] else{continue}
            if let desired=str(context["recipeStyle"]),desired != style {continue}
            var slots=[RecipeSlot]()
            for (list,required) in [(req,true),(optional,false)] {
                for slot in list {
                    guard let role=str(slot["role"]),let canonical=roles[role],let concepts=slot["accepted_concepts"] as? [String],num(slot["min_count"])==(required ? 1:0),num(slot["max_count"])==1, concepts.allSatisfy({selectors[$0] != nil}) else {throw Failure.invalidPack}
                    slots.append(.init(role:canonical,candidateIDs:pieces.filter{eligible($0,role,concepts)}.compactMap{str($0["id"])}.sorted(),required:required))
                }
            }
            if assign(slots.filter{$0.required}.map(\.candidateIDs),0,[]) {out.append(.init(id:id,slots:slots,style:style,paletteStrategy:palette,silhouetteStrategy:silhouette))}
        }
        return out.sorted{$0.id<$1.id}
    }
    // An existing outfit matches only when every required slot has a distinct eligible item.
    public static func researchRecipeMatches(pieces:[[String:Any]], context:[String:Any], recipesData:Data, selectorsData:Data) throws -> [String] {
        _ = try features(pieces:pieces,context:context)
        return try researchRecipeSeeds(pieces:pieces,context:context,recipesData:recipesData,selectorsData:selectorsData).map(\.id)
    }
}
