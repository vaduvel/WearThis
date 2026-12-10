#if PFIE_EVALUATION || (DEBUG && WEARTHIS_PRIVATE_BETA)
import CoreML
import Foundation

/// Diagnostic host evaluator: fixed-shape, offline. A valid numeric score is not a quality verdict.
struct PFIECheckpoint {
    private let model: MLModel
    let features: NeuralStylistFeatureEncoder
    let declaredInputs: Set<String>?
    let arm: String?
    let requiresCompleteVisual: Bool?
    let diagnostic: Bool
    let heads: [String]

    init(model path: URL, schema: URL, canonicalSchemaSHA256: String) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let compiled = path.pathExtension == "mlmodelc" ? path : try MLModel.compileModel(at: path)
        model = try MLModel(contentsOf: compiled, configuration: config)
        features = try .init(schema: JSONDecoder().decode(NeuralStylistFeatureEncoder.Schema.self, from: Data(contentsOf: schema)))
        guard let tags = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String],
              tags["experimental_only"] == "true", tags["feature_schema_sha256"] == canonicalSchemaSHA256,
              let headNames = tags["heads"]?.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: headNames),
              decoded.first == "overall", Set(decoded).count == decoded.count,
              decoded.allSatisfy(Self.supportedHeads.contains)
        else { throw CocoaError(.coderInvalidValue) }
        heads = decoded
        arm = tags["model_arm"]
        diagnostic = tags["diagnostic"] != "false"
        requiresCompleteVisual = tags["requires_complete_visual"].flatMap { $0 == "true" ? true : ($0 == "false" ? false : nil) }
        declaredInputs = try tags["input_names"].map { value in
            Set(try JSONDecoder().decode([String].self, from: Data(value.utf8)))
        }
    }

    private static let supportedHeads: Set<String> = [
        "overall", "volume_balance", "rule_of_thirds", "waist_definition", "hemline_balance",
        "neckline_harmony", "visual_weight", "footwear_balance", "layering_order",
        "texture_contrast", "color_placement", "focal_point", "styling_actions"
    ]

    /// Raw, uncalibrated comparison scores. Only an explicitly validated head
    /// should be interpreted by a diagnostic experiment. Ranking uses overall only.
    struct Assessment: Sendable {
        let overall: Double?
        let dimensions: [String: Double]

        func difference(from previous: Self, validatedHeads: Set<String>) -> [String: Double] {
            Dictionary(uniqueKeysWithValues: validatedHeads.compactMap { key in
                guard let one = previous.dimensions[key], let other = dimensions[key],
                      (other - one).isFinite else { return nil }
                return (key, other - one)
            })
        }
    }

    func score(_ side: NeuralStylistFeatureEncoder.Side, requireCompleteVisual: Bool) throws -> Double? {
        guard let scores = try predict(side, requireCompleteVisual: requireCompleteVisual) else { return nil }
        let overall = scores[0].doubleValue
        return overall.isFinite ? overall : nil
    }

    func assessment(_ side: NeuralStylistFeatureEncoder.Side, requireCompleteVisual: Bool) throws -> Assessment? {
        guard let scores = try predict(side, requireCompleteVisual: requireCompleteVisual) else { return nil }
        let headScores = Dictionary(uniqueKeysWithValues: heads.enumerated().compactMap { index, name in
            let value = scores[index].doubleValue
            return value.isFinite ? (name, value) : nil
        })
        return .init(overall: headScores["overall"], dimensions: headScores.filter { $0.key != "overall" })
    }

    private func predict(_ side: NeuralStylistFeatureEncoder.Side, requireCompleteVisual: Bool) throws -> MLMultiArray? {
        if requireCompleteVisual, zip(side.mask, side.visualPresent).contains(where: { $0 == 1 && $1 != 1 }) { return nil }
        let dense = ["visual": side.visual.flatMap { $0 }, "metadata": side.metadata.flatMap { $0 },
                     "mask": side.mask, "context": side.context, "relation": side.relation, "visual_present": side.visualPresent]
        let specs = model.modelDescription.inputDescriptionsByName
        let actual = Set(specs.keys)
        guard actual.isSubset(of: Set(dense.keys)),
              ["mask", "metadata", "context"].allSatisfy(actual.contains),
              actual == (declaredInputs ?? Set(dense.keys)) else { throw CocoaError(.coderInvalidValue) }
        if requiresCompleteVisual == true {
            guard actual.contains("visual"), actual.contains("visual_present") else { throw CocoaError(.coderInvalidValue) }
        }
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
        guard let scores = result.featureValue(for: "scores")?.multiArrayValue, scores.count == heads.count else {
            throw CocoaError(.coderInvalidValue)
        }
        return scores
    }
}
#endif
