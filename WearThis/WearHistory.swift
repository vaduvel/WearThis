import Foundation

struct WearRecord: Codable, Equatable, Identifiable, Sendable {
    let day: CalendarDay
    let outfit: Outfit

    var id: String {
        ([day.id] + outfit.pieces.map(\.uuidString).sorted()).joined(separator: "|")
    }
}

struct WearSummary: Equatable {
    let count: Int
    let lastWorn: CalendarDay?

    init(days: Set<CalendarDay> = []) {
        count = days.count
        lastWorn = days.max()
    }

    var timesLabel: String {
        switch count {
        case 0: "Nicio purtare înregistrată"
        case 1: "1 purtare"
        default: "\(count) purtări"
        }
    }

    var detail: String {
        guard let lastWorn else { return timesLabel }
        return "\(timesLabel) · Ultima purtare \(lastWorn.historyLabel)"
    }
}

enum GarmentWearFilter: String, CaseIterable, Identifiable {
    case all, never, ninetyDays

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "Oricând"
        case .never: "Nepurtate niciodată"
        case .ninetyDays: "Nepurtate în ultimele 90 de zile"
        }
    }

    func includes(_ garment: Garment, summary: WearSummary, today: CalendarDay) -> Bool {
        if self == .all { return true }
        guard !garment.isSold else { return false }
        if self == .never { return summary.count == 0 }
        guard let startingDay = summary.lastWorn ?? garment.addedOn else { return false }
        return startingDay <= today.adding(-90)
    }
}
