import SwiftUI
import Charts
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var appLock = AppLockManager()
    @State private var showSetup = false
    @State private var showExpense = false
    @State private var showIncome = false
    @State private var showPeriod = false
    @State private var tab = AppTab.overview

    var body: some View {
        ZStack {
            if ledger.loadState == .loaded {
                TabView(selection: $tab) {
                    NavigationStack {
                        OverviewView(showExpense: $showExpense, showIncome: $showIncome, showPeriod: $showPeriod, openBuckets: { tab = .buckets })
                    }
                    .tabItem { Label("Overview", systemImage: "square.grid.2x2.fill") }.tag(AppTab.overview)
                    NavigationStack { TransactionsView() }
                        .tabItem { Label("Activity", systemImage: "list.bullet.rectangle") }.tag(AppTab.activity)
                    NavigationStack { SpendingView() }
                        .tabItem { Label("Scoops", systemImage: "chart.pie.fill") }.tag(AppTab.scoops)
                    NavigationStack { BucketsView() }
                        .tabItem { Label("Buckets", systemImage: "tray.full.fill") }.tag(AppTab.buckets)
                    NavigationStack { SettingsView() }
                        .tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(AppTab.settings)
                }
            } else {
                LedgerRecoveryView()
            }
            if appLock.isEnabled && (!appLock.isUnlocked || scenePhase != .active) {
                AppLockScreen().zIndex(1)
            }
        }
        .environmentObject(appLock)
        .onAppear { showSetup = ledger.needsSetup }
        .onChange(of: ledger.needsSetup) { _, needsSetup in
            if needsSetup { showSetup = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            ledger.reloadIfNeeded()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { ledger.reloadIfNeeded() }
            if phase == .background {
                appLock.lockForBackground()
            } else if phase == .active && appLock.isEnabled && !appLock.isUnlocked {
                Task { await appLock.unlock() }
            }
        }
        .sheet(isPresented: $showSetup) { SetupView() }
        .sheet(isPresented: $showExpense) { TransactionFormView(kind: .expense) }
        .sheet(isPresented: $showIncome) { TransactionFormView(kind: .income) }
        .sheet(isPresented: $showPeriod) { NewPeriodView() }
    }
}

enum AppTab: Hashable { case overview, activity, scoops, buckets, settings }

/// Shown instead of the app when a saved ledger exists but can't be loaded.
struct LedgerRecoveryView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @State private var showImporter = false
    @State private var confirmStartOver = false
    @State private var errorMessage: String?
    private var isDamaged: Bool { ledger.loadState == .damaged }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(isDamaged ? "Your saved ledger appears to be damaged, so Scoops can’t open it. The file hasn’t been changed." : "Scoops can’t access your saved ledger right now. Your data hasn’t been changed. Unlock your device and try again.")
                    Button { ledger.reloadIfNeeded() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    if isDamaged {
                        ShareLink(item: ledger.fileURL) { Label("Share damaged ledger file", systemImage: "square.and.arrow.up") }
                    }
                }
                Section {
                    Button { showImporter = true } label: { Label("Import ledger backup", systemImage: "square.and.arrow.down") }
                    Button("Start over", systemImage: "trash", role: .destructive) { confirmStartOver = true }
                } header: { Text("Other options") } footer: {
                    Text("Both options replace the ledger in the app. The unreadable file is kept, and you can share it later from Settings.")
                }
            }
            .navigationTitle("Ledger unavailable")
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                do { try ledger.restore(LedgerBackup(contentsOf: result.get())) }
                catch { errorMessage = error.localizedDescription }
            }
            .alert("Start over?", isPresented: $confirmStartOver) {
                Button("Start over", role: .destructive) {
                    do { try ledger.startOver() }
                    catch { errorMessage = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("You’ll set up Scoops with an empty ledger. The unreadable file is kept on this device.") }
            .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }
}

