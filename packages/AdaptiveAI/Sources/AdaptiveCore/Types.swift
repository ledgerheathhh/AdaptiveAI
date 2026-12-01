import Foundation

public enum PrivacyPolicy: String, Codable, Sendable, CaseIterable {
    case localOnly = "local_only", cloudAllowed = "cloud_allowed"
}
public enum ExecutionMode: String, Codable, Sendable, CaseIterable {
    case auto, forceLocal = "force_local", forceCloud = "force_cloud"
}
public enum ExecutionLocation: String, Codable, Sendable { case local, cloud }

public struct AIRequest: Sendable {
    public let id: UUID
    public let input: String
    public let privacy: PrivacyPolicy
    public let mode: ExecutionMode
    public let deadlineMilliseconds: Int
    public let maxOutputTokens: Int
    public let schemaVersion = "action-items.v1"
    public let promptVersion = "extraction.v1"
    public init(id: UUID = UUID(), input: String, privacy: PrivacyPolicy = .localOnly,
                mode: ExecutionMode = .auto, deadlineMilliseconds: Int = 30_000, maxOutputTokens: Int = 1024) {
        self.id = id; self.input = input; self.privacy = privacy; self.mode = mode
        self.deadlineMilliseconds = deadlineMilliseconds; self.maxOutputTokens = maxOutputTokens
    }
}

// Strict wire decoding: null is allowed; omitted fields and unknown keys are not.
private struct FieldKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
private func requireFields(_ decoder: any Decoder, _ names: Set<String>) throws {
    let keys = try decoder.container(keyedBy: FieldKey.self).allKeys.map(\.stringValue)
    guard Set(keys) == names else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unexpected or missing fields"))
    }
}

