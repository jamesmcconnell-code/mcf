import Foundation
import SwiftUI

enum TransactionKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case expense, paycheck, income, balanceAdjustment, bucketTransfer
    var id: String { rawValue }
    var title: String {
        switch self {
        case .expense: "Scoop"
        case .paycheck: "Paycheck"
        case .income: "Income"
        case .balanceAdjustment: "Balance adjustment"
        case .bucketTransfer: "Bucket transfer"
        }
    }
    var sign: Int64 { self == .expense ? -1 : 1 }
    func balanceEffect(for amountCents: Int64) -> Int64 { amountCents * sign }
}

struct ExpenseCategory: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var icon: String
    /// Set on a subcategory. Categories are at most two levels deep, so a parent never has a parent of its own.
    /// Ledgers saved before version 1.3 have no subcategories.
    var parentID: UUID? = nil
    var isSubcategory: Bool { parentID != nil }
    static let icons = ["house.fill", "basket.fill", "fork.knife", "car.fill", "bag.fill", "sparkles.tv.fill", "cross.case.fill", "bolt.fill", "repeat", "person.fill", "pawprint.fill", "book.fill", "gift.fill", "tag.fill", "ellipsis.circle.fill", "cup.and.saucer.fill", "cart.fill", "fuelpump.fill", "tram.fill", "tshirt.fill", "gamecontroller.fill", "dumbbell.fill", "pills.fill", "wifi", "phone.fill", "creditcard.fill", "graduationcap.fill", "airplane", "heart.fill", "leaf.fill"]
    static let defaults: [ExpenseCategory] = [
        .init(name: "Housing", icon: "house.fill"), .init(name: "Groceries", icon: "basket.fill"),
        .init(name: "Restaurants", icon: "fork.knife"), .init(name: "Transportation", icon: "car.fill"),
        .init(name: "Shopping", icon: "bag.fill"), .init(name: "Entertainment", icon: "sparkles.tv.fill"),
        .init(name: "Health", icon: "cross.case.fill"), .init(name: "Utilities", icon: "bolt.fill"),
        .init(name: "Subscriptions", icon: "repeat"), .init(name: "Personal", icon: "person.fill"),
        .init(name: "Other", icon: "ellipsis.circle.fill")
    ]
}

struct CashTransaction: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var kind: TransactionKind
    var amountCents: Int64
    var date: Date
    var categoryID: UUID?
    var periodID: UUID?
    var title: String
    /// Where income came from, or the optional name given to a bucket transfer.
    var source: String = ""
    /// Set on bucket transfers, and on the scoops and deposits stored inside a bucket.
    var bucketID: UUID? = nil
    /// Marks the one transfer that settles a finished bucket. Its amount is always derived.
    var isSettlement: Bool? = nil
}

/// Separately budgeted money, such as a trip. Scoops and outside deposits live here rather than in
/// the ledger's transactions, so they never count toward available cash or pay periods. Money moved
/// to or from available cash is a `.bucketTransfer` in the ledger's transactions.
struct Bucket: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var icon: String
    var createdAt: Date = Date()
    var finishedAt: Date? = nil
    var scoops: [CashTransaction] = []
    var deposits: [CashTransaction] = []
    /// Choices made when finishing.
    var addsOutsideLeftover = false
    var coversOverage = false
    /// The amount being saved up, for a bucket with a savings goal.
    var goalCents: Int64? = nil
    /// Ends saving for good: set by choosing to start spending, or by the first scoop after the goal is reached.
    var startedSpending: Bool? = nil
    var isFinished: Bool { finishedAt != nil }
    static let maximumGoalCents = Int64.max / 4
    static let icons = ["airplane", "suitcase.fill", "beach.umbrella.fill", "tent.fill", "car.fill", "gift.fill", "heart.fill", "house.fill", "hammer.fill", "graduationcap.fill", "party.popper.fill", "cart.fill", "pawprint.fill", "music.note", "star.fill"]
}

struct BucketSummary {
    /// Net amount moved in from available cash, before any settlement.
    var fromAvailableCents: Int64
    var fromElsewhereCents: Int64
    var spentCents: Int64

    var fundedCents: Int64 { fromAvailableCents + fromElsewhereCents }
    var remainingCents: Int64 { fundedCents - spentCents }
    var overageCents: Int64 { max(0, -remainingCents) }
    /// Outside money is treated as spent first, so set-aside cash is what comes back.
    var availableLeftoverCents: Int64 { max(0, min(remainingCents, fromAvailableCents)) }
    var outsideLeftoverCents: Int64 { max(0, remainingCents) - availableLeftoverCents }

    /// The change to available cash when the bucket is finished.
    func settlementCents(addsOutsideLeftover: Bool, coversOverage: Bool) -> Int64 {
        availableLeftoverCents + (addsOutsideLeftover ? outsideLeftoverCents : 0) - (coversOverage ? overageCents : 0)
    }
}

enum SpendingScope: String, CaseIterable, Identifiable {
    case everyday = "Everyday", buckets = "Buckets", all = "All"
    var id: String { rawValue }
}

/// Spending in a top-level category, including its subcategories.
struct CategorySpend: Identifiable {
    var category: ExpenseCategory
    var amountCents: Int64
    /// The breakdown by subcategory, largest first. Scoops filed under the parent itself appear as a row for the parent.
    /// Empty when the category has no subcategory spending.
    var subcategories: [CategorySpend] = []
    var id: UUID { category.id }
}

struct PayPeriod: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var startDate: Date
    var endDate: Date?
    var paycheckTransactionID: UUID
    var isClosed: Bool { endDate != nil }
}

struct LedgerData: Codable {
    var openingBalanceCents: Int64
    var currencyCode: String
    var categories: [ExpenseCategory]
    var transactions: [CashTransaction]
    var periods: [PayPeriod]
    var hasCompletedSetup: Bool
    var buckets: [Bucket] = []
    static let fresh = LedgerData(openingBalanceCents: 0, currencyCode: ["USD", "CAD", "GBP", "EUR", "AUD", "NZD", "CHF"].contains(Locale.current.currency?.identifier ?? "USD") ? (Locale.current.currency?.identifier ?? "USD") : "USD", categories: ExpenseCategory.defaults, transactions: [], periods: [], hasCompletedSetup: false)
}

extension LedgerData {
    // Ledgers and backups saved before version 1.2 have no buckets.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            openingBalanceCents: try container.decode(Int64.self, forKey: .openingBalanceCents),
            currencyCode: try container.decode(String.self, forKey: .currencyCode),
            categories: try container.decode([ExpenseCategory].self, forKey: .categories),
            transactions: try container.decode([CashTransaction].self, forKey: .transactions),
            periods: try container.decode([PayPeriod].self, forKey: .periods),
            hasCompletedSetup: try container.decode(Bool.self, forKey: .hasCompletedSetup),
            buckets: try container.decodeIfPresent([Bucket].self, forKey: .buckets) ?? []
        )
    }
}

enum Money {
    static func cents(from input: String) -> Int64? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")
        guard let decimal = Decimal(string: value) else { return nil }
        var scaled = decimal * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).int64Value
    }
    static func string(_ cents: Int64, currency: String) -> String {
        let amount = Decimal(cents) / 100
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        return formatter.string(from: amount as NSDecimalNumber) ?? "\(currency) \(amount)"
    }
    static func input(_ cents: Int64) -> String {
        let magnitude = cents == Int64.min ? Int64.max : abs(cents)
        return "\(cents < 0 ? "-" : "")\(magnitude / 100).\(String(format: "%02lld", magnitude % 100))"
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}