struct OverviewView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Binding var showExpense: Bool
    @Binding var showIncome: Bool
    @Binding var showPeriod: Bool
    let openBuckets: () -> Void
    private var recent: [CashTransaction] { Array(ledger.data.transactions.sorted { $0.date > $1.date }.prefix(5)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("AVAILABLE CASH").font(.caption.weight(.bold)).tracking(1.3).foregroundStyle(.white.opacity(0.78))
                    Text(Money.string(ledger.balanceCents, currency: ledger.data.currencyCode)).font(.system(size: 38, weight: .bold, design: .rounded)).foregroundStyle(.white).minimumScaleFactor(0.7).lineLimit(1)
                    Label(ledger.activePeriod == nil ? "Ready when you are" : "Scoop money out, carry the rest forward", systemImage: "arrow.right.circle.fill").font(.subheadline).foregroundStyle(.white.opacity(0.82))
                }
                .padding(22).frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [Color(hex: 0x253654), Color(hex: 0x10182D)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))

                VStack(alignment: .leading, spacing: 14) {
                    HStack { Text("This pay period").font(.title3.bold()); Spacer(); if let period = ledger.activePeriod { Text(period.startDate.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary) } }
                    HStack(spacing: 10) {
                        MetricCard(title: "Paycheck", amount: ledger.currentPaycheckCents, currency: ledger.data.currencyCode, icon: "briefcase.fill", tint: Color(hex: 0x14203D))
                        MetricCard(title: "Extra income", amount: ledger.additionalIncomeCents, currency: ledger.data.currencyCode, icon: "plus.circle.fill", tint: Color(hex: 0x43587B))
                    }
                    HStack(spacing: 10) {
                        MetricCard(title: "Total income", amount: ledger.currentIncomeCents, currency: ledger.data.currencyCode, icon: "arrow.down.left", tint: Color(hex: 0x14203D))
                        MetricCard(title: "Scoops out", amount: ledger.currentExpensesCents, currency: ledger.data.currencyCode, icon: "arrow.up.right", tint: Color(hex: 0xD49B4A))
                    }
                    MetricCard(title: "Net remaining", amount: ledger.currentNetCents, currency: ledger.data.currencyCode, icon: "equal.circle.fill", tint: .primary)
                }
                BucketsCard(open: openBuckets)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Quick actions").font(.title3.bold())
                    HStack(spacing: 10) {
                        ActionButton(title: "Add a scoop", icon: "minus", color: Color(hex: 0x14203D)) { showExpense = true }
                        ActionButton(title: "Add income", icon: "plus", color: Color(hex: 0x43587B)) { showIncome = true }
                    }
                    Button { showPeriod = true } label: {
                        Label(ledger.activePeriod == nil ? "Start your first pay period" : "Start a new pay period", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(14)
                            .background(Color(hex: 0xF4EBD5), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack { Text("Recent activity").font(.title3.bold()); Spacer(); NavigationLink("See all") { TransactionsView() }.font(.subheadline.weight(.semibold)) }
                    if recent.isEmpty { EmptyState(icon: "tray", title: "No transactions yet", message: "Your activity will show up here.") }
                    else { VStack(spacing: 0) { ForEach(recent) { TransactionRow(transaction: $0) ; if $0.id != recent.last?.id { Divider().padding(.leading, 56) } } }.padding(.horizontal, 14).background(.background, in: RoundedRectangle(cornerRadius: 18)) }
                }
            }.padding(18)
        }
        .background(Color(hex: 0xFFFAEF))
        .navigationTitle("Scoops Cash Flow")
    }
}

