import XCTest
@testable import MCF

@MainActor
final class CategoryTests: XCTestCase {
    private var directory: URL!
    private var store: LedgerStore!
    private var groceries: UUID!
    private var housing: UUID!
    private let now = Date()

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = LedgerStore(directory: directory)
        store.saveSetup(openingCents: 100_000, currency: "USD")
        store.addPeriod(paycheckCents: 50_000, date: now)
        housing = store.data.categories[0].id
        groceries = store.data.categories[1].id
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private func subcategory(_ name: String, in parent: UUID) -> UUID { store.addCategory(name: name, icon: "leaf.fill", parentID: parent)! }

    func testEditingACategoryKeepsItsNewIcon() {
        var category = store.category(groceries)!
        category.icon = "cart.fill"
        store.updateCategory(category)
        XCTAssertEqual(LedgerStore(directory: directory).category(groceries)?.icon, "cart.fill")
        let id = store.addCategory(name: "Pets", icon: "pawprint.fill")!
        XCTAssertEqual(store.category(id)?.icon, "pawprint.fill")
    }
    func testSubcategoriesNestOneLevelDeep() {
        let produce = subcategory("Produce", in: groceries)
        XCTAssertEqual(store.categoryPath(produce), "Groceries › Produce")
        XCTAssertEqual(store.categoryPath(groceries), "Groceries")
        XCTAssertEqual(store.subcategories(of: groceries).map(\.id), [produce])
        XCTAssertEqual(store.orderedCategories.map(\.id).prefix(3), [housing, groceries, produce])
        XCTAssertNil(store.addCategory(name: "Organic", icon: "leaf.fill", parentID: produce))
        // A parent can't be moved under another category, and nothing can be its own parent.
        var parent = store.category(groceries)!
        parent.parentID = housing
        store.updateCategory(parent)
        XCTAssertNil(store.category(groceries)?.parentID)
        var child = store.category(produce)!
        child.parentID = produce
        store.updateCategory(child)
        XCTAssertEqual(store.category(produce)?.parentID, groceries)
        child.parentID = housing
        store.updateCategory(child)
        XCTAssertEqual(store.categoryPath(produce), "Housing › Produce")
        child.parentID = nil
        store.updateCategory(child)
        XCTAssertEqual(store.categoryPath(produce), "Produce")
    }
    func testSpendingRollsUpIntoTheParent() {
        let produce = subcategory("Produce", in: groceries), snacks = subcategory("Snacks", in: groceries)
        store.addExpense(amountCents: 1_000, categoryID: produce, title: "", date: now)
        store.addExpense(amountCents: 300, categoryID: snacks, title: "", date: now)
        store.addExpense(amountCents: 200, categoryID: groceries, title: "", date: now)
        store.addExpense(amountCents: 5_000, categoryID: housing, title: "", date: now)
        let rows = store.spendByCategory(store.expenses(scope: .all, allHistory: true))
        XCTAssertEqual(rows.map(\.id), [housing, groceries])
        XCTAssertEqual(rows.map(\.amountCents), [5_000, 1_500])
        XCTAssertTrue(rows[0].subcategories.isEmpty)
        XCTAssertEqual(rows[1].subcategories.map(\.id), [produce, snacks, groceries])
        XCTAssertEqual(rows[1].subcategories.map(\.amountCents), [1_000, 300, 200])
        XCTAssertEqual(store.data.transactions.last { $0.categoryID == produce }?.title, "Produce")
    }
    func testDeletingAParentDeletesItsSubcategoriesAndMovesTheirScoops() {
        let produce = subcategory("Produce", in: groceries)
        store.addExpense(amountCents: 100, categoryID: produce, title: "", date: now)
        let bucket = store.addBucket(name: "Trip", icon: "airplane")
        store.addBucketScoop(bucketID: bucket, amountCents: 50, categoryID: produce, title: "", date: now)
        store.deleteCategory(store.category(groceries)!, reassignTo: produce)
        XCTAssertNotNil(store.category(groceries), "Can't move scoops into a category being deleted")
        store.deleteCategory(store.category(groceries)!, reassignTo: housing)
        XCTAssertNil(store.category(groceries))
        XCTAssertNil(store.category(produce))
        XCTAssertEqual(store.data.transactions.filter { $0.kind == .expense }.map(\.categoryID), [housing])
        XCTAssertEqual(store.bucket(bucket)!.scoops.map(\.categoryID), [housing])
    }
    func testDeletingASubcategoryMovesScoopsToItsParent() {
        let produce = subcategory("Produce", in: groceries)
        store.addExpense(amountCents: 100, categoryID: produce, title: "", date: now)
        store.deleteCategory(store.category(produce)!, reassignTo: groceries)
        XCTAssertEqual(store.subcategories(of: groceries).count, 0)
        XCTAssertEqual(store.data.transactions.first { $0.kind == .expense }?.categoryID, groceries)
    }
    func testSubcategoryBackups() throws {
        let produce = subcategory("Produce", in: groceries)
        let backup = try LedgerBackup(json: JSONEncoder().encode(store.data))
        XCTAssertEqual(backup.data.categories, store.data.categories)
        func rejects(_ parent: UUID?) {
            var data = store.data
            data.categories[data.categories.firstIndex { $0.id == produce }!].parentID = parent
            XCTAssertThrowsError(try LedgerBackup(json: JSONEncoder().encode(data)))
        }
        rejects(UUID())
        rejects(produce)
        let nested = subcategory("Organic", in: housing)
        rejects(nested)
    }
    func testCategoriesSavedBeforeSubcategoriesStillLoad() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(store.data)) as! [String: Any]
        json["categories"] = (json["categories"] as! [[String: Any]]).map { $0.filter { $0.key != "parentID" } }
        let backup = try LedgerBackup(json: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(backup.data.categories, store.data.categories)
        XCTAssertTrue(backup.data.categories.allSatisfy { $0.parentID == nil })
    }
}
