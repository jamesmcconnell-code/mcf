import SwiftUI
import Charts

private let navy = Color(hex: 0x14203D)
private let gold = Color(hex: 0xD49B4A)

struct BucketsCard: View {
    @EnvironmentObject private var ledger: LedgerStore
    var body: some View {
        NavigationLink { BucketsView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "tray.full.fill").foregroundStyle(gold).frame(width: 40, height: 40).background(gold.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Buckets").font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !ledger.openBuckets.isEmpty { Text(Money.string(ledger.openBucketsCents, currency: ledger.data.currencyCode)).font(.subheadline.weight(.semibold)).monospacedDigit() }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14).background(.background, in: RoundedRectangle(cornerRadius: 16)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("bucketsCard")
    }
    private var subtitle: String {
        let saving = ledger.savingBuckets.count
        let open = ledger.openBuckets.count
        if open == 0 { return "Budget or save for trips and more" }
        return saving == 0 ? "\(open) open, separate from available cash" : "\(open) open, \(saving) still saving"
    }
}

struct BucketsView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @EnvironmentObject private var purchases: PurchaseManager
    @State private var showNew = false
    @State private var showPaywall = false
    var body: some View {
        List {
            if ledger.data.buckets.isEmpty { ContentUnavailableView("No buckets", systemImage: "tray", description: Text("Create a bucket for money you’ve budgeted separately, such as a trip, or to save toward a goal.")) }
            if !ledger.savingBuckets.isEmpty { Section("Saving") { ForEach(ledger.savingBuckets) { row($0) } } }
            if !ledger.spendingBuckets.isEmpty { Section("Ready to spend") { ForEach(ledger.spendingBuckets) { row($0) } } }
            if !ledger.finishedBuckets.isEmpty { Section("Finished") { ForEach(ledger.finishedBuckets) { row($0) } } }
            if !purchases.isUnlocked {
                Section { } footer: { Text("One bucket is included for free, whether it’s open or finished. Scoops Plus unlocks unlimited buckets with a one-time purchase.") }
            }
        }
        .navigationTitle("Buckets")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { if purchases.canCreateBucket(existing: ledger.data.buckets.count) { showNew = true } else { showPaywall = true } } label: { Image(systemName: "plus.circle.fill") }
                    .accessibilityLabel("New bucket")
            }
        }
        .sheet(isPresented: $showNew) { BucketEditorView() }
        .sheet(isPresented: $showPaywall) { PlusPaywallView() }
    }
    private func row(_ bucket: Bucket) -> some View {
        let summary = ledger.summary(of: bucket)
        return NavigationLink { BucketDetailView(bucketID: bucket.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: bucket.icon).foregroundStyle(navy).frame(width: 34)
                VStack(alignment: .leading, spacing: 6) {
                    Text(bucket.name).font(.headline)
                    BucketProgress(summary: summary, savingGoalCents: ledger.isSaving(bucket) ? bucket.goalCents : nil)
                    Text(detail(bucket, summary)).font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 4)
        }
    }
    private func detail(_ bucket: Bucket, _ summary: BucketSummary) -> String {
        func money(_ cents: Int64) -> String { Money.string(cents, currency: ledger.data.currencyCode) }
        guard let goal = bucket.goalCents, ledger.isSaving(bucket) else { return "\(money(summary.spentCents)) of \(money(summary.fundedCents)) spent" }
        let saved = "\(money(summary.fundedCents)) of \(money(goal)) saved"
        return summary.spentCents > 0 ? "\(saved), \(money(summary.spentCents)) spent" : saved
    }
}

struct BucketProgress: View {
    let summary: BucketSummary
    /// Shows progress toward this goal instead of spending.
    var savingGoalCents: Int64? = nil
    var body: some View {
        ProgressView(value: fraction).tint(summary.overageCents > 0 ? .red : gold).accessibilityHidden(true)
    }
    private var fraction: Double {
        if let savingGoalCents { return min(1, max(0, Double(summary.fundedCents) / Double(savingGoalCents))) }
        guard summary.fundedCents > 0 else { return summary.spentCents > 0 ? 1 : 0 }
        return min(1, max(0, Double(summary.spentCents) / Double(summary.fundedCents)))
    }
}