struct MetricCard: View {
    let title: String; let amount: Int64; let currency: String; let icon: String; let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(Money.string(amount, currency: currency)).font(.system(.headline, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.background, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct ActionButton: View {
    let title: String; let icon: String; let color: Color; let action: () -> Void
    var body: some View { Button(action: action) { Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(14).foregroundStyle(color).background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 14)) } }
}

struct TransactionsView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @State private var search = ""
    @State private var categoryID: UUID?
    @State private var filterByDate = false
    @State private var startDate = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: .now)) ?? .now
    @State private var endDate = Date()
    @State private var selectedTransaction: CashTransaction?
    @State private var showingExpense = false
    @State private var showingIncome = false
    private var filtered: [CashTransaction] {
        // A top-level category includes its subcategories.
        let categories = categoryID.map(ledger.categoryFamily)
        return ledger.data.transactions.filter { transaction in
            (categories?.contains(transaction.categoryID) ?? true) &&
            (!filterByDate || (transaction.date >= Calendar.current.startOfDay(for: startDate) && transaction.date < Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: endDate))!)) &&
            (search.isEmpty || transaction.title.localizedCaseInsensitiveContains(search) || transaction.source.localizedCaseInsensitiveContains(search) || (transaction.kind == .expense && ledger.categoryPath(transaction.categoryID).localizedCaseInsensitiveContains(search)))
        }.sorted { $0.date > $1.date }
    }
    var body: some View {
        List {
            Section("Filters") {
                Picker("Category", selection: $categoryID) {
                    Text("All categories").tag(UUID?.none)
                    ForEach(ledger.orderedCategories) { category in Text(ledger.categoryPath(category.id)).tag(Optional(category.id)) }
                }
                Toggle("Filter by date", isOn: $filterByDate)
                if filterByDate {
                    DatePicker("From", selection: $startDate, displayedComponents: .date)
                    DatePicker("Through", selection: $endDate, displayedComponents: .date)
                }
            }
            if filtered.isEmpty { ContentUnavailableView(search.isEmpty ? "No transactions" : "No matches", systemImage: "magnifyingglass", description: Text("Try another search or add a transaction.")) }
            else {
                ForEach(filtered) { transaction in
                    TransactionRow(transaction: transaction).contentShape(Rectangle()).onTapGesture { if transaction.isSettlement != true { selectedTransaction = transaction } }
                        .swipeActions { if ledger.canDelete(transaction) { Button(role: .destructive) { ledger.delete(transaction) } label: { Label("Delete", systemImage: "trash") } } }
                }
            }
        }
        .onChange(of: ledger.data.categories) { _, categories in
            // Importing or deleting can remove the selected category, which would hide every transaction.
            if let categoryID, !categories.contains(where: { $0.id == categoryID }) { self.categoryID = nil }
        }
        .searchable(text: $search, prompt: "Search activity")
        .navigationTitle("Activity")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Menu { Button("Expense", systemImage: "minus") { showingExpense = true }; Button("Income", systemImage: "plus") { showingIncome = true } } label: { Image(systemName: "plus.circle.fill") } } }
        .sheet(isPresented: $showingExpense) { TransactionFormView(kind: .expense) }
        .sheet(isPresented: $showingIncome) { TransactionFormView(kind: .income) }
        .sheet(item: $selectedTransaction) { transaction in
            if transaction.kind == .bucketTransfer, let bucketID = transaction.bucketID { BucketFundingForm(bucketID: bucketID, mode: .edit(transaction)) }
            else { TransactionFormView(kind: transaction.kind, existing: transaction) }
        }
    }
}

