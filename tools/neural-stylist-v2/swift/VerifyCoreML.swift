import CoreML
import Darwin
import Foundation

private typealias Object = [String: Any]
private enum BenchmarkError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let value): return value }
    }
}

private enum CoreMLBench {
    static func reject(_ message: String) throws -> Never { throw BenchmarkError.message(message) }

    static func flatten(_ raw: Any) throws -> [Double] {
        if let values = raw as? [Any] { return try values.flatMap { try flatten($0) } }
        if let v = raw as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID(), v.doubleValue.isFinite {
            return [v.doubleValue]
        }
        try reject("Core ML tensor contains nonnumeric or nonfinite evidence")
    }

    static func provider(_ item: Object, model: MLModel) throws -> MLFeatureProvider {
        var feed: [String: MLFeatureValue] = [:]
        let features = model.modelDescription.inputDescriptionsByName
        guard Set(item.keys) == Set(features.keys) else {
            try reject("fixture keys do not match model inputs: provided \(item.keys.sorted()), expected \(features.keys.sorted())")
        }
        for (key, definition) in features {
            guard let raw = item[key], let constraint = definition.multiArrayConstraint else {
                try reject("missing fixed tensor spec for \(key)")
            }
            let values = try flatten(raw)
            let tensor = try MLMultiArray(shape: constraint.shape, dataType: constraint.dataType)
            guard tensor.count == values.count else { try reject("\(key): fixture has \(values.count), expected \(tensor.count)") }
            for (i, value) in values.enumerated() { tensor[i] = NSNumber(value: value) }
            feed[key] = MLFeatureValue(multiArray: tensor)
        }
        return try MLDictionaryFeatureProvider(dictionary: feed)
    }

    static func predict(_ model: MLModel, _ provider: MLFeatureProvider, _ output: String) throws -> [Double] {
        let response = try model.prediction(from: provider)
        guard let value = response.featureValue(for: output) else {
            try reject("missing output \(output)")
        }
        let result: [Double]
        if let vector = value.multiArrayValue {
            result = (0..<vector.count).map { vector[$0].doubleValue }
        } else if value.type == .double {
            result = [value.doubleValue]
        } else {
            try reject("output \(output) is not numeric")
        }
        guard !result.isEmpty, result.allSatisfy(\.isFinite) else { try reject("empty or nonfinite prediction") }
        return result
    }

    static func rss() -> Int {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return u.ru_maxrss  // Darwin reports bytes.
    }

    static func bytes(_ url: URL) throws -> Int {
        let fs = FileManager.default
        let config: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        let initial = try url.resourceValues(forKeys: Set(config))
        if initial.isRegularFile == true { return initial.fileSize ?? 0 }
        guard let files = fs.enumerator(at: url, includingPropertiesForKeys: config) else { return 0 }
        return try files.compactMap { $0 as? URL }.reduce(0) { total, f in
            let meta = try f.resourceValues(forKeys: Set(config))
            return total + (meta.isRegularFile == true ? (meta.fileSize ?? 0) : 0)
        }
    }

