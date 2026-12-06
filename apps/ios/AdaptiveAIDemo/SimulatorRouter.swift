import CoreML
import Foundation
import AdaptiveRuntime

private struct Framing: Decodable {
    let header: [Int]
    let end, pad, capacity: Int
    let prefix, suffix: String
    let scalars: [String: Int]
    let bytes: [Int]
    let added: [String: Int]
    let stripLeft: [String]
}

enum ProbeFailure: Error { case missingAssets, invalidAssets }

/// Tokenizer and fixed-question framing for the pinned multilingual artifact.
final class SimulatorProbe {
    private let framing: Framing
    private let model: MLModel
    private var merges: [UInt64: (rank: Int, token: Int)] = [:]
    private let addedPattern: NSRegularExpression

    init(directory: URL) throws {
        let decoder = JSONDecoder()
        let f = try decoder.decode(Framing.self, from: Data(contentsOf: directory.appendingPathComponent("framing.json")))
        framing = f
        let alternatives = f.added.keys.sorted { $0.utf8.count > $1.utf8.count }.map {
            NSRegularExpression.escapedPattern(for: $0)
        }
        addedPattern = try NSRegularExpression(pattern: alternatives.joined(separator: "|"))
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        model = try MLModel(contentsOf: directory.appendingPathComponent("Router.mlmodelc"), configuration: config)
        let data = try Data(contentsOf: directory.appendingPathComponent("merges.bin"))
        guard data.count % 12 == 0, f.bytes.count == 256 else { throw ProbeFailure.invalidAssets }
        data.withUnsafeBytes { raw in
            for offset in stride(from: 0, to: raw.count, by: 12) {
                func word(_ n: Int) -> UInt32 { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset+n, as: UInt32.self)) }
                merges[UInt64(word(0)) << 32 | UInt64(word(4))] = (offset/12, Int(word(8)))
            }
        }
    }

    private func bpe(_ piece: String) -> [Int] {
        var ids = piece.unicodeScalars.flatMap { scalar -> [Int] in
            if let id = framing.scalars[String(scalar.value)] { return [id] }
            return String(scalar).utf8.map { framing.bytes[Int($0)] }
        }
        guard ids.count > 1 else { return ids }
        var next = (1...ids.count).map { $0 }
        var previous = ids.indices.map { $0 - 1 }
        typealias Entry = (rank: Int, left: Int)
        var heap: [Entry] = []
        func pair(_ left: Int) -> (rank: Int, token: Int)? {
            guard left >= 0, ids[left] >= 0, next[left] < ids.count else { return nil }
            return merges[UInt64(ids[left]) << 32 | UInt64(ids[next[left]])]
        }
        func enqueue(_ left: Int) {
            guard let merge = pair(left) else { return }
            heap.append((merge.rank, left))
            var i = heap.count - 1
            while i > 0 {
                let parent = (i - 1) / 2
                guard heap[i] < heap[parent] else { break }
                heap.swapAt(i, parent)
                i = parent
            }
        }
        for i in ids.indices { enqueue(i) }
        while let first = heap.first {
            heap.swapAt(0, heap.count - 1)
            heap.removeLast()
            var i = 0
            while 2 * i + 1 < heap.count {
                var child = 2 * i + 1
                if child + 1 < heap.count && heap[child + 1] < heap[child] { child += 1 }
                guard heap[child] < heap[i] else { break }
                heap.swapAt(i, child)
                i = child
            }
            let left = first.left
            guard let merge = pair(left), merge.rank == first.rank else { continue }
            let right = next[left]
            ids[left] = merge.token
            ids[right] = -1
            next[left] = next[right]
            if next[left] < ids.count { previous[next[left]] = left }
            enqueue(previous[left])
            enqueue(left)
        }
        return ids.filter { $0 >= 0 }
    }

    private func ordinary(_ text: String) -> [Int] {
        guard !text.isEmpty else { return [] }
        var normalized = text.replacingOccurrences(of: " ", with: "▁")
        if !normalized.hasPrefix("▁") { normalized = "▁" + normalized }
        var result: [Int] = [], piece = ""
        for scalar in normalized.unicodeScalars {
            if scalar == "▁", !piece.isEmpty { result += bpe(piece); piece = "" }
            piece.unicodeScalars.append(scalar)
        }
        return result + bpe(piece)
    }

    func tokens(_ text: String) throws -> [Int] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let quoted = String(decoding: try encoder.encode(text), as: UTF8.self)
        let state = (framing.prefix + quoted.dropFirst().dropLast() + framing.suffix)
            .replacingOccurrences(of: "<mask>", with: " ")
        let source = state as NSString
        var cursor = 0, ids = framing.header
        for m in addedPattern.matches(in: state, range: NSRange(location: 0, length: source.length)) {
            let token = source.substring(with: m.range)
            var before = source.substring(with: NSRange(location: cursor, length: m.range.location-cursor))
            if framing.stripLeft.contains(token) {
                while before.last?.isWhitespace == true { before.removeLast() }
            }
            ids += ordinary(before)
            guard let id = framing.added[token] else { throw ProbeFailure.invalidAssets }
            ids.append(id)
            cursor = NSMaxRange(m.range)
        }
        ids += ordinary(source.substring(from: cursor))
        ids.append(framing.end)
        guard ids.count <= framing.capacity else { throw DecisionRouterError.inputTooLong }
        return ids
    }

    func scores(_ ids: [Int]) throws -> [Double] {
        let shape: [NSNumber] = [1, NSNumber(value: framing.capacity)]
        let input = try MLMultiArray(shape: shape, dataType: .int32)
        let mask = try MLMultiArray(shape: shape, dataType: .int32)
        for i in 0..<framing.capacity {
            input[i] = NSNumber(value: i < ids.count ? ids[i] : framing.pad)
            mask[i] = NSNumber(value: i < ids.count ? 1 : 0)
        }
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["ids": input, "mask": mask]))
        guard let values = output.featureValue(for: "scores")?.multiArrayValue, values.count == 2 else { throw ProbeFailure.invalidAssets }
        return [values[0].doubleValue, values[1].doubleValue]
    }
}

actor SimulatorRouter: DecisionRouter {
    nonisolated let artifactID = "laya-coreml.cpu.256.v1"
    nonisolated let routingKind = RoutingKind.learned
    static var directory: URL { URL.documentsDirectory.appendingPathComponent("SimulatorRouter") }
    private var probe: SimulatorProbe?
    func prepare() throws {
        if probe == nil { probe = try SimulatorProbe(directory: Self.directory) }
    }
    func predict(_ context: RoutingContext) throws -> RouterPrediction {
        guard let probe else { throw ProbeFailure.missingAssets }
        let scores = try probe.scores(probe.tokens(context.request.input))
        let index = scores[1] > scores[0] ? 1 : 0
        let location: ExecutionLocation = index == 0 ? .local : .cloud
        return .init(requestID: context.request.id, artifactID: artifactID,
                     providerID: context.candidates.first { $0.capabilities.location == location }?.id,
                     rawScore: scores[index])
    }
}
