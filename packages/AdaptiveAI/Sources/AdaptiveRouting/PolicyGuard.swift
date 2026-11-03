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

public struct RuleRouter: Sendable {
    public let localPreferredCharacterLimit: Int
    public init(localPreferredCharacterLimit: Int = 800) { self.localPreferredCharacterLimit = localPreferredCharacterLimit }
    public func select(_ candidates: [any AIProvider], request: AIRequest) -> (any AIProvider)? {
        if request.mode == .auto && request.input.count > localPreferredCharacterLimit {
            return candidates.first { $0.capabilities.location == .cloud } ?? candidates.first
        }
        return candidates.first { $0.capabilities.location == .local } ?? candidates.first
    }
}
