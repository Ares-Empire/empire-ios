import Foundation

nonisolated struct SuspendedPayback: Codable, Equatable, Sendable {
    let from: String
    let to: String
}

nonisolated struct AccountsProjection: Codable, Equatable, Sendable {
    struct BalanceRow: Codable, Equatable, Sendable {
        let accountId: String
        let balanceCents: Int?
        let changeCents: Int
        let source: String?
        let sourceDay: String?
    }

    struct Point: Codable, Equatable, Sendable {
        let asOf: String
        let knownCount: Int
        let accountCount: Int
        let totalCents: Int?
        let rows: [BalanceRow]
    }

    struct Month: Codable, Equatable, Sendable {
        let asOf: String
        let knownCount: Int
        let accountCount: Int
        let totalCents: Int?
        let rows: [BalanceRow]
        let openingCents: Int?
        let changeSinceStartCents: Int
        let bookedChangeCents: Int
        let resultCents: Int
        let savingsAndInvestingCents: Int
        let ownTransfersCents: Int
        let paybackAdjustmentCents: Int
        let receiptAndCashEntriesCents: Int
        let coveredCashCents: Int
        let paypalFoldingTimingCents: Int
        let savingsAndInvestingOutCents: Int
        let savingsAndInvestingInCents: Int
        let ownTransfersOutCents: Int
        let ownTransfersInCents: Int
        let notCountedGrossCents: Int
    }

    struct AbsolutePoint: Codable, Equatable, Sendable {
        let asOf: String
        let totalCents: Int?
    }

    struct ChangePoint: Codable, Equatable, Sendable {
        let asOf: String
        let changeSinceStartCents: Int
    }

    struct Transfer: Codable, Equatable, Sendable {
        let paymentId: String
        let accountId: String
        let day: String
        let cents: Int
        let kind: String
        let transferOnly: Bool
    }

    struct Failure: Codable, Equatable, Sendable {
        let code: String
        let paymentId: String?
        let monthKey: String?
    }

    var error: Failure? = nil
    let latest: Point
    let months: [String: Month]
    let absolutePoints: [AbsolutePoint]
    let changePoints: [ChangePoint]
    let transfersByMonth: [String: [Transfer]]

    private enum CodingKeys: String, CodingKey {
        case error, latest, months, absolutePoints, changePoints, transfersByMonth
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        error = try values.decodeIfPresent(Failure.self, forKey: .error)
        latest = try values.decodeIfPresent(Point.self, forKey: .latest)
            ?? Point(asOf: "", knownCount: 0, accountCount: 0, totalCents: nil, rows: [])
        months = try values.decodeIfPresent([String: Month].self, forKey: .months) ?? [:]
        absolutePoints = try values.decodeIfPresent([AbsolutePoint].self, forKey: .absolutePoints) ?? []
        changePoints = try values.decodeIfPresent([ChangePoint].self, forKey: .changePoints) ?? []
        transfersByMonth = try values.decodeIfPresent([String: [Transfer]].self, forKey: .transfersByMonth) ?? [:]
    }
}