struct BucketDetailView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    let bucketID: UUID
    @State private var showScoop = false
    @State private var showEditor = false
    @State private var showFinish = false
    @State private var confirmDelete = false
    @State private var editingScoop: CashTransaction?
    @State private var funding: BucketFundingMode?
    var body: some View {
        // The bucket can disappear while this is open, for example when a backup is imported.
        if let bucket = ledger.bucket(bucketID) { content(bucket) }
        else { ContentUnavailableView("Bucket not found", systemImage: "tray", description: Text("This bucket is no longer in your ledger.")) }
    }
    private func money(_ cents: Int64) -> String { Money.string(cents, currency: ledger.data.currencyCode) }

    private func content(_ bucket: Bucket) -> some View {
        let summary = ledger.summary(of: bucket)
        let isSaving = ledger.isSaving(bucket)
        let spending = ledger.data.categories.compactMap { category -> CategorySpend? in
            let amount = bucket.scoops.filter { $0.categoryID == category.id }.reduce(Int64(0)) { $0 + $1.amountCents }
            return amount > 0 ? CategorySpend(category: category, amountCents: amount) : nil
        }.sorted { $0.amountCents > $1.amountCents }
        let transfers = ledger.bucketTransfers(bucketID)
        let fundingRows = (transfers.filter { $0.isSettlement != true } + bucket.deposits).sorted { $0.date > $1.date }
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if isSaving, let goal = bucket.goalCents {
                        Text("SAVED").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        Text(money(summary.fundedCents)).font(.system(.largeTitle, design: .rounded).bold()).accessibilityIdentifier("bucketSaved")
                        BucketProgress(summary: summary, savingGoalCents: goal)
                        Text("\(money(goal - summary.fundedCents)) to go of \(money(goal))").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(summary.overageCents > 0 ? "OVER BY" : bucket.isFinished ? "LEFT OVER" : "REMAINING").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        Text(money(summary.overageCents > 0 ? summary.overageCents : summary.remainingCents)).font(.system(.largeTitle, design: .rounded).bold()).foregroundStyle(summary.overageCents > 0 ? .red : .primary).accessibilityIdentifier("bucketRemaining")
                        BucketProgress(summary: summary)
                        if !bucket.isFinished, bucket.startedSpending != true, bucket.goalCents != nil { Label("Goal reached. Ready to spend.", systemImage: "checkmark.seal.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.green) }
                    }
                }.padding(.vertical, 4)
                if !isSaving, let goal = bucket.goalCents { LabeledContent("Saved", value: "\(money(summary.fundedCents)) of \(money(goal))") }
                LabeledContent("From available cash", value: money(summary.fromAvailableCents))
                LabeledContent("From elsewhere", value: money(summary.fromElsewhereCents))
                LabeledContent("Scoops out", value: money(summary.spentCents))
                if isSaving && summary.spentCents > 0 {
                    LabeledContent(summary.overageCents > 0 ? "Over by" : "Remaining", value: money(summary.overageCents > 0 ? summary.overageCents : summary.remainingCents)).foregroundStyle(summary.overageCents > 0 ? .red : .primary)
                }
            }
            Section {
                if isSaving {
                    if let last = ledger.lastContribution(to: bucket) {
                        Button { funding = .again(last) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Repeat last contribution")
                                    Text("\(money(abs(last.amountCents))) · \(contributionName(last))").font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "repeat") }
                        }
                    }
                    fundingMenu(bucket, summary, title: "Add money")
                }
                Button { showScoop = true } label: { Label("Add a scoop", systemImage: "minus.circle") }
                if isSaving { Button { ledger.setStartedSpending(bucketID, true) } label: { Label("Start spending now", systemImage: "lock.open") } }
                else { fundingMenu(bucket, summary, title: "Change funding") }
            } footer: { if isSaving { Text("You can spend before reaching your goal. Scoops don’t lower your saved amount.") } }
            if bucket.isFinished { finishedSection(bucket, summary, transfers) }
            if !spending.isEmpty {
                Section("Scoops by category") {
                    Chart { ForEach(spending) { row in SectorMark(angle: .value(row.category.name, row.amountCents), innerRadius: .ratio(0.62), angularInset: 2).foregroundStyle(by: .value("Category", row.category.name)) } }.frame(height: 200).padding(.vertical, 8)
                    ForEach(spending) { row in LabeledContent { Text(money(row.amountCents)) } label: { Label(row.category.name, systemImage: row.category.icon) } }
                }
            }
            Section("Scoops") {
                if bucket.scoops.isEmpty { Text("No scoops yet").foregroundStyle(.secondary) }
                ForEach(bucket.scoops.sorted { $0.date > $1.date }) { scoop in
                    TransactionRow(transaction: scoop, showsBucket: false).contentShape(Rectangle()).onTapGesture { editingScoop = scoop }
                        .swipeActions { Button(role: .destructive) { ledger.delete(scoop) } label: { Label("Delete", systemImage: "trash") } }
                }
            }
            Section {
                if fundingRows.isEmpty { Text("No funding yet").foregroundStyle(.secondary) }
                ForEach(fundingRows) { row in
                    LabeledContent {
                        Text(money(row.kind == .bucketTransfer ? -row.amountCents : row.amountCents)).monospacedDigit()
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(contributionName(row))
                            if row.kind == .bucketTransfer, !row.source.isEmpty { Text(row.amountCents < 0 ? "From available cash" : "Returned to available cash").font(.caption).foregroundStyle(.secondary) }
                            Text(row.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle()).onTapGesture { funding = .edit(row) }
                    .swipeActions { if ledger.canDelete(row) { Button(role: .destructive) { ledger.delete(row) } label: { Label("Delete", systemImage: "trash") } } }
                }
            } header: { Text("Funding") } footer: { Text("Tap a scoop or funding entry to edit it.") }
        }
        .navigationTitle(bucket.name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showEditor = true } label: { Label("Edit bucket", systemImage: "pencil") }
                    if !bucket.isFinished, bucket.startedSpending == true, let goal = bucket.goalCents, summary.fundedCents < goal { Button { ledger.setStartedSpending(bucketID, false) } label: { Label("Resume saving", systemImage: "target") } }
                    if bucket.isFinished { Button { ledger.reopenBucket(bucketID) } label: { Label("Reopen bucket", systemImage: "arrow.uturn.backward") } }
                    else { Button { showFinish = true } label: { Label("Finish bucket", systemImage: "checkmark.circle") } }
                    Button("Delete bucket", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Bucket options")
            }
        }
        .sheet(isPresented: $showScoop) { TransactionFormView(kind: .expense, bucketID: bucketID) }
        .sheet(item: $editingScoop) { TransactionFormView(kind: .expense, existing: $0) }
        .sheet(isPresented: $showEditor) { BucketEditorView(existing: bucket) }
        .sheet(isPresented: $showFinish) { FinishBucketView(bucketID: bucketID) }
        .sheet(item: $funding) { BucketFundingForm(bucketID: bucketID, mode: $0) }
        .alert("Delete \(bucket.name)?", isPresented: $confirmDelete) {
            Button("Delete bucket", role: .destructive) { dismiss(); ledger.deleteBucket(bucketID) }
            Button("Cancel", role: .cancel) {}
        } message: {
            let change = ledger.availableChangeIfDeleted(bucket)
            let cash = change == 0 ? "Available cash won’t change." : "Available cash will go from \(money(ledger.balanceCents)) to \(money(ledger.balanceCents + change))."
            Text("This permanently removes the bucket, its scoops, and its funding, including from past pay periods. \(cash)\(bucket.isFinished ? "" : " To keep the history, finish the bucket instead.")")
        }
    }

    private func contributionName(_ row: CashTransaction) -> String {
        if row.kind == .income { return row.title }
        if !row.source.isEmpty { return row.source }
        return row.amountCents < 0 ? "From available cash" : "Returned to available cash"
    }
    private func fundingMenu(_ bucket: Bucket, _ summary: BucketSummary, title: String) -> some View {
        Menu {
            Button("From available cash") { funding = .fromAvailable }
            Button("From elsewhere") { funding = .fromElsewhere }
            if !bucket.isFinished && min(summary.remainingCents, summary.fromAvailableCents) > 0 { Button("Return money to available cash") { funding = .toAvailable } }
        } label: { Label(title, systemImage: "plus.circle").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
    }

    private func finishedSection(_ bucket: Bucket, _ summary: BucketSummary, _ transfers: [CashTransaction]) -> some View {
        let settlement = transfers.first { $0.isSettlement == true }?.amountCents ?? 0
        return Section {
            if let finishedAt = bucket.finishedAt { LabeledContent("Finished", value: finishedAt.formatted(date: .abbreviated, time: .omitted)) }
            LabeledContent(settlement < 0 ? "Covered by available cash" : "Returned to available cash", value: money(abs(settlement)))
            if summary.outsideLeftoverCents > 0 {
                Toggle("Add \(money(summary.outsideLeftoverCents)) outside leftover to available cash", isOn: Binding(get: { bucket.addsOutsideLeftover }, set: { ledger.finishBucket(bucketID, addsOutsideLeftover: $0, coversOverage: bucket.coversOverage) }))
            }
            if summary.overageCents > 0 {
                Toggle("Cover \(money(summary.overageCents)) overage from available cash", isOn: Binding(get: { bucket.coversOverage }, set: { ledger.finishBucket(bucketID, addsOutsideLeftover: bucket.addsOutsideLeftover, coversOverage: $0) }))
            }
        } header: { Text("Finished") } footer: { Text("You can still make corrections. Available cash updates automatically.") }
    }
}

