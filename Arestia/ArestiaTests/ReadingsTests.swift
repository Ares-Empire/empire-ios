import Foundation
import Testing
@testable import Arestia

@MainActor
struct ReadingsTests {
    private let route = "GET /api/readings"
    private let from = "2026-02-08T11:00:00.250000Z"
    private let to = "2026-02-08T12:00:00.000000Z"
    private let probe = "ht:probe + #1"

    @Test func readsSamplesAndPlacementsAndSendsOnlyTheRequiredQueryByDefault() async throws {
        let transport = FakeTransport()
        let client = FlatdClient(Flat.pairing(), transport: transport).gated(by: Flat.connection())
        transport.answer(route, body: [
            "from": from, "to": to, "step_s": NSNull(),
            "series": [
                ["id": probe, "field": "temp_c", "points": [["2026-02-08T11:01:00Z", 17.5]]],
                ["id": probe, "field": "humidity_pct", "points": []],
            ],
            "placements": [probe: [
                ["at": "2026-02-08T10:45:00.000000Z", "room": "attic", "note": "Near the stairs", "source": "config"],
                ["at": "2026-02-08T11:30:00.000000Z", "room": NSNull(), "note": NSNull(), "source": "api"],
            ]],
        ])
        let start = try #require(FlatdDate.parse(from))
        let answer = try await client.readings(from: start)
        #expect(answer.from == start)
        #expect(answer.to == FlatdDate.parse(to))
        #expect(answer.stepSeconds == nil)
        #expect(answer.series.map(\.field) == ["temp_c", "humidity_pct"])
        #expect(answer.series[0].id == probe)
        let at = try #require(FlatdDate.parse("2026-02-08T11:01:00Z"))
        #expect(answer.series[0].points == [.sample(at: at, value: 17.5)])
        #expect(answer.series[1].points.isEmpty)
        let placements = try #require(answer.placements[probe])
        #expect(placements.map(\.room) == ["attic", nil])
        #expect(placements.map(\.note) == ["Near the stairs", nil])
        #expect(placements.map(\.source) == ["config", "api"])
        #expect(placements.last?.at == FlatdDate.parse("2026-02-08T11:30:00Z"))
        let request = try #require(transport.sent.last)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + Flat.key)
        let url = try #require(request.url)
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.map(\.name) == ["from"])
        #expect(query.first?.value.flatMap(FlatdDate.parse) == start)
    }

    @Test func readsBucketsAndEncodesRepeatedParameters() async throws {
        let transport = FakeTransport()
        let client = FlatdClient(Flat.pairing(), transport: transport).gated(by: Flat.connection())
        let bucket = "2026-02-08T11:00:00.000000Z"
        transport.answer(route, body: [
            "from": from, "to": to, "step_s": 600,
            "series": [["id": probe, "field": "temp_c", "points": [[bucket, 18, 17.2, 19.1, 4]]]],
            "placements": [probe: []],
        ])
        let start = try #require(FlatdDate.parse(from))
        let end = try #require(FlatdDate.parse(to))
        let answer = try await client.readings(ids: [probe, "trv:test"], fields: ["temp_c", "battery"],
                                               from: start, to: end, stepSeconds: 600, maxPoints: 100)
        let at = try #require(FlatdDate.parse(bucket))
        #expect(answer.stepSeconds == 600)
        #expect(answer.series.first?.points == [.bucket(at: at, mean: 18, min: 17.2, max: 19.1, count: 4)])
        let url = try #require(transport.sent.last?.url)
        #expect(url.absoluteString.contains("%2B"))
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.map(\.name) == ["id", "id", "field", "field", "from", "to", "step_s", "max_points"])
        #expect(query.filter { $0.name == "id" }.compactMap(\.value) == [probe, "trv:test"])
        #expect(query.filter { $0.name == "field" }.compactMap(\.value) == ["temp_c", "battery"])
        #expect(query.first { $0.name == "to" }?.value.flatMap(FlatdDate.parse) == end)
        #expect(query.first { $0.name == "step_s" }?.value == "600")
        #expect(query.first { $0.name == "max_points" }?.value == "100")
    }

    @Test func distinguishesPointLimitFromOtherRefusals() async throws {
        let transport = FakeTransport()
        let client = FlatdClient(Flat.pairing(), transport: transport).gated(by: Flat.connection())
        let start = try #require(FlatdDate.parse(from))
        transport.answer(route, status: 400, body: ["error": "Too many observations.", "points": 150])
        await #expect(throws: FlatdReadings.PointLimit(points: 150, error: "Too many observations.")) {
            try await client.readings(from: start, maxPoints: 100)
        }
        transport.answer(route, status: 400, body: ["error": "Unsupported field."])
        await #expect(throws: FlatdError.failed(status: 400, message: "Unsupported field.")) {
            try await client.readings(fields: ["invented_field"], from: start)
        }
        transport.answer(route, status: 404)
        await #expect(throws: FlatdError.unknown) {
            try await client.readings(ids: ["ht:absent"], from: start)
        }
    }
}
