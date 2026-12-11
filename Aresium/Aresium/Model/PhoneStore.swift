import Foundation
import os
import SwiftData

// The storage: SwiftData, one store per iPhone in Application Support (`Aresium/local/`), with complete file
// protection (readable only while the iPhone is unlocked). The iPhone's own backup includes it.
//
// Migration: a schema version's models are never changed in place once a build with them may have made a store: a
// change adds the next version (copying the models it keeps) and a stage in `LedgerMigrationPlan`, and the typealiases
// below move to it. Version 1 (briefs 15–28) has the payments; version 2 (brief 31) adds the receipts, a lightweight
// stage (a new model only); version 3 (brief 33) gives receipts a direction, a kind, where cash was paid from and the
// shop as read, and adds the shop-name corrections, a lightweight stage too (a new model, attributes with defaults);
// version 4 (brief 36) gives one's own categories their icon and colour, a lightweight stage (attributes with defaults;
// the looks themselves are chosen when the store is opened); version 5 (brief 43) adds payment names and name rules,
// also lightweight; version 6 (brief 69) adds home sides and other-side offers, assigned once at opening. The older versions' models stay below, unchanged, so their stores are recognised and moved on
// version 7 (brief 202) adds optional payback link data on payments, also lightweight.
// (`ReceiptBookTests` opens one made by version 1's code,
// `ReceiptCorrectionTests` one made by version 2's, `OwnCategoryLookTests` one made by version 3's).

nonisolated enum LedgerSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int

        init(_ value: LedgerPayment) {
            id = value.id
            key = LedgerPayment.key(account: value.account, source: value.source, externalId: value.externalId)
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int

        init(id: String, customName: String?, order: Int) {
            self.id = id
            self.customName = customName
            self.order = order
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }
}

/// Version 2 (brief 31): version 1's models as they were, and the receipts.
nonisolated enum LedgerSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int

        init(_ value: LedgerPayment) {
            id = value.id
            key = LedgerPayment.key(account: value.account, source: value.source, externalId: value.externalId)
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int

        init(id: String, customName: String?, order: Int) {
            self.id = id
            self.customName = customName
            self.order = order
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
        }
    }
}

/// Version 3 (brief 33): version 2's models as they were, the receipts with `direction`, `kind`, `paidFrom` and
/// `shopAsRead` (each with a default, so version 2's receipts move on by themselves), and the shop-name corrections.
nonisolated enum LedgerSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self, ShopName.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int

        init(_ value: LedgerPayment) {
            id = value.id
            key = LedgerPayment.key(account: value.account, source: value.source, externalId: value.externalId)
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int

        init(id: String, customName: String?, order: Int) {
            self.id = id
            self.customName = customName
            self.order = order
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date
        /// `ReceiptDirection`'s raw value: "out" (a purchase), or "in" (cash received, entered by hand).
        var direction: String = "out"
        /// `ReceiptKind`'s raw value: "receipt" (scanned or picked) or "manual" (typed by hand).
        var kind: String = "receipt"
        /// Cash out: the withdrawal payment or received-cash entry it was paid from; nil: automatic.
        var paidFrom: String? = nil
        /// The shop's name as the engine read it (a later change of the shop teaches the name, `ShopNames`).
        var shopAsRead: String? = nil

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
            direction = value.direction.rawValue
            kind = value.kind.rawValue
            paidFrom = value.paidFrom
            shopAsRead = value.shopAsRead
        }
    }

    /// A shop's name as the person corrected it (brief 33): the shop as read, normalised (`ShopNames.key`), and the
    /// name they typed. The next receipt read the same way shows that name.
    @Model final class ShopName {
        @Attribute(.unique) var read: String
        var name: String
        var saved: Date

        init(read: String, name: String, saved: Date) {
            self.read = read
            self.name = name
            self.saved = saved
        }
    }
}

/// Version 4 (brief 36): version 3's models as they were, and one's own categories with the icon and colour chosen
/// when each was made (`OwnCategoryLook`; nil for a default category, and until the store is opened once).
nonisolated enum LedgerSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self, ShopName.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int

        init(_ value: LedgerPayment) {
            id = value.id
            key = LedgerPayment.key(account: value.account, source: value.source, externalId: value.externalId)
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name and its look).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int
        /// One's own category: its icon (an engine icon name, drawn by `CategorySymbol`) and colour (`#RRGGBB`), chosen
        /// when it was made and kept so it never changes. Nil for a default category (the engine's look).
        var icon: String? = nil
        var color: String? = nil

        init(id: String, customName: String?, order: Int, look: CategoryLook? = nil) {
            self.id = id
            self.customName = customName
            self.order = order
            icon = look?.icon
            color = look?.color
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date
        /// `ReceiptDirection`'s raw value: "out" (a purchase), or "in" (cash received, entered by hand).
        var direction: String = "out"
        /// `ReceiptKind`'s raw value: "receipt" (scanned or picked) or "manual" (typed by hand).
        var kind: String = "receipt"
        /// Cash out: the withdrawal payment or received-cash entry it was paid from; nil: automatic.
        var paidFrom: String? = nil
        /// The shop's name as the engine read it (a later change of the shop teaches the name, `ShopNames`).
        var shopAsRead: String? = nil

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
            direction = value.direction.rawValue
            kind = value.kind.rawValue
            paidFrom = value.paidFrom
            shopAsRead = value.shopAsRead
        }
    }

    /// A shop's name as the person corrected it (brief 33): the shop as read, normalised (`ShopNames.key`), and the
    /// name they typed. The next receipt read the same way shows that name.
    @Model final class ShopName {
        @Attribute(.unique) var read: String
        var name: String
        var saved: Date

        init(read: String, name: String, saved: Date) {
            self.read = read
            self.name = name
            self.saved = saved
        }
    }
}

