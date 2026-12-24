import FinanceCore
import SwiftUI

struct StatementImportView: View {
    let review: AdvisorStatementReview
    @ObservedObject var store: AppStore
    let onImported: (Int) -> Void
    let onDiscard: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var accountID: UUID?
    @State private var selectedIndexes: Set<Int> = []
    @State private var matches = Matches()
    @State private var selectedCategories: [Int: UUID]
    @State private var issue: String?
    @State private var confirmDiscard = false

    private let locale = Locale(identifier: "ru_RU")

    init(
        review: AdvisorStatementReview, store: AppStore,
        onImported: @escaping (Int) -> Void, onDiscard: @escaping () -> Void
    ) {
        self.review = review
        self.store = store
        self.onImported = onImported
        self.onDiscard = onDiscard
        let accounts = store.book.activeAccounts
        _accountID = State(initialValue: accounts.count == 1 ? accounts.first?.id : nil)
        _selectedCategories = State(initialValue: Dictionary(
            review.rows.compactMap { row in row.categoryID.map { (row.sourceIndex, $0) } },
            uniquingKeysWith: { first, _ in first }
        ))
    }

    var body: some View {
        Group {
            #if os(iOS)
            mobileReview
            #else
            VStack(spacing: 0) {
                heading
                Divider().overlay(Palette.line)
                accountControls
                transactionList
                Divider().overlay(Palette.line)
                footer
            }
            .financeSheetFrame(width: 756, height: 562)
            #endif
        }
        .foregroundStyle(Palette.text)
        .tint(Palette.accent)
        .background(Palette.surface)
        .environment(\.locale, locale)
        .onChange(of: accountID, initial: true) { _, account in
            matches = findMatches(in: store.book, accountID: account)
            selectedIndexes = defaultIndexes
            issue = nil
        }
        .onReceive(store.$book.dropFirst()) { book in
            guard let accountID else { return }
            guard book.activeAccounts.contains(where: { $0.id == accountID }) else {
                self.accountID = nil
                return
            }
            updateMatches(findMatches(in: book, accountID: accountID))
        }
        .onChange(of: store.isDemo) { _, isDemo in
            if isDemo { dismiss() }
        }
        .financeConfirmation("Удалить черновик выписки?", isPresented: $confirmDiscard) {
            Button("Удалить черновик", role: .destructive) {
                onDiscard()
                dismiss()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Операции из черновика не попадут в книгу.")
        }
    }

    #if os(iOS)
    private var mobileReview: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(review.fileName, systemImage: "doc.text")
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    accountControls
                    HStack(spacing: 8) {
                        Text("Выбрано \(selectedIndexes.count) из \(review.rows.count)")
                            .font(.headline.monospacedDigit())
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Menu {
                            Button("Выбрать обычные") {
                                selectedIndexes.formUnion(defaultIndexes)
                                issue = nil
                            }
                            .disabled(!canEdit || defaultIndexes.isSubset(of: selectedIndexes))
                            Button("Снять выбор") {
                                selectedIndexes.removeAll()
                                issue = nil
                            }
                            .disabled(selectedIndexes.isEmpty)
                        } label: {
                            Image(systemName: "checklist")
                                .font(.title3)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(.rect)
                        }
                        .accessibilityLabel("Выбор операций")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                LazyVStack(spacing: 0) {
                    ForEach(review.rows) { row in
                        Divider()
                        mobileTransaction(row)
                    }
                }
                .padding(.horizontal, 16)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: save) {
                    Text(selectedIndexes.isEmpty ? "Добавить операции" : "Добавить (\(selectedIndexes.count))")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FinanceButtonStyle(primary: true))
                .disabled(!canEdit || selectedIndexes.isEmpty)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle("Проверка выписки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Удалить черновик", systemImage: "trash", role: .destructive) { confirmDiscard = true }
                }
            }
            .alert("Проверь выписку", isPresented: Binding(
                get: { issue != nil }, set: { if !$0 { issue = nil } }
            )) {
                Button("Закрыть", role: .cancel) { issue = nil }
            } message: {
                Text(issue ?? "")
            }
        }
    }

    private func mobileTransaction(_ row: StatementTransaction) -> some View {
        let isIncome = row.kind == .income
        let flags = rowFlags(row)
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: selectedBinding(row.sourceIndex)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title)
                        .font(.body.weight(.medium))
                    let amount = Text((isIncome ? "+" : "−") + rub(row.amount))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(isIncome ? Palette.positive : Palette.text)
                    let date = Text(row.date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale)))
                        .font(.subheadline).foregroundStyle(Palette.muted)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            amount.fixedSize()
                            Spacer(minLength: 0)
                            date.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) { amount; date }
                    }
                    if !flags.isEmpty {
                        Text(flags)
                            .font(.footnote)
                            .foregroundStyle(Palette.amber)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .financeCheckbox()
            .disabled(!canEdit || matches.exact.contains(row.sourceIndex) || !isRecordable(row))
            if selectedIndexes.contains(row.sourceIndex) { categoryPicker(for: row) }
            if let excerpt = row.sourceExcerpt {
                DisclosureGroup {
                    Text(excerpt)
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Text("Строка выписки")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .foregroundStyle(Palette.muted)
            }
        }
        .padding(.vertical, 12)
    }
    #else
    private var heading: some View {
        HStack(spacing: 10) {
            Glyph("doc.text", size: 33)
            VStack(alignment: .leading, spacing: 4) {
                Text("Проверка выписки")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(review.fileName)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(review.fileName)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
    #endif

    private var accountControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            FinanceLayout.rowOnDesktop(spacing: 8, alignment: .center) {
                Text("Счёт выписки")
                    .font(FinanceLayout.isPhone ? .subheadline : .system(size: 12, weight: .semibold))
                FinanceSelect(
                    selection: $accountID,
                    choices: store.book.activeAccounts.map { FinanceOption(
                        Optional($0.id), title: $0.name, icon: $0.icon, tint: Palette.color($0.color)
                    ) },
                    placeholder: "Выбери счёт",
                    label: "Счёт выписки"
                )
                .frame(width: FinanceLayout.isPhone ? nil : 245)
                .disabled(store.book.activeAccounts.isEmpty || store.isDemo || !store.isBookAvailable)
                if !FinanceLayout.isPhone { Spacer() }
                if review.rejectedCount > 0 {
                    Label("Не прошли проверку: \(review.rejectedCount)", systemImage: "exclamationmark.triangle")
                        .font(FinanceLayout.isPhone ? .subheadline : .system(size: 11))
                        .foregroundStyle(Palette.amber)
                }
            }

            if store.book.activeAccounts.isEmpty {
                Text("Добавь счёт в разделе «Счета», затем вернись к черновику.")
                    .font(FinanceLayout.isPhone ? .footnote : .system(size: 12))
                    .foregroundStyle(Palette.muted)
            } else if accountID == nil {
                Text("Выбери счёт, чтобы отметить операции, которые уже есть в учёте.")
                    .font(FinanceLayout.isPhone ? .footnote : .system(size: 12))
                    .foregroundStyle(Palette.muted)
            } else {
                Text("Перед записью сверь выбранные строки и суммы с выпиской.")
                    .font(FinanceLayout.isPhone ? .footnote : .system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
        }
        #if os(macOS)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        #endif
    }

    #if os(macOS)
    private var transactionList: some View {
        VStack(spacing: 0) {
            FinanceLayout.rowOnDesktop(spacing: 7, alignment: .center) {
                Text("Выбрано \(selectedIndexes.count) из \(review.rows.count)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                if !FinanceLayout.isPhone { Spacer() }
                HStack(spacing: 12) {
                    Button("Выбрать обычные") {
                        selectedIndexes.formUnion(defaultIndexes)
                        issue = nil
                    }
                    .financeLinkStyle()
                    .disabled(!canEdit || defaultIndexes.isSubset(of: selectedIndexes))
                    Button("Снять выбор") {
                        selectedIndexes.removeAll()
                        issue = nil
                    }
                    .financeLinkStyle()
                    .disabled(selectedIndexes.isEmpty)
                }
            }
            .padding(.bottom, 9)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(review.rows) { row in
                        transactionRow(row)
                        Divider().overlay(Palette.line)
                            .accessibilityHidden(true)
                    }
                }
            }
            .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Palette.line)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }

    private func transactionRow(_ row: StatementTransaction) -> some View {
        let isIncome = row.kind == .income
        let selected = selectedIndexes.contains(row.sourceIndex)
        let date = Text(row.date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year().locale(locale)))
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(Palette.muted)
        let selection = Toggle(isOn: selectedBinding(row.sourceIndex)) {
            Text("Выбрать операцию \(row.title)")
        }
        .financeCheckbox(hidesLabel: true)
        .disabled(!canEdit || matches.exact.contains(row.sourceIndex) || !isRecordable(row))
        let amount = Text((isIncome ? "+" : "−") + rub(row.amount))
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(isIncome ? Palette.positive : Palette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        return HStack(spacing: 9) {
            selection
            date.frame(width: 76, alignment: .leading)
            transactionDetails(row)
            if selected { categoryPicker(for: row) }
            amount.frame(width: 108, alignment: .trailing)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(minHeight: 47)
    }

    private func transactionDetails(_ row: StatementTransaction) -> some View {
        let flags = rowFlags(row)
        return VStack(alignment: .leading, spacing: 3) {
            Text(row.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
                .help(row.title)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.kind == .income ? "Доход" : "Расход").foregroundStyle(Palette.muted)
                if !flags.isEmpty {
                    Text(flags).foregroundStyle(Palette.amber)
                }
            }
            .font(.system(size: 10))
            .lineLimit(2)
            if let excerpt = row.sourceExcerpt {
                DisclosureGroup("Строка выписки") {
                    Text(excerpt)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 10))
                .foregroundStyle(Palette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    #endif

    private func categoryPicker(for row: StatementTransaction) -> some View {
        FinanceSelect(
            selection: Binding(
                get: { selectedCategories[row.sourceIndex] },
                set: { selectedCategories[row.sourceIndex] = $0; issue = nil }
            ),
            choices: [FinanceOption<UUID?>(nil, title: "Без категории")] + store.book.categories
                .filter { $0.kind == row.kind }
                .map { FinanceOption(Optional($0.id), title: $0.name, icon: $0.icon, tint: Palette.color($0.color)) },
            placeholder: "Без категории",
            label: "Категория операции \(row.title)"
        )
        .frame(width: FinanceLayout.isPhone ? nil : 130)
    }

    #if os(macOS)
    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let issue {
                Label(issue, systemImage: "exclamationmark.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FinanceLayout.rowOnDesktop(spacing: 8, alignment: .center) {
                Button("Удалить черновик", role: .destructive) { confirmDiscard = true }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                if !FinanceLayout.isPhone { Spacer() }
                HStack(spacing: 8) {
                    Button("Закрыть") { dismiss() }
                        .buttonStyle(FinanceButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    Button("Добавить операции") { save() }
                        .buttonStyle(FinanceButtonStyle(primary: true))
                        .disabled(!canEdit || selectedIndexes.isEmpty)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }
    #endif

    private var canEdit: Bool {
        !store.isDemo && store.isBookAvailable
            && store.book.activeAccounts.contains(where: { $0.id == accountID })
    }

    private var defaultIndexes: Set<Int> {
        guard canEdit else { return [] }
        return Set(review.rows.lazy.filter { !$0.likelyInternalTransfer && isRecordable($0) }.map(\.sourceIndex))
            .subtracting(matches.all)
    }

    private func isRecordable(_ row: StatementTransaction) -> Bool {
        let calendar = Calendar.current
        return row.date.timeIntervalSinceReferenceDate.isFinite && row.amount > 0
            && calendar.startOfDay(for: row.date) <= calendar.startOfDay(for: .now)
    }

    private func rowFlags(_ row: StatementTransaction) -> String {
        if matches.exact.contains(row.sourceIndex) { return "Уже добавлено из этой выписки" }
        if !isRecordable(row) { return "Проверь дату или сумму в выписке" }
        var flags: [String] = []
        if matches.all.contains(row.sourceIndex) { flags.append("Похожая операция уже есть") }
        if row.likelyInternalTransfer {
            flags.append(row.kind == .income ? "Возможный перевод · добавится как доход" : "Возможный перевод · добавится как расход")
        }
        return flags.joined(separator: " · ")
    }

    private func selectedBinding(_ index: Int) -> Binding<Bool> {
        Binding(
            get: { selectedIndexes.contains(index) },
            set: { selected in
                if selected { selectedIndexes.insert(index) } else { selectedIndexes.remove(index) }
                issue = nil
            }
        )
    }

    private struct Matches {
        var exact: Set<Int> = []
        var all: Set<Int> = []
    }

    private func findMatches(in book: Ledger, accountID: UUID?) -> Matches {
        guard let accountID else { return Matches() }
        return Matches(
            exact: book.statementPreviouslyImportedIndexes(
                rows: review.rows, accountID: accountID, sourceFingerprint: review.fingerprint
            ),
            all: book.statementDuplicateIndexes(
                rows: review.rows, accountID: accountID, sourceFingerprint: review.fingerprint
            )
        )
    }

    private func updateMatches(_ current: Matches) {
        let removed = selectedIndexes.intersection(current.exact.union(current.all.subtracting(matches.all)))
        matches = current
        if !removed.isEmpty {
            selectedIndexes.subtract(removed)
            issue = "В учёте появились совпадения. Проверь выбранные операции."
        }
    }

    private func save() {
        guard canEdit, let accountID else { return }
        let selections = selectedIndexes
        updateMatches(findMatches(in: store.book, accountID: accountID))
        guard selections == selectedIndexes, !selectedIndexes.isEmpty else { return }

        let categorizedRows = review.rows.map { row in
            var row = row
            row.categoryID = selectedCategories[row.sourceIndex]
            return row
        }
        do {
            var added = 0
            try store.commitChanges { book in
                added = try book.importStatement(
                    rows: categorizedRows, accountID: accountID, sourceFingerprint: review.fingerprint,
                    selectedIndexes: selectedIndexes, allowPossibleDuplicates: true
                )
                guard added > 0 else { throw EmptyImport() }
            }
            onImported(added)
            dismiss()
        } catch {
            issue = error.localizedDescription
        }
    }

    private struct EmptyImport: LocalizedError {
        var errorDescription: String? { "В выбранных строках нет новых операций для добавления." }
    }
}