struct TransactionRow: View {
    @EnvironmentObject private var ledger: LedgerStore
    let transaction: CashTransaction
    var showsBucket = true
    private var isExpense: Bool { transaction.kind == .expense }
    private var subtitle: String {
        if transaction.kind == .bucketTransfer {
            // A named transfer shows its name as the title, so the subtitle says which bucket.
            let bucket = transaction.source.isEmpty ? "bucket" : transaction.title
            return transaction.isSettlement == true ? "Bucket finished" : transaction.amountCents < 0 ? "Moved to \(bucket)" : "Returned from \(bucket)"
        }
        guard isExpense else { return transaction.kind.title }
        let category = ledger.categoryPath(transaction.categoryID)
        if showsBucket, let bucket = ledger.bucket(transaction.bucketID) { return "\(category) · \(bucket.name)" }
        return category
    }
    private var displayedAmount: Int64 { transaction.kind.balanceEffect(for: transaction.amountCents) }
    private var icon: String {
        if isExpense { return ledger.data.categories.first(where: { $0.id == transaction.categoryID })?.icon ?? "circle" }
        if transaction.kind == .paycheck { return "briefcase.fill" }
        if transaction.kind == .bucketTransfer { return ledger.bucket(transaction.bucketID)?.icon ?? "tray.full.fill" }
        if transaction.kind == .balanceAdjustment { return "arrow.left.arrow.right.circle.fill" }
        return "plus.circle.fill"
    }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(isExpense ? Color(hex: 0xD49B4A) : Color(hex: 0x14203D)).frame(width: 40, height: 40).background((isExpense ? Color(hex: 0xD49B4A) : Color(hex: 0x14203D)).opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(transaction.kind == .bucketTransfer && !transaction.source.isEmpty ? transaction.source : transaction.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(displayedAmount > 0 ? "+" : "")\(Money.string(displayedAmount, currency: ledger.data.currencyCode))").font(.subheadline.weight(.semibold)).monospacedDigit()
                Text(transaction.date.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 5).listRowSeparator(.hidden)
    }
}

struct SpendingView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @State private var useAllHistory = false
    @State private var scope = SpendingScope.everyday
    private var expenses: [CashTransaction] { ledger.expenses(scope: scope, allHistory: useAllHistory) }
    private var rows: [CategorySpend] { ledger.spendByCategory(expenses) }
    private var total: Int64 { rows.reduce(0) { $0 + $1.amountCents } }
    private var heading: String {
        let range = useAllHistory ? "all history" : "this period"
        switch scope {
        case .everyday: return useAllHistory ? "All everyday scoops" : "Everyday scoops this period"
        case .buckets: return "Bucket scoops, \(range)"
        case .all: return "Everyday and bucket scoops, \(range)"
        }
    }
    private func subtotal(_ scope: SpendingScope) -> String {
        Money.string(ledger.expenses(scope: scope, allHistory: useAllHistory).reduce(0) { $0 + $1.amountCents }, currency: ledger.data.currencyCode)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Range", selection: $useAllHistory) { Text("This period").tag(false); Text("All history").tag(true) }.pickerStyle(.segmented)
                if !ledger.data.buckets.isEmpty { Picker("Include", selection: $scope) { ForEach(SpendingScope.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }
                VStack(alignment: .leading, spacing: 5) { Text(heading).font(.subheadline).foregroundStyle(.secondary); Text(Money.string(total, currency: ledger.data.currencyCode)).font(.largeTitle.bold()).monospacedDigit()
                    if scope == .all { Text("Everyday \(subtotal(.everyday))  ·  Buckets \(subtotal(.buckets))").font(.caption).foregroundStyle(.secondary) } }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading).background(.background, in: RoundedRectangle(cornerRadius: 20))
                if rows.isEmpty { EmptyState(icon: "chart.pie", title: "Nothing to analyze yet", message: "Your scoops will appear here by category.") }
                else {
                    Chart { ForEach(rows) { row in SectorMark(angle: .value(row.category.name, row.amountCents), innerRadius: .ratio(0.62), angularInset: 2).foregroundStyle(by: .value("Category", row.category.name)) } }
                        .frame(height: 220).padding(10).background(.background, in: RoundedRectangle(cornerRadius: 20))
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            NavigationLink { CategoryTransactionsView(category: row.category, scope: scope, useAllHistory: useAllHistory) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: row.category.icon).foregroundStyle(Color(hex: 0x14203D)).frame(width: 34)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.category.name).font(.subheadline.weight(.medium))
                                        if !row.subcategories.isEmpty { Text(subcategorySummary(row)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 3) { Text(Money.string(row.amountCents, currency: ledger.data.currencyCode)).font(.subheadline.weight(.semibold)); Text(total > 0 ? "\(Int((Double(row.amountCents) / Double(total) * 100).rounded()))%" : "0%").font(.caption).foregroundStyle(.secondary) }
                                }
                                    .padding(14).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if row.id != rows.last?.id { Divider().padding(.leading, 58) }
                        }
                    }.background(.background, in: RoundedRectangle(cornerRadius: 20))
                }
            }.padding(18)
        }.background(Color(hex: 0xFFFAEF)).navigationTitle("Scoops")
            // The filter is hidden without buckets, so it can't be left on a bucket view.
            .onChange(of: ledger.data.buckets.isEmpty) { _, isEmpty in if isEmpty { scope = .everyday } }
    }
    /// The subcategories in a row, largest first, such as "Produce, Snacks, and 2 more".
    private func subcategorySummary(_ row: CategorySpend) -> String {
        let names = row.subcategories.map { $0.category.id == row.category.id ? "General" : $0.category.name }
        return names.count <= 3 ? names.formatted(.list(type: .and)) : "\(names.prefix(2).joined(separator: ", ")), and \(names.count - 2) more"
    }
}