struct BucketEditorView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    var existing: Bucket? = nil
    @State private var name = ""
    @State private var icon = "airplane"
    @State private var hasGoal = false
    @State private var goal = ""
    @State private var confirmNegative = false
    @State private var amount = ""
    @State private var fromAvailable = true
    @State private var source = ""
    @State private var date = Date()
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                // At the top so it isn’t hidden below the form.
                if let error { Section { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.subheadline) } }
                Section { TextField("Bucket name (for example, Beach trip)", text: $name) }
                Section {
                    Toggle("Save toward a goal", isOn: $hasGoal)
                    if hasGoal { HStack { Text("Goal"); Spacer(); TextField("0.00", text: $goal).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).accessibilityIdentifier("bucketGoal") } }
                } footer: { Text(hasGoal ? "Add money over time. The bucket is ready to spend once it reaches the goal, and you can start sooner." : "Leave this off if the money is ready to spend.") }
                Section("Icon") { LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) { ForEach(Bucket.icons, id: \.self) { symbol in Button { icon = symbol } label: { Image(systemName: symbol).font(.title3).frame(width: 44, height: 44).foregroundStyle(icon == symbol ? .white : navy).background(icon == symbol ? navy : Color(hex: 0xF4EBD5), in: RoundedRectangle(cornerRadius: 12)) }.buttonStyle(.plain) } }.padding(.vertical, 8) }
                if existing == nil {
                    Section {
                        HStack { Text("Amount"); Spacer(); TextField("0.00", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).accessibilityIdentifier("bucketAmount") }
                        Picker("Money comes from", selection: $fromAvailable) { Text("Available cash").tag(true); Text("Elsewhere").tag(false) }.pickerStyle(.segmented)
                        if !fromAvailable { TextField("Source (for example, Savings)", text: $source) }
                        DatePicker("Date", selection: $date, displayedComponents: .date)
                    } header: { Text(hasGoal ? "Starting money (optional)" : "Starting money") } footer: {
                        Text(fromAvailable ? "Available cash goes down by this amount. It doesn’t count as spending." : "Goes straight into the bucket. Available cash and your pay period don’t change.")
                    }
                }
            }
            .navigationTitle(existing == nil ? "New bucket" : "Edit bucket")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.fontWeight(.semibold) } }
            .onAppear { if let existing { name = existing.name; icon = existing.icon; hasGoal = existing.goalCents != nil; goal = existing.goalCents.map(Money.input) ?? "" } }
            .alert("Take available cash below zero?", isPresented: $confirmNegative) {
                Button("Add anyway") { save(allowingNegative: true) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Available cash will go to \(Money.string(ledger.balanceCents - (Money.cents(from: amount) ?? 0), currency: ledger.data.currencyCode)).") }
        }
    }
    private func save(allowingNegative: Bool = false) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { error = "Enter a bucket name."; return }
        var goalCents: Int64?
        if hasGoal {
            guard let cents = Money.cents(from: goal), cents > 0, cents <= Bucket.maximumGoalCents else { error = "Enter a goal greater than zero."; return }
            goalCents = cents
        }
        if let existing { ledger.updateBucket(existing.id, name: trimmed, icon: icon, goalCents: goalCents); dismiss(); return }
        guard let cents = amount.isEmpty ? 0 : Money.cents(from: amount), cents >= 0 else { error = "Enter a valid amount, or leave it blank and add money later."; return }
        if fromAvailable, cents > 0, ledger.balanceCents - cents < 0, !allowingNegative { confirmNegative = true; return }
        let id = ledger.addBucket(name: trimmed, icon: icon, goalCents: goalCents)
        if cents > 0 {
            if fromAvailable { ledger.transferToBucket(bucketID: id, amountCents: cents, date: date) }
            else { ledger.addBucketDeposit(bucketID: id, amountCents: cents, source: source, date: date) }
        }
        dismiss()
    }
}