    static func elapsedMs(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    static func preference(_ value: Double, epsilon: Double) -> Int {
        abs(value) <= epsilon ? 0 : (value > 0 ? 1 : -1)
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard (3...6).contains(args.count) else {
            try reject("usage: verify-neural-coreml MODEL_PACKAGE PARITY_JSON [ITERATIONS [TOLERANCE [RANK_EPSILON]]]")
        }
        let iterations = args.count >= 4 ? (Int(args[3]) ?? 0) : 500
        let tolerance = args.count >= 5 ? (Double(args[4]) ?? .nan) : 1e-4
        let rankEpsilon = args.count >= 6 ? (Double(args[5]) ?? .nan) : 1e-6
        guard iterations > 0 && iterations <= 100_000, tolerance.isFinite && tolerance >= 0,
            rankEpsilon.isFinite && rankEpsilon >= 0 else { try reject("invalid iteration or error threshold") }
        let path = URL(fileURLWithPath: args[1])
        let json = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        guard let fixture = try JSONSerialization.jsonObject(with: json) as? Object,
              let rows = fixture["rows"] as? [Object], !rows.isEmpty,
              let output = fixture["output"] as? String else {
            try reject("parity fixture must contain nonempty rows and output key")
        }
        let rankingIndex = fixture["ranking_index"] as? Int ?? 0
        let target: URL
        if path.pathExtension == "mlmodelc" { target = path }
        else { target = try MLModel.compileModel(at: path) }
        let compiledSize = try bytes(target)
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let modelStart = DispatchTime.now().uptimeNanoseconds
        let beforeLoad = rss()
        let model = try MLModel(contentsOf: target, configuration: config)
        let loadMs = elapsedMs(modelStart)
        let afterLoad = rss()

        var providers: [MLFeatureProvider] = []
        var maxDelta: Double = 0
        var count = 0, correct = 0
        for row in rows {
            guard let rawA = row["a"] as? Object, let rawB = row["b"] as? Object,
                  let ea = row["expected_a"], let eb = row["expected_b"] else {
                try reject("parity row is missing A/B inputs or expected outputs")
            }
            let expectedA = try flatten(ea), expectedB = try flatten(eb)
            let a = try provider(rawA, model: model), b = try provider(rawB, model: model)
            let actualA = try predict(model, a, output), actualB = try predict(model, b, output)
            guard actualA.count == expectedA.count, actualB.count == expectedB.count,
                  expectedA.indices.contains(rankingIndex), expectedB.indices.contains(rankingIndex) else {
                try reject("predicted tensor shape or ranking index does not match fixture")
            }
            providers.append(contentsOf: [a, b])
            for (expected, actual) in [(expectedA, actualA), (expectedB, actualB)] {
                for (u, v) in zip(expected, actual) {
                    maxDelta = max(maxDelta, abs(u - v))
                    count += 1
                }
            }
            if preference(expectedA[rankingIndex] - expectedB[rankingIndex], epsilon: rankEpsilon)
                == preference(actualA[rankingIndex] - actualB[rankingIndex], epsilon: rankEpsilon) { correct += 1 }
        }
        for provider in providers.prefix(10) { _ = try predict(model, provider, output) }
        let times = try (0..<iterations).map { i in
            let start = DispatchTime.now().uptimeNanoseconds
            _ = try predict(model, providers[i % providers.count], output)
            return elapsedMs(start)
        }.sorted()
        let p50 = times[(iterations-1)/2], p95 = times[Int(ceil(Double(iterations) * 0.95)) - 1]
        let processPeak = rss()
        let result: Object = [
            "compute_units": "CPU-only", "runtime": "macOS host; not device or app timing",
            "converted_package_or_source_bytes": try bytes(path), "compiled_model_bytes": compiledSize,
            "model_load_ms": loadMs, "prediction_iterations": iterations,
            "prediction_median_ms": p50, "prediction_p95_ms": p95,
            "process_before_model_load_peak_rss_bytes": beforeLoad,
            "process_after_model_load_peak_rss_bytes": afterLoad, "process_peak_rss_bytes": processPeak,
            "numeric_values": count, "max_absolute_delta": maxDelta, "tolerance": tolerance,
            "rank_epsilon": rankEpsilon, "pair_rank_agreement": correct, "pairs": rows.count,
            "parity_pass": maxDelta <= tolerance && correct == rows.count,
        ]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .prettyPrinted])
        try FileHandle.standardOutput.write(contentsOf: data)
        try FileHandle.standardOutput.write(contentsOf: Data([10]))
        if maxDelta > tolerance || correct != rows.count { exit(2) }
    }
}

import CoreFoundation

@main
struct Command {
    static func main() {
        do { try CoreMLBench.main() }
        catch {
            try? FileHandle.standardError.write(contentsOf: Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
