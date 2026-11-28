import Foundation
import SwiftUI

@MainActor
final class LedgerStore: ObservableObject {
    enum LoadState { case loaded, inaccessible, damaged }

    @Published private(set) var data: LedgerData = .fresh
    /// Unless this is `.loaded`, `data` is a placeholder and must not be saved over the file on disk.
    @Published private(set) var loadState: LoadState = .inaccessible
    /// Ledger files that couldn't be read, kept when the user started over or imported a backup.
    @Published private(set) var setAsideURLs: [URL] = []
    let fileURL: URL
    private let directory: URL
    private static let setAsidePrefix = "cash-flow-ledger-unreadable-"

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!) {
        self.directory = directory
        fileURL = directory.appendingPathComponent("cash-flow-ledger.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        refreshSetAsideURLs()
        load()
    }

    var needsSetup: Bool { loadState == .loaded && !data.hasCompletedSetup }

    /// Retries a failed load. Does nothing once the ledger is loaded.
    func reloadIfNeeded() {
        if loadState != .loaded { load() }
    }
    private func load() {
        do {
            data = try JSONDecoder().decode(LedgerData.self, from: Data(contentsOf: fileURL))
            loadState = .loaded
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // Only a missing file means there is no ledger yet.
            data = .fresh
            loadState = .loaded
        } catch is DecodingError {
            loadState = .damaged
        } catch {
            // For example, the file is protected because the device is locked.
            loadState = .inaccessible
        }
    }
    /// Moves an unreadable ledger out of the way, keeping it, and begins first-run setup.
    func startOver() throws {
        guard loadState != .loaded else { return }
        try setAsideLedger()
        data = .fresh
        loadState = .loaded
    }
    @discardableResult
    private func setAsideLedger() throws -> URL {
        let url = directory.appendingPathComponent("\(Self.setAsidePrefix)\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: fileURL, to: url)
        refreshSetAsideURLs()
        return url
    }
    private func refreshSetAsideURLs() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        setAsideURLs = files.filter { $0.lastPathComponent.hasPrefix(Self.setAsidePrefix) }
    }

    var activePeriod: PayPeriod? { data.periods.first(where: { !$0.isClosed }) }
    var activeTransactions: [CashTransaction] {
        guard let activePeriod else { return [] }
        return data.transactions.filter { $0.periodID == activePeriod.id }
    }
    var balanceCents: Int64 { data.transactions.reduce(data.openingBalanceCents) { $0 + $1.kind.balanceEffect(for: $1.amountCents) } }
    var currentPaycheckCents: Int64 { activeTransactions.filter { $0.kind == .paycheck }.reduce(0) { $0 + $1.amountCents } }
    var additionalIncomeCents: Int64 { activeTransactions.filter { $0.kind == .income }.reduce(0) { $0 + $1.amountCents } }
    var currentIncomeCents: Int64 { currentPaycheckCents + additionalIncomeCents }
    var currentExpensesCents: Int64 { activeTransactions.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amountCents } }
    var currentNetCents: Int64 { currentIncomeCents - currentExpensesCents }

    func saveSetup(openingCents: Int64, currency: String) {
        data.openingBalanceCents = openingCents
        data.currencyCode = currency
        data.hasCompletedSetup = true
        persist()
    }
    func addPeriod(paycheckCents: Int64, date: Date, source: String = "Paycheck") {
        if let index = data.periods.firstIndex(where: { !$0.isClosed }) { data.periods[index].endDate = Calendar.current.date(byAdding: .day, value: -1, to: date) ?? date }
        let period = PayPeriod(startDate: date, paycheckTransactionID: UUID())
        let transaction = CashTransaction(id: period.paycheckTransactionID, kind: .paycheck, amountCents: paycheckCents, date: date, categoryID: nil, periodID: period.id, title: source.isEmpty ? "Paycheck" : source, source: source)
        data.periods.append(period)
        data.transactions.append(transaction)
        persist()
    }
    func addExpense(amountCents: Int64, categoryID: UUID, title: String, date: Date) {
        data.transactions.append(CashTransaction(kind: .expense, amountCents: amountCents, date: date, categoryID: categoryID, periodID: activePeriod?.id, title: title.isEmpty ? categoryName(categoryID) : title))
        persist()
    }
    func addIncome(amountCents: Int64, source: String, title: String, date: Date) {
        data.transactions.append(CashTransaction(kind: .income, amountCents: amountCents, date: date, categoryID: nil, periodID: activePeriod?.id, title: title.isEmpty ? source : title, source: source))
        persist()
    }
    func addBalanceAdjustment(amountCents: Int64, title: String, date: Date) {
        data.transactions.append(CashTransaction(kind: .balanceAdjustment, amountCents: amountCents, date: date, categoryID: nil, periodID: activePeriod?.id, title: title.isEmpty ? "Balance adjustment" : title))
        persist()
    }
    func update(_ transaction: CashTransaction) {
        guard let index = data.transactions.firstIndex(where: { $0.id == transaction.id }) else { return }
        data.transactions[index] = transaction
        if transaction.kind == .paycheck, let periodIndex = data.periods.firstIndex(where: { $0.paycheckTransactionID == transaction.id }) {
            data.periods[periodIndex].startDate = transaction.date
            let previousPeriod = data.periods.indices
                .filter { $0 != periodIndex && data.periods[$0].startDate < transaction.date }
                .max { data.periods[$0].startDate < data.periods[$1].startDate }
            if let previousPeriod {
                data.periods[previousPeriod].endDate = Calendar.current.date(byAdding: .day, value: -1, to: transaction.date) ?? transaction.date
            }
        }
        persist()
    }
    func delete(_ transaction: CashTransaction) {
        data.transactions.removeAll { $0.id == transaction.id }
        persist()
    }
    func addCategory(name: String, icon: String) {
        data.categories.append(ExpenseCategory(name: name, icon: icon))
        persist()
    }
    func updateCategory(_ category: ExpenseCategory) {
        guard let index = data.categories.firstIndex(where: { $0.id == category.id }) else { return }
        data.categories[index] = category
        persist()
    }
    func deleteCategory(_ category: ExpenseCategory, reassignTo: UUID) {
        for index in data.transactions.indices where data.transactions[index].categoryID == category.id { data.transactions[index].categoryID = reassignTo }
        data.categories.removeAll { $0.id == category.id }
        persist()
    }
    func resetAllData() {
        for url in setAsideURLs { try? FileManager.default.removeItem(at: url) }
        refreshSetAsideURLs()
        data = .fresh
        persist()
    }
    func categoryName(_ id: UUID?) -> String { data.categories.first(where: { $0.id == id })?.name ?? "Uncategorized" }
    func exportURL() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Cash-Flow-Backup-\(Date.now.formatted(.iso8601.year().month().day())).json")
        try JSONEncoder.pretty.encode(data).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
    /// Replaces the whole ledger. Saves first, so a failed write leaves the current ledger untouched.
    func restore(_ backup: LedgerBackup) throws {
        if loadState == .loaded {
            try write(backup.data)
        } else {
            let setAside = try setAsideLedger()
            do { try write(backup.data) }
            catch {
                try? FileManager.default.moveItem(at: setAside, to: fileURL)
                refreshSetAsideURLs()
                throw error
            }
        }
        data = backup.data
        loadState = .loaded
    }
    func periodStartingCash(_ period: PayPeriod) -> Int64 {
        data.openingBalanceCents + data.transactions.filter { $0.date < period.startDate }.reduce(0) { $0 + $1.kind.balanceEffect(for: $1.amountCents) }
    }
    func periodEndingCash(_ period: PayPeriod) -> Int64 {
        guard let end = period.endDate else { return balanceCents }
        return data.openingBalanceCents + data.transactions.filter { $0.date <= end }.reduce(0) { $0 + $1.kind.balanceEffect(for: $1.amountCents) }
    }
    func periodTransactions(_ period: PayPeriod) -> [CashTransaction] { data.transactions.filter { $0.periodID == period.id } }
    private func persist() {
        guard loadState == .loaded else { return assertionFailure("Tried to save before the ledger was loaded") }
        do { try write(data) }
        catch { assertionFailure("Unable to save local ledger: \(error)") }
    }
    private func write(_ ledger: LedgerData) throws {
        try JSONEncoder.pretty.encode(ledger).write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
}

