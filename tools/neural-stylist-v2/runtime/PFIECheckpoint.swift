#if PFIE_EVALUATION
import CoreML
import Foundation

/// Diagnostic host evaluator: fixed-shape, offline. A valid numeric score is not a quality verdict.
struct PFIECheckpoint {
    private let model: MLModel
    let features: NeuralStylistFeatureEncoder

    init(model path: URL, schema: URL, canonicalSchemaSHA256: String) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let compiled = path.pathExtension == "mlmodelc" ? path : try MLModel.compileModel(at: path)
        model = try MLModel(contentsOf: compiled, configuration: config)
        features = try .init(schema: JSONDecoder().decode(NeuralStylistFeatureEncoder.Schema.self, from: Data(contentsOf: schema)))
        guard let tags = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String],
              tags["experimental_only"] == "true", tags["feature_schema_sha256"] == canonicalSchemaSHA256,
              let headNames = tags["heads"]?.data(using: .utf8),
              try JSONDecoder().decode([String].self, from: headNames).first == "overall"
        else { throw CocoaError(.coderInvalidValue) }
    }

    func score(_ side: NeuralStylistFeatureEncoder.Side, requireCompleteVisual: Bool) throws -> Double? {
        if requireCompleteVisual, zip(side.mask, side.visualPresent).contains(where: { $0 == 1 && $1 != 1 }) { return nil }
        let dense = ["visual": side.visual.flatMap { $0 }, "metadata": side.metadata.flatMap { $0 },
                     "mask": side.mask, "context": side.context, "relation": side.relation, "visual_present": side.visualPresent]
        let specs = model.modelDescription.inputDescriptionsByName
        guard Set(dense.keys) == Set(specs.keys) else { throw CocoaError(.coderInvalidValue) }
        var values: [String: MLFeatureValue] = [:]
        for (name, spec) in specs {
            guard let tensor = spec.multiArrayConstraint, let source = dense[name], source.allSatisfy(\.isFinite) else {
                throw CocoaError(.coderInvalidValue)
            }
            let input = try MLMultiArray(shape: tensor.shape, dataType: tensor.dataType)
            guard input.count == source.count else { throw CocoaError(.coderInvalidValue) }
            for (i, v) in source.enumerated() { input[i] = NSNumber(value: v) }
            values[name] = MLFeatureValue(multiArray: input)
        }
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: values))
        guard let scores = result.featureValue(for: "scores")?.multiArrayValue, scores.count > 0 else {
            throw CocoaError(.coderInvalidValue)
        }
        let score = scores[0].doubleValue
        return score.isFinite ? score : nil
    }
}
#endif
