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
        if updateInBucket(transaction) { return }
        guard let index = data.transactions.firstIndex(where: { $0.id == transaction.id }) else { return }
        data.transactions[index] = transaction
        if transaction.kind == .bucketTransfer { resettle(transaction.bucketID) }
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
        guard canDelete(transaction) else { return }
        data.transactions.removeAll { $0.id == transaction.id }
        if let index = bucketIndex(transaction.bucketID) {
            data.buckets[index].scoops.removeAll { $0.id == transaction.id }
            data.buckets[index].deposits.removeAll { $0.id == transaction.id }
            resettle(transaction.bucketID)
        }
        persist()
    }
    /// Adds a category, or a subcategory when `parentID` names a top-level category.
    @discardableResult
    func addCategory(name: String, icon: String, parentID: UUID? = nil) -> UUID? {
        guard canBeParent(parentID, of: nil) else { return nil }
        let category = ExpenseCategory(name: name, icon: icon, parentID: parentID)
        data.categories.append(category)
        persist()
        return category.id
    }
    func updateCategory(_ category: ExpenseCategory) {
        guard let index = data.categories.firstIndex(where: { $0.id == category.id }), canBeParent(category.parentID, of: category.id) else { return }
        data.categories[index] = category
        persist()
    }
    /// Deletes a category and any subcategories, moving their scoops to `reassignTo`.
    func deleteCategory(_ category: ExpenseCategory, reassignTo: UUID) {
        let removed = categoryFamily(category.id)
        guard !removed.contains(reassignTo), self.category(reassignTo) != nil else { return }
        for index in data.transactions.indices where removed.contains(data.transactions[index].categoryID) { data.transactions[index].categoryID = reassignTo }
        for bucket in data.buckets.indices {
            for index in data.buckets[bucket].scoops.indices where removed.contains(data.buckets[bucket].scoops[index].categoryID) { data.buckets[bucket].scoops[index].categoryID = reassignTo }
        }
        data.categories.removeAll { removed.contains($0.id) }
        persist()
    }

    // MARK: Category tree

    var topLevelCategories: [ExpenseCategory] { data.categories.filter { $0.parentID == nil } }
    /// Every category, each top-level one followed by its subcategories.
    var orderedCategories: [ExpenseCategory] { topLevelCategories.flatMap { [$0] + subcategories(of: $0.id) } }
    func category(_ id: UUID?) -> ExpenseCategory? { data.categories.first { $0.id == id } }
    func subcategories(of id: UUID) -> [ExpenseCategory] { data.categories.filter { $0.parentID == id } }
    /// The category and its subcategories, for filtering and deleting.
    func categoryFamily(_ id: UUID) -> Set<UUID?> { Set([id] + subcategories(of: id).map(\.id)) }
    /// The full name, such as "Groceries › Produce" for a subcategory.
    func categoryPath(_ id: UUID?) -> String {
        guard let category = category(id) else { return "Uncategorized" }
        guard let parent = self.category(category.parentID) else { return category.name }
        return "\(parent.name) › \(category.name)"
    }
    /// Whether `parentID` may hold the category `id` (nil for a new one). Only top-level categories can be parents,
    /// and a category with subcategories can't become one.
    func canBeParent(_ parentID: UUID?, of id: UUID?) -> Bool {
        guard let parentID else { return true }
        guard parentID != id, let parent = category(parentID), parent.parentID == nil else { return false }
        return id.map { subcategories(of: $0).isEmpty } ?? true
    }
    /// Spending by top-level category, largest first, with subcategory spending rolled up into its parent.
    /// Scoops whose category no longer exists are left out.
    func spendByCategory(_ expenses: [CashTransaction]) -> [CategorySpend] {
        var totals: [UUID: Int64] = [:]
        for expense in expenses { if let id = expense.categoryID { totals[id, default: 0] += expense.amountCents } }
        return topLevelCategories.compactMap { parent -> CategorySpend? in
            let children = subcategories(of: parent.id).compactMap { child in totals[child.id].map { CategorySpend(category: child, amountCents: $0) } }
            let own = totals[parent.id] ?? 0
            let total = children.reduce(own) { $0 + $1.amountCents }
            guard total > 0 else { return nil }
            let breakdown = children.isEmpty ? [] : (children + (own > 0 ? [CategorySpend(category: parent, amountCents: own)] : []))
            return CategorySpend(category: parent, amountCents: total, subcategories: breakdown.sorted { $0.amountCents > $1.amountCents })
        }.sorted { $0.amountCents > $1.amountCents }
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

    // MARK: Buckets

    var openBuckets: [Bucket] { data.buckets.filter { !$0.isFinished } }
    var savingBuckets: [Bucket] { data.buckets.filter(isSaving) }
    var spendingBuckets: [Bucket] { openBuckets.filter { !isSaving($0) } }
    var finishedBuckets: [Bucket] { data.buckets.filter(\.isFinished) }
    /// Money still in open buckets.
    var openBucketsCents: Int64 { openBuckets.reduce(0) { $0 + summary(of: $1).remainingCents } }

    func bucket(_ id: UUID?) -> Bucket? { bucketIndex(id).map { data.buckets[$0] } }
    func bucketTransfers(_ id: UUID) -> [CashTransaction] { data.transactions.filter { $0.kind == .bucketTransfer && $0.bucketID == id } }
    func summary(of bucket: Bucket) -> BucketSummary {
        BucketSummary(
            fromAvailableCents: -bucketTransfers(bucket.id).filter { $0.isSettlement != true }.reduce(0) { $0 + $1.amountCents },
            fromElsewhereCents: bucket.deposits.reduce(0) { $0 + $1.amountCents },
            spentCents: bucket.scoops.reduce(0) { $0 + $1.amountCents }
        )
    }
    /// Whether the bucket is still being filled toward its goal.
    func isSaving(_ bucket: Bucket) -> Bool {
        guard let goal = bucket.goalCents, !bucket.isFinished, bucket.startedSpending != true else { return false }
        return summary(of: bucket).fundedCents < goal
    }
    /// The most recent money added to the bucket, from available cash or elsewhere.
    func lastContribution(to bucket: Bucket) -> CashTransaction? {
        let contributions = bucketTransfers(bucket.id).filter { $0.isSettlement != true && $0.amountCents < 0 } + bucket.deposits
        return contributions.max { $0.date < $1.date }
    }
    /// What deleting the bucket does to available cash: every transfer, including a settlement, is undone.
    func availableChangeIfDeleted(_ bucket: Bucket) -> Int64 { -bucketTransfers(bucket.id).reduce(0) { $0 + $1.amountCents } }

    /// The pay period a date falls in. Bucket scoops have no pay period of their own.
    func period(for date: Date) -> PayPeriod? {
        let day = Calendar.current.startOfDay(for: date)
        return data.periods.filter { Calendar.current.startOfDay(for: $0.startDate) <= day }.max { $0.startDate < $1.startDate }
    }
    func expenses(scope: SpendingScope, allHistory: Bool) -> [CashTransaction] {
        let current = activePeriod?.id
        let everyday = scope == .buckets ? [] : data.transactions.filter { $0.kind == .expense && (allHistory || $0.periodID == current) }
        let bucketed = scope == .everyday ? [] : data.buckets.flatMap(\.scoops).filter { allHistory || period(for: $0.date)?.id == current }
        return everyday + bucketed
    }

    @discardableResult
    func addBucket(name: String, icon: String, goalCents: Int64? = nil) -> UUID {
        let bucket = Bucket(name: name, icon: icon, goalCents: goalCents)
        data.buckets.append(bucket)
        persist()
        return bucket.id
    }
    func updateBucket(_ id: UUID, name: String, icon: String, goalCents: Int64?) {
        guard let index = bucketIndex(id) else { return }
        data.buckets[index].name = name
        data.buckets[index].icon = icon
        data.buckets[index].goalCents = goalCents
        if goalCents == nil { data.buckets[index].startedSpending = nil }
        for transaction in data.transactions.indices where data.transactions[transaction].kind == .bucketTransfer && data.transactions[transaction].bucketID == id { data.transactions[transaction].title = name }
        persist()
    }
    func addBucketScoop(bucketID: UUID, amountCents: Int64, categoryID: UUID, title: String, date: Date) {
        guard let index = bucketIndex(bucketID) else { return }
        noteSpending(at: index)
        data.buckets[index].scoops.append(CashTransaction(kind: .expense, amountCents: amountCents, date: date, categoryID: categoryID, title: title.isEmpty ? categoryName(categoryID) : title, bucketID: bucketID))
        resettle(bucketID)
        persist()
    }
    /// Adds money that was never part of available cash.
    func addBucketDeposit(bucketID: UUID, amountCents: Int64, source: String, date: Date) {
        guard let index = bucketIndex(bucketID) else { return }
        let source = source.isEmpty ? "Outside money" : source
        data.buckets[index].deposits.append(CashTransaction(kind: .income, amountCents: amountCents, date: date, title: source, source: source, bucketID: bucketID))
        resettle(bucketID)
        persist()
    }
    /// Moves money between available cash and a bucket. Positive amounts go into the bucket.
    func transferToBucket(bucketID: UUID, amountCents: Int64, name: String = "", date: Date) {
        guard let bucket = bucket(bucketID) else { return }
        data.transactions.append(CashTransaction(kind: .bucketTransfer, amountCents: -amountCents, date: date, periodID: period(for: date)?.id, title: bucket.name, source: name, bucketID: bucketID))
        resettle(bucketID)
        persist()
    }
    /// Moves a scoop into a bucket, or back to everyday spending when `bucketID` is nil.
    func moveScoop(_ scoop: CashTransaction, toBucket bucketID: UUID?) {
        guard scoop.kind == .expense, scoop.bucketID != bucketID, bucketID == nil || bucket(bucketID) != nil else { return }
        let oldBucketID = scoop.bucketID
        data.transactions.removeAll { $0.id == scoop.id }
        if let old = bucketIndex(oldBucketID) { data.buckets[old].scoops.removeAll { $0.id == scoop.id } }
        var moved = scoop
        moved.bucketID = bucketID
        if let new = bucketIndex(bucketID) {
            noteSpending(at: new)
            data.buckets[new].scoops.append(moved)
        } else {
            // Scoops that started out as everyday keep their original pay period.
            if moved.periodID == nil { moved.periodID = period(for: moved.date)?.id }
            data.transactions.append(moved)
        }
        resettle(oldBucketID)
        resettle(bucketID)
        persist()
    }
    /// Starts spending before the goal is reached, or goes back to saving.
    func setStartedSpending(_ id: UUID, _ started: Bool) {
        guard let index = bucketIndex(id) else { return }
        data.buckets[index].startedSpending = started ? true : nil
        persist()
    }
    /// Finishes a bucket, or changes the choices made when it was finished.
    func finishBucket(_ id: UUID, addsOutsideLeftover: Bool, coversOverage: Bool) {
        guard let index = bucketIndex(id) else { return }
        data.buckets[index].finishedAt = data.buckets[index].finishedAt ?? .now
        data.buckets[index].addsOutsideLeftover = addsOutsideLeftover
        data.buckets[index].coversOverage = coversOverage
        resettle(id)
        persist()
    }
    func reopenBucket(_ id: UUID) {
        guard let index = bucketIndex(id) else { return }
        data.buckets[index].finishedAt = nil
        resettle(id)
        persist()
    }
    /// Removes the bucket and everything in it, returning all money that came from available cash.
    func deleteBucket(_ id: UUID) {
        data.transactions.removeAll { $0.kind == .bucketTransfer && $0.bucketID == id }
        data.buckets.removeAll { $0.id == id }
        persist()
    }
    /// Settlements are derived, and a bucket can't return more to available cash than came from it.
    func canDelete(_ transaction: CashTransaction) -> Bool {
        guard transaction.kind == .bucketTransfer else { return true }
        guard transaction.isSettlement != true, let bucket = bucket(transaction.bucketID) else { return false }
        return summary(of: bucket).fromAvailableCents + transaction.amountCents >= 0
    }

    private func bucketIndex(_ id: UUID?) -> Int? { id.flatMap { id in data.buckets.firstIndex { $0.id == id } } }
    /// Scoops while saving don't end saving. One after the goal is reached does, so later changes can't undo it.
    private func noteSpending(at index: Int) {
        let bucket = data.buckets[index]
        if bucket.goalCents != nil, !bucket.isFinished, !isSaving(bucket) { data.buckets[index].startedSpending = true }
    }
    private func updateInBucket(_ transaction: CashTransaction) -> Bool {
        guard let bucket = bucketIndex(transaction.bucketID) else { return false }
        if let index = data.buckets[bucket].scoops.firstIndex(where: { $0.id == transaction.id }) { data.buckets[bucket].scoops[index] = transaction }
        else if let index = data.buckets[bucket].deposits.firstIndex(where: { $0.id == transaction.id }) { data.buckets[bucket].deposits[index] = transaction }
        else { return false }
        resettle(transaction.bucketID)
        persist()
        return true
    }
    /// Keeps a finished bucket's settlement correct after any change to it.
    private func resettle(_ id: UUID?) {
        guard let bucket = bucket(id) else { return }
        let existing = bucketTransfers(bucket.id).first { $0.isSettlement == true }
        data.transactions.removeAll { $0.kind == .bucketTransfer && $0.bucketID == bucket.id && $0.isSettlement == true }
        guard let finishedAt = bucket.finishedAt else { return }
        let amount = summary(of: bucket).settlementCents(addsOutsideLeftover: bucket.addsOutsideLeftover, coversOverage: bucket.coversOverage)
        guard amount != 0 else { return }
        data.transactions.append(CashTransaction(id: existing?.id ?? UUID(), kind: .bucketTransfer, amountCents: amount, date: finishedAt, periodID: period(for: finishedAt)?.id, title: bucket.name, bucketID: bucket.id, isSettlement: true))
    }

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
        let allTransactions = ledger.transactions + ledger.buckets.flatMap { $0.scoops + $0.deposits }
        guard Locale.commonISOCurrencyCodes.contains(ledger.currencyCode),
              isUnique(ledger.categories.map(\.id)),
              isUnique(ledger.buckets.map(\.id)),
              isUnique(allTransactions.map(\.id)),
              isUnique(ledger.periods.map(\.id)) else { return false }

        // A subcategory's parent must be a top-level category in the same ledger.
        let topLevelIDs = Set(ledger.categories.filter { $0.parentID == nil }.map(\.id))
        guard ledger.categories.allSatisfy({ $0.parentID.map(topLevelIDs.contains) ?? true }) else { return false }

        // Bucket money must belong to its bucket, and only bucket transfers link to one from the ledger.
        let bucketIDs = Set(ledger.buckets.map(\.id))
        guard ledger.buckets.allSatisfy({ bucket in
            bucket.scoops.allSatisfy { $0.kind == .expense && $0.bucketID == bucket.id } && bucket.deposits.allSatisfy { $0.kind == .income && $0.bucketID == bucket.id }
        }), ledger.transactions.allSatisfy({ $0.kind == .bucketTransfer ? $0.bucketID.map(bucketIDs.contains) == true : $0.bucketID == nil }) else { return false }
        let settled = ledger.transactions.filter { $0.isSettlement == true }.map(\.bucketID)
        guard Set(settled).count == settled.count, settled.allSatisfy({ id in ledger.buckets.contains { $0.id == id && $0.isFinished } }) else { return false }

        let dates = allTransactions.map(\.date) + ledger.buckets.map(\.createdAt) + ledger.buckets.compactMap(\.finishedAt) + ledger.periods.map(\.startDate) + ledger.periods.compactMap(\.endDate)
        guard dates.allSatisfy({ $0 >= .distantPast && $0 <= .distantFuture }) else { return false }

        guard ledger.buckets.allSatisfy({ bucket in bucket.goalCents.map { $0 > 0 && $0 <= Bucket.maximumGoalCents } ?? true }) else { return false }

        // Only adjustments and transfers can be negative; other kinds get their sign from the kind.
        guard allTransactions.allSatisfy({ $0.kind == .balanceAdjustment || $0.kind == .bucketTransfer || $0.amountCents >= 0 }) else { return false }

        // Integer overflow traps, so an oversized total would crash the app on every launch.
        // Bounding the sum of magnitudes keeps every balance the app derives in range,
        // with room for settlements.
        var total = UInt64(0)
        for amount in [ledger.openingBalanceCents] + allTransactions.map(\.amountCents) {
            let (sum, overflow) = total.addingReportingOverflow(amount.magnitude)
            guard !overflow, sum <= UInt64(Int64.max / 4) else { return false }
            total = sum
        }
        return true
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return encoder }
}
