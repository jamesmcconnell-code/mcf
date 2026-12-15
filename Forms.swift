import SwiftUI
import UniformTypeIdentifiers

struct SetupView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    @State private var opening = "0.00"
    @State private var showImporter = false
    @State private var currency = ["USD", "CAD", "GBP", "EUR", "AUD", "NZD", "CHF"].contains(Locale.current.currency?.identifier ?? "USD") ? (Locale.current.currency?.identifier ?? "USD") : "USD"
    @State private var error: String?
    private let currencies = ["USD", "CAD", "GBP", "EUR", "AUD", "NZD", "CHF"]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Start with the cash you have available today. Paychecks and scoops will be tracked separately from this starting amount.").font(.subheadline).foregroundStyle(.secondary)
                    HStack { Text("Opening cash"); Spacer(); TextField("0.00", text: $opening).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    Picker("Currency", selection: $currency) { ForEach(currencies, id: \.self) { Text($0).tag($0) } }
        } header: { Text("Your starting point") }
                Section {
                    Button { error = nil; showImporter = true } label: { Label("Import ledger backup", systemImage: "square.and.arrow.down") }
                } header: { Text("Already use Scoops?") } footer: { Text("Restore a JSON backup you previously exported from Scoops.") }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }
        .navigationTitle("Set up Scoops")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Get started") { save() }.fontWeight(.semibold) } }
            .interactiveDismissDisabled()
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { importBackup($0) }
        }
    }
    private func importBackup(_ result: Result<URL, Error>) {
        do {
            try ledger.restore(LedgerBackup(contentsOf: result.get()))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
    private func save() {
        guard let cents = Money.cents(from: opening) else { error = "Enter a valid opening balance."; return }
        ledger.saveSetup(openingCents: cents, currency: currency)
        dismiss()
    }
}

struct TransactionFormView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    let kind: TransactionKind
    var existing: CashTransaction? = nil
    /// Records a new scoop into this bucket. An existing scoop carries its own bucket.
    var bucketID: UUID? = nil
    @State private var amount = ""
    @State private var title = ""
    @State private var source = ""
    @State private var date = Date()
    @State private var categoryID: UUID?
    @State private var error: String?
    private var isExpense: Bool { kind == .expense }
    private var isPaycheck: Bool { kind == .paycheck }
    private var isBalanceAdjustment: Bool { kind == .balanceAdjustment }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Text("Amount"); Spacer(); TextField("0.00", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.title3.weight(.semibold)) }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }
                if isExpense {
                    Section("Category") { CategoryPicker(selection: $categoryID) }
                    Section("Details") { TextField("Description or merchant", text: $title) }
                    if let existing { moveSection(existing) }
                } else if isBalanceAdjustment {
                    Section("Balance adjustment") {
                        TextField("Reason (optional)", text: $title)
                        Text("Use a positive amount to add cash or a negative amount to subtract it.").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Section(isPaycheck ? "Paycheck" : "Income source") {
                        TextField(isPaycheck ? "Source (for example, Employer)" : "Source (for example, Interest)", text: $source)
                        TextField("Description (optional)", text: $title)
                    }
                }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }
            .navigationTitle(existing == nil ? (isExpense ? "Add a scoop" : isPaycheck ? "Paycheck" : isBalanceAdjustment ? "Balance adjustment" : "Add income") : "Edit transaction")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.fontWeight(.semibold) }
            }
            .onAppear { loadExisting() }
        }
    }
    @ViewBuilder private func moveSection(_ scoop: CashTransaction) -> some View {
        let targets = ledger.data.buckets.filter { $0.id != scoop.bucketID }
        if scoop.bucketID != nil || !targets.isEmpty {
            Section {
                if !targets.isEmpty {
                    Menu {
                        ForEach(targets) { bucket in Button { save(movingTo: .bucket(bucket.id)) } label: { Label(bucket.name, systemImage: bucket.icon) } }
                    } label: { Label("Move to bucket…", systemImage: "tray.and.arrow.down").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                }
                if scoop.bucketID != nil { Button { save(movingTo: .everyday) } label: { Label("Move to everyday", systemImage: "tray.and.arrow.up") } }
            } footer: { Text(scoop.bucketID == nil ? "Moving a scoop to a bucket takes it out of your available cash and pay period totals." : "Moving this scoop to everyday counts it against available cash and its pay period.") }
        }
    }
    private enum MoveTarget { case everyday, bucket(UUID) }
    private func loadExisting() {
        guard let existing else { return }
        amount = Money.input(existing.amountCents); title = existing.title; source = existing.source; date = existing.date; categoryID = existing.categoryID
    }
    private func save(movingTo target: MoveTarget? = nil) {
        guard let cents = Money.cents(from: amount) else { error = "Enter a valid amount."; return }
        if isBalanceAdjustment {
            guard cents != 0 else { error = "Enter an amount other than zero."; return }
            if var transaction = existing {
                transaction.amountCents = cents
                transaction.title = title.isEmpty ? "Balance adjustment" : title
                transaction.date = date
                ledger.update(transaction)
            } else {
                ledger.addBalanceAdjustment(amountCents: cents, title: title, date: date)
            }
            dismiss()
            return
        }
        guard cents > 0 else { error = "Enter an amount greater than zero."; return }
        if isExpense && categoryID == nil { error = "Choose a category."; return }
        if isExpense, let categoryID {
            if var transaction = existing { transaction.amountCents = cents; transaction.categoryID = categoryID; transaction.title = title.isEmpty ? ledger.categoryName(categoryID) : title; transaction.date = date; ledger.update(transaction)
                switch target {
                case .everyday: ledger.moveScoop(transaction, toBucket: nil)
                case .bucket(let id): ledger.moveScoop(transaction, toBucket: id)
                case nil: break
                }
            }
            else if let bucketID { ledger.addBucketScoop(bucketID: bucketID, amountCents: cents, categoryID: categoryID, title: title, date: date) }
            else { ledger.addExpense(amountCents: cents, categoryID: categoryID, title: title, date: date) }
        } else if isPaycheck {
            if var transaction = existing { transaction.amountCents = cents; transaction.title = title.isEmpty ? (source.isEmpty ? "Paycheck" : source) : title; transaction.source = source; transaction.date = date; ledger.update(transaction) }
            else { ledger.addPeriod(paycheckCents: cents, date: date, source: source.isEmpty ? "Paycheck" : source) }
        } else {
            if var transaction = existing { transaction.amountCents = cents; transaction.title = title.isEmpty ? source : title; transaction.source = source; transaction.date = date; ledger.update(transaction) }
            else { ledger.addIncome(amountCents: cents, source: source.isEmpty ? "Other income" : source, title: title, date: date) }
        }
        dismiss()
    }
}

