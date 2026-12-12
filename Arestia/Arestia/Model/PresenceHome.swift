import Foundation

nonisolated struct PresenceHome {
    let client: FlatdClient

    struct Snapshot: Decodable, Sendable {
        struct Board: Decodable { let status: String; let reason: String? }
        struct Key: Decodable { let id: String; let state: String; let since: String }
        let board: Board
        let keys: [Key]
        let flatd_spki: Data

        func status(for id: String) -> PresenceLine {
            guard let key = keys.first(where: { $0.id == id }) else { return .missing }
            guard board.status == "healthy", let date = FlatdDate.parse(key.since) else {
                return .unknown(board.reason)
            }
            switch key.state {
            case "here": return .here(date)
            case "not here": return .away(date)
            default: return .unknown(board.reason)
            }
        }
    }

    struct Confirmation {
        let spki: Data
        // A registry read cannot tell when the POST succeeded.
        let enrolledAt: Date?
    }

    private struct Reply: Decodable {
        let key_id: String
        let flatd_spki: Data
        let label: String
    }

    private struct Refusal: Decodable { let error: String }

    enum Failure: Error { case wrongCode, homeRequired, failed }

    func read() async throws -> Snapshot {
        let (data, reply) = try await client.homeResponse("api/presence")
        guard reply.statusCode == 200 else { throw Failure.failed }
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        _ = try PresenceProtocol(spki: snapshot.flatd_spki, pin: client.pin)
        guard snapshot.keys.allSatisfy({ FlatKeyID(hex: $0.id)?.hex == $0.id }) else { throw Failure.failed }
        return snapshot
    }

    /// Only an uncertain write or a duplicate merits a read. Never retry a POST with a single-use code.
    func enrol(code: String, spki: Data, signer: any PresenceKey) async throws -> Confirmation {
        guard client.route == .home else { throw Failure.homeRequired }
        let id = FlatKeyID(spki: spki)
        let proof = try signer.sign(PresenceProtocol.enrolment(pin: client.pin, id: id, code: code))
        let body = try JSONEncoder().encode([
            "name": "Arestia iPhone", "code": code, "spki": spki.base64EncodedString(),
            "proof": TurnOffChallenge.base64URL(proof),
        ])
        do {
            let (data, reply) = try await client.homeResponse("api/presence/key", body: body)
            let message = try? JSONDecoder().decode(Refusal.self, from: data).error
            switch reply.statusCode {
            case 201:
                let accepted = try JSONDecoder().decode(Reply.self, from: data)
                guard accepted.key_id == id.hex, client.pin.matches(spki: accepted.flatd_spki) else {
                    throw Failure.failed
                }
                return Confirmation(spki: accepted.flatd_spki, enrolledAt: .now)
            case 403: throw message == "setup code invalid" ? Failure.wrongCode : Failure.homeRequired
            case 409 where message == "already enrolled": break
            default: throw Failure.failed
            }
        } catch let refusal as Failure { throw refusal }
        catch is CancellationError { throw CancellationError() }
        catch { try Task.checkCancellation() }
        let snapshot = try await read()
        guard snapshot.keys.contains(where: { $0.id == id.hex }) else { throw Failure.failed }
        return Confirmation(spki: snapshot.flatd_spki, enrolledAt: nil)
    }
}
