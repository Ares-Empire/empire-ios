import Foundation
import Testing
@testable import Aresium

/// The contact form uses the open collection and includes the sender's name, a reply address and an app footer.
@MainActor
struct SupportContactTests {
    static let device = SupportDevice(appVersion: "1.0 (12)", system: "iOS 27.0 · iPhone")

    private func form(server: RoutedTransport) -> SupportForm {
        SupportForm(sender: .contact(.aresium), api: SupportAPI(transport: server), device: { Self.device },
                    language: .german, sampleDelay: .zero)
    }

    private static func body(_ request: URLRequest?) -> [String: String]? {
        request?.httpBody.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
    }

    @Test func withoutALoginItBuildsAContactRecord() async {
        let server = RoutedTransport()
        server.answer("POST /api/collections/contact/records", 200, ["id": "fictional"])
        let form = form(server: server)
        #expect(form.sendsWithoutLogin && form.name.isEmpty && form.email.isEmpty && !form.canSend)
        form.kind = .question
        form.text = "  Can I import two banks?  "
        #expect(!form.canSend)                                          // a name and an email are needed
        form.name = "  Fictional Friend "
        #expect(!form.canSend)                                          // an email to answer to is needed
        form.email = " friend@example.invalid "
        #expect(form.canSend)
        await form.send()
        #expect(form.phase == .sent && server.requests.count == 1)
        let request = server.requests.first
        #expect(request?.url == URL(string: "https://auth.ares-empire.de/api/collections/contact/records"))
        #expect(request?.httpMethod == "POST" && request?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(Self.body(request) == [
            "name": "Fictional Friend", "email": "friend@example.invalid",
            "message": "Can I import two banks?\n\n— Aresium 1.0 (12) · iOS 27.0 · iPhone · Question",
            "language": "de", "website": "",
        ])
    }

    /// The name is required (brief 402): Send waits for it, and a name of only spaces is none.
    @Test func sendNeedsAName() async {
        let server = RoutedTransport()
        let form = form(server: server)
        form.text = "Fictional question"
        form.email = "friend@example.invalid"
        #expect(!form.canSend)
        for blank in [" ", "   ", "\t", " \n "] {
            form.name = blank
            #expect(!form.canSend, "a name of \(blank.debugDescription) counts as none")
        }
        await form.send()                                               // Send can't go without one
        #expect(form.phase == .writing && server.requests.isEmpty)
        form.name = "F"
        #expect(form.canSend)
        form.email = "  "
        #expect(!form.canSend)                                          // the email is still needed as before
    }

    /// The line under the box shows what the message carries besides what was typed: the footer's app, version and
    /// phone, and the language sent, by its name. Read back from the request itself, so the two can't drift.
    @Test func theLineUnderTheBoxIsWhatTheMessageCarries() async throws {
        let server = RoutedTransport()
        server.answer("POST /api/collections/contact/records", 200, ["id": "fictional"])
        let form = form(server: server)
        form.kind = .idea
        form.text = "Fictional idea"
        form.name = "Fictional Friend"
        form.email = "friend@example.invalid"
        let shown = try #require(form.sentDetails)
        #expect(shown == "Aresium 1.0 (12) · iOS 27.0 · iPhone · Deutsch")
        await form.send()
        let body = try #require(Self.body(server.requests.first))
        let message = try #require(body["message"])
        let footer = try #require(message.components(separatedBy: "\n\n— ").last)
        #expect(footer == "Aresium 1.0 (12) · iOS 27.0 · iPhone · Idea")
        // The footer without its topic (the form's Topic row shows it), then the language field's name.
        let topic = " · " + SupportKind.idea.englishName
        #expect(footer.hasSuffix(topic))
        let language = try #require(AppLanguage(rawValue: body["language"] ?? ""))
        let carried = String(footer.dropLast(topic.count)) + " · " + language.name
        #expect(shown == carried)
        let english = SupportForm(sender: .contact(.arestia), device: { Self.device }, language: .english)
        #expect(english.sentDetails == "Arestia 1.0 (12) · iOS 27.0 · iPhone · English")
    }

    /// The account form (an app with a login) asks for neither: the message alone makes Send possible.
    @Test func theAccountFormNeedsNoNameOrEmail() {
        let session = SampleAccount.session(app: .aresium, start: .login).session
        let form = SupportForm(sender: .login(session), api: SupportAPI(transport: RoutedTransport()),
                               device: { Self.device }, language: .german, sampleDelay: .zero)
        #expect(!form.sendsWithoutLogin && form.name.isEmpty && form.email.isEmpty && form.sentDetails == nil)
        form.text = "Fictional problem"
        #expect(form.canSend)
    }

    @Test func theMessageAndItsFooterStayWithinTheServersLimit() throws {
        let footer = ContactMessage.footer(kind: .problem, app: .aresium, device: Self.device)
        let room = ContactMessage.maxTextLength(footer: footer)
        let fits = try ContactMessage(kind: .problem, text: String(repeating: "a", count: room), email: "a@b.de",
                                      name: "Fictional", app: .aresium, device: Self.device)
        #expect(fits.message.unicodeScalars.count == ContactMessage.maxLength)
        #expect(throws: ContactMessage.Invalid.tooLong) {
            try ContactMessage(kind: .problem, text: String(repeating: "a", count: room + 1), email: "a@b.de",
                               name: "Fictional", app: .aresium, device: Self.device)
        }
        #expect(throws: ContactMessage.Invalid.email) {
            try ContactMessage(kind: .problem, text: "Fictional", email: "not an address", name: "Fictional",
                               app: .aresium, device: Self.device)
        }
        #expect(throws: ContactMessage.Invalid.empty) {
            try ContactMessage(kind: .problem, text: "   ", email: "a@b.de", name: "Fictional", app: .aresium,
                               device: Self.device)
        }
        for blank in ["", "   ", "\n\t"] {
            #expect(throws: ContactMessage.Invalid.name) {
                try ContactMessage(kind: .problem, text: "Fictional", email: "a@b.de", name: blank, app: .aresium,
                                   device: Self.device)
            }
        }
        let long = try ContactMessage(kind: .idea, text: "Fictional", email: "a@b.de",
                                      name: String(repeating: "n", count: 140), app: .aresium, device: Self.device)
        #expect(long.name.count == ContactMessage.maxNameLength)
    }

    /// The name goes out as the server takes it: trimmed, on one line, within 100 Unicode scalars, whole characters.
    @Test func theNameIsSentAsTheServerTakesIt() throws {
        #expect(ContactMessage.sentName("  Fictional Friend \n") == "Fictional Friend")
        // The server refuses control characters and line breaks in a name: they become spaces.
        #expect(ContactMessage.sentName("Fictional\tFriend") == "Fictional Friend")
        #expect(ContactMessage.sentName("Fictional\nFriend\u{2028}Two") == "Fictional Friend Two")
        // The server counts Unicode scalars: one family emoji is five of them, and none is cut in half.
        let family = "👨‍👩‍👧"
        let cut = ContactMessage.sentName(String(repeating: family, count: 21))
        #expect(cut == String(repeating: family, count: 20) && cut.unicodeScalars.count == 100)
        // A cut that ends on a space leaves none behind.
        let spaced = ContactMessage.sentName(String(repeating: "n", count: 99) + " Friend")
        #expect(spaced == String(repeating: "n", count: 99))
        let message = try ContactMessage(kind: .other, text: "Fictional", email: "a@b.de", name: " Fictional\tFriend ",
                                         app: .aresium, device: Self.device)
        #expect(message.name == "Fictional Friend")
    }

    @Test func aRefusedAddressOrTooManyKeepTheText() async {
        let server = RoutedTransport()
        let form = form(server: server)
        form.text = "Fictional problem"
        form.name = "Fictional Friend"
        form.email = "friend@nowhere"
        await form.send()
        #expect(form.phase == .failed(.invalidEmail) && server.requests.isEmpty)   // checked before sending
        form.email = "friend@example.invalid"
        server.answer("POST /api/collections/contact/records", 400,
                      ["status": 400, "message": "Failed to create record.",
                       "data": ["email": ["code": "validation_is_email", "message": "Must be a valid email address."]]])
        await form.send()
        #expect(form.phase == .failed(.invalidEmail) && form.text == "Fictional problem")
        server.routes["POST /api/collections/contact/records"] = [(429, Data(#"{"message":"Too Many Requests."}"#.utf8))]
        await form.send()
        #expect(form.phase == .failed(.tooMany) && form.canSend)
    }
}