public struct ActionItem: Codable, Sendable, Equatable {
    public let action: String
    public let owner: String?
    public let dueText: String?
    public let evidence: String
    enum CodingKeys: String, CodingKey { case action, owner, dueText = "due_text", evidence }
    public init(action: String, owner: String?, dueText: String?, evidence: String) {
        self.action = action; self.owner = owner; self.dueText = dueText; self.evidence = evidence
    }
    public init(from decoder: any Decoder) throws {
        try requireFields(decoder, ["action", "owner", "due_text", "evidence"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = try c.decode(String.self, forKey: .action)
        owner = try c.decodeIfPresent(String.self, forKey: .owner)
        dueText = try c.decodeIfPresent(String.self, forKey: .dueText)
        evidence = try c.decode(String.self, forKey: .evidence)
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(action, forKey: .action); try c.encode(owner, forKey: .owner)
        try c.encode(dueText, forKey: .dueText); try c.encode(evidence, forKey: .evidence)
    }
}
public struct Extraction: Codable, Sendable, Equatable {
    public let items: [ActionItem]
    public let needsReview: Bool
    enum CodingKeys: String, CodingKey { case items, needsReview = "needs_review" }
    public init(items: [ActionItem], needsReview: Bool = false) { self.items = items; self.needsReview = needsReview }
    public init(from decoder: any Decoder) throws {
        try requireFields(decoder, ["items", "needs_review"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([ActionItem].self, forKey: .items)
        needsReview = try c.decode(Bool.self, forKey: .needsReview)
    }
}

public struct ProviderCapabilities: Sendable {
    public let location: ExecutionLocation
    // Character safety limit, NOT a tokenizer or model context claim. Calibrate for each real adapter.
    public let maxInputCharacters: Int
    public init(location: ExecutionLocation, maxInputCharacters: Int) {
        self.location = location; self.maxInputCharacters = maxInputCharacters
    }
}
public enum ProviderAvailability: Sendable { case available, unavailable }
public struct Usage: Codable, Sendable {
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let cloudCost: Double?
    public let source: String
    public init(inputTokens: Int? = nil, outputTokens: Int? = nil, cloudCost: Double? = nil, source: String = "unknown") {
        self.inputTokens = inputTokens; self.outputTokens = outputTokens; self.cloudCost = cloudCost; self.source = source
    }
}
public struct ProviderOutput: Sendable {
    public let json: String
    public let usage: Usage
    public init(json: String, usage: Usage = Usage()) { self.json = json; self.usage = usage }
}
public protocol AIProvider: Sendable {
    var id: String { get }
    var capabilities: ProviderCapabilities { get }
    func availability() async -> ProviderAvailability
    func prepare() async throws
    func generate(_ request: AIRequest) async throws -> ProviderOutput
    func cancel(requestID: UUID) async
}
public extension AIProvider {
    func prepare() async throws {}
    func cancel(requestID: UUID) async {}
}

public struct RuntimeEnvironment: Sendable {
    public var networkAvailable: Bool
    public var localResourcesAllowed: Bool
    // Admission signal only. A real gateway must reserve money atomically before sending upstream.
    public var cloudBudgetAvailable: Bool
    public init(networkAvailable: Bool = true, localResourcesAllowed: Bool = true, cloudBudgetAvailable: Bool = true) {
        self.networkAvailable = networkAvailable; self.localResourcesAllowed = localResourcesAllowed
        self.cloudBudgetAvailable = cloudBudgetAvailable
    }
}
public enum ReasonCode: String, Codable, Sendable {
    case privacyLocalOnly = "privacy_local_only", localUnavailable = "local_unavailable"
    case cloudUnavailable = "cloud_unavailable", contextExceeded = "context_exceeded"
    case networkUnavailable = "network_unavailable", resourceBlocked = "resource_blocked"
    case budgetExceeded = "budget_exceeded", modeExcluded = "mode_excluded"
    case prefersLocal = "task_bucket_prefers_local", prefersCloud = "task_bucket_prefers_cloud"
    case forcedMode = "forced_mode", verificationFailed = "verification_failed"
    case providerFailed = "provider_failed", policyConflict = "policy_conflict"
    case noFeasibleProvider = "no_feasible_provider", deadlineExceeded = "deadline_exceeded"
    case modelSelected = "model_selected", routerFailed = "router_failed", routerAbstained = "router_abstained"
    case routerInputTooLong = "router_input_too_long"
    case invalidPrediction = "invalid_prediction", onlyCandidate = "only_candidate"
    case cancelled, busy, invalidRequest = "invalid_request"
}
public enum RunStatus: String, Codable, Sendable { case completed, needsReview = "needs_review", failed, unavailable, cancelled, timedOut = "timed_out" }
public enum RunPhase: String, Codable, Sendable { case checking, routing, routerStarted, routerFinished, routerCancelled, routerTimedOut, preparing, generating, verifying, escalating, finished }
public enum RoutingKind: String, Codable, Sendable {
    case rule, learned, simulated, fallback, forced, policyOnly = "policy_only"
}
public struct RoutingDecision: Codable, Sendable {
    public let selectedProvider: String?
    public let candidates: [String]
    public let exclusions: [String: [ReasonCode]]
    public let reason: ReasonCode
    public let policyVersion: String
    // Optional so traces exported before asynchronous routing remain decodable.
    public let routingKind: RoutingKind?
    public let routerArtifactID: String?
    public let routingMilliseconds: Double?
    public init(selectedProvider: String?, candidates: [String], exclusions: [String: [ReasonCode]], reason: ReasonCode,
                routingKind: RoutingKind = .policyOnly, routerArtifactID: String? = nil,
                routingMilliseconds: Double? = nil, policyVersion: String = "rules.uncalibrated.v0") {
        self.selectedProvider = selectedProvider; self.candidates = candidates; self.exclusions = exclusions
        self.reason = reason; self.policyVersion = policyVersion
        self.routingKind = routingKind; self.routerArtifactID = routerArtifactID; self.routingMilliseconds = routingMilliseconds
    }
}
public struct AttemptTrace: Codable, Sendable {
    public let id: UUID
    public let providerID: String
    public let location: ExecutionLocation
    public var durationMilliseconds: Double
    public var outcome: String
    public var usage: Usage
    public init(providerID: String, location: ExecutionLocation) {
        self.id = UUID(); self.providerID = providerID; self.location = location
        self.durationMilliseconds = 0; self.outcome = "in_progress"; self.usage = Usage()
    }
}
public struct PhaseEvent: Codable, Sendable {
    public let phase: RunPhase
    public let elapsedMilliseconds: Double
    public init(phase: RunPhase, elapsedMilliseconds: Double) { self.phase = phase; self.elapsedMilliseconds = elapsedMilliseconds }
}
// Safe for default trace export: no request text, generated output, or upstream error descriptions.
public struct RunTrace: Codable, Sendable {
    public let requestID: UUID
    public let schemaVersion: String
    public let promptVersion: String
    public let status: RunStatus
    public let reason: ReasonCode?
    public let decisions: [RoutingDecision]
    public let attempts: [AttemptTrace]
    public let events: [PhaseEvent]
    public let durationMilliseconds: Double
    public let executionKind: String
    public init(request: AIRequest, status: RunStatus, reason: ReasonCode?, decisions: [RoutingDecision],
                attempts: [AttemptTrace], events: [PhaseEvent], durationMilliseconds: Double, executionKind: String) {
        self.requestID = request.id; self.schemaVersion = request.schemaVersion; self.promptVersion = request.promptVersion
        self.status = status; self.reason = reason; self.decisions = decisions; self.attempts = attempts
        self.events = events; self.durationMilliseconds = durationMilliseconds; self.executionKind = executionKind
    }
}
public struct AIResult: Sendable {
    public let extraction: Extraction?
    public let trace: RunTrace
    public init(extraction: Extraction?, trace: RunTrace) { self.extraction = extraction; self.trace = trace }
}