/// Version 5 (brief 43): payment names and merchant name rules; earlier models stay unchanged.
nonisolated enum LedgerSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self, ShopName.self, PaymentName.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int
        /// The name for this payment alone; nil lets the shop rule apply.
        var ownName: String? = nil

        init(_ value: LedgerPayment) {
            id = value.id
            key = LedgerPayment.key(account: value.account, source: value.source, externalId: value.externalId)
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
            ownName = value.ownName
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name and its look).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int
        /// One's own category: its icon (an engine icon name, drawn by `CategorySymbol`) and colour (`#RRGGBB`), chosen
        /// when it was made and kept so it never changes. Nil for a default category (the engine's look).
        var icon: String? = nil
        var color: String? = nil

        init(id: String, customName: String?, order: Int, look: CategoryLook? = nil) {
            self.id = id
            self.customName = customName
            self.order = order
            icon = look?.icon
            color = look?.color
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date
        /// `ReceiptDirection`'s raw value: "out" (a purchase), or "in" (cash received, entered by hand).
        var direction: String = "out"
        /// `ReceiptKind`'s raw value: "receipt" (scanned or picked) or "manual" (typed by hand).
        var kind: String = "receipt"
        /// Cash out: the withdrawal payment or received-cash entry it was paid from; nil: automatic.
        var paidFrom: String? = nil
        /// The shop's name as the engine read it (a later change of the shop teaches the name, `ShopNames`).
        var shopAsRead: String? = nil

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
            direction = value.direction.rawValue
            kind = value.kind.rawValue
            paidFrom = value.paidFrom
            shopAsRead = value.shopAsRead
        }
    }

    /// A shop's name as the person corrected it (brief 33): the shop as read, normalised (`ShopNames.key`), and the
    /// name they typed. The next receipt read the same way shows that name.
    @Model final class ShopName {
        @Attribute(.unique) var read: String
        var name: String
        var saved: Date

        init(read: String, name: String, saved: Date) {
            self.read = read
            self.name = name
            self.saved = saved
        }
    }
    /// A payment name for every bank payment with the engine's merchant key.
    @Model final class PaymentName {
        @Attribute(.unique) var merchant: String
        var name: String

        init(merchant: String, name: String) {
            self.merchant = merchant
            self.name = name
        }
    }

}

/// Version 6 (brief 69): categories keep their home side and whether the other side offers them.
nonisolated enum LedgerSchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self, ShopName.self, PaymentName.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int
        /// The name for this payment alone; nil lets the shop rule apply.
        var ownName: String? = nil

        init(_ value: LedgerPayment) {
            id = value.id
            key = LedgerPayment.key(account: value.account, source: value.source, externalId: value.externalId)
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
            ownName = value.ownName
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name and its look).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int
        /// One's own category: its icon (an engine icon name, drawn by `CategorySymbol`) and colour (`#RRGGBB`), chosen
        /// when it was made and kept so it never changes. Nil for a default category (the engine's look).
        var icon: String? = nil
        var color: String? = nil

        /// Only one's own category stores a home side; defaults use the engine's catalog.
        var side: String? = nil
        var otherSide: Bool = false
        /// Internal, once-only migration marker: removing otherSide must survive reopening an older store.
        var sidesAssigned: Bool = false

        init(id: String, customName: String?, order: Int, look: CategoryLook? = nil, side: String? = nil, otherSide: Bool = false,
             sidesAssigned: Bool = true) {
            self.id = id
            self.customName = customName
            self.order = order
            icon = look?.icon
            color = look?.color
            self.side = side
            self.otherSide = otherSide
            self.sidesAssigned = sidesAssigned
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date
        /// `ReceiptDirection`'s raw value: "out" (a purchase), or "in" (cash received, entered by hand).
        var direction: String = "out"
        /// `ReceiptKind`'s raw value: "receipt" (scanned or picked) or "manual" (typed by hand).
        var kind: String = "receipt"
        /// Cash out: the withdrawal payment or received-cash entry it was paid from; nil: automatic.
        var paidFrom: String? = nil
        /// The shop's name as the engine read it (a later change of the shop teaches the name, `ShopNames`).
        var shopAsRead: String? = nil

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
            direction = value.direction.rawValue
            kind = value.kind.rawValue
            paidFrom = value.paidFrom
            shopAsRead = value.shopAsRead
        }
    }

    /// A shop's name as the person corrected it (brief 33): the shop as read, normalised (`ShopNames.key`), and the
    /// name they typed. The next receipt read the same way shows that name.
    @Model final class ShopName {
        @Attribute(.unique) var read: String
        var name: String
        var saved: Date

        init(read: String, name: String, saved: Date) {
            self.read = read
            self.name = name
            self.saved = saved
        }
    }
    /// A payment name for every bank payment with the engine's merchant key.
    @Model final class PaymentName {
        @Attribute(.unique) var merchant: String
        var name: String

        init(merchant: String, name: String) {
            self.merchant = merchant
            self.name = name
        }
    }

}

