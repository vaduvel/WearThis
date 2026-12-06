import Foundation

struct OutfitRecommender {
    let wardrobe: [Garment]

    func suggestions(
        for occasion: Occasion,
        keeping keptIDs: Set<UUID> = [],
        changing previous: Outfit? = nil,
        avoiding recent: [Outfit] = [],
        excluding shown: Set<Set<UUID>> = [],
        preferring preferredIDs: Set<UUID> = [],
        limit: Int = 6
    ) -> [Outfit] {
        let available = wardrobe.filter(\.isAvailable)
        let groups = Dictionary(grouping: available, by: \.category.outfitCategory)
        let kept = available.filter { keptIDs.contains($0.id) }
        let keptByCategory = Dictionary(grouping: kept, by: \.category.outfitCategory)
        guard kept.count == keptIDs.count, keptByCategory.count == kept.count else { return [] }

        let changingIDs = Set(previous?.garmentIDs ?? []).subtracting(keptIDs)
        let priorIDs = Set(previous?.garmentIDs ?? [])
        let recentSets = recent.suffix(7).map { Set($0.garmentIDs) }
        let frequency = recentSets.reduce(into: [UUID: Int]()) { counts, ids in
            for id in ids { counts[id, default: 0] += 1 }
        }

        func casualForOffice(_ garment: Garment) -> Bool {
            occasion == .office && garment.style == .casual
                && !keptIDs.contains(garment.id) && !preferredIDs.contains(garment.id)
        }

        func pool(_ category: GarmentCategory) -> [Garment] {
            if let locked = keptByCategory[category] { return locked }
            return Array((groups[category] ?? []).sorted {
                if preferredIDs.contains($0.id) != preferredIDs.contains($1.id) {
                    return preferredIDs.contains($0.id)
                }
                if casualForOffice($0) != casualForOffice($1) {
                    return !casualForOffice($0)
                }
                let first = pieceScore($0, for: occasion, changing: changingIDs, frequency: frequency)
                let second = pieceScore($1, for: occasion, changing: changingIDs, frequency: frequency)
                return first == second ? $0.id.uuidString < $1.id.uuidString : first > second
            }.prefix(8))
        }

        let shoes = pool(.shoes)
        guard !shoes.isEmpty else { return [] }
        let tops = pool(.top)
        let bottoms = pool(.bottom)
        let dresses = pool(.dress)
        let layers = pool(.layer)
        let layerChoices: [Garment?]
        if let layer = keptByCategory[.layer]?.first {
            layerChoices = [layer]
        } else if occasion == .office || occasion == .event || layers.contains(where: { preferredIDs.contains($0.id) })
                    || previous?.garments(in: wardrobe).contains(where: { $0.category.outfitCategory == .layer }) == true {
            layerChoices = [nil] + layers.prefix(2).map(Optional.some)
        } else {
            layerChoices = [nil]
        }
        let accessoryChoices: [Garment?]
        if let accessory = keptByCategory[.accessory]?.first {
            accessoryChoices = [accessory]
        } else {
            accessoryChoices = [nil] + pool(.accessory).prefix(2).map(Optional.some)
        }

        typealias Ranked = (outfit: Outfit, casualPieces: Int, retained: Int, changed: Int, score: Int, order: Int)
        var ranked: [Ranked] = []
        var fewestCasualPieces = Int.max

        func rate(_ garments: [Garment], bonus: Int) {
            let ids = garments.map(\.id)
            let idSet = Set(ids)
            let casualPieces = garments.filter(casualForOffice).count
            fewestCasualPieces = min(fewestCasualPieces, casualPieces)
            guard idSet != priorIDs, !shown.contains(idSet) else { return }
            let retained = preferredIDs.intersection(idSet).count
            let changed = changingIDs.subtracting(idSet).count
            let variety = recentSets.contains(idSet) ? -35 : 0
            let repeatPenalty = ids.reduce(0) { $0 + frequency[$1, default: 0] * 4 }
            let fit = outfitScore(garments, for: occasion) + variety - repeatPenalty + bonus
            ranked.append((Outfit(occasion: occasion, garmentIDs: ids), casualPieces, retained, changed, fit, ranked.count))
        }

        func complete(_ base: [Garment]) {
            for shoe in shoes {
                for layer in layerChoices {
                    let layerBonus = layer == nil ? 0 : (occasion == .event ? 2 : -3)
                    for accessory in accessoryChoices {
                        let pieces = base + [shoe] + [layer, accessory].compactMap { $0 }
                        rate(pieces, bonus: layerBonus - (accessory == nil ? 0 : 2))
                    }
                }
            }
        }

        if keptByCategory[.dress] == nil {
            for top in tops {
                for bottom in bottoms { complete([top, bottom]) }
            }
        }
        if keptByCategory[.top] == nil, keptByCategory[.bottom] == nil {
            for dress in dresses { complete([dress]) }
        }
        return ranked.filter { $0.casualPieces == fewestCasualPieces }.sorted { first, second in
            if first.retained != second.retained { return first.retained > second.retained }
            if first.changed != second.changed { return first.changed > second.changed }
            if first.score != second.score { return first.score > second.score }
            return first.order < second.order
        }.prefix(limit).map(\.outfit)
    }

    func repair(_ selection: OutfitSelection, avoiding recent: [Outfit] = []) -> OutfitSelection? {
        let available = selection.outfit.garments(in: wardrobe).filter(\.isAvailable)
        let preferred = Set(available.map(\.id))
        let kept = selection.keptIDs.intersection(preferred)
        return suggestions(
            for: selection.outfit.occasion, keeping: kept, avoiding: recent, preferring: preferred, limit: 1
        ).first.map { OutfitSelection(outfit: $0, keptIDs: kept) }
    }

    func replacements(for id: UUID, in selection: OutfitSelection) -> [Garment] {
        let current = selection.outfit.garments(in: wardrobe)
        guard !selection.keptIDs.contains(id),
              let piece = current.first(where: { $0.id == id }) else { return [] }
        let remaining = current.filter { $0.id != id }
        return wardrobe.filter { $0.isAvailable && $0.category.outfitCategory == piece.category.outfitCategory && $0.id != id }.sorted {
            let first = outfitScore(remaining + [$0], for: selection.outfit.occasion)
            let second = outfitScore(remaining + [$1], for: selection.outfit.occasion)
            return first == second ? $0.title.localizedCompare($1.title) == .orderedAscending : first > second
        }
    }

    private func pieceScore(_ garment: Garment, for occasion: Occasion, changing: Set<UUID>, frequency: [UUID: Int]) -> Int {
        occasion.score(for: garment.style) - frequency[garment.id, default: 0] * 4 - (changing.contains(garment.id) ? 50 : 0)
    }

    private func outfitScore(_ garments: [Garment], for occasion: Occasion) -> Int {
        let averageFit = garments.reduce(0) { $0 + occasion.score(for: $1.style) } * 4 / garments.count
        let colors = Set(garments.map(\.color).filter { !$0.isNeutral && $0 != .other })
        let paletteScore = colors.count <= 1 ? 4 : -3 * (colors.count - 1)
        return averageFit + paletteScore
    }
}
