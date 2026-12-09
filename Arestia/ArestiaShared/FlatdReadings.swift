import Foundation

/// Measured values and placement changes over a time range (flatd v1.9).
nonisolated struct FlatdReadings: Decodable, Sendable {
    let from: Date
    let to: Date
    let stepSeconds: Int?
    let series: [Series]
    let placements: [String: [Placement]]

    enum CodingKeys: String, CodingKey {
        case from, to, series, placements
        case stepSeconds = "step_s"
    }

    struct Series: Decodable, Sendable {
        let id: String
        let field: String
        let points: [Point]
    }

    enum Point: Decodable, Equatable, Sendable {
        case sample(at: Date, value: Double)
        case bucket(at: Date, mean: Double, min: Double, max: Double, count: Int)

        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            let at = try values.decode(Date.self)
            let value = try values.decode(Double.self)
            if values.isAtEnd {
                self = .sample(at: at, value: value)
            } else {
                let min = try values.decode(Double.self)
                let max = try values.decode(Double.self)
                let count = try values.decode(Int.self)
                guard values.isAtEnd else {
                    throw DecodingError.dataCorruptedError(in: values, debugDescription: "Unexpected reading fields")
                }
                self = .bucket(at: at, mean: value, min: min, max: max, count: count)
            }
        }
    }

    struct Placement: Decodable, Sendable {
        let at: Date
        let room: String?
        let note: String?
        let source: String
    }

    /// flatd reports the full point count so a chart can choose a coarser step or shorter range.
    struct PointLimit: Decodable, Equatable, Error {
        let points: Int
        let error: String
    }
}
