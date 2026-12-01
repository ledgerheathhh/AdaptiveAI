import AdaptiveCore
import Foundation

// Fixed output, no inference and no network. Both local/cloud are simulated in memory.
public actor FakeProvider: AIProvider {
    public nonisolated let id: String
    public nonisolated let capabilities: ProviderCapabilities
    private let output: String
    private let delay: Duration
    private let available: Bool
    public private(set) var generateCount = 0
    public private(set) var cancelCount = 0
    public init(id: String, location: ExecutionLocation, output: String, delay: Duration = .milliseconds(250),
                available: Bool = true, maxInputCharacters: Int = 4096) {
        self.id = id; self.capabilities = .init(location: location, maxInputCharacters: maxInputCharacters)
        self.output = output; self.delay = delay; self.available = available
    }
    public func availability() async -> ProviderAvailability { available ? .available : .unavailable }
    public func generate(_ request: AIRequest) async throws -> ProviderOutput {
        generateCount += 1
        try await Task.sleep(for: delay)
        try Task.checkCancellation()
        return ProviderOutput(json: output, usage: Usage(source: "simulated_unknown"))
    }
    public func cancel(requestID: UUID) async { cancelCount += 1 }
}

public enum DemoFixtures {
    public static let input = "小王，你下周三前把接口文档提交一下。"
    public static let output = #"{"items":[{"action":"提交接口文档","owner":"小王","due_text":"下周三前","evidence":"小王，你下周三前把接口文档提交一下。"}],"needs_review":false}"#
    public static func runtime(invalidLocal: Bool = false, environment: RuntimeEnvironment = .init(),
                               router: (any DecisionRouter)? = nil) -> AdaptiveRuntime {
        AdaptiveRuntime(local: FakeProvider(id: "fake-local", location: .local, output: invalidLocal ? "invalid JSON" : output),
                        cloud: FakeProvider(id: "fake-cloud", location: .cloud, output: output),
                        environment: environment, executionKind: "fake", router: router)
    }
}