struct NewPeriodView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var date = Date()
    @State private var source = ""
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section { HStack { Text("Paycheck"); Spacer(); TextField("0.00", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }; TextField("Source (optional)", text: $source); DatePicker("Received on", selection: $date, displayedComponents: .date) }
                Section { Text("Your current period will close and its transactions will stay with it. Your available cash carries forward automatically.").font(.subheadline).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }.navigationTitle("New pay period")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Start period") { save() }.fontWeight(.semibold) } }
        }
    }
    private func save() { guard let cents = Money.cents(from: amount), cents > 0 else { error = "Enter a paycheck amount greater than zero."; return }; ledger.addPeriod(paycheckCents: cents, date: date, source: source.isEmpty ? "Paycheck" : source); dismiss() }
}

/// A grid of symbols to choose from. Each button needs the plain style: in a Form row, buttons with the
/// default style all fire together, so tapping one icon would select whichever came last.
struct IconGrid: View {
    let icons: [String]
    @Binding var selection: String
    var body: some View {
        // Keeps an icon that isn't offered any more, such as one from an older version, visible and selected.
        let shown = icons.contains(selection) ? icons : [selection] + icons
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
            ForEach(shown, id: \.self) { symbol in
                Button { selection = symbol } label: {
                    Image(systemName: symbol).font(.title3).frame(width: 44, height: 44)
                        .foregroundStyle(selection == symbol ? .white : Color(hex: 0x14203D))
                        .background(selection == symbol ? Color(hex: 0x14203D) : Color(hex: 0xF4EBD5), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(symbol)
                .accessibilityAddTraits(selection == symbol ? .isSelected : [])
            }
        }.padding(.vertical, 8)
    }
}

/// Chooses a category or subcategory for a scoop.
struct CategoryPicker: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Binding var selection: UUID?
    var body: some View {
        NavigationLink { CategoryPickerList(selection: $selection) } label: {
            LabeledContent("Category") {
                Text(ledger.category(selection) == nil ? "Choose a category" : ledger.categoryPath(selection))
            }
        }
    }
}

