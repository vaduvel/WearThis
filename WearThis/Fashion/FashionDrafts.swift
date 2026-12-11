import Foundation

struct FashionDrafts: Sendable {
    let days: Set<CalendarDay>
    let conditions: FashionConditions
    let plan: [PlannedLook]
    let drafts: [PlannedLook]
    let history: [Outfit]
    let generator: OutfitRecommender

    func generate() -> [PlannedLook] {
        let weeks = Set(days.map(\.weekStart))
        let otherLooks = (plan + drafts).filter { look in
            weeks.contains(look.day.weekStart) && !days.contains(look.day)
                && look.selection.outfit.isComplete(in: generator.wardrobe)
        }.sorted { $0.day < $1.day }
        var avoiding = history + otherLooks.map(\.selection.outfit)
        var proposals: [PlannedLook] = []
        for day in days.sorted() {
            if Task.isCancelled { return [] }
            if let planned = plan.first(where: { $0.day == day }), planned.selection.outfit.isComplete(in: generator.wardrobe) {
                proposals.append(planned)
                avoiding.append(planned.selection.outfit)
                continue
            }
            let context = RecommendationContext(day: day, occasion: .office, conditions: conditions)
            let result = generator.result(for: .init(context: context, avoiding: avoiding,
                                                      limit: generator.usesUnifiedStylist ? 5 : 1, mode: .calendar))
            let earlier = Set(avoiding.suffix(7).map(\.pieces))
            let choice = result.candidates.first { !$0.limited && !earlier.contains($0.outfit.pieces) }
                ?? result.candidates.first
            if let outfit = choice?.outfit {
                let savedConditions = conditions == FashionConditions() ? nil : conditions
                proposals.append(PlannedLook(day: day, selection: .init(outfit: outfit), conditions: savedConditions))
                avoiding.append(outfit)
            }
        }
        return proposals
    }
}
