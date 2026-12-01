import AdaptiveCore

public enum PolicyGuard {
    public static func exclusions(request: AIRequest, capabilities: ProviderCapabilities,
                                  available: Bool, environment: RuntimeEnvironment, cloudPermitted: Bool) -> [ReasonCode] {
        var reasons: [ReasonCode] = []
        let local = capabilities.location == .local
        if !available { reasons.append(local ? .localUnavailable : .cloudUnavailable) }
        if request.input.count > capabilities.maxInputCharacters { reasons.append(.contextExceeded) }
        if local {
            if !environment.localResourcesAllowed { reasons.append(.resourceBlocked) }
            if request.mode == .forceCloud { reasons.append(.modeExcluded) }
        } else {
            if request.privacy == .localOnly || !cloudPermitted { reasons.append(.privacyLocalOnly) }
            if !environment.networkAvailable { reasons.append(.networkUnavailable) }
            if !environment.cloudBudgetAvailable { reasons.append(.budgetExceeded) }
            if request.mode == .forceLocal { reasons.append(.modeExcluded) }
        }
        return reasons
    }
}

public struct RuleRouter: DecisionRouter {
    public let artifactID = "rules.uncalibrated.v0"
    public let routingKind = RoutingKind.rule
    public let localPreferredCharacterLimit: Int
    public init(localPreferredCharacterLimit: Int = 800) { self.localPreferredCharacterLimit = localPreferredCharacterLimit }

    private func preferredLocation(_ request: AIRequest) -> ExecutionLocation {
        request.mode == .auto && request.input.count > localPreferredCharacterLimit ? .cloud : .local
    }

    public func select(_ candidates: [any AIProvider], request: AIRequest) -> (any AIProvider)? {
        candidates.first { $0.capabilities.location == preferredLocation(request) } ?? candidates.first
    }

    public func predict(_ context: RoutingContext) async throws -> RouterPrediction {
        let selected = context.candidates.first { $0.capabilities.location == preferredLocation(context.request) }
        return RouterPrediction(requestID: context.request.id, artifactID: artifactID,
                                providerID: (selected ?? context.candidates.first)?.id)
    }
}