enum BucketFundingMode: Identifiable {
    case fromAvailable, fromElsewhere, toAvailable, edit(CashTransaction)
    /// A new contribution filled in from an earlier one.
    case again(CashTransaction)
    var id: String {
        switch self {
        case .fromAvailable: "fromAvailable"
        case .fromElsewhere: "fromElsewhere"
        case .toAvailable: "toAvailable"
        case .edit(let transaction): transaction.id.uuidString
        case .again(let transaction): "again-\(transaction.id.uuidString)"
        }
    }
}

struct BucketFundingForm: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    let bucketID: UUID
    let mode: BucketFundingMode
    @State private var amount = ""
    @State private var source = ""
    @State private var date = Date()
    @State private var error: String?
    @State private var confirmNegative = false
    private var existing: CashTransaction? { if case .edit(let transaction) = mode { transaction } else { nil } }
    private var isDeposit: Bool {
        switch mode {
        case .fromElsewhere: true
        case .edit(let transaction), .again(let transaction): transaction.kind == .income
        default: false
        }
    }
    /// The entry to fill the form in from.
    private var template: CashTransaction? { if case .again(let transaction) = mode { transaction } else { existing } }
    private var isReturn: Bool {
        switch mode {
        case .toAvailable: true
        case .edit(let transaction): transaction.kind == .bucketTransfer && transaction.amountCents > 0
        default: false
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Text("Amount"); Spacer(); TextField("0.00", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).accessibilityIdentifier("fundingAmount") }
                    TextField(isDeposit ? "Source (for example, Savings)" : isReturn ? "Name (optional)" : "Name (for example, Biweekly savings)", text: $source)
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                } footer: { Text(isDeposit ? "Goes straight into the bucket. Available cash doesn’t change." : isReturn ? "Moves money from the bucket back to available cash." : "Moves money out of available cash. It doesn’t count as spending.") }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }
            .navigationTitle(isDeposit ? "From elsewhere" : isReturn ? "Return money" : "From available cash")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.fontWeight(.semibold) } }
            .onAppear { if let template { amount = Money.input(abs(template.amountCents)); source = template.source }; if let existing { date = existing.date } }
            .alert("Take available cash below zero?", isPresented: $confirmNegative) {
                Button("Add anyway") { save(allowingNegative: true) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Available cash will go to \(Money.string(ledger.balanceCents - (Money.cents(from: amount) ?? 0) - (existing?.amountCents ?? 0), currency: ledger.data.currencyCode)).") }
        }
    }
    private func save(allowingNegative: Bool = false) {
        guard let cents = Money.cents(from: amount), cents > 0 else { error = "Enter an amount greater than zero."; return }
        guard let bucket = ledger.bucket(bucketID) else { dismiss(); return }
        if isDeposit {
            if var deposit = existing {
                deposit.amountCents = cents
                deposit.source = source.isEmpty ? "Outside money" : source
                deposit.title = deposit.source
                deposit.date = date
                ledger.update(deposit)
            } else { ledger.addBucketDeposit(bucketID: bucketID, amountCents: cents, source: source, date: date) }
            dismiss()
            return
        }
        let summary = ledger.summary(of: bucket)
        // Positive means into the bucket, matching the summary.
        let into = isReturn ? -cents : cents
        let previous = -(existing?.amountCents ?? 0)
        let currency = ledger.data.currencyCode
        if isReturn {
            let limit = max(0, min(summary.fromAvailableCents, summary.remainingCents) - previous)
            guard cents <= limit else { error = "You can return up to \(Money.string(limit, currency: currency))."; return }
        } else if summary.fromAvailableCents - previous + into < 0 {
            error = "More than this has already been returned to available cash."
            return
        }
        // A finished bucket settles back up with available cash, so only open ones can lower it.
        if !bucket.isFinished, into > previous, ledger.balanceCents - (into - previous) < 0, !allowingNegative { confirmNegative = true; return }
        let name = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if var transfer = existing {
            transfer.amountCents = -into
            transfer.source = name
            transfer.date = date
            transfer.periodID = ledger.period(for: date)?.id
            ledger.update(transfer)
        } else { ledger.transferToBucket(bucketID: bucketID, amountCents: into, name: name, date: date) }
        dismiss()
    }
}

