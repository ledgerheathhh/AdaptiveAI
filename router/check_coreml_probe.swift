import CoreML
import Foundation

// Run from the repository root after exporting the fixed seed-001 probe.
let directory = URL(fileURLWithPath: "router/models", isDirectory: true)
let ids = try JSONDecoder().decode([Int32].self, from: Data(contentsOf: directory.appendingPathComponent("seed001-ids.json")))
let array = try MLMultiArray(shape: [1, NSNumber(value: ids.count)], dataType: .int32)
for (index, id) in ids.enumerated() { array[index] = NSNumber(value: id) }
let input = try MLDictionaryFeatureProvider(dictionary: ["ids": array])
let compiled = try MLModel.compileModel(at: directory.appendingPathComponent("LayaSeed001.mlpackage"))
defer { try? FileManager.default.removeItem(at: compiled) }
let config = MLModelConfiguration()
config.computeUnits = .cpuOnly
let started = ProcessInfo.processInfo.systemUptime
let model = try MLModel(contentsOf: compiled, configuration: config)
let loaded = ProcessInfo.processInfo.systemUptime
let prediction = try model.prediction(from: input)
let finished = ProcessInfo.processInfo.systemUptime
guard let scores = prediction.featureValue(for: "scores")?.multiArrayValue, scores.count == 2 else { exit(1) }
print("local=\(scores[0]) cloud=\(scores[1]) load_ms=\((loaded-started)*1000) first_ms=\((finished-loaded)*1000)")
guard abs(scores[0].doubleValue - 0.5433) < 0.01, abs(scores[1].doubleValue - 0.4567) < 0.01 else { exit(1) }