struct CategoryTransactionsView: View {
    @EnvironmentObject private var ledger: LedgerStore
    let category: ExpenseCategory
    let scope: SpendingScope
    let useAllHistory: Bool
    /// The category's scoops, including those in its subcategories.
    private var expenses: [CashTransaction] {
        let family = ledger.categoryFamily(category.id)
        return ledger.expenses(scope: scope, allHistory: useAllHistory).filter { family.contains($0.categoryID) }
    }
    var body: some View {
        let breakdown = ledger.spendByCategory(expenses).first { $0.id == category.id }?.subcategories ?? []
        List {
            if !breakdown.isEmpty {
                Section("Subcategories") {
                    ForEach(breakdown) { row in
                        let isGeneral = row.category.id == category.id
                        NavigationLink {
                            if isGeneral { CategoryTransactionsList(transactions: expenses.filter { $0.categoryID == category.id }).navigationTitle("\(category.name), general") }
                            else { CategoryTransactionsView(category: row.category, scope: scope, useAllHistory: useAllHistory) }
                        } label: {
                            LabeledContent { Text(Money.string(row.amountCents, currency: ledger.data.currencyCode)).monospacedDigit() } label: {
                                Label(isGeneral ? "General" : row.category.name, systemImage: isGeneral ? "tray" : row.category.icon)
                            }
                        }
                    }
                }
            }
            Section { ForEach(expenses.sorted { $0.date > $1.date }) { TransactionRow(transaction: $0) } } header: { if !breakdown.isEmpty { Text("Scoops") } }
        }.navigationTitle(category.isSubcategory ? ledger.categoryPath(category.id) : category.name)
    }
}

private struct CategoryTransactionsList: View {
    let transactions: [CashTransaction]
    var body: some View { List(transactions.sorted { $0.date > $1.date }) { TransactionRow(transaction: $0) } }
}

/// Category totals in a list, with each subcategory indented beneath its parent.
struct CategoryBreakdownRows: View {
    @EnvironmentObject private var ledger: LedgerStore
    let rows: [CategorySpend]
    var body: some View {
        ForEach(rows) { row in
            LabeledContent { amount(row) } label: { Label(row.category.name, systemImage: row.category.icon) }
            ForEach(row.subcategories) { sub in
                LabeledContent { amount(sub) } label: { Text(sub.category.id == row.category.id ? "General" : sub.category.name).padding(.leading, 38) }
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
    private func amount(_ row: CategorySpend) -> some View { Text(Money.string(row.amountCents, currency: ledger.data.currencyCode)).monospacedDigit() }
}

struct PeriodsView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @State private var showNewPeriod = false
    var body: some View {
        List {
            if ledger.data.periods.isEmpty { ContentUnavailableView("No pay periods", systemImage: "calendar", description: Text("Start one when you receive your next paycheck.")) }
            ForEach(ledger.data.periods.sorted { $0.startDate > $1.startDate }) { period in
                NavigationLink { PeriodDetailView(period: period) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text(period.isClosed ? "Pay period" : "Current period").font(.headline); Spacer(); Text(period.isClosed ? "Closed" : "Active").font(.caption.weight(.semibold)).foregroundStyle(period.isClosed ? .secondary : Color(hex: 0x14203D)) }
                        Text(period.startDate.formatted(date: .abbreviated, time: .omitted) + (period.endDate.map { " – " + $0.formatted(date: .abbreviated, time: .omitted) } ?? " – Present")).font(.caption).foregroundStyle(.secondary)
                        let transactions = ledger.periodTransactions(period)
                        let income = transactions.filter { $0.kind == .paycheck || $0.kind == .income }.reduce(Int64(0)) { $0 + $1.amountCents }
                        let expenses = transactions.filter { $0.kind == .expense }.reduce(Int64(0)) { $0 + $1.amountCents }
                        Text("Income \(Money.string(income, currency: ledger.data.currencyCode))  ·  Scooped out \(Money.string(expenses, currency: ledger.data.currencyCode))").font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                    }.padding(.vertical, 5)
                }
            }
        }.navigationTitle("Pay periods").toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showNewPeriod = true } label: { Image(systemName: "plus.circle.fill") } } }.sheet(isPresented: $showNewPeriod) { NewPeriodView() }
    }
}

