import Foundation
import StoreKit

/// Sells the one-time unlock for unlimited buckets. Only creating buckets is ever gated, so people
/// can always view, edit, export, import, and delete the buckets they have.
@MainActor
final class PurchaseManager: ObservableObject {
    static let unlimitedBucketsID = "com.mcf.scoops.unlimitedbuckets"
    static let freeBuckets = 1

    @Published private(set) var isUnlocked = false
    @Published private(set) var product: Product?
    @Published private(set) var isWorking = false
    @Published var message: String?
    private var updates: Task<Void, Never>?

    init() {
        updates = Task { [weak self] in
            await self?.refreshEntitlement()
            // Purchases approved later (Ask to Buy), made on another device, or refunded.
            for await update in StoreKit.Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refreshEntitlement()
            }
        }
    }
    deinit { updates?.cancel() }

    func canCreateBucket(existing: Int) -> Bool { isUnlocked || existing < Self.freeBuckets }

    func refreshEntitlement() async {
        var unlocked = false
        for await entitlement in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.productID == Self.unlimitedBucketsID, transaction.revocationDate == nil { unlocked = true }
        }
        isUnlocked = unlocked
    }
    func loadProduct() async {
        guard product == nil else { return }
        isWorking = true
        defer { isWorking = false }
        product = try? await Product.products(for: [Self.unlimitedBucketsID]).first
    }
    func purchase() async {
        guard let product, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refreshEntitlement()
            case .success(.unverified):
                message = "Your purchase couldn’t be verified. Try Restore Purchases."
            case .pending:
                message = "Your purchase is waiting for approval. Buckets unlock once it’s approved."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch { message = "The purchase didn’t go through. Please try again." }
    }
    func restore() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await AppStore.sync()
            await refreshEntitlement()
            message = isUnlocked ? "Unlimited Buckets is unlocked." : "No earlier purchase was found for this Apple Account."
        } catch StoreKitError.userCancelled {
        } catch { message = "Purchases couldn’t be restored. Check your connection and try again." }
    }
}
