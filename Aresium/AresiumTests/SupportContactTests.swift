import Foundation
import Testing
@testable import Aresium

/// The contact form uses the open collection and includes a reply address and app footer.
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
        #expect(form.sendsWithoutLogin && form.email.isEmpty && !form.canSend)
        form.kind = .question
        form.text = "  Can I import two banks?  "
        #expect(!form.canSend)                                          // an email to answer to is needed
        form.email = " friend@example.invalid "
        form.name = "Fictional Friend"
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

    @Test func theMessageAndItsFooterStayWithinTheServersLimit() throws {
        let footer = ContactMessage.footer(kind: .problem, app: .aresium, device: Self.device)
        let room = ContactMessage.maxTextLength(footer: footer)
        let fits = try ContactMessage(kind: .problem, text: String(repeating: "a", count: room), email: "a@b.de", name: "",
                                      app: .aresium, device: Self.device)
        #expect(fits.message.unicodeScalars.count == ContactMessage.maxLength)
        #expect(throws: ContactMessage.Invalid.tooLong) {
            try ContactMessage(kind: .problem, text: String(repeating: "a", count: room + 1), email: "a@b.de", name: "",
                               app: .aresium, device: Self.device)
        }
        #expect(throws: ContactMessage.Invalid.email) {
            try ContactMessage(kind: .problem, text: "Fictional", email: "not an address", name: "", app: .aresium,
                               device: Self.device)
        }
        #expect(throws: ContactMessage.Invalid.empty) {
            try ContactMessage(kind: .problem, text: "   ", email: "a@b.de", name: "", app: .aresium, device: Self.device)
        }
        let long = try ContactMessage(kind: .idea, text: "Fictional", email: "a@b.de",
                                      name: String(repeating: "n", count: 140), app: .aresium, device: Self.device)
        #expect(long.name.count == ContactMessage.maxNameLength)
    }

    @Test func aRefusedAddressOrTooManyKeepTheText() async {
        let server = RoutedTransport()
        let form = form(server: server)
        form.text = "Fictional problem"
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
