import StoreKitTest
import XCTest
@testable import MCF

@MainActor
final class BucketTests: XCTestCase {
    private var directory: URL!
    private var store: LedgerStore!
    private var food: UUID!
    private let now = Date()

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = LedgerStore(directory: directory)
        store.saveSetup(openingCents: 500_000, currency: "USD")
        store.addPeriod(paycheckCents: 100_000, date: now)
        food = store.data.categories[1].id
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private func makeBucket(available: Int64 = 0, elsewhere: Int64 = 0, spent: Int64 = 0) -> UUID {
        let id = store.addBucket(name: "Trip", icon: "airplane")
        if available != 0 { store.transferToBucket(bucketID: id, amountCents: available, date: now) }
        if elsewhere != 0 { store.addBucketDeposit(bucketID: id, amountCents: elsewhere, source: "Savings", date: now) }
        if spent != 0 { store.addBucketScoop(bucketID: id, amountCents: spent, categoryID: food, title: "", date: now) }
        return id
    }
    private func remaining(_ id: UUID) -> Int64 { store.summary(of: store.bucket(id)!).remainingCents }
    private func finish(_ id: UUID, add: Bool = false, cover: Bool = false) { store.finishBucket(id, addsOutsideLeftover: add, coversOverage: cover) }
    private func settlements(_ id: UUID) -> [CashTransaction] { store.bucketTransfers(id).filter { $0.isSettlement == true } }

