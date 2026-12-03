import Foundation
import Observation

/// Settings → Account → Log out (brief 41): the row only asks; the login ends with the question's Log out. One login
/// serves the signed-in Ares apps on this iPhone. The confirmation shows Log out and Cancel.
@MainActor @Observable
final class LogOutQuestion {
    /// The question is on screen.
    var isAsking = false

    /// The row: asks first.
    func ask() { isAsking = true }

    /// Cancel, or the question closed without an answer: nothing happens.
    func cancel() { isAsking = false }

    /// The question's Log out: only now does the app log out (`logOut`: the app's own log-out, which in sample mode
    /// leaves the sample as before).
    func confirm(_ logOut: () -> Void) {
        isAsking = false
        logOut()
    }

    nonisolated static func title(_ language: AppLanguage = .current) -> String {
        language.string(LocalizedStringResource("Log out?", table: "Shared"))
    }

    nonisolated static func message(language: AppLanguage = .current) -> String {
        language.string(LocalizedStringResource("You'll be logged out of all Ares apps on this iPhone.", table: "Shared"))
    }
}