private struct CategoryPickerList: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: UUID?
    var body: some View {
        List {
            ForEach(ledger.topLevelCategories) { parent in
                row(parent)
                ForEach(ledger.subcategories(of: parent.id)) { row($0) }
            }
        }
        .navigationTitle("Category")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func row(_ category: ExpenseCategory) -> some View {
        Button { selection = category.id; dismiss() } label: {
            HStack {
                CategoryLabel(category: category)
                Spacer()
                if selection == category.id { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(selection == category.id ? .isSelected : [])
    }
}

/// A category's name and icon, indented when it's a subcategory.
struct CategoryLabel: View {
    let category: ExpenseCategory
    var body: some View {
        Label(category.name, systemImage: category.icon)
            .font(category.isSubcategory ? .subheadline : .body)
            .padding(.leading, category.isSubcategory ? 28 : 0)
    }
}

struct CategoryManagerView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing: ExpenseCategory?
    @State private var newCategoryParent: NewCategory?
    @State private var categoryToDelete: ExpenseCategory?
    /// The parent for a new category, or none for a top-level one.
    private struct NewCategory: Identifiable { var parentID: UUID?; var id: String { parentID?.uuidString ?? "top" } }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ledger.orderedCategories) { category in
                        Button { editing = category } label: {
                            HStack {
                                CategoryLabel(category: category)
                                Spacer()
                                let count = ledger.subcategories(of: category.id).count
                                if count > 0 { Text("\(count)").font(.caption).foregroundStyle(.secondary).accessibilityLabel("\(count) subcategories") }
                            }.contentShape(Rectangle())
                        }
                        .foregroundStyle(.primary)
                        .swipeActions {
                            Button(role: .destructive) { categoryToDelete = category } label: { Label("Delete", systemImage: "trash") }
                            if !category.isSubcategory { Button { newCategoryParent = NewCategory(parentID: category.id) } label: { Label("Add subcategory", systemImage: "plus") }.tint(Color(hex: 0x43587B)) }
                        }
                    }
                } footer: { Text("Swipe a category to add a subcategory. Subcategory spending also counts toward its parent in reports.") }
            }.navigationTitle("Categories").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New category", systemImage: "tag") { newCategoryParent = NewCategory(parentID: nil) }
                        Menu("New subcategory in…") {
                            ForEach(ledger.topLevelCategories) { parent in Button { newCategoryParent = NewCategory(parentID: parent.id) } label: { Label(parent.name, systemImage: parent.icon) } }
                        }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add category")
                }
            }
                .sheet(item: $newCategoryParent) { CategoryEditorView(parentID: $0.parentID) }
                .sheet(item: $editing) { CategoryEditorView(existing: $0) }
                .confirmationDialog("Delete \(categoryToDelete?.name ?? "category")?", isPresented: Binding(get: { categoryToDelete != nil }, set: { if !$0 { categoryToDelete = nil } }), titleVisibility: .visible) {
                    if let category = categoryToDelete {
                        ForEach(deleteTargets(for: category)) { target in Button("Move scoops to \(ledger.categoryPath(target.id))") { ledger.deleteCategory(category, reassignTo: target.id); categoryToDelete = nil } }
                        Button("Cancel", role: .cancel) { categoryToDelete = nil }
                    }
                } message: { Text(deleteMessage) }
        }
    }
    /// Where a deleted category's scoops can go: anywhere outside it, with a subcategory's parent first.
    private func deleteTargets(for category: ExpenseCategory) -> [ExpenseCategory] {
        let removed = ledger.categoryFamily(category.id)
        let targets = ledger.orderedCategories.filter { !removed.contains($0.id) }
        guard let parent = ledger.category(category.parentID) else { return targets }
        return [parent] + targets.filter { $0.id != parent.id }
    }
    private var deleteMessage: String {
        guard let category = categoryToDelete else { return "" }
        let count = ledger.subcategories(of: category.id).count
        if count == 0 { return "Existing scoops will be assigned to another category." }
        return "Its \(count == 1 ? "subcategory" : "\(count) subcategories") will also be deleted. Existing scoops in all of them will be assigned to another category."
    }
}

struct CategoryEditorView: View {
    @EnvironmentObject private var ledger: LedgerStore
    @Environment(\.dismiss) private var dismiss
    var existing: ExpenseCategory? = nil
    /// The parent a new category starts in.
    var parentID: UUID? = nil
    @State private var name = ""
    @State private var icon = "tag.fill"
    @State private var parent: UUID?
    @State private var error: String?
    @State private var loaded = false
    private var hasSubcategories: Bool { existing.map { !ledger.subcategories(of: $0.id).isEmpty } ?? false }
    private var title: String {
        if existing != nil { return parent == nil ? "Edit category" : "Edit subcategory" }
        return parent == nil ? "New category" : "New subcategory"
    }
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField(parent == nil ? "Category name" : "Subcategory name", text: $name) }
                Section {
                    Picker("Parent category", selection: $parent) {
                        Text("None").tag(UUID?.none)
                        ForEach(ledger.topLevelCategories.filter { $0.id != existing?.id }) { Label($0.name, systemImage: $0.icon).tag(Optional($0.id)) }
                    }.disabled(hasSubcategories)
                } footer: {
                    Text(hasSubcategories ? "This category has its own subcategories, so it can’t be moved under another category." : "A subcategory appears under its parent, and its spending also counts toward the parent in reports.")
                }
                Section("Icon") { IconGrid(icons: ExpenseCategory.icons, selection: $icon) }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }
            .navigationTitle(title)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } } }
            .onAppear(perform: load)
        }
    }
    private func load() {
        // Only once, so returning from elsewhere never resets choices.
        guard !loaded else { return }
        loaded = true
        if let existing { name = existing.name; icon = existing.icon; parent = existing.parentID }
        else if let parentID, let parentCategory = ledger.category(parentID) { parent = parentID; icon = parentCategory.icon }
    }
    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { error = "Enter a name."; return }
        guard ledger.canBeParent(parent, of: existing?.id) else { error = "Choose a different parent category."; return }
        if var existing { existing.name = trimmed; existing.icon = icon; existing.parentID = parent; ledger.updateCategory(existing) }
        else { ledger.addCategory(name: trimmed, icon: icon, parentID: parent) }
        dismiss()
    }
}
