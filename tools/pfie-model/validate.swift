import CoreML
import Foundation

@main
struct ValidateModel {
    struct Measurement: Codable {
        let embedding: [Double]
        let tensorSamples: [Double]
        let inferenceMillis: Double
        let preprocessMillis: Double
        let modelLoadMillis: Double
    }

    static func main() throws {
        let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard let modelURL = urls.first, urls.count > 1 else { throw FashionCLIPInput.Failure.invalidModel }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        let compiled = try MLModel.compileModel(at: modelURL)
        defer { try? FileManager.default.removeItem(at: compiled) }
        let loadStart = ContinuousClock.now
        let model = try MLModel(contentsOf: compiled, configuration: configuration)
        let loadMillis = milliseconds(ContinuousClock.now - loadStart)
        let rows = try urls.dropFirst().map { url in
            let preprocessStart = ContinuousClock.now
            let input = try FashionCLIPInput.tensor(from: url)
            let preprocessMillis = milliseconds(ContinuousClock.now - preprocessStart)
            let start = ContinuousClock.now
            let vector = try FashionCLIPInput.embedding(input: input, model: model)
            return Measurement(embedding: vector, tensorSamples: stride(from: 0, to: input.count, by: 973).map { input[$0].doubleValue },
                               inferenceMillis: milliseconds(ContinuousClock.now - start),
                               preprocessMillis: preprocessMillis, modelLoadMillis: loadMillis)
        }
        let bytes = try JSONEncoder().encode(rows)
        FileHandle.standardOutput.write(bytes)
    }

    static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }
}
