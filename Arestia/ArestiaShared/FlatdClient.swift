import Foundation
import os

#if DEBUG && ARESTIA_GATE
nonisolated enum FlatdRequestTimeout {
    static let gate: TimeInterval = 120
    static let duration = Duration.seconds(gate)
}
#endif
/// Why a request to flatd failed, in the terms the app shows (never a raw error).
nonisolated enum FlatdError: Error, Equatable, Sendable {
    /// No connection at all: the flat service did not answer on an available route.
    case unreachable
    case awayNeedsUnlock(needsPasscode: Bool)
    case partialFans(needsUnlock: Bool)
    /// Connected, but no answer in time: flatd may still have done it, so a command is never sent again elsewhere.
    case noAnswer
    /// 401: flatd has a new key (the app pairs again).
    case refused
    /// 404: flatd does not know this device, mode or scene (any more).
    case unknown
    /// 504: the device did not confirm in time. It may still have switched (a plug can switch and then not answer the
    /// reading back), so nothing is claimed: the next state flatd reads tells.
    case deviceDidNotAnswer
    /// 409: not possible now (a blind without a favourite spot asked to go there).
    case notPossible
    /// Any other refusal, with flatd's own sentence when it sent one.
    case failed(status: Int, message: String?)
    /// An answer this app cannot read.
    case invalidAnswer
    /// Arestia is not paired with a flat (never, or the flat was forgotten).
    case notPaired
    /// The pairing could not be read just now (the iPhone not unlocked since it started, a Keychain hiccup).
    case pairingUnreadable
    /// A pairing code of another flat while one is paired: one flat per install, so Forget comes first.
    case anotherFlat
    /// A flatd before contract v1.3 has no renaming (it answers 405).
    case renameNotSupported

    /// One short line for the person, in the app's language.
    func message(language: AppLanguage = .current) -> String {
        switch self {
        case .unreachable:
            language.string(LocalizedStringResource("Can't reach the flat service.",
                                                    table: "ArestiaShared"))
        case .awayNeedsUnlock(needsPasscode: true):
            language.string(LocalizedStringResource("Set a passcode on your iPhone to control the flat from away.",
                                                    table: "ArestiaShared"))
        case .awayNeedsUnlock(needsPasscode: false):
            language.string(LocalizedStringResource("Unlock your iPhone to control the flat from away.",
                                                    table: "ArestiaShared"))
        case .partialFans(needsUnlock: true):
            language.string(LocalizedStringResource("Some fans changed. Unlock your iPhone to change the rest.",
                                                    table: "ArestiaShared"))
        case .partialFans(needsUnlock: false):
            language.string(LocalizedStringResource("Some fans changed; the others didn't confirm.",
                                                    table: "ArestiaShared"))
        case .noAnswer:
            language.string(LocalizedStringResource("The flat service didn't answer in time. It may still have done it.",
                                                    table: "ArestiaShared"))
        case .refused:
            language.string(LocalizedStringResource("The flat service refused the key. Pair again in Settings.",
                                                    table: "ArestiaShared"))
        case .unknown:
            language.string(LocalizedStringResource("The flat service doesn't know this any more.", table: "ArestiaShared"))
        case .deviceDidNotAnswer:
            language.string(LocalizedStringResource("The device didn't confirm it. Its state shows once flatd reads it again.",
                                                    table: "ArestiaShared"))
        case .notPossible:
            language.string(LocalizedStringResource("That isn't possible right now.", table: "ArestiaShared"))
        case let .failed(status, message):
            message ?? language.string(LocalizedStringResource("The flat service couldn't do it (\(status)).",
                                                               table: "ArestiaShared"))
        case .invalidAnswer:
            language.string(LocalizedStringResource("The flat service sent an answer this app can't read.",
                                                    table: "ArestiaShared"))
        case .notPaired:
            language.string(LocalizedStringResource("Arestia isn't paired with a flat. Open Arestia to pair it.",
                                                    table: "ArestiaShared"))
        case .pairingUnreadable:
            language.string(LocalizedStringResource("Arestia couldn't read its pairing just now. Unlock the iPhone and try again.",
                                                    table: "ArestiaShared"))
        case .anotherFlat:
            language.string(LocalizedStringResource("This is a different flat. Forget the current one first: Settings → Forget this flat.",
                                                    table: "ArestiaShared"))
        case .renameNotSupported:
            language.string(LocalizedStringResource("This flat service can't rename yet. Update flatd, then try again.",
                                                    table: "ArestiaShared"))
        }
    }
}

