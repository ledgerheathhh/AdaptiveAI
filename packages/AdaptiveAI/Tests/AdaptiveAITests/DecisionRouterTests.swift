import AdaptiveRuntime
import Foundation
import Testing

private actor FakeDecisionModel: DecisionRouter {
    enum Stage { case prepare, predict, release }
    enum Reply: CaseIterable { case local, cloud, abstain, invalidID, staleRequest, staleArtifact, nan, failure, capacity }
    nonisolated let artifactID = "fixture.v1"
    nonisolated let routingKind = RoutingKind.simulated
    let hold: Stage?
    let reply: Reply
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var prepared = 0, predicted = 0, cancelled = 0, released = 0

    init(_ reply: Reply = .cloud, hold: Stage? = nil) {
        self.reply = reply
        self.hold = hold
    }
    func waitForGate() async throws {
        let limit = ContinuousClock.now.advanced(by: .seconds(3))
        while gate == nil {
            if ContinuousClock.now >= limit { throw TestFailure.gateNotReached }
            try await Task.sleep(for: .milliseconds(1))
        }
    }
    func resume() { gate?.resume(); gate = nil }
    func prepare() async {
        prepared += 1
        if hold == .prepare { await withCheckedContinuation { gate = $0 } }
    }
    func predict(_ context: RoutingContext) async throws -> RouterPrediction {
        predicted += 1
        if hold == .predict { await withCheckedContinuation { gate = $0 } }
        if reply == .failure { throw TestFailure.modelError }
        if reply == .capacity { throw DecisionRouterError.inputTooLong }
        let selected: String? = switch reply {
        case .local: "local"
        case .abstain: nil
        case .invalidID: "unknown"
        default: "cloud"
        }
        return RouterPrediction(requestID: reply == .staleRequest ? UUID() : context.request.id,
                                artifactID: reply == .staleArtifact ? "old" : artifactID,
                                providerID: selected, rawScore: reply == .nan ? .nan : 0.6)
    }
    func cancel(requestID: UUID) { cancelled += 1 }
    func release(requestID: UUID) async {
        released += 1
        if hold == .release { await withCheckedContinuation { gate = $0 } }
    }
}

private enum TestFailure: Error { case gateNotReached, modelError }
private func provider(_ location: ExecutionLocation, valid: Bool = true) -> FakeProvider {
    FakeProvider(id: location.rawValue, location: location, output: valid ? DemoFixtures.output : "invalid", delay: .zero)
}
private let allowedRequest = AIRequest(input: DemoFixtures.input, privacy: .cloudAllowed)

@Test(arguments: [FakeDecisionModel.Reply.invalidID, .staleRequest, .staleArtifact, .nan])
private func malformedDecisionNeverStartsProvider(reply: FakeDecisionModel.Reply) async {
    let router = FakeDecisionModel(reply)
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: provider(.cloud), router: router)
    let result = await runtime.run(allowedRequest)
    #expect(result.trace.reason == .invalidPrediction)
    #expect(result.trace.attempts.isEmpty)
    #expect(await router.released == 1)
}

@Test(arguments: [FakeDecisionModel.Reply.abstain, .failure, .capacity])
private func fallbackHasDistinctReason(reply: FakeDecisionModel.Reply) async {
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: provider(.cloud), router: FakeDecisionModel(reply))
    let result = await runtime.run(allowedRequest)
    let decision = result.trace.decisions.first
    #expect(result.trace.attempts.map(\.location) == [.cloud])
    #expect(decision?.routingKind == .fallback)
    #expect(decision?.reason == (reply == .abstain ? .routerAbstained : reply == .capacity ? .routerInputTooLong : .routerFailed))
    #expect(decision?.routerArtifactID == "fixture.v1")
    #expect(decision?.routingMilliseconds != nil)
}

@Test private func forcedPrivacyAndSingleCandidateSkipRouter() async {
    let router = FakeDecisionModel()
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: provider(.cloud), router: router)
    for mode in [ExecutionMode.forceLocal, .forceCloud] {
        let result = await runtime.run(.init(input: DemoFixtures.input, privacy: .cloudAllowed, mode: mode))
        #expect(result.trace.decisions.first?.routingKind == .forced)
    }
    let privateResult = await runtime.run(.init(input: DemoFixtures.input))
    #expect(privateResult.trace.decisions.first?.routingKind == .policyOnly)
    await runtime.updateEnvironment(.init(networkAvailable: false))
    let offline = await runtime.run(allowedRequest)
    #expect(offline.trace.attempts.map(\.location) == [.local])
    #expect(await router.prepared == 0)
    #expect(await router.predicted == 0)
}

@Test private func modelSelectionEscalatesOnlyOnce() async {
    let router = FakeDecisionModel(.local)
    let runtime = AdaptiveRuntime(local: provider(.local, valid: false), cloud: provider(.cloud), router: router)
    let result = await runtime.run(allowedRequest)
    #expect(result.trace.decisions.map(\.routingKind) == [.simulated, .policyOnly])
    #expect(result.trace.attempts.map(\.location) == [.local, .cloud])
    #expect(await router.predicted == 1)
}