struct PeriodDetailView: View {
    @EnvironmentObject private var ledger: LedgerStore
    let period: PayPeriod
    private var transactions: [CashTransaction] { ledger.periodTransactions(period).sorted { $0.date > $1.date } }
    private var expenses: [CashTransaction] { transactions.filter { $0.kind == .expense } }
    private var income: [CashTransaction] { transactions.filter { $0.kind == .paycheck || $0.kind == .income } }
    var body: some View {
        List {
            Section("Period summary") {
                LabeledContent("Starting available cash", value: Money.string(ledger.periodStartingCash(period), currency: ledger.data.currencyCode))
                LabeledContent("Paycheck", value: Money.string(income.filter { $0.kind == .paycheck }.reduce(0) { $0 + $1.amountCents }, currency: ledger.data.currencyCode))
                LabeledContent("Additional income", value: Money.string(income.filter { $0.kind == .income }.reduce(0) { $0 + $1.amountCents }, currency: ledger.data.currencyCode))
                LabeledContent("Scoops out", value: Money.string(expenses.reduce(0) { $0 + $1.amountCents }, currency: ledger.data.currencyCode))
                let transfers = transactions.filter { $0.kind == .bucketTransfer }
                let saved = -transfers.filter { $0.amountCents < 0 && $0.isSettlement != true }.reduce(Int64(0)) { $0 + $1.amountCents }
                let returned = transfers.filter { $0.amountCents > 0 }.reduce(Int64(0)) { $0 + $1.amountCents }
                let covered = -transfers.filter { $0.amountCents < 0 && $0.isSettlement == true }.reduce(Int64(0)) { $0 + $1.amountCents }
                if saved > 0 { LabeledContent("Saved to buckets", value: Money.string(saved, currency: ledger.data.currencyCode)) }
                if returned > 0 { LabeledContent("Returned from buckets", value: Money.string(returned, currency: ledger.data.currencyCode)) }
                if covered > 0 { LabeledContent("Covered for buckets", value: Money.string(covered, currency: ledger.data.currencyCode)) }
                LabeledContent("Ending available cash", value: Money.string(ledger.periodEndingCash(period), currency: ledger.data.currencyCode))
            }
            Section("Scoops by category") { CategoryBreakdownRows(rows: ledger.spendByCategory(expenses)) }
            Section("Transactions") { ForEach(transactions) { TransactionRow(transaction: $0) } }
        }.navigationTitle("Period details")
    }
}

