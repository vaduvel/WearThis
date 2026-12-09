import Foundation
import ImageIO
import Vision

enum GarmentLabelScanner {
    enum Failure: Error { case unreadable }

    static func scan(_ data: Data) async throws -> GarmentLabelDraft {
        try await Task.detached(priority: .userInitiated) {
            guard !data.isEmpty, data.count <= 30_000_000,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2400
                  ] as CFDictionary) else { throw Failure.unreadable }
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = false // A brand or article ID is not a dictionary word.
            let supported = (try? text.supportedRecognitionLanguages()) ?? []
            let preferred = ["en-US", "ro-RO", "fr-FR", "de-DE", "it-IT", "es-ES"]
            let languages = preferred.filter { supported.contains($0) }
            if !languages.isEmpty { text.recognitionLanguages = languages }
            let code = VNDetectBarcodesRequest()
            code.symbologies = [.ean8, .ean13, .upce, .code128, .code39, .qr]
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([text, code])
            let lines = (text.results ?? []).sorted { a, b in
                let dy = a.boundingBox.midY - b.boundingBox.midY
                return abs(dy) > 0.025 ? dy > 0 : a.boundingBox.minX < b.boundingBox.minX
            }.compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.86 }.map(\.string)
            let ids = (code.results ?? []).compactMap { result -> GarmentLabelEvidence.ProductIdentifier? in
                let kind: GarmentLabelEvidence.IdentifierKind
                switch result.symbology {
                case .ean8: kind = .ean8
                case .ean13: kind = .ean13
                case .upce: kind = .upcE
                case .code128: kind = .code128
                case .code39: kind = .code39
                case .qr: kind = .qr
                default: return nil
                }
                guard let payload = result.payloadStringValue else { return nil }
                return GarmentLabelParser.identifier(kind: kind, text: payload)
            }
            return GarmentLabelParser.parse(lines: lines, identifiers: ids)
        }.value
    }
}