    func testFundingFromAvailableCashLowersItWithoutCountingAsSpending() {
        let id = makeBucket(available: 100_000, spent: 30_000)
        XCTAssertEqual(store.balanceCents, 500_000)
        XCTAssertEqual(store.currentExpensesCents, 0)
        XCTAssertEqual(store.currentIncomeCents, 100_000)
        XCTAssertEqual(remaining(id), 70_000)
    }
    func testOutsideMoneyNeverTouchesAvailableCashOrPaychecks() {
        let id = makeBucket(elsewhere: 100_000, spent: 30_000)
        XCTAssertEqual(store.balanceCents, 600_000)
        XCTAssertEqual(store.currentIncomeCents, 100_000)
        XCTAssertEqual(store.data.periods.count, 1)
        XCTAssertEqual(remaining(id), 70_000)
    }
    func testOverspendingLeavesAvailableCashAlone() {
        let id = makeBucket(available: 100_000, spent: 112_000)
        XCTAssertEqual(store.balanceCents, 500_000)
        XCTAssertEqual(store.summary(of: store.bucket(id)!).overageCents, 12_000)
    }
    func testFinishingReturnsAvailableLeftoverAndReopeningUndoesIt() {
        let id = makeBucket(available: 100_000, spent: 80_000)
        finish(id)
        XCTAssertEqual(store.balanceCents, 520_000)
        finish(id)
        XCTAssertEqual(settlements(id).count, 1)
        store.reopenBucket(id)
        XCTAssertEqual(store.balanceCents, 500_000)
        XCTAssertTrue(settlements(id).isEmpty)
    }
    func testFinishingMixedBucketSpendsOutsideMoneyFirst() {
        let id = makeBucket(available: 50_000, elsewhere: 50_000, spent: 70_000)
        finish(id, add: true)
        XCTAssertEqual(store.balanceCents, 580_000)
    }
    func testOutsideLeftoverIsAChoice() {
        let id = makeBucket(available: 50_000, elsewhere: 50_000, spent: 20_000)
        finish(id)
        XCTAssertEqual(store.balanceCents, 600_000)
        finish(id, add: true)
        XCTAssertEqual(store.balanceCents, 630_000)
    }
    func testOverageIsAChoice() {
        let id = makeBucket(available: 100_000, spent: 112_000)
        finish(id)
        XCTAssertEqual(store.balanceCents, 500_000)
        finish(id, cover: true)
        XCTAssertEqual(store.balanceCents, 488_000)
    }
    func testEditingAFinishedBucketAdjustsAvailableCash() {
        let id = makeBucket(available: 100_000, spent: 8_000)
        finish(id)
        let settlementID = settlements(id)[0].id
        var scoop = store.bucket(id)!.scoops[0]
        scoop.amountCents = 6_000
        store.update(scoop)
        XCTAssertEqual(store.balanceCents, 594_000)
        XCTAssertEqual(settlements(id).map(\.id), [settlementID])
        store.delete(scoop)
        XCTAssertEqual(store.balanceCents, 600_000)
        var funding = store.bucketTransfers(id).first { $0.isSettlement != true }!
        funding.amountCents = -50_000
        store.update(funding)
        XCTAssertEqual(store.balanceCents, 600_000)
    }
    func testDeletingReturnsAvailableMoneyInFull() {
        for finished in [false, true] {
            for (available, elsewhere, spent) in [(100_000, 0, 80_000), (0, 100_000, 80_000), (50_000, 50_000, 70_000), (100_000, 0, 130_000)] as [(Int64, Int64, Int64)] {
                let id = makeBucket(available: available, elsewhere: elsewhere, spent: spent)
                if finished { finish(id, add: true, cover: true) }
                XCTAssertEqual(store.balanceCents + store.availableChangeIfDeleted(store.bucket(id)!), 600_000)
                store.deleteBucket(id)
                XCTAssertEqual(store.balanceCents, 600_000)
                XCTAssertTrue(store.data.buckets.isEmpty && store.bucketTransfers(id).isEmpty)
            }
        }
    }
    func testMovingScoopsBothWays() {
        store.addExpense(amountCents: 40_000, categoryID: food, title: "Flight", date: now)
        let id = makeBucket(elsewhere: 100_000)
        let flight = store.data.transactions.first { $0.kind == .expense }!
        store.moveScoop(flight, toBucket: id)
        XCTAssertEqual(store.balanceCents, 600_000)
        XCTAssertEqual(store.currentExpensesCents, 0)
        XCTAssertEqual(remaining(id), 60_000)
        store.moveScoop(store.bucket(id)!.scoops[0], toBucket: nil)
        XCTAssertEqual(store.balanceCents, 560_000)
        XCTAssertEqual(store.currentExpensesCents, 40_000)
        XCTAssertEqual(store.data.transactions.first { $0.kind == .expense }, flight)
        XCTAssertEqual(remaining(id), 100_000)
    }
    func testMovingANewBucketScoopToEverydayUsesThePeriodOfItsDate() {
        let first = store.activePeriod!
        store.addPeriod(paycheckCents: 1, date: Calendar.current.date(byAdding: .day, value: 10, to: now)!)
        let id = makeBucket(elsewhere: 100_000, spent: 500)
        store.moveScoop(store.bucket(id)!.scoops[0], toBucket: nil)
        XCTAssertEqual(store.data.transactions.first { $0.kind == .expense }?.periodID, first.id)
    }
    func testMovingBetweenBuckets() {
        let a = makeBucket(elsewhere: 100, spent: 40), b = makeBucket(elsewhere: 100)
        store.moveScoop(store.bucket(a)!.scoops[0], toBucket: b)
        XCTAssertEqual([remaining(a), remaining(b)], [100, 60])
    }
    func testSpendingScopes() {
        store.addExpense(amountCents: 100, categoryID: food, title: "", date: now)
        let id = makeBucket(elsewhere: 1_000, spent: 20)
        store.addBucketScoop(bucketID: id, amountCents: 3, categoryID: food, title: "", date: now.addingTimeInterval(-40 * 86_400))
        func total(_ scope: SpendingScope, _ all: Bool) -> Int64 { store.expenses(scope: scope, allHistory: all).reduce(0) { $0 + $1.amountCents } }
        XCTAssertEqual([total(.everyday, false), total(.buckets, false), total(.all, false)], [100, 20, 120])
        XCTAssertEqual([total(.everyday, true), total(.buckets, true), total(.all, true)], [100, 23, 123])
    }
    func testCannotReturnMoreThanCameFromAvailableCash() {
        let id = makeBucket(available: 100)
        store.transferToBucket(bucketID: id, amountCents: -60, date: now)
        let funding = store.bucketTransfers(id).first { $0.amountCents < 0 }!
        store.delete(funding)
        XCTAssertEqual(store.bucketTransfers(id).count, 2)
        finish(id)
        store.delete(settlements(id)[0])
        XCTAssertEqual(settlements(id).count, 1)
    }
    func testDeletingACategoryReassignsBucketScoops() {
        let id = makeBucket(elsewhere: 100, spent: 10)
        let other = store.data.categories[0].id
        store.deleteCategory(store.data.categories[1], reassignTo: other)
        XCTAssertEqual(store.bucket(id)!.scoops[0].categoryID, other)
    }
    func testPersistenceAndBackupRoundTrip() throws {
        let id = makeBucket(available: 50_000, elsewhere: 50_000, spent: 20_000)
        finish(id, add: true)
        XCTAssertEqual(LedgerStore(directory: directory).data.buckets, store.data.buckets)
        let backup = try LedgerBackup(json: Data(contentsOf: store.exportURL()))
        XCTAssertEqual(backup.data.buckets, store.data.buckets)
        XCTAssertEqual(backup.data.transactions, store.data.transactions)
    }
    func testOlderLedgersLoadWithoutBuckets() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(store.data)) as! [String: Any]
        json["buckets"] = nil
        XCTAssertTrue(try LedgerBackup(json: JSONSerialization.data(withJSONObject: json)).data.buckets.isEmpty)
    }
    func testInvalidBucketBackupsAreRejected() throws {
        let id = makeBucket(available: 100, spent: 10)
        func rejects(_ change: (inout LedgerData) -> Void) {
            var data = store.data
            change(&data)
            XCTAssertThrowsError(try LedgerBackup(json: JSONEncoder().encode(data)))
        }
        XCTAssertNoThrow(try LedgerBackup(json: JSONEncoder().encode(store.data)))
        rejects { $0.buckets.append($0.buckets[0]) }
        rejects { $0.buckets.removeAll() }
        rejects { $0.buckets[0].scoops[0].amountCents = -1 }
        rejects { $0.buckets[0].scoops[0].amountCents = .max }
        rejects { $0.buckets[0].scoops[0].kind = .paycheck }
        rejects { $0.buckets[0].scoops[0].bucketID = nil }
        rejects { $0.buckets[0].scoops[0].id = $0.transactions[0].id }
        rejects { $0.transactions[0].bucketID = id }
        rejects { data in for index in data.transactions.indices where data.transactions[index].kind == .bucketTransfer { data.transactions[index].isSettlement = true } }
    }

    // MARK: Savings goals

    private func makeGoal(_ goal: Int64 = 120_000) -> UUID { store.addBucket(name: "Bike", icon: "star.fill", goalCents: goal) }
    private func isSaving(_ id: UUID) -> Bool { store.isSaving(store.bucket(id)!) }
    private func contribute(_ id: UUID, _ cents: Int64, name: String = "") { store.transferToBucket(bucketID: id, amountCents: cents, name: name, date: now) }

    func testContributionsFillTheGoalWithoutCountingAsSpending() {
        let id = makeGoal()
        contribute(id, 70_000, name: "Biweekly savings")
        XCTAssertTrue(isSaving(id))
        XCTAssertEqual(store.balanceCents, 530_000)
        XCTAssertEqual(store.currentExpensesCents, 0)
        XCTAssertTrue(store.expenses(scope: .all, allHistory: true).isEmpty)
        store.addBucketDeposit(bucketID: id, amountCents: 50_000, source: "Gift", date: now)
        XCTAssertFalse(isSaving(id))
        XCTAssertEqual(store.balanceCents, 530_000)
        store.addBucketScoop(bucketID: id, amountCents: 120_000, categoryID: food, title: "Bike", date: now)
        XCTAssertEqual(store.expenses(scope: .all, allHistory: true).map(\.amountCents), [120_000])
    }
    func testSpendingEarlyKeepsSavingProgress() {
        let id = makeGoal()
        contribute(id, 45_000)
        store.addBucketScoop(bucketID: id, amountCents: 6_000, categoryID: food, title: "Helmet", date: now)
        XCTAssertTrue(isSaving(id))
        XCTAssertEqual(store.summary(of: store.bucket(id)!).fundedCents, 45_000)
        XCTAssertEqual(remaining(id), 39_000)
    }
    func testDroppingBelowTheGoalResumesSavingUntilSpendingStarts() {
        let id = makeGoal()
        contribute(id, 125_000)
        XCTAssertFalse(isSaving(id))
        store.transferToBucket(bucketID: id, amountCents: -10_000, date: now)
        XCTAssertTrue(isSaving(id))
        contribute(id, 10_000)
        store.updateBucket(id, name: "Bike", icon: "star.fill", goalCents: 200_000)
        XCTAssertTrue(isSaving(id))
        store.updateBucket(id, name: "Bike", icon: "star.fill", goalCents: 125_000)
        store.addBucketScoop(bucketID: id, amountCents: 1, categoryID: food, title: "", date: now)
        store.updateBucket(id, name: "Bike", icon: "star.fill", goalCents: 200_000)
        XCTAssertFalse(isSaving(id))
    }
    func testMovingAScoopInAfterTheGoalStartsSpending() {
        let id = makeGoal(100)
        contribute(id, 100)
        store.addExpense(amountCents: 10, categoryID: food, title: "", date: now)
        store.moveScoop(store.data.transactions.first { $0.kind == .expense }!, toBucket: id)
        XCTAssertEqual(store.bucket(id)!.startedSpending, true)
    }
    func testStartingEarlyAndResuming() {
        let id = makeGoal()
        store.setStartedSpending(id, true)
        XCTAssertFalse(isSaving(id))
        store.setStartedSpending(id, false)
        XCTAssertTrue(isSaving(id))
    }
    func testAddingAndRemovingAGoalLater() {
        let id = makeBucket(elsewhere: 100, spent: 10)
        XCTAssertFalse(isSaving(id))
        store.updateBucket(id, name: "Trip", icon: "airplane", goalCents: 200)
        XCTAssertTrue(isSaving(id))
        store.setStartedSpending(id, true)
        store.updateBucket(id, name: "Trip", icon: "airplane", goalCents: nil)
        XCTAssertFalse(isSaving(id))
        XCTAssertNil(store.bucket(id)!.startedSpending)
    }
    func testGivingUpOnAGoal() {
        let finished = makeGoal()
        contribute(finished, 45_000)
        finish(finished)
        XCTAssertEqual(store.balanceCents, 600_000)
        XCTAssertFalse(isSaving(finished))
        XCTAssertEqual(store.bucketTransfers(finished).count, 2)
        store.deleteBucket(finished)
        XCTAssertEqual(store.balanceCents, 600_000)
    }
    func testLastContributionIgnoresReturnsAndSettlements() {
        let id = makeGoal()
        XCTAssertNil(store.lastContribution(to: store.bucket(id)!))
        store.addBucketDeposit(bucketID: id, amountCents: 5_000, source: "Gift", date: now.addingTimeInterval(-86_400))
        contribute(id, 7_500, name: "Biweekly savings")
        store.transferToBucket(bucketID: id, amountCents: -500, date: now.addingTimeInterval(60))
        let last = store.lastContribution(to: store.bucket(id)!)
        XCTAssertEqual(last?.source, "Biweekly savings")
        XCTAssertEqual(last?.amountCents, -7_500)
    }
    func testGoalBackups() throws {
        let id = makeGoal()
        contribute(id, 45_000, name: "Biweekly savings")
        store.setStartedSpending(id, true)
        let backup = try LedgerBackup(json: JSONEncoder().encode(store.data))
        XCTAssertEqual(backup.data.buckets, store.data.buckets)
        XCTAssertEqual(backup.data.transactions, store.data.transactions)
        for goal in [0, -1, Int64.max] {
            var data = store.data
            data.buckets[0].goalCents = goal
            XCTAssertThrowsError(try LedgerBackup(json: JSONEncoder().encode(data)))
        }
    }
    func testBucketsSavedBeforeGoalsStillLoad() throws {
        let id = makeBucket(available: 100)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(store.data)) as! [String: Any]
        var buckets = json["buckets"] as! [[String: Any]]
        buckets[0]["goalCents"] = nil
        buckets[0]["startedSpending"] = nil
        json["buckets"] = buckets
        XCTAssertEqual(try LedgerBackup(json: JSONSerialization.data(withJSONObject: json)).data.buckets.map(\.id), [id])
    }

    // MARK: Purchases

    func testStoreKitConfigurationMatchesTheApp() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Unlimited", withExtension: "storekit"))
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let product = try XCTUnwrap((config["products"] as? [[String: Any]])?.first)
        XCTAssertEqual(product["productID"] as? String, PurchaseManager.plusID)
        XCTAssertEqual(product["displayPrice"] as? String, "1.99")
        XCTAssertEqual(product["type"] as? String, "NonConsumable")
        XCTAssertEqual(product["familyShareable"] as? Bool, false)
    }
    func testPurchaseUnlocksAndRefundLocks() async throws {
        let session = try SKTestSession(configurationFileNamed: "Unlimited")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        let purchases = PurchaseManager()
        await purchases.refreshEntitlement()
        XCTAssertFalse(purchases.isUnlocked)
        XCTAssertTrue(purchases.canCreateBucket(existing: 0))
        XCTAssertFalse(purchases.canCreateBucket(existing: 1))
        await purchases.loadProduct()
        // SKTestSession can fail to reach the simulator's StoreKit service, notably from the command line.
        guard let product = purchases.product else { throw XCTSkip("StoreKit testing isn't available here. Run this test in Xcode.") }
        XCTAssertEqual(product.price, Decimal(string: "1.99"))
        XCTAssertFalse(product.isFamilyShareable)
        await purchases.purchase()
        XCTAssertTrue(purchases.isUnlocked)
        XCTAssertTrue(purchases.canCreateBucket(existing: 5))
        let relaunched = PurchaseManager()
        await relaunched.refreshEntitlement()
        XCTAssertTrue(relaunched.isUnlocked)
        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        for _ in 0..<50 where purchases.isUnlocked { try await Task.sleep(for: .milliseconds(100)); await purchases.refreshEntitlement() }
        XCTAssertFalse(purchases.isUnlocked)
        session.clearTransactions()
    }
}
