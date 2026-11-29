import SwiftUI

@main
struct MCFApp: App {
    @StateObject private var ledger = LedgerStore()
    @StateObject private var purchases = PurchaseManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(ledger)
                .environmentObject(purchases)
                .tint(Color(hex: 0x14203D))
        }
    }
}