// The callers share one constructor signature across builds. Release can only pass nil.
#if DEBUG
typealias FlatdTransportOverride = any PreparingTransport
#else
typealias FlatdTransportOverride = Never
#endif

/// Talks to flatd over HTTPS (contract v1.2: on the home network flatd speaks HTTPS only and proves its identity with
/// the key the pairing pinned, `FlatdPin`; every endpoint but `/api/health` needs `Authorization: Bearer <token>`).
/// The app, its intents and its Control Center controls all go through this one client, so nothing else builds a
/// request, and every request goes through the pinned transport (`FlatdTransport`).
nonisolated struct FlatdClient: Sendable {
    let baseURL: URL
    let token: String
    let pin: FlatdPin
    /// The pairing this client speaks for (`FlatdPairing.id`); nil for a pairing code being tried, which belongs to no
    /// pairing yet. What it reads or does counts only while that pairing is the saved one (`FlatdConnection.isCurrent`).
    let pairingID: UUID?
    let route: HomeRoute?
    var deadline: Deadline?
    var action: FlatdActionDispatch?
    private let transport: any PreparingTransport
    private(set) var remoteGeneration: UUID?
    /// Where a request with the key is started only while this client's pairing is still the saved one (`gated(by:)`);
    /// nil for a pairing code being tried, which belongs to no pairing yet.
    private(set) var gate: FlatdGate?
    /// Reads answer quickly or not at all (the service is on the home network).
    #if DEBUG && ARESTIA_GATE
    var readTimeout = FlatdRequestTimeout.gate
    #else
    var readTimeout: TimeInterval = 6
    #endif
    /// A command waits for the device to confirm (a Rollo's board, a plug), so it may take longer.
    #if DEBUG && ARESTIA_GATE
    var commandTimeout = FlatdRequestTimeout.gate
    #else
    var commandTimeout: TimeInterval = 12
    #endif

    /// A pairing code being tried. Its identity is supplied by the code itself.
    init(baseURL: URL, token: String, pin: FlatdPin, transport: FlatdTransportOverride? = nil) {
        self.baseURL = baseURL
        self.token = token
        self.pin = pin
        pairingID = nil
        route = nil
        self.transport = Self.makeTransport(pin: pin, override: transport)
    }

    /// Home, at the saved address or a Bonjour candidate, always using the home pin.
    init(_ pairing: FlatdPairing, at baseURL: URL? = nil, transport: FlatdTransportOverride? = nil) {
        self.baseURL = baseURL ?? pairing.baseURL
        token = pairing.token
        pin = pairing.pin
        pairingID = pairing.id
        route = .home
        self.transport = Self.makeTransport(pin: pairing.pin, override: transport)
    }

    init?(remoteOf pairing: FlatdPairing, transport: FlatdTransportOverride? = nil) {
        guard let remote = pairing.remote, remote.pin != pairing.pin else { return nil }
        baseURL = remote.url
        token = pairing.token
        pin = remote.pin
        pairingID = pairing.id
        route = .remote
        remoteGeneration = remote.generation
        self.transport = Self.makeTransport(pin: remote.pin, override: transport)
    }

    private static func makeTransport(pin: FlatdPin, override: FlatdTransportOverride?) -> any PreparingTransport {
        #if DEBUG
        if let override { return override }
        #endif
        return FlatdTransport(pin: pin)
    }

    /// Verifies a fresh code with GET /api/devices, while the pairing it would renew is still saved.
    static func verifyRenewal(of saved: FlatdPairing, at baseURL: URL, token: String, connection: FlatdConnection,
                              transport: FlatdTransportOverride?) async throws -> [Device] {
        var verifier = FlatdClient(FlatdPairing(baseURL: baseURL, token: token, pin: saved.pin, id: saved.id),
                                   transport: transport)
        verifier.gate = FlatdGate(connection: connection, pairing: saved.id, route: .home, pin: saved.pin,
                                  baseURL: baseURL, savedToken: saved.token, remoteGeneration: nil,
                                  marker: .live)
        return try await verifier.devices()
    }

    /// The same client, with each authenticated request started under the lock that Forget takes.
    func gated(by connection: FlatdConnection,
               marker: RemoteMarker = .live, revision: UUID? = nil,
               mayStart: (@Sendable () -> Bool)? = nil) -> FlatdClient {
        guard let pairingID, let route else { return self }
        var client = self
        client.gate = FlatdGate(connection: connection, pairing: pairingID, route: route, pin: pin,
                               baseURL: baseURL, savedToken: token, remoteGeneration: remoteGeneration,
                               marker: marker, revision: revision, mayStart: mayStart)
        return client
    }

    // MARK: reads

    /// `GET /api/health`, without the key: whether flatd answers at this address (`{"ok": true, "version": …}`).
    func health(within cap: Deadline? = nil) async throws -> Bool {
        // A remote-only choice can give health more time than an ordinary read.
        let timeout = if route == .remote, let cap { max(readTimeout, cap.remainingSeconds) } else { readTimeout }
        let data: Data
        do {
            data = try await send(request("api/health", timeout: timeout, authorized: false), within: cap)
        } catch let error as FlatdError where error != .unreachable && error != .noAnswer {
            return false                         // something answered, but not flatd's health
        }
        struct Health: Decodable { let ok: Bool?; let version: String? }
        guard let health = try? JSONDecoder().decode(Health.self, from: data) else { return false }
        return health.ok == true && health.version != nil
    }

    /// Whether flatd is at this address, asked before any work is sent there: the transport has then checked the
    /// server's key against the pin (anything else at the address ends as `.unreachable`, having received nothing), and
    /// flatd answered. This settles *where* flatd is, so a command is sent once, to the right address; *who* answers is
    /// settled by the pin on every connection, also without this call. Throws `.unreachable` otherwise.
    func verify(within cap: Deadline? = nil) async throws {
        guard try await health(within: cap) else { throw FlatdError.unreachable }
    }

    enum RemoteEnrollment {
        case unchanged
        case replace(RemoteListener?)
    }

    func remoteEnrollment() async throws -> RemoteEnrollment {
        guard route == .home else { return .unchanged }
        struct Answer: Decodable {
            let url: String?
            let pin: String?

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: Keys.self)
                url = try values.decode(String?.self, forKey: .url)
                pin = try values.decode(String?.self, forKey: .pin)
            }

            enum Keys: String, CodingKey { case url, pin = "spki_sha256" }
        }
        let data: Data
        do { data = try await send(request("api/remote", timeout: readTimeout), waitForWorker: true) }
        catch FlatdError.unknown { return .unchanged }
        let answer = try decode(Answer.self, data)
        if answer.url == nil && answer.pin == nil { return .replace(nil) }
        guard let remote = RemoteListener.parse(url: answer.url, pin: answer.pin, homePin: pin) else {
            return .unchanged
        }
        return .replace(remote)
    }

    func devices() async throws -> [Device] {
        struct Answer: Decodable { let devices: [Device] }
        return try decode(Answer.self, try await send(request("api/devices", timeout: readTimeout))).devices
    }

    /// Repeated ids and fields keep their input order; an empty list leaves selection to flatd.
    func readings(ids: [String] = [], fields: [String] = [], from: Date, to: Date? = nil,
                  stepSeconds: Int? = nil, maxPoints: Int? = nil) async throws -> FlatdReadings {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var items = ids.map { URLQueryItem(name: "id", value: $0) }
        items += fields.map { URLQueryItem(name: "field", value: $0) }
        items.append(URLQueryItem(name: "from", value: format.format(from)))
        if let to { items.append(URLQueryItem(name: "to", value: format.format(to))) }
        if let stepSeconds { items.append(URLQueryItem(name: "step_s", value: String(stepSeconds))) }
        if let maxPoints { items.append(URLQueryItem(name: "max_points", value: String(maxPoints))) }
        var query = URLComponents()
        query.queryItems = items
        // Form-style query parsers treat a literal plus as a space.
        let path = "api/readings?" + (query.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        let (data, reply) = try await response(to: request(path, timeout: readTimeout))
        if reply.statusCode == 400, let limit = try? JSONDecoder().decode(FlatdReadings.PointLimit.self, from: data) {
            throw limit
        }
        guard (200..<300).contains(reply.statusCode) else { throw Self.rejection(reply.statusCode, data: data) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            let text = try value.decode(String.self)
            if let date = try? format.parse(text) { return date }
            if let date = try? Date.ISO8601FormatStyle().parse(text) { return date }
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid reading date")
        }
        return try decode(FlatdReadings.self, data, using: decoder)
    }

    /// One device as flatd has it now (`GET /api/devices/{id}`).
    func device(_ id: String) async throws -> Device {
        try decode(Device.self, try await send(request("api/devices/" + Self.pathID(id), timeout: readTimeout)))
    }

    func modes() async throws -> [FlatMode] {
        try await readModes(FlatMode.self)
    }

    /// The Cooking control and Toggle cooking need an explicit state to act on.
    func cookingActive() async throws -> Bool {
        struct ModeState: Decodable {
            let id: String
            let active: JSONValue?
        }
        let modes = try await readModes(ModeState.self)
        guard case let .bool(active)? = modes.first(where: { $0.id == FlatMode.cookingID })?.active else {
            throw FlatdError.invalidAnswer
        }
        return active
    }

    private struct ModeList<Mode: Decodable>: Decodable { let modes: [Mode] }

    private func readModes<Mode: Decodable>(_ type: Mode.Type) async throws -> [Mode] {
        try decode(ModeList<Mode>.self, try await send(request("api/modes", timeout: readTimeout))).modes
    }

    func scenes() async throws -> [FlatScene] {
        struct Answer: Decodable { let scenes: [FlatScene] }
        return try decode(Answer.self, try await send(request("api/scenes", timeout: readTimeout))).scenes
    }

    func motionLights() async throws -> [MotionLight] {
        struct Answer: Decodable {
            let motionLights: [MotionLight]
            enum CodingKeys: String, CodingKey { case motionLights = "motion_lights" }
        }
        do {
            return try decode(Answer.self, try await send(request("api/motion-lights", timeout: readTimeout))).motionLights
        } catch FlatdError.unknown {
            return []
        }
    }

    func updateMotionLight(_ id: String, _ patch: MotionLight.Patch) async throws -> MotionLight.Update {
        struct Invalid: Decodable { let problems: [MotionLight.Problem] }
        struct Conflict: Decodable {
            let motionLight: MotionLight
            enum CodingKeys: String, CodingKey { case motionLight = "motion_light" }
        }
        guard patch.schedule?.isEditable != false else { throw FlatdError.notPossible }
        let body = try JSONEncoder().encode(patch)
        let (data, reply) = try await response(to: request("api/motion-lights/" + Self.pathID(id), method: "PATCH",
                                                          body: body, timeout: readTimeout))
        switch reply.statusCode {
        case 200: return .saved(try decode(MotionLight.self, data))
        case 400:
            if let invalid = try? JSONDecoder().decode(Invalid.self, from: data) {
                return .problems(invalid.problems)
            }
            throw Self.rejection(reply.statusCode, data: data)
        case 409: return .changedElsewhere(try decode(Conflict.self, data).motionLight)
        default: throw Self.rejection(reply.statusCode, data: data)
        }
    }

    // MARK: commands

    /// Sends a command and returns the device as flatd confirmed it.
    func send(_ command: DeviceCommand, to id: String) async throws -> Device {
        try await send(body: JSONEncoder().encode(command.body), to: id)
    }

    /// flatd steps the lamp and waits for its confirmation before replying.
    func setLevel(id: String, level: String) async throws -> Device {
        try await sendDevice(body: JSONEncoder().encode(["level": level]), to: id, timeout: 40)
    }

    /// Turns a mode on or off. flatd changes the mode even when a device fails; those come back in `failed`.
    func setMode(_ id: String, active: Bool) async throws -> (mode: FlatMode, failed: [String]) {
        try await setMode(id, body: try JSONEncoder().encode(["active": active]))
    }

    /// The same with a body as the 3D page sent it (BRIDGE.md: forwarded unchanged).
    func setMode(_ id: String, body: Data) async throws -> (mode: FlatMode, failed: [String]) {
        let data = try await send(request("api/modes/" + Self.pathID(id), method: "POST", body: body,
                                          timeout: commandTimeout))
        return (try decode(FlatMode.self, data), (try? JSONDecoder().decode(CommandFailures.self, from: data))?.ids ?? [])
    }

    /// Runs a scene; returns the devices that did not follow.
    @discardableResult
    func runScene(_ id: String) async throws -> [String] {
        let data = try await send(request("api/scenes/" + Self.pathID(id), method: "POST", body: Data("{}".utf8),
                                          timeout: commandTimeout))
        return (try? JSONDecoder().decode(CommandFailures.self, from: data))?.ids ?? []
    }

    /// Renames a device (contract v1.3, `PATCH /api/devices/{id}`): its own name, or nil for flatd's config name again.
    /// Returns the device as flatd now names it; `.renameNotSupported` from a flatd before v1.3 (405).
    func rename(_ id: String, to label: String?) async throws -> Device {
        let body = try JSONEncoder().encode(["label": label.map(JSONValue.string) ?? .null])
        do {
            let data = try await send(request("api/devices/" + Self.pathID(id), method: "PATCH", body: body,
                                              timeout: readTimeout))
            return try decode(Device.self, data)
        } catch FlatdError.failed(status: 405, _) {
            throw FlatdError.renameNotSupported
        }
    }

    /// Sets a thermostat's target (contract v1.9, "Thermostat body"). flatd answers once the gateway took the call
    /// (which can take up to about 15 s), with the target as `pending_target_c` until the thermostat reports it; a 504
    /// means flatd could not reach the gateway, so nothing was sent (`deviceDidNotAnswer`: callers say it that way).
    func setTarget(_ id: String, celsius: Double) async throws -> Device {
        try await sendDevice(body: ThermostatTarget.body(celsius), to: id, timeout: 20)
    }

    /// Places a movable sensor in a room (contract v1.9, `PATCH /api/devices/{id}` with `{"room": …}`), or nil for
    /// "not placed". Nothing goes to the sensor; flatd answers with the device, its new `room` in the state too.
    func place(_ id: String, inRoom room: String?) async throws -> Device {
        let body = try JSONEncoder().encode(["room": room.map(JSONValue.string) ?? .null])
        let data = try await send(request("api/devices/" + Self.pathID(id), method: "PATCH", body: body,
                                          timeout: readTimeout))
        return try decode(Device.self, data)
    }

    // MARK: the alarm

    // The app reads the alarm from the event stream only (the snapshot and its `alarm` events), so `GET /api/alarm` has
    // no caller here.

    private nonisolated struct AlarmArmBody: Encodable {
        let mode: AlarmArmMode?
        let acceptUnwatched: Bool

        enum CodingKeys: String, CodingKey {
            case mode
            case acceptUnwatched = "accept_unwatched"
        }
    }

    /// `POST /api/alarm/arm`. A 409 that names what isn't watched is an answer, not a failure: the app asks "Arm
    /// anyway?" and only then sends `accept_unwatched: true`. Works on both routes.
    func armAlarm(mode: AlarmArmMode, acceptUnwatched: Bool) async throws -> AlarmArmAnswer {
        // Omitting flatd's default lets the same request work on releases without mode selection.
        let body = try JSONEncoder().encode(AlarmArmBody(mode: mode == .leave ? nil : mode, acceptUnwatched: acceptUnwatched))
        let (data, reply) = try await response(to: alarmRequest("api/alarm/arm", body: body))
        if reply.statusCode == 409, let refusal = try? JSONDecoder().decode(AlarmUnwatchedRefusal.self, from: data),
           !refusal.unwatched.isEmpty {
            return .unwatched(refusal.unwatched, message: refusal.sentence)
        }
        guard (200..<300).contains(reply.statusCode) else { throw Self.rejection(reply.statusCode, data: data) }
        return .done(try decode(FlatAlarm.self, data))
    }

    /// `POST /api/alarm/disarm`, marked as the app's (flatd records the source and reports every disarm off-site).
    /// Callers send it only after a fresh Face ID or passcode and only on the home route; the remote listener refuses it
    /// with a 403 and its own sentence (`.failed(status: 403, message:)`). `fromExiting`: Cancel while arming, which
    /// needs no Face ID, so flatd is told to switch off only while it is still arming (`{"from": "exiting"}`); once
    /// arming has ended flatd answers 409 with the alarm as it is now (`.noLongerArming`) and switches nothing off.
    func disarmAlarm(fromExiting: Bool = false) async throws -> AlarmDisarmAnswer {
        let body = try fromExiting ? JSONEncoder().encode(["from": "exiting"]) : Data("{}".utf8)
        let (data, reply) = try await response(to: alarmRequest("api/alarm/disarm", body: body))
        if fromExiting, reply.statusCode == 409,
           let refusal = try? JSONDecoder().decode(AlarmNoLongerArming.self, from: data) {
            return .noLongerArming(refusal.alarm)
        }
        if reply.statusCode == 403,
           reply.mimeType == "text/plain", let text = String(data: data, encoding: .utf8) {
            let prefix = "403: "
            let sentence = (text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { throw FlatdError.failed(status: 403, message: sentence) }
        }
        guard (200..<300).contains(reply.statusCode) else { throw Self.rejection(reply.statusCode, data: data) }
        return .done(try decode(FlatAlarm.self, data))
    }

    private static let turnOffPath = "api/alarm/turn-off"

    nonisolated struct TurnOffStatus: Decodable, Sendable {
        let enrolled: Bool
        let keyID: String?
        let generation: UInt32

        private enum CodingKeys: String, CodingKey {
            case enrolled, generation
            case keyID = "key_id"
        }

        func matches(_ id: TurnOffKeyID) -> Bool {
            enrolled && keyID.flatMap(TurnOffKeyID.init(hex:)) == id
        }
    }

    func turnOffStatus() async throws -> TurnOffStatus {
        let data = try await send(request(Self.turnOffPath + "/key", timeout: readTimeout))
        let status = try decode(TurnOffStatus.self, data)
        guard !status.enrolled || status.keyID.flatMap(TurnOffKeyID.init(hex:)) != nil else {
            throw FlatdError.invalidAnswer
        }
        return status
    }

    nonisolated enum TurnOffAnswer: Sendable {
        case done(FlatAlarm)
        case changed(FlatAlarm)
        case notVerified
        case rejected(status: Int)
    }

    func signedTurnOff(_ signedResponse: Data) async throws -> TurnOffAnswer {
        let body = try JSONEncoder().encode(["response": TurnOffChallenge.base64URL(signedResponse)])
        let (data, reply) = try await response(to: alarmRequest(Self.turnOffPath, body: body))
        switch reply.statusCode {
        case 200: return .done(try decode(FlatAlarm.self, data))
        case 401: return .notVerified
        case 409: return .changed(try decode(AlarmNoLongerArming.self, data).alarm)
        default: return .rejected(status: reply.statusCode)
        }
    }

    nonisolated enum TurnOffChallengeAnswer: Sendable {
        case issued(TurnOffChallenge, FlatAlarm)
        case changed(FlatAlarm)
    }

    func turnOffChallenge(homePin: FlatdPin) async throws -> TurnOffChallengeAnswer {
        struct Answer: Decodable {
            let challenge: String
            let flatdSPKI: Data
            let alarm: FlatAlarm

            enum CodingKeys: String, CodingKey {
                case challenge, alarm
                case flatdSPKI = "flatd_spki"
            }
        }
        let (data, reply) = try await response(to: alarmRequest(Self.turnOffPath + "/challenge", body: Data("{}".utf8)))
        if reply.statusCode == 409 { return .changed(try decode(AlarmNoLongerArming.self, data).alarm) }
        guard reply.statusCode == 200 else { throw Self.rejection(reply.statusCode, data: data) }
        let answer = try decode(Answer.self, data)
        guard let bytes = TurnOffChallenge.decodeBase64URL(answer.challenge) else { throw FlatdError.invalidAnswer }
        guard let challenge = try? TurnOffChallenge(bytes: bytes, spki: answer.flatdSPKI, homePin: homePin),
              challenge.matches(answer.alarm) else { throw FlatdError.invalidAnswer }
        return .issued(challenge, answer.alarm)
    }

    nonisolated enum TurnOffEnrolmentError: Error {
        case wrongCode
        case homeRequired
        case failed
    }

    func enrolTurnOffKey(code: String, spki: Data, proof: Data) async throws -> TurnOffStatus {
        guard route == .home else { throw TurnOffEnrolmentError.homeRequired }
        let body = try JSONEncoder().encode([
            "code": code, "spki": spki.base64EncodedString(), "name": "Arestia iPhone",
            "proof": proof.base64EncodedString(),
        ])
        let (data, reply) = try await response(to: alarmRequest(Self.turnOffPath + "/key", body: body))
        switch reply.statusCode {
        case 200: return try decode(TurnOffStatus.self, data)
        case 401: throw TurnOffEnrolmentError.wrongCode
        case 403: throw TurnOffEnrolmentError.homeRequired
        default: throw TurnOffEnrolmentError.failed
        }
    }

    private func alarmRequest(_ path: String, body: Data) -> URLRequest {
        var request = request(path, method: "POST", body: body, timeout: commandTimeout)
        request.setValue("arestia", forHTTPHeaderField: "X-Flatd-Client")
        return request
    }

    /// A device command with a body as the 3D page sent it (BRIDGE.md: `request.body` is exactly flatd's body).
    func send(body: Data, to id: String) async throws -> Device {
        let timeout = Self.isLevelCommand(body) ? 45 : commandTimeout
        return try await sendDevice(body: body, to: id, timeout: timeout)
    }

    static func isLevelCommand(_ body: Data) -> Bool {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        return object?["level"] != nil
    }

    private func sendDevice(body: Data, to id: String, timeout: TimeInterval) async throws -> Device {
        let data = try await send(request("api/devices/" + Self.pathID(id), method: "POST", body: body,
                                          timeout: timeout))
        return try decode(Device.self, data)
    }

    // MARK: the event stream and the 3D page

    /// The event stream's request: `wss://<host>/api/events` with the key in the header (the contract takes the
    /// header or `?token=`; the header keeps the key out of every URL a log might keep). Always `wss`: the stream is
    /// opened in a session that accepts only flatd's key (`WebSocketEvents`).
    var eventsRequest: URLRequest {
        var components = URLComponents(url: baseURL.appending(path: "api/events"), resolvingAgainstBaseURL: false)!
        components.scheme = "wss"
        #if DEBUG && ARESTIA_GATE
        var request = URLRequest(url: components.url!, timeoutInterval: FlatdRequestTimeout.gate)
        #else
        var request = URLRequest(url: components.url!, timeoutInterval: 8)
        #endif
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    enum ViewerPage: Equatable, Sendable {
        case unchanged
        case page(Data, etag: String?)
    }

    /// The phone viewer page (`GET /viewer`, private: flatd serves it only with the key; `.unknown` when flatd has none
    /// set up). The app fetches it here, through the pinned transport, and hands it to the web view, which itself
    /// never talks to the network: one place checks flatd's identity, and the key never enters the web view. The page
    /// is never bundled. The app keeps one copy per pairing and checks its ETag here (see docs/ARESTIA-APP.md).
    func viewerPage(ifNoneMatch: String?) async throws -> ViewerPage {
        var request = request("viewer", timeout: 30)
        if let ifNoneMatch { request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await response(to: request)
        switch response.statusCode {
        case 304: return .unchanged
        case 200: return .page(data, etag: response.value(forHTTPHeaderField: "ETag"))
        default: throw Self.rejection(response.statusCode, data: data)
        }
    }

    func viewerPage() async throws -> Data {
        guard case let .page(data, _) = try await viewerPage(ifNoneMatch: nil) else {
            throw FlatdError.failed(status: 304, message: nil)
        }
        return data
    }

    // MARK: plumbing

    /// A device id in a path: each part encoded, the colon kept (`fan:kitchen` stays readable).
    static func pathID(_ id: String) -> String {
        id.split(separator: ":", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/", "?", "#"])) ?? "" }
            .joined(separator: ":")
    }

    func request(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval,
                 authorized: Bool = true) -> URLRequest {
        #if DEBUG && ARESTIA_GATE
        let timeout = FlatdRequestTimeout.gate
        #endif
        // The path is appended as written, so an encoded id is not encoded twice.
        let base = baseURL.absoluteString.hasSuffix("/") ? baseURL.absoluteString : baseURL.absoluteString + "/"
        var request = URLRequest(url: URL(string: base + path)!, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if authorized { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return request
    }

    private func send(_ request: URLRequest, within limit: Deadline? = nil, waitForWorker: Bool = false) async throws -> Data {
        let (data, response) = try await response(to: request, within: limit, waitForWorker: waitForWorker)
        guard (200..<300).contains(response.statusCode) else { throw Self.rejection(response.statusCode, data: data) }
        return data
    }

    /// App-only features that need the exact HTTP status still use the pairing dispatch gate.
    func homeResponse(_ path: String, body: Data? = nil) async throws -> HTTPReply {
        guard route == .home, gate != nil else { throw FlatdError.notPaired }
        return try await response(to: request(path, method: body == nil ? "GET" : "POST", body: body,
                                              timeout: body == nil ? readTimeout : commandTimeout))
    }

    private func response(to request: URLRequest, within limit: Deadline? = nil,
                          waitForWorker: Bool = false) async throws -> (Data, HTTPURLResponse) {
        var request = request
        let usual = Duration.seconds(request.timeoutInterval)
        let budget = limit ?? deadline
        let cap = budget?.capped(by: usual) ?? Deadline(after: usual)
        if let budget {
            request.timeoutInterval = max(0.001, min(request.timeoutInterval, budget.remainingSeconds))
        }
        let authorized = request.value(forHTTPHeaderField: "Authorization") != nil
        let admission: FlatdAdmission
        if authorized, pairingID != nil {
            guard let gate else { throw FlatdError.unreachable }
            admission = .gated(gate)
        } else {
            admission = .open
        }
        let rule = WriteRule(cap: cap, deadline: deadline, isWrite: request.httpMethod != "GET", action: action)
        let boundedRequest = request.withLanguage()
        let preparing: any PreparingTransport
        if let pinned = transport as? FlatdTransport {
            guard pinned.pin == pin else { throw FlatdError.unreachable }
            preparing = pinned.capturingFixturesAndTiming(for: request)
        } else {
            preparing = transport
        }
        #if ARESTIA_UNIT_TESTS
        let trace = RouteChoiceTrace.current
        #endif
        let outcome = await FlatdLaunch.run(admission: admission, rule: rule, waitForWorker: waitForWorker, prepare: { reply in
            .init(request: try preparing.prepare(boundedRequest, reply: reply))
        }, didResume: {
            #if ARESTIA_UNIT_TESTS
            trace?.record("sent \(RouteChoiceTrace.endpoint(boundedRequest.url))")
            #endif
            #if DEBUG
            Self.logDispatch(boundedRequest, route: route, deadline: deadline)
            #endif
        })
        #if ARESTIA_UNIT_TESTS
        if let trace {
            switch outcome.result {
            case let .success((_, response)):
                trace.record("HTTP \(response.statusCode) \(RouteChoiceTrace.endpoint(response.url))")
            case let .failure(error):
                trace.record("HTTP \(RouteChoiceTrace.error(error)) \(RouteChoiceTrace.endpoint(request.url)), admitted \(outcome.committed)")
            }
        }
        #endif
        // Enrollment retries a capped admission read. A dispatched GET still uses the normal timeout result.
        if waitForWorker, !outcome.committed, case let .failure(error) = outcome.result, error is Deadline.Expired {
            throw error
        }
        return try Self.classify(outcome, isWrite: rule.isWrite, inAction: action?.reportsUnansweredWrite == true)
    }

    static func classify(_ outcome: Attempt<HTTPReply>.Outcome, isWrite: Bool, inAction: Bool) throws -> HTTPReply {
        switch outcome.result {
        case let .success(reply): return reply
        case let .failure(error):
            if error is CancellationError { throw error }
            if !outcome.committed {
                if let admission = error as? FlatdError { throw admission }
                if error is FlatdGate.RemoteDenied || error is FlatdGate.RevisionChanged { throw error }
                throw FlatdError.unreachable
            }
            if error is Deadline.Expired || (error as? URLError)?.code == .timedOut || (isWrite && inAction) {
                throw FlatdError.noAnswer
            }
            throw FlatdError.unreachable
        }
    }

    private static func rejection(_ status: Int, data: Data) -> FlatdError {
        switch status {
        case 401: return .refused
        case 404: return .unknown
        case 409: return .notPossible
        case 504: return .deviceDidNotAnswer
        default:
            let sentence = (try? JSONDecoder().decode(ServerMessage.self, from: data))?.sentence
            return .failed(status: status, message: sentence)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data, using decoder: JSONDecoder = JSONDecoder()) throws -> T {
        do {
            return try decoder.decode(type, from: data)
        } catch {
            Self.log.error("flatd's answer did not decode (\(String(describing: T.self), privacy: .public))")
            throw FlatdError.invalidAnswer
        }
    }

    private static let log = Logger(subsystem: "de.ares-empire.arestia", category: "flatd")
}

/// All clients built for one action share this record, including concurrent writes in a fan batch.
nonisolated final class FlatdActionDispatch: Sendable {
    let reportsUnansweredWrite: Bool
    private let written = OSAllocatedUnfairLock(initialState: false)

    init(reportsUnansweredWrite: Bool = true) {
        self.reportsUnansweredWrite = reportsUnansweredWrite
    }

    var writeStarted: Bool { written.withLock { $0 } }
    func startingWrite() { written.withLock { $0 = true } }
}

nonisolated extension FlatdClient {
    #if DEBUG
    private static let logger = Logger(subsystem: "de.ares-empire.arestia", category: "route")

    static func logDispatch(_ request: URLRequest, route: HomeRoute?, deadline: Deadline?) {
        let routeName = route.map { String(describing: $0) } ?? "pairing-code"
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path() ?? ""
        let time = deadline.map { String(format: "%.3f s", max(0, $0.remainingSeconds)) } ?? "no action deadline"
        logger.notice("\(routeName, privacy: .public) \(method, privacy: .public) \(path, privacy: .public) \(time, privacy: .public)")
    }
    #endif
}