/// Version 7 (brief 202): payments keep their hand-made payback links.
nonisolated enum LedgerSchemaV7: VersionedSchema {
    static let versionIdentifier = Schema.Version(7, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self, ShopName.self, PaymentName.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int
        /// The name for this payment alone; nil lets the shop rule apply.
        var ownName: String? = nil
        /// Schema 7: positive decimal euros, on the incoming payment only.
        var paybackData: Data? = nil

        var paysBack: [LedgerPayback]? {
            get { paybackData.flatMap { try? JSONDecoder().decode([LedgerPayback].self, from: $0) } }
            set { paybackData = newValue.flatMap { try? JSONEncoder().encode($0) } }
        }

        init(_ value: LedgerPayment) {
            id = value.id
            key = LedgerPayment.key(account: value.account, source: value.source, externalId: value.externalId)
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
            ownName = value.ownName
            paysBack = value.paysBack
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name and its look).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int
        /// One's own category: its icon (an engine icon name, drawn by `CategorySymbol`) and colour (`#RRGGBB`), chosen
        /// when it was made and kept so it never changes. Nil for a default category (the engine's look).
        var icon: String? = nil
        var color: String? = nil

        /// Only one's own category stores a home side; defaults use the engine's catalog.
        var side: String? = nil
        var otherSide: Bool = false
        /// Internal, once-only migration marker: removing otherSide must survive reopening an older store.
        var sidesAssigned: Bool = false

        init(id: String, customName: String?, order: Int, look: CategoryLook? = nil, side: String? = nil, otherSide: Bool = false,
             sidesAssigned: Bool = true) {
            self.id = id
            self.customName = customName
            self.order = order
            icon = look?.icon
            color = look?.color
            self.side = side
            self.otherSide = otherSide
            self.sidesAssigned = sidesAssigned
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date
        /// `ReceiptDirection`'s raw value: "out" (a purchase), or "in" (cash received, entered by hand).
        var direction: String = "out"
        /// `ReceiptKind`'s raw value: "receipt" (scanned or picked) or "manual" (typed by hand).
        var kind: String = "receipt"
        /// Cash out: the withdrawal payment or received-cash entry it was paid from; nil: automatic.
        var paidFrom: String? = nil
        /// The shop's name as the engine read it (a later change of the shop teaches the name, `ShopNames`).
        var shopAsRead: String? = nil

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
            direction = value.direction.rawValue
            kind = value.kind.rawValue
            paidFrom = value.paidFrom
            shopAsRead = value.shopAsRead
        }
    }

    /// A shop's name as the person corrected it (brief 33): the shop as read, normalised (`ShopNames.key`), and the
    /// name they typed. The next receipt read the same way shows that name.
    @Model final class ShopName {
        @Attribute(.unique) var read: String
        var name: String
        var saved: Date

        init(read: String, name: String, saved: Date) {
            self.read = read
            self.name = name
            self.saved = saved
        }
    }
    /// A payment name for every bank payment with the engine's merchant key.
    @Model final class PaymentName {
        @Attribute(.unique) var merchant: String
        var name: String

        init(merchant: String, name: String) {
            self.merchant = merchant
            self.name = name
        }
    }

}

nonisolated enum LedgerSchemaV8: VersionedSchema {
    static let versionIdentifier = Schema.Version(8, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self, ShopName.self, PaymentName.self, FixedCostExclusion.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int
        /// The name for this payment alone; nil lets the shop rule apply.
        var ownName: String? = nil
        /// Schema 7: positive decimal euros, on the incoming payment only.
        var paybackData: Data? = nil

        var paysBack: [LedgerPayback]? {
            get { paybackData.flatMap { try? JSONDecoder().decode([LedgerPayback].self, from: $0) } }
            set { paybackData = newValue.flatMap { try? JSONEncoder().encode($0) } }
        }

        init(_ value: LedgerPayment) {
            id = value.id
            key = LedgerPayment.key(account: value.account, source: value.source, externalId: value.externalId)
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
            ownName = value.ownName
            paysBack = value.paysBack
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name and its look).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int
        /// One's own category: its icon (an engine icon name, drawn by `CategorySymbol`) and colour (`#RRGGBB`), chosen
        /// when it was made and kept so it never changes. Nil for a default category (the engine's look).
        var icon: String? = nil
        var color: String? = nil

        /// Only one's own category stores a home side; defaults use the engine's catalog.
        var side: String? = nil
        var otherSide: Bool = false
        /// Internal, once-only migration marker: removing otherSide must survive reopening an older store.
        var sidesAssigned: Bool = false

        init(id: String, customName: String?, order: Int, look: CategoryLook? = nil, side: String? = nil, otherSide: Bool = false,
             sidesAssigned: Bool = true) {
            self.id = id
            self.customName = customName
            self.order = order
            icon = look?.icon
            color = look?.color
            self.side = side
            self.otherSide = otherSide
            self.sidesAssigned = sidesAssigned
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date
        /// `ReceiptDirection`'s raw value: "out" (a purchase), or "in" (cash received, entered by hand).
        var direction: String = "out"
        /// `ReceiptKind`'s raw value: "receipt" (scanned or picked) or "manual" (typed by hand).
        var kind: String = "receipt"
        /// Cash out: the withdrawal payment or received-cash entry it was paid from; nil: automatic.
        var paidFrom: String? = nil
        /// The shop's name as the engine read it (a later change of the shop teaches the name, `ShopNames`).
        var shopAsRead: String? = nil

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
            direction = value.direction.rawValue
            kind = value.kind.rawValue
            paidFrom = value.paidFrom
            shopAsRead = value.shopAsRead
        }
    }

    /// A shop's name as the person corrected it (brief 33): the shop as read, normalised (`ShopNames.key`), and the
    /// name they typed. The next receipt read the same way shows that name.
    @Model final class ShopName {
        @Attribute(.unique) var read: String
        var name: String
        var saved: Date

        init(read: String, name: String, saved: Date) {
            self.read = read
            self.name = name
            self.saved = saved
        }
    }
    /// A payment name for every bank payment with the engine's merchant key.
    @Model final class PaymentName {
        @Attribute(.unique) var merchant: String
        var name: String

        init(merchant: String, name: String) {
            self.merchant = merchant
            self.name = name
        }
    }

    /// A person's exclusion of one detected series, independent of amount and shown name.
    @Model final class FixedCostExclusion {
        @Attribute(.unique) var id: String
        var key: String
        var side: String
        var cadence: String
        var anchor: String

        init(_ mark: FixedCostMark) {
            id = mark.id
            key = mark.key
            side = mark.side.rawValue
            cadence = mark.cadence.rawValue
            anchor = mark.anchor
        }
    }

}

