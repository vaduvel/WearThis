import CoreML
import Foundation

@main
struct ValidateModel {
    struct Measurement: Codable {
        let embedding: [Double]
        let tensorSamples: [Double]
        let inferenceMillis: Double
    }

    static func main() throws {
        let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard let modelURL = urls.first, urls.count > 1 else { throw FashionCLIPInput.Failure.invalidModel }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        let compiled = try MLModel.compileModel(at: modelURL)
        defer { try? FileManager.default.removeItem(at: compiled) }
        let model = try MLModel(contentsOf: compiled, configuration: configuration)
        let rows = try urls.dropFirst().map { url in
            let input = try FashionCLIPInput.tensor(from: url)
            let start = ContinuousClock.now
            let vector = try FashionCLIPInput.embedding(input: input, model: model)
            let time = (ContinuousClock.now - start).components
            let milliseconds = Double(time.seconds) * 1000 + Double(time.attoseconds) / 1e15
            return Measurement(embedding: vector, tensorSamples: stride(from: 0, to: input.count, by: 973).map { input[$0].doubleValue },
                               inferenceMillis: milliseconds)
        }
        let bytes = try JSONEncoder().encode(rows)
        FileHandle.standardOutput.write(bytes)
    }
}