/// A ledger read from an exported backup file and checked for values the app can't safely use.
struct LedgerBackup {
    let data: LedgerData

    enum ImportError: LocalizedError {
        case unreadable, notABackup, invalidContents
        var errorDescription: String? {
            switch self {
            case .unreadable: "The file couldn’t be opened. Make sure it’s available on this device and try again."
            case .notABackup: "This file isn’t a Scoops ledger backup. Choose a JSON file created with Export ledger backup."
            case .invalidContents: "This backup contains invalid or damaged data, so it can’t be imported."
            }
        }
    }

    init(contentsOf url: URL) throws {
        // Files chosen outside the app's container can only be read inside a security scope.
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let contents = try? Data(contentsOf: url) else { throw ImportError.unreadable }
        try self.init(json: contents)
    }

    init(json: Data) throws {
        guard var ledger = try? JSONDecoder().decode(LedgerData.self, from: json) else { throw ImportError.notABackup }
        guard Self.isValid(ledger) else { throw ImportError.invalidContents }
        ledger.hasCompletedSetup = true
        data = ledger
    }

    private static func isValid(_ ledger: LedgerData) -> Bool {
        func isUnique(_ ids: [UUID]) -> Bool { Set(ids).count == ids.count }
        guard Locale.commonISOCurrencyCodes.contains(ledger.currencyCode),
              isUnique(ledger.categories.map(\.id)),
              isUnique(ledger.transactions.map(\.id)),
              isUnique(ledger.periods.map(\.id)) else { return false }

        let dates = ledger.transactions.map(\.date) + ledger.periods.map(\.startDate) + ledger.periods.compactMap(\.endDate)
        guard dates.allSatisfy({ $0 >= .distantPast && $0 <= .distantFuture }) else { return false }

        // Only balance adjustments can be negative; other kinds get their sign from the kind.
        guard ledger.transactions.allSatisfy({ $0.kind == .balanceAdjustment || $0.amountCents >= 0 }) else { return false }

        // Integer overflow traps, so an oversized total would crash the app on every launch.
        // Bounding the sum of magnitudes keeps every balance the app derives in range.
        var total = UInt64(0)
        for amount in [ledger.openingBalanceCents] + ledger.transactions.map(\.amountCents) {
            let (sum, overflow) = total.addingReportingOverflow(amount.magnitude)
            guard !overflow, sum <= UInt64(Int64.max) else { return false }
            total = sum
        }
        return true
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return encoder }
}
