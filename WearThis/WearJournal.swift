import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Explicit feedback from actual wearing; never inferred from the journal photo.
struct WearJournalFeedback: Codable, Equatable, Sendable {
    enum Reaction: String, CaseIterable, Identifiable, Codable, Sendable {
        case likedStyle, dislikedStyle, tooWarm, tooCold, uncomfortable, wrongFormality
        var id: String { rawValue }
        var title: String {
            switch self {
            case .likedStyle: "Mi-a plăcut ținuta"
            case .dislikedStyle: "Nu mi-a plăcut stilul"
            case .tooWarm: "Mi-a fost prea cald"
            case .tooCold: "Mi-a fost prea frig"
            case .uncomfortable: "Nu a fost confortabilă"
            case .wrongFormality: "Nu s-a potrivit ocaziei"
            }
        }
        var requiresConditions: Bool { self == .tooWarm || self == .tooCold || self == .uncomfortable }
        var reason: OutfitFeedbackReason? {
            switch self {
            case .likedStyle: nil
            case .dislikedStyle: .style
            case .tooWarm: .tooWarm
            case .tooCold: .tooCold
            case .uncomfortable: .comfort
            case .wrongFormality: .formality
            }
        }
    }

    var reaction: Reaction?
    var temperature: FashionTemperature?
    var exposure: FashionExposure?

    var usable: Bool {
        guard let reaction else { return false }
        return !reaction.requiresConditions || (temperature != nil && exposure != nil)
    }

    var recordedContext: TasteFeedbackContext? {
        guard let reaction, reaction.requiresConditions, let temperature, let exposure else { return nil }
        return TasteFeedbackContext(temperature: temperature, exposure: exposure, rain: false)
    }
}

struct WearJournalEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let wearID: String
    let outfit: Outfit
    let garmentNames: [UUID: String]
    var day: CalendarDay
    var occasion: Occasion
    var location: String
    var notes: String
    var isFavorite: Bool
    var photoID: UUID?
    var feedback: WearJournalFeedback? = nil

    init(record: WearRecord, garmentNames: [UUID: String]) {
        id = UUID()
        wearID = record.id
        outfit = record.outfit
        self.garmentNames = garmentNames
        day = record.day
        occasion = record.outfit.occasion
        location = ""
        notes = ""
        isFavorite = false
        photoID = nil
    }
}

enum WearJournalPhotoChange {
    case keep, remove, replace(Data)
}

enum WearJournalError: Error {
    case unknownWear, invalidPhoto, textTooLong, competingEdit
}

enum PrivateWearJournalPhoto {
    /// Decode one bounded thumbnail, rotate correctly, and encode fresh JPEG bytes.
    /// No source EXIF, location, depth or Live Photo resources are retained.
    static func prepare(_ data: Data) throws -> Data {
        guard !data.isEmpty, data.count <= 30 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary),
              let result = CFDataCreateMutable(nil, 0),
              let encoder = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw WearJournalError.invalidPhoto }
        CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw WearJournalError.invalidPhoto }
        return result as Data
    }
}