nonisolated enum LedgerSchemaV9: VersionedSchema {
    static let versionIdentifier = Schema.Version(9, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self, ShopName.self, PaymentName.self, FixedCostExclusion.self, ImportRecord.self, DeletedImport.self, PendingFollowUp.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int
        /// The name for this payment alone; nil lets the shop rule apply.
        var ownName: String? = nil
        /// Schema 7: positive decimal euros, on the incoming payment only.
        var paybackData: Data? = nil
        var keyImportsData: Data? = nil
        var bankBalance: String? = nil
        var checkAgainst: [String] = []

        var keyImports: [String: [UUID]] {
            get { (keyImportsData.flatMap { try? JSONDecoder().decode([String: [UUID]].self, from: $0) }) ?? [:] }
            set { keyImportsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
        }

        var importIDs: [UUID] {
            LedgerPayment.importIDs(in: keyImports, primaryKey: key)
        }

        var paysBack: [LedgerPayback]? {
            get { paybackData.flatMap { try? JSONDecoder().decode([LedgerPayback].self, from: $0) } }
            set { paybackData = newValue.flatMap { try? JSONEncoder().encode($0) } }
        }

        init(_ value: LedgerPayment) {
            id = value.id
            key = value.key
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
            ownName = value.ownName
            paysBack = value.paysBack
            keyImports = value.keyImports ?? [:]
            bankBalance = value.bankBalance
            checkAgainst = value.checkAgainst ?? []
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name and its look).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int
        /// One's own category: its icon (an engine icon name, drawn by `CategorySymbol`) and colour (`#RRGGBB`), chosen
        /// when it was made and kept so it never changes. Nil for a default category (the engine's look).
        var icon: String? = nil
        var color: String? = nil

        /// Only one's own category stores a home side; defaults use the engine's catalog.
        var side: String? = nil
        var otherSide: Bool = false
        /// Internal, once-only migration marker: removing otherSide must survive reopening an older store.
        var sidesAssigned: Bool = false

        init(id: String, customName: String?, order: Int, look: CategoryLook? = nil, side: String? = nil, otherSide: Bool = false,
             sidesAssigned: Bool = true) {
            self.id = id
            self.customName = customName
            self.order = order
            icon = look?.icon
            color = look?.color
            self.side = side
            self.otherSide = otherSide
            self.sidesAssigned = sidesAssigned
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date
        /// `ReceiptDirection`'s raw value: "out" (a purchase), or "in" (cash received, entered by hand).
        var direction: String = "out"
        /// `ReceiptKind`'s raw value: "receipt" (scanned or picked) or "manual" (typed by hand).
        var kind: String = "receipt"
        /// Cash out: the withdrawal payment or received-cash entry it was paid from; nil: automatic.
        var paidFrom: String? = nil
        /// The shop's name as the engine read it (a later change of the shop teaches the name, `ShopNames`).
        var shopAsRead: String? = nil

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
            direction = value.direction.rawValue
            kind = value.kind.rawValue
            paidFrom = value.paidFrom
            shopAsRead = value.shopAsRead
        }
    }

    /// A shop's name as the person corrected it (brief 33): the shop as read, normalised (`ShopNames.key`), and the
    /// name they typed. The next receipt read the same way shows that name.
    @Model final class ShopName {
        @Attribute(.unique) var read: String
        var name: String
        var saved: Date

        init(read: String, name: String, saved: Date) {
            self.read = read
            self.name = name
            self.saved = saved
        }
    }
    /// A payment name for every bank payment with the engine's merchant key.
    @Model final class PaymentName {
        @Attribute(.unique) var merchant: String
        var name: String

        init(merchant: String, name: String) {
            self.merchant = merchant
            self.name = name
        }
    }

    /// A person's exclusion of one detected series, independent of amount and shown name.
    @Model final class FixedCostExclusion {
        @Attribute(.unique) var id: String
        var key: String
        var side: String
        var cadence: String
        var anchor: String

        init(_ mark: FixedCostMark) {
            id = mark.id
            key = mark.key
            side = mark.side.rawValue
            cadence = mark.cadence.rawValue
            anchor = mark.anchor
        }
    }

    @Model final class ImportRecord {
        @Attribute(.unique) var id: UUID
        var account: String
        var fileName: String?
        var importedAt: Date
        var earlier: Bool
        var newCount: Int
        var alreadyCount: Int
        var markedCount: Int

        init(_ record: LedgerImport) {
            id = record.id
            account = record.account
            fileName = record.fileName
            importedAt = record.importedAt
            earlier = record.earlier
            newCount = record.newCount
            alreadyCount = record.alreadyCount
            markedCount = record.markedCount
        }

        var value: LedgerImport {
            LedgerImport(id: id, account: account, fileName: fileName, importedAt: importedAt, earlier: earlier,
                         newCount: newCount, alreadyCount: alreadyCount, markedCount: markedCount)
        }
    }

    @Model final class DeletedImport {
        @Attribute(.unique) var id: UUID

        init(id: UUID) { self.id = id }
    }

    @Model final class PendingFollowUp {
        @Attribute(.unique) var id: UUID
        var kind: String
        var importID: UUID?
        var createdAt: Date
        /// Membership can later grow or shrink. Keep the original scope of the receipt match here.
        var paymentIDs: [String]

        init(importID: UUID? = nil, paymentIDs: [String] = [], at date: Date = .now) {
            id = UUID()
            kind = importID == nil ? FollowUpKind.sort.rawValue : FollowUpKind.sortAndMatch.rawValue
            self.importID = importID
            createdAt = date
            self.paymentIDs = paymentIDs
        }
    }
}

nonisolated enum LedgerSchemaV10: VersionedSchema {
    static let versionIdentifier = Schema.Version(10, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, Payment.self, Chosen.self, Rule.self, Layout.self, Receipt.self, ShopName.self, PaymentName.self, FixedCostExclusion.self, ImportRecord.self, DeletedImport.self, PendingFollowUp.self, DeletedBookingSpan.self]
    }

    /// A bank account, card or PayPal account the person imported from.
    @Model final class Account {
        /// The account's key (`AccountKey`): "iban:DE…", "paypal", "bank:<profile>…", "layout:<header>".
        @Attribute(.unique) var id: String
        var name: String
        var iban: String?
        var bank: String?
        var currency: String?
        var typedBalanceData: Data? = nil

        var hasMalformedTypedBalance: Bool { typedBalanceData != nil && typedBalance == nil }

        var typedBalance: TypedBalance? {
            get { typedBalanceData.flatMap { try? JSONDecoder().decode(TypedBalance.self, from: $0) } }
            set { typedBalanceData = newValue.flatMap { try? JSONEncoder().encode($0) } }
        }

        init(id: String, name: String, iban: String?, bank: String?, currency: String?) {
            self.id = id
            self.name = name
            self.iban = iban
            self.bank = bank
            self.currency = currency
        }
    }

    /// One payment. Unique by (account, source, `externalId`), kept as `key`.
    @Model final class Payment {
        @Attribute(.unique) var id: String
        @Attribute(.unique) var key: String
        var account: String
        /// "bank" or "paypal".
        var source: String
        var externalId: String
        /// `YYYY-MM-DD`.
        var bookingDate: String
        var valueDate: String?
        /// The bank's amount as a decimal string ("-12.30"); negative = money out.
        var amount: String
        var currency: String
        var text: String
        var counterparty: String?
        /// The other party's IBAN, where the file has one (the own-transfer proof).
        var counterpartyIban: String?
        var balance: String?
        /// The bank's original row, as JSON.
        var raw: Data
        /// A category id (a default one, a built-in, or "custom-…"), or nil: not sorted.
        var category: String?
        /// Who set the category: `CategorySource`'s raw value.
        var categorySource: String
        /// Extra ("Add") categories it is also listed under.
        var extraCategories: [String]
        /// The order it was added in, so payments of one day keep their order.
        var sequence: Int
        /// The name for this payment alone; nil lets the shop rule apply.
        var ownName: String? = nil
        /// Schema 7: positive decimal euros, on the incoming payment only.
        var paybackData: Data? = nil
        var keyImportsData: Data? = nil
        var bankBalance: String? = nil
        var checkAgainst: [String] = []

        var balanceEvidenceData: Data? = nil

        var decodedBalanceEvidence: [ImportBalanceEvidence]? {
            balanceEvidenceData.flatMap { try? JSONDecoder().decode([ImportBalanceEvidence].self, from: $0) }
        }

        var hasMalformedBalanceEvidence: Bool { balanceEvidenceData != nil && decodedBalanceEvidence == nil }

        var balanceEvidence: [ImportBalanceEvidence] {
            get { decodedBalanceEvidence ?? [] }
            set { balanceEvidenceData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
        }

        var decodedKeyImports: [String: [UUID]]? {
            keyImportsData.flatMap { try? JSONDecoder().decode([String: [UUID]].self, from: $0) }
        }

        var keyImports: [String: [UUID]] {
            get { decodedKeyImports ?? [:] }
            set { keyImportsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
        }

        var importIDs: [UUID] {
            LedgerPayment.importIDs(in: keyImports, primaryKey: key)
        }

        var paysBack: [LedgerPayback]? {
            get { paybackData.flatMap { try? JSONDecoder().decode([LedgerPayback].self, from: $0) } }
            set { paybackData = newValue.flatMap { try? JSONEncoder().encode($0) } }
        }

        init(_ value: LedgerPayment) {
            id = value.id
            key = value.key
            account = value.account
            source = value.source
            externalId = value.externalId
            bookingDate = value.bookingDate
            valueDate = value.valueDate
            amount = value.amount
            currency = value.currency
            text = value.text
            counterparty = value.counterparty
            counterpartyIban = value.counterpartyIban
            balance = value.balance
            raw = (try? JSONEncoder().encode(value.raw ?? .null)) ?? Data("null".utf8)
            category = value.category
            categorySource = value.categorySource.rawValue
            extraCategories = value.extraCategories
            sequence = value.sequence
            ownName = value.ownName
            paysBack = value.paysBack
            keyImports = value.keyImports ?? [:]
            bankBalance = value.bankBalance
            balanceEvidence = value.balanceEvidence ?? []
            checkAgainst = value.checkAgainst ?? []
        }
    }

    /// A category the person chose: a default one by id, or their own (`custom-…`, with its name and its look).
    @Model final class Chosen {
        @Attribute(.unique) var id: String
        var customName: String?
        var order: Int
        /// One's own category: its icon (an engine icon name, drawn by `CategorySymbol`) and colour (`#RRGGBB`), chosen
        /// when it was made and kept so it never changes. Nil for a default category (the engine's look).
        var icon: String? = nil
        var color: String? = nil

        /// Only one's own category stores a home side; defaults use the engine's catalog.
        var side: String? = nil
        var otherSide: Bool = false
        /// Internal, once-only migration marker: removing otherSide must survive reopening an older store.
        var sidesAssigned: Bool = false

        init(id: String, customName: String?, order: Int, look: CategoryLook? = nil, side: String? = nil, otherSide: Bool = false,
             sidesAssigned: Bool = true) {
            self.id = id
            self.customName = customName
            self.order = order
            icon = look?.icon
            color = look?.color
            self.side = side
            self.otherSide = otherSide
            self.sidesAssigned = sidesAssigned
        }
    }

    /// A learned rule: payments of this merchant (the engine's `merchantKey`) go to this category.
    @Model final class Rule {
        @Attribute(.unique) var merchant: String
        var category: String

        init(merchant: String, category: String) {
            self.merchant = merchant
            self.category = category
        }
    }

    /// A CSV layout the person confirmed from a guess (never a known bank's layout, which would freeze it).
    @Model final class Layout {
        /// The separator and header row it is recognised by: a newer confirmation of the same table replaces it.
        @Attribute(.unique) var id: String
        var layout: Data
        var savedAt: Date

        init(id: String, layout: Data, savedAt: Date) {
            self.id = id
            self.layout = layout
            self.savedAt = savedAt
        }
    }

    /// A receipt the person scanned or picked as a photo and checked (brief 31): what was read and confirmed, never
    /// the image.
    @Model final class Receipt {
        @Attribute(.unique) var id: String
        /// The purchase day, `YYYY-MM-DD`, and its time (`HH:MM`) when the receipt printed one.
        var date: String
        var time: String?
        var shop: String?
        /// The amount paid as a decimal string ("27.65"), in `currency`.
        var total: String
        /// ISO 4217 ("EUR").
        var currency: String
        /// A cash receipt in another currency: what it cost in euros, as the person typed it (decimal string).
        var euroAmount: String?
        /// `ReceiptMethod`'s raw value: "card" or "cash".
        var method: String
        /// A category id, or nil: not sorted. Who set it: `CategorySource`'s raw value.
        var category: String?
        var categorySource: String
        /// The receipt's lines as the engine read them, top to bottom (what is kept instead of a photo).
        var rows: [String]
        /// "code" when the register's QR code was read, else "text".
        var from: String
        /// The bank payment it is joined to; nil while it waits (card) or for cash.
        var paymentID: String?
        /// Payments the person said are not this receipt's: never offered for it again.
        var declined: [String]
        var created: Date
        /// `ReceiptDirection`'s raw value: "out" (a purchase), or "in" (cash received, entered by hand).
        var direction: String = "out"
        /// `ReceiptKind`'s raw value: "receipt" (scanned or picked) or "manual" (typed by hand).
        var kind: String = "receipt"
        /// Cash out: the withdrawal payment or received-cash entry it was paid from; nil: automatic.
        var paidFrom: String? = nil
        /// The shop's name as the engine read it (a later change of the shop teaches the name, `ShopNames`).
        var shopAsRead: String? = nil

        init(_ value: LedgerReceipt) {
            id = value.id
            date = value.date
            time = value.time
            shop = value.shop
            total = value.total
            currency = value.currency
            euroAmount = value.euroAmount
            method = value.method.rawValue
            category = value.category
            categorySource = value.categorySource.rawValue
            rows = value.rows
            from = value.from
            paymentID = value.paymentID
            declined = value.declined
            created = value.created
            direction = value.direction.rawValue
            kind = value.kind.rawValue
            paidFrom = value.paidFrom
            shopAsRead = value.shopAsRead
        }
    }

    /// A shop's name as the person corrected it (brief 33): the shop as read, normalised (`ShopNames.key`), and the
    /// name they typed. The next receipt read the same way shows that name.
    @Model final class ShopName {
        @Attribute(.unique) var read: String
        var name: String
        var saved: Date

        init(read: String, name: String, saved: Date) {
            self.read = read
            self.name = name
            self.saved = saved
        }
    }
    /// A payment name for every bank payment with the engine's merchant key.
    @Model final class PaymentName {
        @Attribute(.unique) var merchant: String
        var name: String

        init(merchant: String, name: String) {
            self.merchant = merchant
            self.name = name
        }
    }

    /// A person's exclusion of one detected series, independent of amount and shown name.
    @Model final class FixedCostExclusion {
        @Attribute(.unique) var id: String
        var key: String
        var side: String
        var cadence: String
        var anchor: String

        init(_ mark: FixedCostMark) {
            id = mark.id
            key = mark.key
            side = mark.side.rawValue
            cadence = mark.cadence.rawValue
            anchor = mark.anchor
        }
    }

    @Model final class ImportRecord {
        @Attribute(.unique) var id: UUID
        var account: String
        var fileName: String?
        var importedAt: Date
        var earlier: Bool
        var newCount: Int
        var alreadyCount: Int
        var markedCount: Int
        var isLeftOut: Bool = false
        var balanceBreakFirstDay: String?
        var balanceBreakLastDay: String?
        var skippedBookedCount: Int?

        fileprivate init(migratingAccount account: String, newCount: Int) {
            id = UUID()
            self.account = account
            fileName = nil
            importedAt = .distantPast
            earlier = true
            self.newCount = newCount
            alreadyCount = 0
            markedCount = 0
        }

        init(_ record: LedgerImport) {
            id = record.id
            account = record.account
            fileName = record.fileName
            importedAt = record.importedAt
            earlier = record.earlier
            newCount = record.newCount
            alreadyCount = record.alreadyCount
            markedCount = record.markedCount
            isLeftOut = record.isLeftOut
            balanceBreakFirstDay = record.balanceBreakFirstDay
            balanceBreakLastDay = record.balanceBreakLastDay
            skippedBookedCount = record.skippedBookedCount
        }

        var value: LedgerImport {
            LedgerImport(id: id, account: account, fileName: fileName, importedAt: importedAt, earlier: earlier,
                         newCount: newCount, alreadyCount: alreadyCount, markedCount: markedCount, isLeftOut: isLeftOut,
                         balanceBreakFirstDay: balanceBreakFirstDay, balanceBreakLastDay: balanceBreakLastDay,
                         skippedBookedCount: skippedBookedCount)
        }
    }

    @Model final class DeletedBookingSpan {
        var account: String
        var currency: String
        var firstDay: String
        var lastDay: String

        init(_ value: DeletionGap) {
            account = value.account
            currency = value.currency
            firstDay = value.firstDay
            lastDay = value.lastDay
        }

        var value: DeletionGap {
            DeletionGap(account: account, currency: currency, firstDay: firstDay, lastDay: lastDay)
        }
    }

    @Model final class DeletedImport {
        @Attribute(.unique) var id: UUID

        init(id: UUID) { self.id = id }
    }

    @Model final class PendingFollowUp {
        @Attribute(.unique) var id: UUID
        var kind: String
        var importID: UUID?
        var createdAt: Date
        /// Membership can later grow or shrink. Keep the original scope of the receipt match here.
        var paymentIDs: [String]

        init(importID: UUID? = nil, paymentIDs: [String] = [], at date: Date = .now) {
            id = UUID()
            kind = importID == nil ? FollowUpKind.sort.rawValue : FollowUpKind.sortAndMatch.rawValue
            self.importID = importID
            createdAt = date
            self.paymentIDs = paymentIDs
        }
    }
}

private extension LedgerSchemaV10 {
    struct MigratedBalanceEvidence: Encodable {
        let cents: Int
        let suppliers: [UUID]
    }

    static func migrateImportsAndBalances(in context: ModelContext) throws {
        let payments = try context.fetch(FetchDescriptor<Payment>())
        var imports = try context.fetch(FetchDescriptor<ImportRecord>())
        // Builds 33 and 34 saved V9 before assigning Earlier imports. An unreadable payload is damage.
        if imports.isEmpty, payments.allSatisfy({ $0.keyImportsData == nil || $0.decodedKeyImports?.isEmpty == true }) {
            for (account, rows) in Dictionary(grouping: payments, by: \.account) {
                let record = ImportRecord(migratingAccount: account, newCount: rows.count)
                imports.append(record)
                context.insert(record)
                for payment in rows { payment.keyImports = [payment.key: [record.id]] }
            }
        }
        let records = Dictionary(uniqueKeysWithValues: imports.map { ($0.id, $0) })
        for payment in payments where payment.source == "bank" {
            let key = [payment.account, payment.source, payment.externalId].joined(separator: "\u{1F}")
            // Only an Earlier record owning the original key can establish the balance's supplier.
            guard key == payment.key, let supplier = payment.keyImports[key]?.first(where: { id in
                records[id]?.earlier == true && records[id]?.account == payment.account
            }), let amount = payment.bankBalance ?? migrationBankGivenBalance(payment),
                let cents = migrationExactCents(amount) else { continue }
            payment.balanceEvidenceData = try JSONEncoder().encode([MigratedBalanceEvidence(cents: cents, suppliers: [supplier])])
        }
        if context.hasChanges { try context.save() }
    }

    static func migrationBankGivenBalance(_ payment: Payment) -> String? {
        guard let balance = payment.balance,
              case .object(let fields) = try? JSONDecoder().decode(JSONValue.self, from: payment.raw),
              fields[":61:"] == nil, !(fields["Amt"] != nil && (fields["BookgDt"] != nil || fields["ValDt"] != nil)),
              !fields.isEmpty, fields.values.allSatisfy({ if case .string = $0 { return true }; return false })
        else { return nil }
        return balance
    }

    static func migrationExactCents(_ amount: String) -> Int? {
        guard amount.wholeMatch(of: /-?\d+(\.\d+)?/) != nil else { return nil }
        let negative = amount.hasPrefix("-")
        let pieces = amount.dropFirst(negative ? 1 : 0).split(separator: ".")
        let fraction = pieces.count == 2 ? pieces[1] : ""
        guard fraction.dropFirst(2).allSatisfy({ $0 == "0" }) else { return nil }
        let digits = String(pieces[0]) + String(fraction.prefix(2)) + String(repeating: "0", count: max(0, 2 - fraction.count))
        guard let cents = Int(digits), cents <= 9_007_199_254_740_991 else { return nil }
        return negative ? -cents : cents
    }
}

nonisolated enum LedgerMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [LedgerSchemaV1.self, LedgerSchemaV2.self, LedgerSchemaV3.self, LedgerSchemaV4.self, LedgerSchemaV5.self, LedgerSchemaV6.self, LedgerSchemaV7.self, LedgerSchemaV8.self, LedgerSchemaV9.self, LedgerSchemaV10.self]
    }
    /// Earlier stages are lightweight. Versions 2 and 8 only add a model; versions 3–7 add attributes with defaults (3 and 5 also a model): SwiftData moves the
    /// store on by itself, one stage after the other. Version 4's looks are chosen when the store is opened
    /// (`PhoneLedger.giveOwnCategoriesLooks`), since a lightweight stage cannot compute them.
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: LedgerSchemaV1.self, toVersion: LedgerSchemaV2.self),
         .lightweight(fromVersion: LedgerSchemaV2.self, toVersion: LedgerSchemaV3.self),
         .lightweight(fromVersion: LedgerSchemaV3.self, toVersion: LedgerSchemaV4.self),
         .lightweight(fromVersion: LedgerSchemaV4.self, toVersion: LedgerSchemaV5.self),
         .lightweight(fromVersion: LedgerSchemaV5.self, toVersion: LedgerSchemaV6.self),
         .lightweight(fromVersion: LedgerSchemaV6.self, toVersion: LedgerSchemaV7.self),
         .lightweight(fromVersion: LedgerSchemaV7.self, toVersion: LedgerSchemaV8.self),
         .custom(fromVersion: LedgerSchemaV8.self, toVersion: LedgerSchemaV9.self, willMigrate: nil,
                 didMigrate: { context in
             let payments = try context.fetch(FetchDescriptor<LedgerSchemaV9.Payment>())
             for (account, rows) in Dictionary(grouping: payments, by: \.account) {
                 let id = UUID()
                 context.insert(LedgerSchemaV9.ImportRecord(LedgerImport(id: id, account: account, fileName: nil,
                     importedAt: .distantPast, earlier: true, newCount: rows.count, alreadyCount: 0, markedCount: 0)))
                 for payment in rows { payment.keyImports = [payment.key: [id]] }
             }
             try context.save()
         }),
         .custom(fromVersion: LedgerSchemaV9.self, toVersion: LedgerSchemaV10.self, willMigrate: nil,
                 didMigrate: { context in
             try LedgerSchemaV10.migrateImportsAndBalances(in: context)
         })]
    }
}