@Test(arguments: [FakeDecisionModel.Stage.prepare, .predict])
private func revokedDecisionDoesNotStartProvider(stage: FakeDecisionModel.Stage) async throws {
    let router = FakeDecisionModel(hold: stage)
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: provider(.cloud), router: router)
    let task = Task { await runtime.run(allowedRequest) }
    try await router.waitForGate()
    await runtime.revokeCloudPermission(requestID: allowedRequest.id)
    await router.resume()
    let result = await task.value
    #expect(result.trace.reason == .noFeasibleProvider)
    #expect(result.trace.attempts.isEmpty)
    #expect(result.trace.decisions.last?.exclusions["cloud"] == [.privacyLocalOnly])
    #expect(await router.predicted == (stage == .prepare ? 0 : 1))
}

@Test private func blockedBudgetDisallowsFallback() async throws {
    let router = FakeDecisionModel(.failure, hold: .predict)
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: provider(.cloud), router: router)
    let task = Task { await runtime.run(allowedRequest) }
    try await router.waitForGate()
    await runtime.updateEnvironment(.init(cloudBudgetAvailable: false))
    await router.resume()
    let result = await task.value
    #expect(result.trace.attempts.isEmpty)
    #expect(result.trace.decisions.last?.exclusions["cloud"] == [.budgetExceeded])
}

@Test(arguments: [FakeDecisionModel.Stage.prepare, .predict, .release])
private func lateDecisionCannotOverlapNextRun(stage: FakeDecisionModel.Stage) async throws {
    let router = FakeDecisionModel(hold: stage)
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: provider(.cloud), router: router)
    let task = Task { await runtime.run(allowedRequest) }
    try await router.waitForGate()
    task.cancel()
    let cancelled = await task.value
    #expect(cancelled.trace.status == .cancelled)
    #expect(cancelled.trace.events.contains { $0.phase == .routerCancelled })
    #expect(cancelled.trace.attempts.isEmpty)
    #expect(await runtime.run(allowedRequest).trace.reason == .busy)
    await router.resume()
    let limit = ContinuousClock.now.advanced(by: .seconds(3))
    while await runtime.isStopping && ContinuousClock.now < limit { await Task.yield() }
    #expect(await router.cancelled == (stage == .release ? 0 : 1))
    #expect(await router.released == 1)
    #expect(await runtime.run(.init(input: DemoFixtures.input)).trace.status == .completed)
}

@Test private func deadlineEndsBlockedPrediction() async throws {
    let router = FakeDecisionModel(hold: .predict)
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: provider(.cloud), router: router)
    let task = Task { await runtime.run(.init(input: DemoFixtures.input, privacy: .cloudAllowed, deadlineMilliseconds: 200)) }
    try await router.waitForGate()
    let result = await task.value
    #expect(result.trace.status == .timedOut)
    #expect(result.trace.attempts.isEmpty)
    #expect(result.trace.events.contains { $0.phase == .routerTimedOut })
    #expect(result.trace.decisions.first?.routerArtifactID == router.artifactID)
    #expect(await runtime.isStopping)
    await router.resume()
}

private actor DisappearingProvider: AIProvider {
    nonisolated let id = "cloud"
    nonisolated let capabilities = ProviderCapabilities(location: .cloud, maxInputCharacters: 4096)
    private var checks = 0
    func availability() -> ProviderAvailability {
        checks += 1
        return checks == 1 ? .available : .unavailable
    }
    func generate(_ request: AIRequest) async throws -> ProviderOutput { throw TestFailure.modelError }
}

@Test private func availabilityIsCheckedAgainAfterPrediction() async {
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: DisappearingProvider(), router: FakeDecisionModel())
    let result = await runtime.run(allowedRequest)
    #expect(result.trace.decisions.last?.exclusions["cloud"] == [.cloudUnavailable])
    #expect(result.trace.status == .unavailable)
    #expect(result.trace.attempts.isEmpty)
}

@Test private func rulesRemainConfigurableAndOldDecisionsDecode() async throws {
    let runtime = AdaptiveRuntime(local: provider(.local), cloud: provider(.cloud), localPreferredCharacterLimit: 1)
    let result = await runtime.run(allowedRequest)
    #expect(result.trace.decisions.first?.routingKind == .rule)
    #expect(result.trace.decisions.first?.policyVersion == "rules.uncalibrated.v0")
    #expect(result.trace.attempts.map(\.location) == [.cloud])
    let json = #"{"candidates":["local"],"exclusions":{},"reason":"privacy_local_only","policyVersion":"rules.uncalibrated.v0"}"#
    let historical = try JSONDecoder().decode(RoutingDecision.self, from: Data(json.utf8))
    #expect(historical.routingKind == nil)
}
