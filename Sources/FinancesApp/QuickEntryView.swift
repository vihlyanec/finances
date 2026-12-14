import FinanceCore
import SwiftUI

@MainActor
struct QuickEntryView: View {
    @ObservedObject var store: AppStore
    var onClose: () -> Void

    @State private var text = ""
    @State private var recognizedText: String?
    @State private var kind = EntryKind.expense
    @State private var date = Date()
    @State private var category = CategorySelection.automatic
    @State private var accountID: UUID?
    @State private var destinationID: UUID?
    @State private var debtDirection = DebtDirection.iOwe
    @State private var dueDate: Date?
    @State private var highlightedSuggestion: UUID?
    @State private var distributes = false
    @State private var allocationRows: [AllocationRow] = []
    @State private var rememberAllocations = false
    @State private var error: String?
    @State private var didSave = false
    @FocusState private var inputFocused: Bool

    private enum CategorySelection {
        case automatic, explicit(UUID?)
    }

    private struct Suggestion: Identifiable {
        static let newCategoryID = UUID()

        let id: UUID
        let name: String
        let icon: String
        let tint: Color

        var createsCategory: Bool { id == Self.newCategoryID }
    }

    private struct AllocationRow: Identifiable, Equatable {
        let id = UUID()
        var accountID: UUID?
        var percent: String

        init(accountID: UUID, percent: String = "") {
            self.accountID = accountID
            self.percent = percent
        }

        init(_ allocation: Allocation) {
            accountID = allocation.accountID
            percent = allocation.percent.formatted(.number.grouping(.never).locale(Locale(identifier: "ru_RU")))
        }
    }

    var body: some View {
        #if os(iOS)
        ScrollView {
            HStack {
                SectionHeading("Быстрая операция")
                Spacer()
                Button("Закрыть", systemImage: "xmark", action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonStyle(FinanceButtonStyle())
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            fields
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.canvas)
        .foregroundStyle(Palette.text)
        #else
        fields.onExitCommand(perform: cancelOrDismissPicker)
        #endif
    }

    private var fields: some View {
        let parsed = QuickEntryParser.parse(text)
        return VStack(alignment: .leading, spacing: 10) {
            entryField(parsed)
            metadataRow(parsed)

            if let command = pickerCommand(for: parsed) {
                suggestions(for: command, parsed: parsed)
            }

            if kind == .income {
                distributionSection(parsed)
            } else if isDebt {
                debtFields
            }

            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.negative)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(16)
        .frame(width: FinanceLayout.isPhone ? nil : 562)
        .background(Palette.canvas)
        .foregroundStyle(Palette.text)
        .onAppear { inputFocused = true }
        .onChange(of: text) { _, value in
            highlightedSuggestion = nil
            if recognizedText == value {
                recognizedText = nil
                return
            }
            recognizedText = nil
            error = nil
            recognizeMetadata(in: value)
        }
        .onChange(of: allocationRows) { _, _ in error = nil }
        .task(id: text) {
            guard !text.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return
            }
            recognizeMetadata(in: text, completeTrailingToken: true)
        }
    }

    private func entryField(_ parsed: QuickEntryParseResult) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)

