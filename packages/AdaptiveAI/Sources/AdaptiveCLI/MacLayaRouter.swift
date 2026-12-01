#if os(macOS)
import AdaptiveRuntime
import Foundation

/// Development adapter for the repository's pinned, offline CPU checkpoint.
actor MacLayaRouter: DecisionRouter {
    nonisolated let artifactID = "laya-classic-multilingual.cpu.d2.v1"
    nonisolated let routingKind = RoutingKind.learned
    private var process: Process?
    private struct Input: Encodable {
        let requestID: UUID
        let text: String
        let remainingMS: Int
    }
    private struct Reply: Decodable {
        let requestID: UUID
        let artifactID: String
        let status: String
        let location: ExecutionLocation?
        let score: Double?
    }

    func predict(_ context: RoutingContext) async throws -> RouterPrediction {
        try Task.checkCancellation()
        let remaining = ContinuousClock.now.duration(to: context.deadline).components
        let milliseconds = Int(remaining.seconds * 1000 + remaining.attoseconds / 1_000_000_000_000_000)
        guard context.request.privacy == .cloudAllowed, context.request.mode == .auto, milliseconds > 0,
              context.candidates.map(\.capabilities.location) == [.local, .cloud] else {
            throw DecisionRouterError.invalidPrediction
        }
        let payload = try JSONEncoder().encode(Input(requestID: context.request.id, text: context.request.input,
                                                     remainingMS: milliseconds))
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("router")
        let child = Process()
        let input = Pipe(), output = Pipe()
        child.executableURL = directory.appendingPathComponent(".venv/bin/python")
        child.arguments = ["-I", "-u", directory.appendingPathComponent("mac_decision.py").path]
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        process = child
        defer { process = nil }

        let data = try await Task.detached {
            do {
                try input.fileHandleForWriting.write(contentsOf: payload)
                try input.fileHandleForWriting.close()
                let data = try output.fileHandleForReading.readToEnd() ?? Data()
                child.waitUntilExit()
                guard child.terminationStatus == 0 else { throw CocoaError(.executableRuntimeMismatch) }
                return data
            } catch {
                if child.isRunning { child.terminate() }
                child.waitUntilExit()
                throw error
            }
        }.value
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              reply.requestID == context.request.id, reply.artifactID == artifactID else {
            throw DecisionRouterError.invalidPrediction
        }
        if reply.status == "input_too_long" { throw DecisionRouterError.inputTooLong }
        guard reply.status == "predicted", let score = reply.score,
              let candidate = context.candidates.first(where: { $0.capabilities.location == reply.location }) else {
            throw DecisionRouterError.invalidPrediction
        }
        return RouterPrediction(requestID: reply.requestID, artifactID: reply.artifactID,
                                providerID: candidate.id, rawScore: score)
    }

    func cancel(requestID: UUID) {
        if let process, process.isRunning { process.terminate() }
    }
}
#endif
