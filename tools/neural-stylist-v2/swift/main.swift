import Foundation

func run() throws {
    let args = CommandLine.arguments
    guard args.count == 3 else {
        throw NeuralStylistFeatureEncoder.ContractError.malformed("usage: neural-stylist-features SCHEMA_JSON INPUT_JSONL")
    }

    let schemaData = try Data(contentsOf: URL(fileURLWithPath: args[1]))
    let schema = try JSONDecoder().decode(NeuralStylistFeatureEncoder.Schema.self, from: schemaData)
    let featurizer = try NeuralStylistFeatureEncoder(schema: schema)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let input = try String(contentsOfFile: args[2], encoding: .utf8)
    for (offset, line) in input.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { continue }
        do {
            guard let obj = try JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? NeuralStylistFeatureEncoder.Object else {
                throw NeuralStylistFeatureEncoder.ContractError.malformed("expected a JSON object")
            }
            let data = try encoder.encode(featurizer.encode(obj))
            try FileHandle.standardOutput.write(contentsOf: data)
            try FileHandle.standardOutput.write(contentsOf: Data([10]))
        } catch {
            throw NeuralStylistFeatureEncoder.ContractError.malformed("line \(offset+1): \(error.localizedDescription)")
        }
    }
}

do {
    try run()
} catch {
    let error = String(describing: error)
    let message = (error.isEmpty ? "Unknown encoder error" : error) + "\n"
    try? FileHandle.standardError.write(contentsOf: Data(message.utf8))
    exit(1)
}