/// The version the app opens its store with; tests that make a store use it too, so a new version needs no change there.
typealias LedgerSchemaCurrent = LedgerSchemaV10
typealias StoredAccount = LedgerSchemaV10.Account
typealias StoredPayment = LedgerSchemaV10.Payment
typealias StoredChosen = LedgerSchemaV10.Chosen
typealias StoredRule = LedgerSchemaV10.Rule
typealias StoredLayout = LedgerSchemaV10.Layout
typealias StoredReceipt = LedgerSchemaV10.Receipt
typealias StoredShopName = LedgerSchemaV10.ShopName
typealias StoredPaymentName = LedgerSchemaV10.PaymentName
typealias StoredFixedCostExclusion = LedgerSchemaV10.FixedCostExclusion
typealias StoredImport = LedgerSchemaV10.ImportRecord
typealias StoredDeletedImport = LedgerSchemaV10.DeletedImport
typealias StoredFollowUp = LedgerSchemaV10.PendingFollowUp

typealias StoredDeletionGap = LedgerSchemaV10.DeletedBookingSpan

/// Where the phone's one store lives (`Application Support/Aresium/local/`), opening and deleting it, and moving an
/// older per-account store over. Aresium's data belongs to the iPhone, not to an account (owner, 2026-10-27): until
/// then each Ares account had its own store in `Application Support/Aresium/<account id>/`.
nonisolated struct PhoneStorage: Sendable {
    let root: URL

    /// `Application Support/Aresium/`.
    static var standard: PhoneStorage {
        PhoneStorage(root: URL.applicationSupportDirectory.appending(path: "Aresium", directoryHint: .isDirectory))
    }

    static let storeName = "ledger.store"
    private static let log = Logger(subsystem: "de.ares-empire.aresium", category: "storage")

    /// The store's folder: `<root>/local/`. (Ares account ids, the old folders' names, are 15 letters and digits, so
    /// "local" is never one of them.)
    var directory: URL { root.appending(path: "local", directoryHint: .isDirectory) }

    var storeURL: URL { directory.appending(path: Self.storeName) }

    var hasStore: Bool { FileManager.default.fileExists(atPath: storeURL.path) }

    /// `<root>/bank-outbox.json`: the bank formats and bank requests waiting to be sent to us, and the format layouts
    /// already asked about (`BankOutbox`). Outside `local/`, so the moving over never meets it; deleted with the store.
    /// (Brief 23's build called it `bank-formats.json`; no such build reached a phone, so nothing is moved over.)
    var bankOutboxURL: URL { root.appending(path: "bank-outbox.json") }

    /// Opens (or creates) the phone's store, after moving an older per-account store over (`moveOldStore`). Call off the
    /// main actor: the ledger then works on its own.
    func open() throws -> PhoneLedger {
        try moveOldStore()
        let manager = FileManager.default
        if manager.fileExists(atPath: directory.path) {
            try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: directory.path)
        } else {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.protectionKey: FileProtectionType.complete])
        }
        let schema = Schema(versionedSchema: LedgerSchemaCurrent.self)
        let configuration = ModelConfiguration("Aresium", schema: schema, url: storeURL,
                                               allowsSave: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, migrationPlan: LedgerMigrationPlan.self,
                                           configurations: configuration)
        // One's own categories made before version 4 get their looks now, in the order they were made.
        let opening = ModelContext(container)
        opening.autosaveEnabled = false
        try PhoneLedger.giveOwnCategoriesLooks(in: opening)
        try PhoneLedger.giveCategoriesSides(in: opening)
        if opening.hasChanges { try opening.save() }
        // New files inherit the folder's protection; the ones SQLite made before (or an older store's) get it here.
        for file in (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            try? manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
        }
        return PhoneLedger(modelContainer: container)
    }

    /// Deletes the phone's store and its folder, and any older per-account store left behind by the moving over, so
    /// nothing of Aresium's payments stays on the iPhone (the privacy policy promises that for this action). Only
    /// Settings → "Delete Aresium data on this iPhone" and the lock's "Forgot the code?" call this; logging out,
    /// leaving Aresium and deleting the Ares account never do.
    func delete() throws {
        let manager = FileManager.default
        for old in oldStores() { try manager.removeItem(at: old.folder) }
        if manager.fileExists(atPath: directory.path) { try manager.removeItem(at: directory) }
        // Keep the outbox if removing the ledger fails.
        if manager.fileExists(atPath: bankOutboxURL.path) { try manager.removeItem(at: bankOutboxURL) }
    }

    // MARK: moving an older store over

    /// What `moveOldStore` did.
    enum Move: Equatable {
        /// The phone's store exists already, or there is no older one: nothing moved.
        case nothing
        /// The older store in this folder became the phone's store; `leftBehind` older stores stay as they are.
        case moved(from: String, leftBehind: Int)
    }

    /// Before the phone's store exists: an older per-account store (`<root>/<account id>/ledger.store`) becomes it, by
    /// moving its folder (never a copy, so the data is never twice on the phone). With several, the most recently
    /// changed one moves (its newest file decides) and the others stay untouched, where an update could still reach them.
    @discardableResult
    func moveOldStore() throws -> Move {
        guard !hasStore else { return .nothing }
        let candidates = oldStores()
        guard let newest = candidates.max(by: { $0.changed < $1.changed }) else { return .nothing }
        let manager = FileManager.default
        // A folder without a store file holds nothing that opens (left from a store deleted half-way): it makes room.
        if manager.fileExists(atPath: directory.path) { try manager.removeItem(at: directory) }
        try manager.moveItem(at: newest.folder, to: directory)
        let others = candidates.count - 1
        Self.log.notice("an older per-account store became this iPhone's store; \(others, privacy: .public) other per-account stores stay untouched")
        return .moved(from: newest.folder.lastPathComponent, leftBehind: others)
    }

    /// Every older per-account store: a folder in `root` other than `local` with a store file, and when its newest file
    /// last changed.
    func oldStores() -> [(folder: URL, changed: Date)] {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let folders = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: keys,
                                                             options: [.skipsHiddenFiles]) else { return [] }
        return folders.compactMap { folder in
            guard folder.lastPathComponent != directory.lastPathComponent,
                  (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  manager.fileExists(atPath: folder.appending(path: Self.storeName).path) else { return nil }
            let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
            let changed = files.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
                .max() ?? .distantPast
            return (folder, changed)
        }
    }
}
