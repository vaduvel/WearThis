import CoreImage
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
            // Vision can fail to initialize one model on some runtimes. Separate
            // the requests so an OCR error never discards decoded identifiers.
            let recognizedText = (try? recognizeText(text, in: image))
            let recognizedCodes = (try? recognizeCodes(code, in: image))
            let lines = (recognizedText ?? []).sorted { a, b in
                let dy = a.boundingBox.midY - b.boundingBox.midY
                return abs(dy) > 0.025 ? dy > 0 : a.boundingBox.minX < b.boundingBox.minX
            }.compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.86 }.map(\.string)
            var ids = (recognizedCodes ?? []).compactMap { result -> GarmentLabelEvidence.ProductIdentifier? in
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
            if !ids.contains(where: { $0.kind == .qr }),
               let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                         options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
                // Older local QR decoder, useful when Vision has no inference
                // context. It does not interpret or open the decoded payload.
                ids += detector.features(in: CIImage(cgImage: image)).compactMap { feature in
                    guard let payload = (feature as? CIQRCodeFeature)?.messageString else { return nil }
                    return GarmentLabelParser.identifier(kind: .qr, text: payload)
                }
            }
            guard recognizedText != nil || recognizedCodes != nil || !ids.isEmpty else { throw Failure.unreadable }
            return GarmentLabelParser.parse(lines: lines, identifiers: ids)
        }.value
    }

    private static func recognizeText(_ request: VNRecognizeTextRequest, in image: CGImage) throws -> [VNRecognizedTextObservation] {
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return request.results ?? []
    }

    private static func recognizeCodes(_ request: VNDetectBarcodesRequest, in image: CGImage) throws -> [VNBarcodeObservation] {
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return request.results ?? []
    }
}