struct FinishBucketView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    let bucketID: UUID
    @State private var addsOutsideLeftover = false
    @State private var coversOverage = false
    var body: some View {
        NavigationStack {
            Form {
                if let bucket = ledger.bucket(bucketID) {
                    let summary = ledger.summary(of: bucket)
                    Section {
                        LabeledContent("Scoops out", value: money(summary.spentCents))
                        if summary.availableLeftoverCents > 0 { LabeledContent("Returns to available cash", value: money(summary.availableLeftoverCents)) }
                        if summary.remainingCents == 0 { Text(summary.fundedCents == 0 ? "This bucket is empty." : "Everything in this bucket was spent.").foregroundStyle(.secondary) }
                    } footer: { if summary.availableLeftoverCents > 0 { Text("Leftover money that came from available cash goes back automatically.") } }
                    if summary.outsideLeftoverCents > 0 {
                        Section("\(money(summary.outsideLeftoverCents)) left from elsewhere") {
                            Picker("Outside leftover", selection: $addsOutsideLeftover) { Text("Leave it out of available cash").tag(false); Text("Add it to available cash").tag(true) }.pickerStyle(.inline).labelsHidden()
                        }
                    }
                    if summary.overageCents > 0 {
                        Section("Over by \(money(summary.overageCents))") {
                            Picker("Overage", selection: $coversOverage) { Text("Leave available cash alone").tag(false); Text("Cover it from available cash").tag(true) }.pickerStyle(.inline).labelsHidden()
                        }
                    }
                    Section {} footer: { Text("You can still edit or reopen this bucket later.") }
                }
            }
            .navigationTitle("Finish bucket")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Finish") { ledger.finishBucket(bucketID, addsOutsideLeftover: addsOutsideLeftover, coversOverage: coversOverage); dismiss() }.fontWeight(.semibold) }
            }
        }
    }
    private func money(_ cents: Int64) -> String { Money.string(cents, currency: ledger.data.currencyCode) }
}

