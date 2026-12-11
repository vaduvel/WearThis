import Foundation

struct FashionDrafts: Sendable {
    let days: Set<CalendarDay>
    let conditions: FashionConditions
    let plan: [PlannedLook]
    let drafts: [PlannedLook]
    let history: [Outfit]
    let generator: OutfitRecommender

    private var initialHistory: [Outfit] {
        let weeks = Set(days.map(\.weekStart))
        let otherLooks = (plan + drafts).filter { look in
            weeks.contains(look.day.weekStart) && !days.contains(look.day)
                && look.selection.outfit.isComplete(in: generator.wardrobe)
        }.sorted { $0.day < $1.day }
        return history + otherLooks.map(\.selection.outfit)
    }

    private func preferSaved(on day: CalendarDay) -> PlannedLook? {
        guard let saved = plan.first(where: { $0.day == day }), saved.selection.outfit.isComplete(in: generator.wardrobe) else { return nil }
        if generator.usesUnifiedStylist && saved.recurring && generator.contextualIssue(for: saved.selection,
            in: .init(day: day, occasion: saved.selection.outfit.occasion, conditions: conditions)) != nil { return nil }
        return saved
    }

    private func request(for day: CalendarDay, avoiding: [Outfit]) -> RecommendationRequest {
        let prior = plan.first { $0.day == day }?.selection
        return .init(context: .init(day: day, occasion: .office, conditions: conditions),
                     requiredIDs: prior?.keptIDs ?? [], avoiding: avoiding,
                     preferredIDs: prior?.outfit.pieces ?? [], limit: generator.usesUnifiedStylist ? 5 : 1,
                     mode: .calendar, wearStyleReference: prior?.outfit)
    }

    private func proposed(_ result: RecommendationResult, request: RecommendationRequest) -> PlannedLook? {
        guard let best = result.candidates.first else { return nil }
        let earlier = Set(request.avoiding.suffix(7).map(\.pieces))
        let choice = result.candidates.first { candidate in
            guard !earlier.contains(candidate.outfit.pieces) else { return false }
            guard let verdict = candidate.unifiedVerdict, let reference = best.unifiedVerdict else { return !candidate.limited }
            return verdict.comparePractical(to: reference) == .orderedSame
                && verdict.evidence.context == reference.evidence.context
                && verdict.findingCount <= reference.findingCount
                && verdict.hasStyleEvidence == reference.hasStyleEvidence
                && candidate.limited == best.limited
        } ?? best
        return .init(day: request.context.day, selection: .init(outfit: choice.outfit, keptIDs: request.requiredIDs),
                     conditions: conditions == FashionConditions() ? nil : conditions)
    }

    func generate() -> [PlannedLook] {
        var avoiding = initialHistory
        var proposals: [PlannedLook] = []
        for day in days.sorted() {
            if Task.isCancelled { return [] }
            let input = request(for: day, avoiding: avoiding)
            if let look = preferSaved(on: day) ?? proposed(generator.result(for: input), request: input) {
                proposals.append(look)
                avoiding.append(look.selection.outfit)
            }
        }
        return proposals
    }

    func recommend() async -> [PlannedLook] {
        var avoiding = initialHistory
        var proposals: [PlannedLook] = []
        for day in days.sorted() {
            if Task.isCancelled { return [] }
            if let saved = preferSaved(on: day) {
                proposals.append(saved)
                avoiding.append(saved.selection.outfit)
            } else {
                let input = request(for: day, avoiding: avoiding)
                if let look = proposed(await generator.recommend(input), request: input) {
                    proposals.append(look)
                    avoiding.append(look.selection.outfit)
                }
            }
        }
        return proposals
    }
}
