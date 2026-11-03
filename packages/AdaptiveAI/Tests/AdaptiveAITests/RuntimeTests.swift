import AdaptiveRuntime
import AdaptiveVerification
import Foundation
import Testing

private actor ControlledProvider: AIProvider {
    enum Stage: Sendable { case availability, prepare, generate }
    nonisolated let id: String
    nonisolated let capabilities: ProviderCapabilities
    let stage: Stage
    let output: String
    private var entered = false
    private var released = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var availabilityCount = 0
    private(set) var generateCount = 0
    init(id: String, location: ExecutionLocation, stage: Stage = .generate, output: String = DemoFixtures.output) {
        self.id = id; capabilities = .init(location: location, maxInputCharacters: 4096)
        self.stage = stage; self.output = output
    }
    func availability() async -> ProviderAvailability {
        availabilityCount += 1
        if stage == .availability { await checkpoint() }
        return .available
    }
    func prepare() async throws { if stage == .prepare { await checkpoint() } }
    func generate(_ request: AIRequest) async throws -> ProviderOutput {
        generateCount += 1
        if stage == .generate { await checkpoint() }
        return ProviderOutput(json: output)
    }
    private func checkpoint() async {
        entered = true
        let waiters = entryWaiters; entryWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        if !released { await withCheckedContinuation { releaseWaiters.append($0) } }
    }
    func waitUntilEntered() async {
        if !entered { await withCheckedContinuation { entryWaiters.append($0) } }
    }
    func release() {
        released = true
        let waiters = releaseWaiters; releaseWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
}

private func fake(_ location: ExecutionLocation, output: String = DemoFixtures.output,
                  available: Bool = true, capacity: Int = 4096) -> FakeProvider {
    FakeProvider(id: "fake-\(location.rawValue)", location: location, output: output, delay: .zero,
                 available: available, maxInputCharacters: capacity)
}

@Test func manualCloudCannotBypassPrivacy() async {
    let cloud = fake(.cloud)
    let runtime = AdaptiveRuntime(local: fake(.local), cloud: cloud)
    let result = await runtime.run(.init(input: DemoFixtures.input, mode: .forceCloud))
    #expect(result.trace.reason == .policyConflict)
    #expect(result.trace.attempts.isEmpty)
    #expect(await cloud.generateCount == 0)
}

@Test func localOnlyBlocksCloudBeforeAvailability() async {
    let cloud = ControlledProvider(id: "cloud", location: .cloud, stage: .availability)
    let runtime = AdaptiveRuntime(local: fake(.local, available: false), cloud: cloud)
    let result = await runtime.run(.init(input: DemoFixtures.input))
    #expect(result.trace.status == .unavailable)
    #expect(await cloud.availabilityCount == 0)
    #expect(await cloud.generateCount == 0)
    #expect(result.trace.decisions.first?.exclusions["cloud"] == [.privacyLocalOnly])
}

@Test(arguments: ["capacity", "resources", "offline", "budget"])
func hardConstraintsAreEnforced(condition: String) async {
    let local = fake(.local, capacity: condition == "capacity" ? 1 : 4096)
    let cloud = fake(.cloud)
    let environment = RuntimeEnvironment(networkAvailable: condition != "offline", localResourcesAllowed: condition != "resources",
                                         cloudBudgetAvailable: condition != "budget")
    let runtime = AdaptiveRuntime(local: local, cloud: cloud, environment: environment)
    let result = await runtime.run(.init(input: DemoFixtures.input, privacy: .cloudAllowed,
                                        mode: condition == "offline" || condition == "budget" ? .forceCloud : .forceLocal))
    #expect(result.trace.status == .unavailable)
    #expect(await local.generateCount == 0)
    #expect(await cloud.generateCount == 0)
}

@Test func invalidLocalEscalatesOnce() async {
    let local = fake(.local, output: "invalid")
    let cloud = fake(.cloud)
    let result = await AdaptiveRuntime(local: local, cloud: cloud).run(.init(input: DemoFixtures.input, privacy: .cloudAllowed))
    #expect(result.trace.status == .completed)
    #expect(result.trace.attempts.map(\.location) == [.local, .cloud])
    #expect(result.trace.attempts.map(\.outcome) == ["invalid_output", "verified"])
    #expect(result.trace.events.filter { $0.phase == .finished }.count == 1)
    #expect(await local.generateCount == 1)
    #expect(await cloud.generateCount == 1)
    #expect(result.trace.attempts.allSatisfy { $0.usage.cloudCost == nil })
}

@Test(arguments: [PrivacyPolicy.localOnly, .cloudAllowed])
func forceLocalNeverEscalates(privacy: PrivacyPolicy) async {
    let cloud = fake(.cloud)
    let result = await AdaptiveRuntime(local: fake(.local, output: "invalid"), cloud: cloud)
        .run(.init(input: DemoFixtures.input, privacy: privacy, mode: .forceLocal))
    #expect(result.trace.status == .failed)
    #expect(result.trace.attempts.count == 1)
    #expect(await cloud.generateCount == 0)
}

@Test func twoInvalidOutputsTerminate() async {
    let result = await AdaptiveRuntime(local: fake(.local, output: "invalid"), cloud: fake(.cloud, output: "invalid"))
        .run(.init(input: DemoFixtures.input, privacy: .cloudAllowed))
    #expect(result.trace.status == .failed)
    #expect(result.trace.reason == .verificationFailed)
    #expect(result.trace.attempts.count == 2)
}

@Test func revocationDuringPreparePreventsUpload() async {
    let cloud = ControlledProvider(id: "cloud", location: .cloud, stage: .prepare)
    let runtime = AdaptiveRuntime(local: fake(.local), cloud: cloud)
    let request = AIRequest(input: DemoFixtures.input, privacy: .cloudAllowed, mode: .forceCloud)
    let task = Task { await runtime.run(request) }
    await cloud.waitUntilEntered()
    await runtime.revokeCloudPermission(requestID: request.id)
    await cloud.release()
    let result = await task.value
    #expect(result.trace.status == .unavailable)
    #expect(await cloud.generateCount == 0)
}

@Test func cancellationDiscardsLateOutputAndDoesNotUpgrade() async {
    let local = ControlledProvider(id: "local", location: .local, output: "invalid")
    let cloud = fake(.cloud)
    let runtime = AdaptiveRuntime(local: local, cloud: cloud)
    let task = Task { await runtime.run(.init(input: DemoFixtures.input, privacy: .cloudAllowed)) }
    await local.waitUntilEntered()
    task.cancel()
    let result = await task.value // Must return while the cancellation-ignoring provider is still held.
    #expect(result.trace.status == .cancelled)
    #expect(await runtime.isStopping)
    let busy = await runtime.run(.init(input: DemoFixtures.input))
    #expect(busy.trace.reason == .busy) // Never overlap an uncooperative previous model worker.
    await local.release()
    #expect(await cloud.generateCount == 0)
    #expect(result.trace.events.last?.phase == .finished)
    #expect(result.trace.attempts.count == 1)
}

@Test func timeoutSealsTerminalStateWithoutWaitingForProvider() async {
    let local = ControlledProvider(id: "local", location: .local)
    let runtime = AdaptiveRuntime(local: local, cloud: fake(.cloud))
    let task = Task { await runtime.run(.init(input: DemoFixtures.input, deadlineMilliseconds: 50)) }
    await local.waitUntilEntered()
    let result = await task.value
    #expect(result.trace.status == .timedOut)
    #expect(result.extraction == nil)
    #expect(result.trace.attempts.first?.outcome == "timed_out")
    await local.release()
}

@Test func upgradeUsesOriginalDeadline() async {
    let local = ControlledProvider(id: "local", location: .local, output: "invalid")
    let cloud = ControlledProvider(id: "cloud", location: .cloud)
    let runtime = AdaptiveRuntime(local: local, cloud: cloud)
    let task = Task { await runtime.run(.init(input: DemoFixtures.input, privacy: .cloudAllowed, deadlineMilliseconds: 400)) }
    await local.waitUntilEntered()
    try? await Task.sleep(for: .milliseconds(200))
    await local.release()
    await cloud.waitUntilEntered()
    let result = await task.value
    #expect(result.trace.status == .timedOut)
    #expect(result.trace.attempts.count == 2)
    // Structural accounting proves the second attempt consumed the remaining request budget.
    let localDuration = result.trace.attempts[0].durationMilliseconds
    let cloudDuration = result.trace.attempts[1].durationMilliseconds
    #expect(localDuration >= 190)
    #expect(cloudDuration < 350)
    #expect(result.trace.durationMilliseconds >= localDuration + cloudDuration)
    await cloud.release()
}

@Test func defaultTraceDoesNotIncludeContent() async throws {
    let result = await DemoFixtures.runtime().run(.init(input: DemoFixtures.input))
    let json = String(decoding: try JSONEncoder().encode(result.trace), as: UTF8.self)
    #expect(!json.contains("小王"))
    #expect(!json.contains("提交接口文档"))
    #expect(!json.contains("evidence"))
}

@Test func strictContractAndEvidenceValidation() throws {
    let output = try ExtractionVerifier.verify(json: DemoFixtures.output, input: DemoFixtures.input)
    #expect(output.items.first?.owner == "小王")
    let invalid = [
        #"{"items":[],"needs_review":false,"extra":true}"#,
        #"{"items":[{"action":"a","evidence":"a"}],"needs_review":false}"#,
        #"{"items":[],"needs_review":"false"}"#,
        DemoFixtures.output.replacingOccurrences(of: "小王", with: "小李")
    ]
    for json in invalid {
        #expect(throws: (any Error).self) { try ExtractionVerifier.verify(json: json, input: DemoFixtures.input) }
    }
    let nulls = Extraction(items: [.init(action: "审阅", owner: nil, dueText: nil, evidence: "请审阅。")])
    let encoded = try JSONEncoder().encode(nulls)
    #expect(String(decoding: encoded, as: UTF8.self).contains("null"))
    #expect(try JSONDecoder().decode(Extraction.self, from: encoded) == nulls)
}
