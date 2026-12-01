import AdaptiveCore
import Foundation

public struct RoutingCandidate: Sendable {
    public let id: String
    public let capabilities: ProviderCapabilities

    public init(id: String, capabilities: ProviderCapabilities) {
        self.id = id
        self.capabilities = capabilities
    }
}

public struct RoutingContext: Sendable {
    public let request: AIRequest
    public let candidates: [RoutingCandidate]
    public let environment: RuntimeEnvironment
    public let deadline: ContinuousClock.Instant

    public init(request: AIRequest, candidates: [RoutingCandidate], environment: RuntimeEnvironment,
                deadline: ContinuousClock.Instant) {
        self.request = request
        self.candidates = candidates
        self.environment = environment
        self.deadline = deadline
    }
}

public struct RouterPrediction: Sendable {
    public let requestID: UUID
    public let artifactID: String
    /// A nil selection denotes abstention.
    public let providerID: String?
    public let rawScore: Double?

    public init(requestID: UUID, artifactID: String, providerID: String?, rawScore: Double? = nil) {
        self.requestID = requestID
        self.artifactID = artifactID
        self.providerID = providerID
        self.rawScore = rawScore
    }
}

public enum DecisionRouterError: Error {
    case invalidPrediction, inputTooLong
}

public protocol DecisionRouter: Sendable {
    /// Stable, content-free identifier for the pinned artifact or rule version.
    var artifactID: String { get }
    var routingKind: RoutingKind { get }
    func prepare() async throws
    func predict(_ context: RoutingContext) async throws -> RouterPrediction
    func cancel(requestID: UUID) async
    func release(requestID: UUID) async
}

public extension DecisionRouter {
    func prepare() async throws {}
    func cancel(requestID: UUID) async {}
    func release(requestID: UUID) async {}
}