struct PlusPaywallView: View {
    @EnvironmentObject private var purchases: PurchaseManager
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "tray.full.fill").font(.system(size: 40)).foregroundStyle(gold).frame(width: 92, height: 92).background(Color(hex: 0xF4EBD5), in: Circle())
                    Text("Scoops Plus").font(.title.bold())
                    Text("Your first bucket is free. Scoops Plus unlocks unlimited buckets with one purchase.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    VStack(alignment: .leading, spacing: 12) {
                        Label("A bucket for every trip, event, or project", systemImage: "airplane")
                        Label("As many savings goals as you like", systemImage: "target")
                        Label("Spending kept out of your paycheck totals", systemImage: "briefcase")
                        Label("Category reports with or without buckets", systemImage: "chart.pie")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).background(.background, in: RoundedRectangle(cornerRadius: 18))
                    if let product = purchases.product {
                        Button { Task { await purchases.purchase() } } label: { Text("Unlock for \(product.displayPrice)").font(.headline).frame(maxWidth: .infinity).padding(10) }.buttonStyle(.borderedProminent).disabled(purchases.isWorking)
                        Text("One-time purchase. No subscription.").font(.caption).foregroundStyle(.secondary)
                    } else if purchases.isWorking { ProgressView() }
                    else {
                        Text("The App Store isn’t available right now.").font(.subheadline).foregroundStyle(.secondary)
                        Button("Try again") { Task { await purchases.loadProduct() } }
                    }
                    Button("Restore Purchases") { Task { await purchases.restore() } }.font(.subheadline).disabled(purchases.isWorking)
                }.padding(24)
            }
            .background(Color(hex: 0xFFFAEF))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } } }
            .task { await purchases.loadProduct() }
            .onChange(of: purchases.isUnlocked) { _, unlocked in if unlocked { dismiss() } }
            .alert("Purchases", isPresented: Binding(get: { purchases.message != nil }, set: { if !$0 { purchases.message = nil } })) { Button("OK", role: .cancel) {} } message: { Text(purchases.message ?? "") }
        }
    }
}