            TextField("Продукты /Основной =850 сегодня", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .medium))
                .focused($inputFocused)
                .accessibilityLabel("Быстрый ввод операции")
                .accessibilityHint("! открывает категории, / открывает счета, = задаёт сумму")
                .onSubmit(submit)
                .onKeyPress(.upArrow) { moveSelection(-1) }
                .onKeyPress(.downArrow) { moveSelection(1) }

            let action = pickerCommand(for: parsed) != nil ? "Выбрать" : isPlanned ? "Запланировать" : "Записать"
            Button(action, action: submit)
                .buttonStyle(FinanceButtonStyle(primary: true))
                .help("\(action) (Enter)")
                .disabled(didSave)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(inputFocused ? Palette.accent.opacity(0.65) : Palette.line)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func metadataRow(_ parsed: QuickEntryParseResult) -> some View {
        if FinanceLayout.isPhone {
            VStack(spacing: 7) {
                HStack(spacing: 7) {
                    kindPicker.frame(width: 106)
                    accountPicker(parsed)
                }
                HStack(spacing: 7) {
                    categoryOrDestination(parsed)
                    operationDatePicker
                }
            }
        } else {
            HStack(spacing: 7) {
                kindPicker.frame(width: 102)
                accountPicker(parsed).frame(maxWidth: .infinity)
                categoryOrDestination(parsed)
                operationDatePicker.frame(width: 132)
            }
        }
    }

    @ViewBuilder
    private func categoryOrDestination(_ parsed: QuickEntryParseResult) -> some View {
        if supportsCategory {
            categoryPicker(parsed).frame(maxWidth: .infinity)
        } else if kind == .transfer {
            destinationPicker(parsed).frame(maxWidth: .infinity)
        }
    }

    private var operationDatePicker: some View {
        FinanceDateField(
            selection: Binding(get: { date }, set: { date = $0; error = nil }),
            quickDates: false,
            onSelect: { inputFocused = true }
        )
    }

    private var kindPicker: some View {
        FinanceSelect(
            selection: Binding(get: { kind }, set: { setKind($0); inputFocused = true }),
            choices: [
                FinanceOption(.expense, title: "Расход", icon: "arrow.up.right", tint: Palette.negative),
                FinanceOption(.income, title: "Доход", icon: "arrow.down.left", tint: Palette.positive),
                FinanceOption(.transfer, title: "Перевод", icon: "arrow.left.arrow.right"),
                FinanceOption(.debtIn, title: "Долг", icon: "person.2")
            ],
            placeholder: "Тип",
            label: "Тип операции"
        )
    }

    private func categoryPicker(_ parsed: QuickEntryParseResult) -> some View {
        FinanceSelect(
            selection: Binding(
                get: { selectedCategoryID(for: parsed) },
                set: { selected in
                    category = .explicit(selected)
                    if parsed.categoryQuery != nil { text = parsed.removingCommand(.category, preservingTrailingSpace: true) }
                    error = nil
                    inputFocused = true
                }
            ),
            choices: [FinanceOption<UUID?>(nil, title: "Без категории", icon: "tag")]
                + categories.map { FinanceOption(Optional($0.id), title: $0.name, icon: $0.icon, tint: Palette.color($0.color)) },
            placeholder: "Категория",
            label: "Категория"
        )
    }

    private func accountPicker(_ parsed: QuickEntryParseResult) -> some View {
        FinanceSelect(
            selection: Binding(get: { sourceID(for: parsed) }, set: { selectAccount($0, parsed: parsed) }),
            choices: accountOptions(accounts),
            placeholder: "Счёт",
            label: accountLabel
        )
    }

    private func destinationPicker(_ parsed: QuickEntryParseResult) -> some View {
        FinanceSelect(
            selection: Binding(get: { destinationID }, set: { destinationID = $0; error = nil; inputFocused = true }),
            choices: accountOptions(accounts.filter { $0.id != sourceID(for: parsed) }),
            placeholder: "Куда перевести",
            label: "Счёт назначения"
        )
    }

    private func accountOptions(_ options: [Account]) -> [FinanceOption<UUID?>] {
        options.map { FinanceOption(Optional($0.id), title: $0.name, icon: $0.icon, tint: Palette.color($0.color)) }
    }

    private func suggestions(for command: QuickEntryCommand, parsed: QuickEntryParseResult) -> some View {
        let matches = pickerSuggestions(for: command, parsed: parsed)
        let selected = activeSuggestion(in: matches)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) {
                    if matches.isEmpty {
                        Text(command == .account ? "Счета не найдены" : supportsCategory ? "Категории не найдены" : "Выберите доход или расход для категории")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }

                    ForEach(matches) { option in
                        Button { chooseSuggestion(option, for: command, parsed: parsed) } label: {
                            HStack(spacing: 8) {
                                FinanceIcon(option.icon)
                                    .foregroundStyle(option.tint)
                                    .frame(width: 21)
                                    .accessibilityHidden(true)
                                Text(option.createsCategory ? "Создать «\(option.name)»" : option.name)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 12, weight: option.id == selected?.id ? .semibold : .medium))
                            .padding(.horizontal, 8)
                            .frame(height: 25)
                            .background(option.id == selected?.id ? Palette.accent.opacity(0.14) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(option.id == selected?.id ? .isSelected : [])
                        .id(option.id)
                    }
                }
                .padding(5)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: CGFloat(max(1, min(5, matches.count))) * 27 + 8)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Palette.line)
                    .allowsHitTesting(false)
            }
            .onChange(of: selected?.id) { _, target in
                if let target { proxy.scrollTo(target) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(command == .account ? "Счета" : kind == .income ? "Категории доходов" : "Категории расходов")
    }

    private func distributionSection(_ parsed: QuickEntryParseResult) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.branch").foregroundStyle(Palette.accent)
                Text("Распределить доход")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Toggle("Распределить доход", isOn: Binding(get: { distributes }, set: { toggleDistribution($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(Palette.accent)
            }
            .frame(minHeight: 25)

            if distributes {
                let rows = allocationEditor
                ViewThatFits(in: .vertical) {
                    rows.fixedSize(horizontal: false, vertical: true)
                    ScrollView { rows }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxHeight: 141)

                HStack(spacing: 8) {
                    if let unused = unusedAllocationAccounts.first {
                        Button {
                            allocationRows.append(.init(accountID: unused.id))
                        } label: {
                            Label("Добавить счёт", systemImage: "plus")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.accent)
                    }
                    Spacer(minLength: 0)
                    if !allocationRows.isEmpty {
                        Button {
                            rememberAllocations.toggle()
                        } label: {
                            Label(rememberAllocations ? "Сохранится как шаблон" : "Запомнить доли",
                                  systemImage: rememberAllocations ? "bookmark.fill" : "bookmark")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(rememberAllocations ? Palette.accent : Palette.muted)
                        .accessibilityAddTraits(rememberAllocations ? .isSelected : [])
                    }
                }
                .font(.system(size: 11, weight: .medium))

                if let amount = parsed.amount, let source = sourceID(for: parsed),
                   let allocations = parsedAllocations, !allocations.isEmpty {
                    let postings = Entry(kind: .income, title: "Доход", amount: amount,
                                         accountID: source, allocations: allocations).postings
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { allocationPreview(postings) }
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) { allocationPreview(postings) }
                        }
                        .scrollIndicators(.hidden)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(7)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
    }

    private var allocationEditor: some View {
        VStack(spacing: 5) {
            ForEach($allocationRows) { $row in
                let otherAccounts = Set(allocationRows.filter { $0.id != row.id }.compactMap(\.accountID))
                HStack(spacing: 7) {
                    FinanceSelect(
                        selection: $row.accountID,
                        choices: accountOptions(accounts.filter { !otherAccounts.contains($0.id) }),
                        placeholder: "Выберите счёт",
                        label: "Счёт распределения"
                    )
                    HStack(spacing: 4) {
                        TextField("0", text: $row.percent)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .accessibilityLabel("Доля в процентах")
                            .onSubmit(submit)
                        Text("%").foregroundStyle(Palette.muted)
                    }
                    .compactFinanceField()
                    .frame(width: 76)
                    Button {
                        allocationRows.removeAll { $0.id == row.id }
                    } label: {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(Palette.muted)
                            .frame(width: 27, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Удалить долю")
                }
            }
        }
    }

    @ViewBuilder
    private func allocationPreview(_ postings: [Posting]) -> some View {
        ForEach(postings) { posting in
            if let account = accounts.first(where: { $0.id == posting.accountID }) {
                Text("\(account.name) \(rub(posting.amount))")
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
        }
    }

    private var debtFields: some View {
        FinanceLayout.rowOnDesktop(spacing: 7, alignment: .center) {
            FinanceSegments(
                selection: Binding(get: { debtDirection }, set: { debtDirection = $0; error = nil }),
                choices: [
                    FinanceOption(.iOwe, title: "Взял в долг"),
                    FinanceOption(.owedToMe, title: "Дал в долг")
                ],
                label: "Направление долга"
            )
            HStack(spacing: 7) {
                FinanceDateField(
                    selection: Binding(get: { dueDate ?? date }, set: { dueDate = $0; error = nil }),
                    range: Calendar.current.startOfDay(for: date)...Date.distantFuture,
                    quickDates: false,
                    label: "Дата возврата",
                    placeholder: dueDate == nil ? "Дата возврата" : nil,
                    onSelect: { inputFocused = true }
                )
                .frame(width: FinanceLayout.isPhone ? nil : 148)
                if dueDate != nil {
                    Button {
                        dueDate = nil
                        error = nil
                    } label: {
                        Image(systemName: "xmark.circle")
                            .foregroundStyle(Palette.muted)
                            .frame(width: 26, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Очистить дату возврата")
                }
            }
        }
    }

    private var accounts: [Account] { store.book.activeAccounts }
    private var isDebt: Bool { kind == .debtIn }
    private var supportsCategory: Bool { kind == .income || kind == .expense }
    private var isPlanned: Bool {
        supportsCategory && Calendar.current.startOfDay(for: date) > Calendar.current.startOfDay(for: Date())
    }

    private var accountLabel: String {
        kind == .income || (isDebt && debtDirection == .iOwe) ? "Счёт зачисления" : "Счёт списания"
    }

    private var categories: [FinanceCore.Category] {
        store.book.categories.filter { $0.kind.entryKind == kind }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func pickerCommand(for parsed: QuickEntryParseResult) -> QuickEntryCommand? {
        switch parsed.activeCommand {
        case .category: .category
        case .account: .account
        default:
            if supportsCategory, let name = parsed.categoryQuery, !name.isEmpty,
               !categories.contains(where: { equals($0.name, name) }) {
                .category
            } else {
                nil
            }
        }
    }

    private func recognizeMetadata(in candidate: String, completeTrailingToken: Bool = false) {
        let parsed = QuickEntryParser.parse(candidate, completeTrailingToken: completeTrailingToken)
        applyMetadata(parsed)
        updateRecognizedText(parsed.text)
    }

    private func updateRecognizedText(_ updated: String) {
        guard text != updated else { return }
        recognizedText = updated
        text = updated
    }

    private func applyMetadata(_ parsed: QuickEntryParseResult) {
        if let parsedKind = parsed.kind { setKind(parsedKind) }
        if let parsedDate = parsed.date { date = parsedDate }
    }

    private func setKind(_ value: EntryKind) {
        guard kind != value else { return }
        kind = value
        category = .automatic
        highlightedSuggestion = nil
        error = nil
    }

    private func scopedSuggestions(for command: QuickEntryCommand) -> [Suggestion] {
        switch command {
        case .category:
            categories.map { Suggestion(id: $0.id, name: $0.name, icon: $0.icon, tint: Palette.color($0.color)) }
        case .account:
            accounts.map { Suggestion(id: $0.id, name: $0.name, icon: $0.icon, tint: Palette.color($0.color)) }
        case .amount:
            []
        }
    }

    private func query(for command: QuickEntryCommand, parsed: QuickEntryParseResult) -> String? {
        switch command {
        case .category: parsed.categoryQuery
        case .account: parsed.accountQuery
        case .amount: nil
        }
    }

    private func matchingSuggestions(for command: QuickEntryCommand, parsed: QuickEntryParseResult) -> [Suggestion] {
        let options = scopedSuggestions(for: command)
        guard let query = query(for: command, parsed: parsed), !query.isEmpty else { return options }
        return options.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private func pickerSuggestions(for command: QuickEntryCommand, parsed: QuickEntryParseResult) -> [Suggestion] {
        let matches = matchingSuggestions(for: command, parsed: parsed)
        guard command == .category, supportsCategory,
              let name = parsed.categoryQuery, !name.isEmpty else { return matches }
        if let exact = matches.first(where: { equals($0.name, name) }) {
            return [exact] + matches.filter { $0.id != exact.id }
        }

        let create = Suggestion(id: Suggestion.newCategoryID, name: name, icon: "plus.circle", tint: Palette.accent)
        return [create] + matches
    }

    private func resolvedSuggestion(for command: QuickEntryCommand, parsed: QuickEntryParseResult) -> Suggestion? {
        guard let query = query(for: command, parsed: parsed), !query.isEmpty else { return nil }
        let matches = matchingSuggestions(for: command, parsed: parsed)
        return matches.first { equals($0.name, query) } ?? (matches.count == 1 ? matches.first : nil)
    }

    private func equals(_ first: String, _ second: String) -> Bool {
        first.localizedCaseInsensitiveCompare(second) == .orderedSame
    }

    private func activeSuggestion(in matches: [Suggestion]) -> Suggestion? {
        matches.first { $0.id == highlightedSuggestion } ?? matches.first { !$0.createsCategory } ?? matches.first
    }

    private func moveSelection(_ offset: Int) -> KeyPress.Result {
        let parsed = QuickEntryParser.parse(text)
        guard let command = pickerCommand(for: parsed) else { return .ignored }
        let matches = pickerSuggestions(for: command, parsed: parsed)
        guard let active = activeSuggestion(in: matches),
              let index = matches.firstIndex(where: { $0.id == active.id }) else { return .handled }
        highlightedSuggestion = matches[(index + offset + matches.count) % matches.count].id
        return .handled
    }

    private func chooseSuggestion(_ value: Suggestion, for command: QuickEntryCommand, parsed: QuickEntryParseResult) {
        switch command {
        case .category:
            if value.createsCategory {
                createCategory(named: value.name, parsed: parsed)
                return
            }
            category = .explicit(value.id)
            text = parsed.removingCommand(.category, preservingTrailingSpace: true)
        case .account:
            selectAccount(value.id, parsed: parsed)
        case .amount:
            return
        }
        error = nil
        inputFocused = true
    }

    private func selectAccount(_ selected: UUID?, parsed: QuickEntryParseResult) {
        accountID = selected
        if selected == destinationID { destinationID = nil }
        if parsed.accountQuery != nil { text = parsed.removingCommand(.account, preservingTrailingSpace: true) }
        error = nil
        inputFocused = true
    }

    private func createCategory(named name: String, parsed: QuickEntryParseResult) {
        applyMetadata(parsed)
        guard let categoryKind = CategoryKind(rawValue: kind.rawValue) else { return }
        let existing = categories.first { equals($0.name, name) }
        let selected = existing ?? FinanceCore.Category(name: name, kind: categoryKind, icon: "🏷️", color: "neutral")

        do {
            if existing == nil {
                try store.commitChanges { $0.categories.append(selected) }
            }
            category = .explicit(selected.id)
            text = parsed.removingCommand(.category, preservingTrailingSpace: true)
            error = nil
            inputFocused = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func sourceID(for parsed: QuickEntryParseResult) -> UUID? {
        resolvedSuggestion(for: .account, parsed: parsed)?.id
            ?? accounts.first(where: { $0.id == accountID })?.id
            ?? accounts.first(where: \.isSpendable)?.id ?? accounts.first?.id
    }

    private func selectedCategoryID(for parsed: QuickEntryParseResult) -> UUID? {
        if let selected = resolvedSuggestion(for: .category, parsed: parsed) { return selected.id }
        switch category {
        case .explicit(let id): return id
        case .automatic: return categories.first { equals($0.name, parsed.title) }?.id
        }
    }

    private var unusedAllocationAccounts: [Account] {
        let used = Set(allocationRows.compactMap(\.accountID))
        return accounts.filter { !used.contains($0.id) }
    }

    private func toggleDistribution(_ enabled: Bool) {
        distributes = enabled
        error = nil
        guard enabled, allocationRows.isEmpty else { return }
        let existing = Set(accounts.map(\.id))
        allocationRows = store.book.allocations.filter { existing.contains($0.accountID) }.map(AllocationRow.init)
        if allocationRows.isEmpty {
            let source = sourceID(for: QuickEntryParser.parse(text))
            if let other = accounts.first(where: { $0.id != source }) {
                allocationRows = [AllocationRow(accountID: other.id)]
            }
        }
    }

    private var parsedAllocations: [Allocation]? {
        guard kind == .income, distributes else { return [] }
        guard !allocationRows.isEmpty else { return nil }
        var seen = Set<UUID>()
        var total = Decimal.zero
        var allocations: [Allocation] = []
        for row in allocationRows {
            let normalized = row.percent.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            guard let id = row.accountID, seen.insert(id).inserted,
                  normalized.range(of: #"^[0-9]+(?:\.[0-9]{1,6})?$"#, options: .regularExpression) != nil,
                  let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
            total += value
            guard total <= 100 else { return nil }
            allocations.append(Allocation(accountID: id, percent: NSDecimalNumber(decimal: value).doubleValue))
        }
        return allocations
    }

    private func submit() {
        guard !didSave else { return }
        let parsed = QuickEntryParser.parse(text, completeTrailingToken: true)
        applyMetadata(parsed)
        updateRecognizedText(parsed.text)

        if let command = pickerCommand(for: parsed) {
            if let selected = activeSuggestion(in: pickerSuggestions(for: command, parsed: parsed)) {
                chooseSuggestion(selected, for: command, parsed: parsed)
            } else {
                error = command == .account ? "Выберите счёт после /." : "Выберите категорию после !."
            }
            return
        }
        if parsed.accountQuery != nil && resolvedSuggestion(for: .account, parsed: parsed) == nil {
            error = "Уточните счёт после /."
            return
        }
        if parsed.categoryQuery != nil && resolvedSuggestion(for: .category, parsed: parsed) == nil {
            error = "Уточните категорию после !."
            return
        }
        if parsed.amountQuery != nil && parsed.amount == nil {
            error = "Укажите положительную сумму после =."
            return
        }
        guard let allocations = parsedAllocations else {
            error = allocationRows.isEmpty ? "Добавьте счёт для распределения." : "Укажите положительные доли, в сумме до 100%."
            return
        }
        let draft = QuickOperationDraft(
            kind: isDebt ? debtDirection.principalKind : kind,
            date: date,
            title: parsed.title,
            amount: parsed.amount,
            accountID: sourceID(for: parsed),
            destinationID: kind == .transfer ? destinationID : nil,
            categoryID: supportsCategory ? selectedCategoryID(for: parsed) : nil,
            allocations: allocations,
            dueDate: isDebt ? dueDate : nil,
            rememberAllocations: kind == .income && distributes && rememberAllocations
        )
        do {
            try store.commitChanges { try draft.save(to: &$0) }
            didSave = true
            onClose()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func cancelOrDismissPicker() {
        let parsed = QuickEntryParser.parse(text)
        if let command = pickerCommand(for: parsed) {
            text = parsed.removingCommand(command, preservingTrailingSpace: true)
            inputFocused = true
        } else {
            onClose()
        }
    }
}