struct SettingsView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @EnvironmentObject private var appLock: AppLockManager
    @EnvironmentObject private var purchases: PurchaseManager
    @State private var showPaywall = false
    @State private var showCategories = false
    @State private var showBalanceAdjustment = false
    @State private var exportURL: URL?
    @State private var exportError = false
    @State private var confirmDeleteAll = false
    @State private var showLockError = false
    @State private var showImporter = false
    @State private var pendingImport: LedgerBackup?
    @State private var importResult: ImportResult?
    var body: some View {
        List {
            Section("Preferences") {
                NavigationLink { CurrencyView() } label: { LabeledContent("Currency", value: ledger.data.currencyCode) }
                LabeledContent("Original opening cash", value: Money.string(ledger.data.openingBalanceCents, currency: ledger.data.currencyCode))
                Button { showBalanceAdjustment = true } label: { Label("Record balance adjustment", systemImage: "arrow.left.arrow.right") }
                Button { showCategories = true } label: { Label("Scoop categories", systemImage: "tag") }
            }
            Section {
                NavigationLink { PeriodsView() } label: {
                    LabeledContent {
                        if let period = ledger.activePeriod { Text("Since \(period.startDate.formatted(date: .abbreviated, time: .omitted))") }
                    } label: { Label("Pay periods", systemImage: "calendar") }
                }
            } header: { Text("Pay periods") } footer: { Text("See the history of every pay period, or start a new one when you get paid.") }
            Section("Scoops Plus") {
                if purchases.isUnlocked { Label("Scoops Plus unlocked", systemImage: "checkmark.seal.fill") }
                else {
                    Button { showPaywall = true } label: { Label("Unlock Scoops Plus", systemImage: "tray.full") }
                    Button { Task { await purchases.restore() } } label: { Label("Restore Purchases", systemImage: "arrow.clockwise") }.disabled(purchases.isWorking)
                }
            }
            Section("Security") {
                Toggle("Require Face ID, Touch ID, or passcode", isOn: Binding(
                    get: { appLock.isEnabled },
                    set: { enabled in
                        if enabled {
                            Task {
                                if !(await appLock.enable()), appLock.errorMessage != nil { showLockError = true }
                            }
                        } else {
                            appLock.disable()
                        }
                    }
                ))
                Text("Uses Face ID or Touch ID when available, with your device passcode as fallback. Authentication stays on this device.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Your data") {
                Button { do { exportURL = try ledger.exportURL() } catch { exportError = true } } label: { Label("Export ledger backup", systemImage: "square.and.arrow.up") }
                Button { showImporter = true } label: { Label("Import ledger backup", systemImage: "square.and.arrow.down") }
                if !ledger.setAsideURLs.isEmpty {
                    ShareLink(items: ledger.setAsideURLs) { Label("Share unreadable ledger copy", systemImage: "doc.badge.ellipsis") }
                }
                Text("Your financial data stays on this device. Export creates a JSON backup you can save or share. Import replaces the ledger in this app with a backup you exported.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Privacy") {
                NavigationLink { PrivacyPolicyView() } label: { Label("Privacy policy", systemImage: "hand.raised.fill") }
                Label("No bank connections", systemImage: "building.columns")
                Label("No third party financial services", systemImage: "lock.shield")
            }
            Section("Delete data") {
                Button("Delete all local data", systemImage: "trash", role: .destructive) { confirmDeleteAll = true }
                Text("This permanently removes the ledger and returns the app to first-run setup. Export a backup first if you want to keep a copy.").font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("Settings")
            .sheet(isPresented: $showCategories) { CategoryManagerView() }
            .sheet(isPresented: $showPaywall) { PlusPaywallView() }
            .alert("Purchases", isPresented: Binding(get: { !showPaywall && purchases.message != nil }, set: { if !$0 { purchases.message = nil } })) { Button("OK", role: .cancel) {} } message: { Text(purchases.message ?? "") }
            .sheet(isPresented: $showBalanceAdjustment) { TransactionFormView(kind: .balanceAdjustment) }
            .sheet(item: Binding(get: { exportURL.map(ExportFile.init) }, set: { exportURL = $0?.url })) { file in ShareLink(item: file.url) { Label("Share backup", systemImage: "square.and.arrow.up") }.presentationDetents([.medium]) }
            .alert("Couldn’t export backup", isPresented: $exportError) { Button("OK", role: .cancel) {} } message: { Text("Please try again.") }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                do { pendingImport = try LedgerBackup(contentsOf: result.get()) }
                catch { importResult = .failure(error) }
            }
            .alert("Replace current ledger?", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }), presenting: pendingImport) { backup in
                Button("Replace ledger", role: .destructive) {
                    do { try ledger.restore(backup); importResult = .success }
                    catch { importResult = .failure(error) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { backup in
                Text("Transactions: \(backup.data.transactions.count)\nPay periods: \(backup.data.periods.count)\nCategories: \(backup.data.categories.count)\nBuckets: \(backup.data.buckets.count)\n\nImporting this backup permanently replaces everything currently in the app. Export your current ledger first if you want to keep a copy.")
            }
            .alert(importResult?.title ?? "", isPresented: Binding(get: { importResult != nil }, set: { if !$0 { importResult = nil } }), presenting: importResult) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0.message) }
            .alert("App lock unavailable", isPresented: $showLockError) { Button("OK", role: .cancel) {} } message: { Text(appLock.errorMessage ?? "Authentication could not be completed.") }
            .confirmationDialog("Delete all local data?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete all data", role: .destructive) { ledger.resetAllData() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This cannot be undone. Export your ledger first if you want to keep a backup.") }
    }
}

struct PrivacyPolicyView: View {
    var body: some View {
        List {
            Section("Data stored on your device") {
                Text("Scoops Cash Flow stores the opening balance, income, scoops (expenses), categories, buckets, and pay period history in the app’s local data directory. The app has no bank connection, account sign-in, advertising, analytics, or financial data service.")
            }
            Section("Data sharing and backups") {
                Text("The app does not send your ledger to the developer or a third-party server. iOS device backups may include this app’s local data according to your device backup settings. If you choose Export ledger backup, iOS opens the system sharing interface so you can save or share a JSON copy. The destination you choose may store or transmit that copy under its own privacy practices. If you choose Import ledger backup, the app reads only the file you select and replaces the ledger on this device with its contents.")
            }
            Section("Purchases") {
                Text("Scoops Plus is an optional one-time purchase handled by Apple. The app asks the App Store whether you’ve bought it. Payment details go to Apple, not the developer, and your ledger is not part of the purchase.")
            }
            Section("Retention and deletion") {
                Text("Your ledger remains in the app until you delete it. If a saved ledger can’t be read and you start over or import a backup, the app keeps the unreadable file on your device so you can share it. Use Settings → Delete all local data to erase the ledger and any unreadable copies from this app, or delete the app from your device. Exported copies are managed separately by the location where you saved or shared them.")
            }
            Section("Security") {
                Text("The ledger file uses iOS Complete Data Protection. iOS stores it encrypted and makes it inaccessible to the app while the device is locked. An exported backup is outside the app’s protection, so choose a destination you trust.")
                Text("Optional app lock uses Apple’s device authentication. Scoops Cash Flow does not receive or store Face ID or Touch ID data.")
            }
            Section("Contact") {
                Link("jamesmcconnellemail@gmail.com", destination: URL(string: "mailto:jamesmcconnellemail@gmail.com")!)
                Link("Full privacy policy", destination: URL(string: "https://main--scoops--jamesmcconnell-code.aem.live/#privacy-policy")!)
                Link("Support website", destination: URL(string: "https://main--scoops--jamesmcconnell-code.aem.live/#support")!)
            }
        }
        .navigationTitle("Privacy policy")
    }
}

private enum ImportResult {
    case success, failure(Error)
    var title: String {
        switch self {
        case .success: "Backup imported"
        case .failure: "Couldn’t import backup"
        }
    }
    var message: String {
        switch self {
        case .success: "Your ledger now matches the backup."
        case .failure(let error): error.localizedDescription
        }
    }
}

private struct ExportFile: Identifiable { let url: URL; var id: String { url.absoluteString }; init(_ url: URL) { self.url = url } }

struct CurrencyView: View {
    @EnvironmentObject private var ledger: LedgerStore
    private let currencies = ["USD", "CAD", "GBP", "EUR", "AUD", "NZD", "CHF"]
    var body: some View {
        List(currencies, id: \.self) { code in
            Button {
                ledger.saveSetup(openingCents: ledger.data.openingBalanceCents, currency: code)
            } label: {
                HStack {
                    Text(Locale.current.localizedString(forCurrencyCode: code) ?? code)
                    Spacer()
                    Text(code).foregroundStyle(.secondary)
                    if ledger.data.currencyCode == code { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
            }
            .foregroundStyle(.primary)
        }
        .navigationTitle("Currency")
    }
}

struct EmptyState: View {
    let icon: String; let title: String; let message: String
    var body: some View { VStack(spacing: 8) { Image(systemName: icon).font(.system(size: 28)).foregroundStyle(Color(hex: 0x14203D)); Text(title).font(.headline); Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }.frame(maxWidth: .infinity).padding(28).background(.background, in: RoundedRectangle(cornerRadius: 18)) }
}
