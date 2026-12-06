import Foundation
import Observation

/// The state of the "Contact & support" form (`SupportSheet`): what is written, and how sending goes.
/// A signed-in sender uses account feedback. A contact sender supplies an email for replies.
/// In sample mode nothing is sent.
@MainActor @Observable
final class SupportForm {
    enum Sender { case login(EmpireSession), contact(EmpireAppIdentity) }
    enum Phase: Equatable { case writing, sending, sent, failed(SupportFailure) }

    var kind: SupportKind = .problem
    var text = ""
    /// Without a login: the sender's name (required) and where the answer goes.
    var email = ""
    var name = ""
    private(set) var phase: Phase = .writing

    @ObservationIgnored private let sender: Sender
    @ObservationIgnored private let sample: Bool
    @ObservationIgnored private let api: SupportAPI
    @ObservationIgnored private let device: () -> SupportDevice
    @ObservationIgnored private let language: AppLanguage
    @ObservationIgnored private let sampleDelay: Duration

    /// The text the form opened with (a place that opens it for one purpose starts it, "Suggest a shop: "); "" for an
    /// empty box.
    @ObservationIgnored let startText: String

    init(sender: Sender, sample: Bool = false, api: SupportAPI = SupportAPI(),
         device: @escaping () -> SupportDevice = { .current }, language: AppLanguage = .current,
         sampleDelay: Duration = .seconds(1.2), kind: SupportKind = .problem, text: String = "") {
        self.kind = kind
        self.text = text
        startText = text
        self.sender = sender
        self.sample = sample
        self.api = api
        self.device = device
        self.language = language
        self.sampleDelay = sampleDelay
    }

    var sendsWithoutLogin: Bool { if case .contact = sender { true } else { false } }

    /// The message's length against the server's limit (without a login, less the footer the message carries).
    var length: Int { SupportMessage.length(text) }
    var maxLength: Int {
        guard case .contact(let app) = sender else { return SupportMessage.maxLength }
        return ContactMessage.maxTextLength(footer: ContactMessage.footer(kind: kind, app: app, device: device()))
    }
    var isTooLong: Bool { length > maxLength }

    /// Something written, within the limit (and, without a login, a name and an email to answer to), and not already
    /// on its way or sent. The text it opened with alone is nothing written yet. Whether the email is an address is
    /// checked on Send (`SupportFailure.invalidEmail`).
    var canSend: Bool {
        guard (1...maxLength).contains(length), wroteSomething else { return false }
        if sendsWithoutLogin, !hasReplyDetails { return false }
        return phase != .sending && phase != .sent
    }

    /// Without a login, what the message carries besides what the form shows (the name, the email, the topic, the
    /// text), as the form shows it under the box: "Aresium 1.0 (12) · iOS 27.0 · iPhone · English". The app, its
    /// version and the phone are the footer's own words (`ContactMessage.details`), the language is the one sent in the
    /// `language` field, by its name. nil with a login.
    var sentDetails: String? {
        guard case .contact(let app) = sender else { return nil }
        return ContactMessage.details(app: app, device: device()) + " · " + language.name
    }

    /// Without a login: a name (a name of only spaces is none) and an email are filled in.
    private var hasReplyDetails: Bool {
        !ContactMessage.sentName(name).isEmpty && !AccountInput.trimmedEmail(email).isEmpty
    }

    /// Closing would lose what was written (the form asks first); the text it opened with alone is not.
    var hasUnsentText: Bool { phase != .sent && !SupportMessage.trimmed(text).isEmpty && wroteSomething }

    /// The form opened with its text started (the text box then has the keyboard).
    var startsWithText: Bool { !startText.isEmpty }

    /// Something beyond the text the form opened with.
    private var wroteSomething: Bool { SupportMessage.trimmed(text) != SupportMessage.trimmed(startText) }

    var failure: SupportFailure? { if case .failed(let failure) = phase { failure } else { nil } }

    func send() async {
        guard canSend else { return }
        phase = .sending
        do {
            if sample {
                try await Task.sleep(for: sampleDelay)
            } else {
                try await sendToServer()
            }
            phase = .sent
        } catch {
            phase = .failed(SupportFailure(error))
        }
    }

    #if DEBUG
    /// Screenshots only (`SupportSheet`'s launch arguments): show a state without sending.
    func debugPhase(_ phase: Phase) { self.phase = phase }
    #endif

    private func sendToServer() async throws {
        switch sender {
        case .contact(let app):
            let message: ContactMessage
            do {
                message = try ContactMessage(kind: kind, text: text, email: email, name: name, app: app,
                                             device: device(), language: language)
            } catch .email {
                throw SupportFailure.invalidEmail
            } catch {
                throw SupportFailure.other
            }
            try await api.sendContact(message)
        case .login(let session):
            guard let token = session.token else { throw SupportFailure.loggedOut }
            let generation = session.generation
            let message: SupportMessage
            do {
                message = try SupportMessage(kind: kind, text: text, token: token, app: session.app, device: device(),
                                             language: language)
            } catch {
                throw SupportFailure.other
            }
            do {
                try await api.send(message, token: token)
            } catch HTTPError.unauthorized {
                session.handleAuthFailure(HTTPError.unauthorized, generation: generation, token: token)
                throw HTTPError.unauthorized
            }
        }
    }
}
