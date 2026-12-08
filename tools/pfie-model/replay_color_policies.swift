import Foundation

@main
struct ReplayColorPolicies {
    struct Swatch: Decodable {
        let rgb: String
        let fraction: Double

        func measured(policy: FashionCLIPInput.LabColorPolicy) throws -> FashionSwatch {
            guard let value = UInt32(rgb.dropFirst(), radix: 16), rgb.hasPrefix("#"), rgb.count == 7,
                  fraction.isFinite, fraction > 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let lab = FashionLab(rgb: value)
            let label = policy == .candidate ? FashionColor.candidateLabel(lab) : FashionColor.baselineLabel(lab)
            return FashionSwatch(rgb: value, fraction: fraction, color: label)
        }
    }

    struct Capture: Decodable {
        let palette: [Swatch]
        let paletteEstimated: Bool
    }

    struct Prediction: Encodable {
        let primary: GarmentColor?
        let secondary: [String]
    }

    static func main() throws {
        let cases = try JSONDecoder().decode([String: Capture].self, from: FileHandle.standardInput.readDataToEndOfFile())
        let policies: [FashionCLIPInput.LabColorPolicy] = [.baseline, .candidate, .separated]
        var output: [String: [String: Prediction]] = [:]
        for policy in policies {
            output[policy.rawValue] = try cases.mapValues { capture in
                let samples = try capture.palette.map { try $0.measured(policy: policy) }
                let colors = FashionColor.photoColors(from: samples, estimated: capture.paletteEstimated, policy: policy)
                return Prediction(primary: colors?.primary, secondary: colors?.secondary.map(\.rawValue).sorted() ?? [])
            }
        }
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(output))
    }
}
