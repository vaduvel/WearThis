import Foundation
import FoundationModels

enum AppleOutfitChoice {
    static var isAvailable: Bool {
        let model = SystemLanguageModel.default
        return model.isAvailable && model.supportsLocale(Locale(identifier: "en_US"))
    }

    static func choose(from outfits: [Outfit], wardrobe: [Garment]) async throws -> Outfit? {
        let options = Array(outfits.prefix(3))
        guard isAvailable, options.count > 1, let occasion = options.first?.occasion else { return options.first }
        let descriptions = options.enumerated().map { index, outfit in
            let clothes = outfit.garments(in: wardrobe).map {
                "\($0.color.rawValue) \($0.category.rawValue) (\($0.style.rawValue))"
            }.joined(separator: ", ")
            return "Option \(index + 1): \(clothes)"
        }.joined(separator: "\n")
        let session = LanguageModelSession(model: SystemLanguageModel.default)
        let response = try await session.respond(
            to: "Pick the outfit with the most suitable formality and color coordination for \(occasion.promptDescription). Choose exactly one available option.\n\(descriptions)",
            generating: Choice.self
        )
        return options.indices.contains(response.content.index) ? options[response.content.index] : options.first
    }

    @Generable
    fileprivate enum Choice {
        case one, two, three

        var index: Int {
            switch self {
            case .one: 0
            case .two: 1
            case .three: 2
            }
        }
    }
}
