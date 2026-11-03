@_exported import AdaptiveCore
import AdaptiveRouting
import AdaptiveVerification
import Foundation

public actor AdaptiveRuntime {
    private struct ActiveRun {
        let token: UUID
        let request: AIRequest
        let started: ContinuousClock.Instant
        let deadline: ContinuousClock.Instant
        let continuation: CheckedContinuation<AIResult, Never>
        var cloudPermitted: Bool
        var decisions: [RoutingDecision] = []
        var attempts: [AttemptTrace] = []
        var events: [PhaseEvent] = []
        var attemptStarted: ContinuousClock.Instant?
        var provider: (any AIProvider)?
        var worker: Task<Void, Never>?
        var watchdog: Task<Void, Never>?
    }
    private let providers: [any AIProvider]
    private let router: RuleRouter
    private let executionKind: String
    private var environment: RuntimeEnvironment
    private var active: ActiveRun?
    private var executingTokens: Set<UUID> = []
    public var isStopping: Bool { active == nil && !executingTokens.isEmpty }

    public init(local: any AIProvider, cloud: any AIProvider, environment: RuntimeEnvironment = .init(),
                localPreferredCharacterLimit: Int = 800, executionKind: String = "unspecified") {
        precondition(local.capabilities.location == .local && cloud.capabilities.location == .cloud)
        precondition(local.id != cloud.id)
        self.providers = [local, cloud]; self.environment = environment; self.executionKind = executionKind
        self.router = RuleRouter(localPreferredCharacterLimit: localPreferredCharacterLimit)
    }

    public func updateEnvironment(_ environment: RuntimeEnvironment) { self.environment = environment }
    // A revocation is sticky for the current request. Granting consent requires a new AIRequest.
    public func revokeCloudPermission(requestID: UUID) {
        if active?.request.id == requestID { active?.cloudPermitted = false }
    }
    public func cancel(requestID: UUID) {
        if let run = active, run.request.id == requestID { finish(run.token, status: .cancelled, reason: .cancelled) }
    }
    private func cancel(token: UUID) { finish(token, status: .cancelled, reason: .cancelled) }

    public func run(_ request: AIRequest) async -> AIResult {
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: immediate(request, status: .cancelled, reason: .cancelled)); return
                }
                guard active == nil && executingTokens.isEmpty else {
                    continuation.resume(returning: immediate(request, status: .unavailable, reason: .busy)); return
                }
                guard !request.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      (1...120_000).contains(request.deadlineMilliseconds), request.maxOutputTokens > 0 else {
                    continuation.resume(returning: immediate(request, status: .failed, reason: .invalidRequest)); return
                }
                guard !(request.privacy == .localOnly && request.mode == .forceCloud) else {
                    continuation.resume(returning: immediate(request, status: .unavailable, reason: .policyConflict)); return
                }
                let start = ContinuousClock.now
                active = ActiveRun(token: token, request: request, started: start,
                                   deadline: start.advanced(by: .milliseconds(request.deadlineMilliseconds)),
                                   continuation: continuation, cloudPermitted: request.privacy == .cloudAllowed)
                executingTokens.insert(token)
                active?.worker = Task { await self.drive(token) }
                active?.watchdog = Task {
                    do { try await Task.sleep(for: .milliseconds(request.deadlineMilliseconds)) }
                    catch { return }
                    self.finish(token, status: .timedOut, reason: .deadlineExceeded)
                }
            }
        } onCancel: {
            Task { await self.cancel(token: token) }
        }
    }

    private func drive(_ token: UUID) async {
        defer { executingTokens.remove(token) }
        var escalation = false
        while isLive(token) {
            phase(token, .checking)
            guard let run = active else { return }
            var candidates: [any AIProvider] = []
            var exclusions: [String: [ReasonCode]] = [:]
            for provider in providers {
                if escalation && provider.capabilities.location != .cloud { continue }
                // Do not contact an excluded provider, even for availability checks.
                var reasons = PolicyGuard.exclusions(request: run.request, capabilities: provider.capabilities,
                    available: true, environment: environment, cloudPermitted: active?.cloudPermitted == true)
                if reasons.isEmpty {
                    let available = await provider.availability()
                    guard isLive(token), let current = active else { return }
                    reasons = PolicyGuard.exclusions(request: current.request, capabilities: provider.capabilities,
                        available: { if case .available = available { true } else { false } }(),
                        environment: environment, cloudPermitted: current.cloudPermitted)
                }
                if reasons.isEmpty { candidates.append(provider) } else { exclusions[provider.id] = reasons }
            }
            guard isLive(token), let current = active else { return }
            phase(token, .routing)
            let selected = router.select(candidates, request: current.request)
            let reason: ReasonCode = escalation ? .verificationFailed :
                current.request.mode != .auto ? .forcedMode :
                current.request.privacy == .localOnly ? .privacyLocalOnly :
                selected?.capabilities.location == .local ? .prefersLocal : .prefersCloud
            active?.decisions.append(RoutingDecision(selectedProvider: selected?.id, candidates: candidates.map(\.id),
                exclusions: exclusions, reason: selected == nil ? .noFeasibleProvider : reason))
            guard let provider = selected else {
                finish(token, status: escalation ? .failed : .unavailable, reason: .noFeasibleProvider); return
            }
            // This synchronous admission is repeated after prepare, so revocation during prepare is respected.
            guard admit(token, provider: provider) else { return }
            active?.attempts.append(AttemptTrace(providerID: provider.id, location: provider.capabilities.location))
            active?.attemptStarted = .now; active?.provider = provider
            phase(token, .preparing)
            do {
                try await provider.prepare()
                guard admit(token, provider: provider) else { return }
                phase(token, .generating)
                let output = try await provider.generate(current.request)
                guard isLive(token) else { return }
                if let index = active?.attempts.indices.last { active?.attempts[index].usage = output.usage }
                phase(token, .verifying)
                do {
                    let extraction = try ExtractionVerifier.verify(json: output.json, input: current.request.input)
                    guard isLive(token) else { return }
                    endAttempt(token, outcome: "verified")
                    finish(token, status: extraction.needsReview ? .needsReview : .completed, extraction: extraction); return
                } catch {
                    endAttempt(token, outcome: "invalid_output")
                }
            } catch {
                guard isLive(token) else { return }
                endAttempt(token, outcome: "provider_error")
                // Provider failures are not retried automatically in this initial implementation.
                finish(token, status: .failed, reason: .providerFailed); return
            }
            guard isLive(token) else { return }
            if provider.capabilities.location == .local && current.request.mode == .auto && !escalation {
                escalation = true; phase(token, .escalating)
            } else {
                finish(token, status: .failed, reason: .verificationFailed); return
            }
        }
    }

    private func admit(_ token: UUID, provider: any AIProvider) -> Bool {
        guard isLive(token), let run = active else { return false }
        let reasons = PolicyGuard.exclusions(request: run.request, capabilities: provider.capabilities,
            available: true, environment: environment, cloudPermitted: run.cloudPermitted)
        guard reasons.isEmpty else {
            active?.decisions.append(.init(selectedProvider: nil, candidates: [], exclusions: [provider.id: reasons], reason: .noFeasibleProvider))
            finish(token, status: .unavailable, reason: .noFeasibleProvider); return false
        }
        return true
    }
    private func isLive(_ token: UUID) -> Bool {
        guard let run = active, run.token == token else { return false }
        if ContinuousClock.now >= run.deadline { finish(token, status: .timedOut, reason: .deadlineExceeded); return false }
        return true
    }
    private func elapsed(_ start: ContinuousClock.Instant) -> Double {
        let c = start.duration(to: .now).components
        return Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15
    }
    private func phase(_ token: UUID, _ phase: RunPhase) {
        guard let run = active, run.token == token else { return }
        active?.events.append(PhaseEvent(phase: phase, elapsedMilliseconds: elapsed(run.started)))
    }
    private func endAttempt(_ token: UUID, outcome: String) {
        guard let run = active, run.token == token, let start = run.attemptStarted,
              let index = run.attempts.indices.last else { return }
        active?.attempts[index].durationMilliseconds = elapsed(start)
        active?.attempts[index].outcome = outcome
        active?.attemptStarted = nil; active?.provider = nil
    }
    private func finish(_ token: UUID, status: RunStatus, reason: ReasonCode? = nil, extraction: Extraction? = nil) {
        guard let run = active, run.token == token else { return }
        let provider = run.provider
        endAttempt(token, outcome: status.rawValue)
        phase(token, .finished)
        guard let final = active else { return }
        active = nil // Seal the terminal state before cancellation hooks or late provider completions.
        final.worker?.cancel(); final.watchdog?.cancel()
        if let provider { Task { await provider.cancel(requestID: run.request.id) } }
        let trace = RunTrace(request: run.request, status: status, reason: reason, decisions: final.decisions,
            attempts: final.attempts, events: final.events, durationMilliseconds: elapsed(run.started), executionKind: executionKind)
        final.continuation.resume(returning: AIResult(extraction: extraction, trace: trace))
    }
    private func immediate(_ request: AIRequest, status: RunStatus, reason: ReasonCode) -> AIResult {
        AIResult(extraction: nil, trace: RunTrace(request: request, status: status, reason: reason, decisions: [],
            attempts: [], events: [.init(phase: .finished, elapsedMilliseconds: 0)], durationMilliseconds: 0, executionKind: executionKind))
    }
}
