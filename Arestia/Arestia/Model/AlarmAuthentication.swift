import LocalAuthentication

/// What asking for the owner came to.
enum OwnerCheck: Equatable, Sendable {
    case confirmed
    /// Cancelled, or Face ID and the passcode did not match: nothing is sent, iOS has said why.
    case cancelled
    /// The iPhone has no passcode (or Face ID and the passcode cannot be used): the alarm cannot be turned off here.
    case unavailable
}

/// Turning the alarm off asks for the owner every time (design 423, decision 5): a fresh `LAContext` per ask, so no
/// earlier unlock of the iPhone or of this app counts; Face ID with the iPhone's passcode as the fallback
/// (`.deviceOwnerAuthentication`); over the app with the switcher cover kept out of the way (`SystemPrompt`).
nonisolated enum AlarmAuthentication {
    static func confirmOwner(reason: String) async -> OwnerCheck {
        let context = LAContext()
        // The default, said out loud: an unlock a moment ago never stands in for this one.
        context.touchIDAuthenticationAllowableReuseDuration = 0
        SystemPrompt.begin()
        defer { SystemPrompt.end() }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                ? .confirmed : .cancelled
        } catch let error as LAError {
            switch error.code {
            case .passcodeNotSet, .biometryNotAvailable, .notInteractive: return .unavailable
            default: return .cancelled
            }
        } catch {
            return .cancelled
        }
    }
}
