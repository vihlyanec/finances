import FinanceCore
import SwiftUI

enum EditorRoute: Identifiable {
    case new(kind: EntryKind = .expense, accountID: UUID? = nil, planned: Bool = false, date: Date? = nil)
    case editOperation(Entry)
    case editPlan(PlanOccurrence)
    case fulfillOccurrence(PlanOccurrence)

    var id: String {
        switch self {
        case let .new(kind, accountID, planned, date):
            "new-\(kind.rawValue)-\(accountID?.uuidString ?? "default")-\(planned)-\(date?.timeIntervalSinceReferenceDate ?? 0)"
        case let .editOperation(entry): "entry-\(entry.id)"
        case let .editPlan(occurrence):
            "plan-\(occurrence.plan.id)-\(occurrence.date.timeIntervalSinceReferenceDate)"
        case let .fulfillOccurrence(occurrence):
            "fulfill-\(occurrence.plan.id)-\(occurrence.date.timeIntervalSinceReferenceDate)"
        }
    }

    var fixedOccurrence: PlanOccurrence? {
        if case let .fulfillOccurrence(occurrence) = self { occurrence } else { nil }
    }

}

private extension View {
    /// iPhone confirmation popovers may hide the cancel action. Keep it visible for deletions.
    @ViewBuilder
    func confirmDeletion<Item, Actions: View>(
        _ title: String, isPresented: Binding<Bool>, presenting item: Item?,
        @ViewBuilder actions: (Item) -> Actions, message: (Item) -> Text
    ) -> some View {
        #if os(iOS)
        alert(title, isPresented: isPresented, presenting: item, actions: actions, message: message)
        #else
        confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible,
                           presenting: item, actions: actions, message: message)
        #endif
    }
}

@MainActor
struct PlanDeletionButton<Label: View>: View {
    let occurrence: PlanOccurrence
    let store: AppStore
    var onDelete: () -> Void = {}
    @ViewBuilder var label: () -> Label

    @State private var confirmsDeletion = false
    @State private var deletionError: String?

    var body: some View {
        Button(role: .destructive) { confirmsDeletion = true } label: { label() }
            .confirmDeletion("Удалить «\(occurrence.plan.title)»?", isPresented: $confirmsDeletion,
                             presenting: occurrence) { occurrence in
                if occurrence.plan.recurrence != nil {
                    Button("Удалить только это событие", role: .destructive) { remove(singleOccurrence: true) }
                    Button("Удалить всю цепочку", role: .destructive) { remove(singleOccurrence: false) }
                } else {
                    Button("Удалить план", role: .destructive) { remove(singleOccurrence: false) }
                }
                Button("Отмена", role: .cancel) {}
            } message: { occurrence in
                Text("Событие на \(fullDate(occurrence.date))\nЗаписанные операции останутся в истории.")
            }
            .alert("Не удалось удалить план", isPresented: Binding(
                get: { deletionError != nil },
                set: { if !$0 { deletionError = nil } }
            )) {
                Button("Закрыть", role: .cancel) { deletionError = nil }
            } message: {
                Text(deletionError ?? "")
            }
    }

    private func remove(singleOccurrence: Bool) {
        do {
            try store.commitChanges { book in
                if singleOccurrence {
                    try book.deletePlanOccurrence(occurrence)
                } else {
                    book.deletePlan(occurrence.plan.id)
                }
            }
            onDelete()
        } catch {
            deletionError = error.localizedDescription
        }
    }
}

@MainActor
struct OperationDeletionButton<Label: View>: View {
    let entry: Entry
    let store: AppStore
    var onDelete: () -> Void = {}
    @ViewBuilder var label: () -> Label

    @State private var entryToDelete: Entry?
    @State private var deletionError: String?

    var body: some View {
        Button(role: .destructive) { entryToDelete = entry } label: { label() }
            .confirmDeletion("Удалить операцию «\(entryToDelete?.title ?? entry.title)»?", isPresented: Binding(
                get: { entryToDelete != nil },
                set: { if !$0 { entryToDelete = nil } }
            ), presenting: entryToDelete) { original in
                Button("Удалить операцию", role: .destructive) { remove(original) }
                Button("Отмена", role: .cancel) {}
            } message: { original in
                Text(consequences(of: original))
            }
            .alert("Не удалось удалить операцию", isPresented: Binding(
                get: { deletionError != nil },
                set: { if !$0 { deletionError = nil } }
            )) {
                Button("Закрыть", role: .cancel) { deletionError = nil }
            } message: {
                Text(deletionError ?? "")
            }
    }

    private func consequences(of entry: Entry) -> String {
        let postings = entry.postings
        let effect: String
        if entry.kind == .transfer, let destination = entry.destinationID {
            let amount = rub(entry.amount)
            effect = "Остаток счёта «\(accountName(entry.accountID))» увеличится на \(amount), а остаток счёта «\(accountName(destination))» уменьшится на ту же сумму."
        } else if postings.count == 1, let posting = postings.first {
            let account = accountName(posting.accountID)
            if posting.amount < 0 {
                effect = "Остаток счёта «\(account)» увеличится на \(rub(Money(clamping: posting.amount.magnitude)))."
            } else {
                effect = "Остаток счёта «\(account)» уменьшится на \(rub(posting.amount))."
            }
        } else {
            effect = "Остатки всех затронутых счетов пересчитаются."
        }

        if store.book.plans.contains(where: { $0.id == entry.planID }) {
            return effect + "\nФакт по связанному плану пересчитается."
        }
        if let debt = store.book.debts.first(where: { $0.id == entry.debtID }) {
            return effect + (entry.kind == debt.direction.principalKind
                ? "\nЗапись о долге сохранится." : "\nОстаток долга пересчитается.")
        }
        return effect
    }

    private func accountName(_ id: UUID) -> String {
        store.book.accounts.first(where: { $0.id == id })?.name ?? "Счёт"
    }

    private func remove(_ entry: Entry) {
        do {
            try store.commitChanges { try $0.deleteEntry(entry.id, expecting: entry) }
            onDelete()
        } catch {
            deletionError = error.localizedDescription
        }
    }
}

extension PlanRecurrence {
    var title: String {
        switch self {
        case .daily: "Каждый день"
        case .weekly: "Каждую неделю"
        case .biweekly: "Раз в две недели"
        case .monthly: "Каждый месяц"
        case .yearly: "Каждый год"
        }
    }
}

@MainActor
struct OperationEditor: View {
    let route: EditorRoute
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #else
    @FocusState private var amountFocused: Bool
    #endif

    @State private var id: UUID
    @State private var openedAt: Date
    @State private var kind: EntryKind
    @State private var planned: Bool
    @State private var amountText: String
    @State private var title: String
    @State private var date: Date
    @State private var accountID: UUID?
    @State private var destinationID: UUID?
    @State private var categoryID: UUID?
    @State private var planLink: PlanOccurrence.ID?
    @State private var recurrence: PlanRecurrence?
    @State private var note: String
    @State private var distributes: Bool
    @State private var allocationRows: [AllocationRow]
    @State private var rememberAllocations = false
    @State private var savesForGoal: Bool
    @State private var goalID: UUID?
    @State private var customGoalAmount = false
    @State private var goalAmountText = ""
    @State private var showFactDistribution = false
    @State private var savingError: String?
    @State private var debtID = UUID()
    @State private var debtDirection: DebtDirection = .owedToMe
    @State private var dueDate: Date
    @State private var hasDueDate = false

    private struct AllocationRow: Identifiable {
        let id = UUID()
        var accountID: UUID?
        var percent: String

        init(accountID: UUID) {
            self.accountID = accountID
            self.percent = ""
        }

        init(_ allocation: Allocation) {
            accountID = allocation.accountID
            percent = allocation.percent.formatted(.number.grouping(.never).locale(Locale(identifier: "ru_RU")))
        }
    }

    init(route: EditorRoute, store: AppStore) {
        self.route = route
        self.store = store
        let now = Date()
        let entry: Entry?
        let plan: Plan?
        let initialKind: EntryKind
        let initialPlanned: Bool
        let initialAccount: UUID?
        let initialDate: Date
        let identifier: UUID

        switch route {
        case let .new(kind, accountID, planned, date):
            entry = nil
            plan = nil
            initialKind = kind == .debtOut ? .debtIn : kind
            initialPlanned = planned && (kind == .income || kind == .expense)
            let accounts = store.book.activeAccounts
            initialAccount = accounts.first(where: { $0.id == accountID })?.id
                ?? accounts.first(where: \.isSpendable)?.id ?? accounts.first?.id
            initialDate = initialPlanned ? (date ?? now) : min(date ?? now, now)
            identifier = UUID()
            _debtDirection = State(initialValue: kind == .debtIn ? .iOwe : .owedToMe)
        case let .editOperation(operation):
            entry = operation
            plan = nil
            initialKind = operation.kind
            initialPlanned = false
            initialAccount = operation.accountID
            initialDate = operation.date
            identifier = operation.id
        case let .editPlan(occurrence):
            let item = occurrence.plan
            entry = nil
            plan = item
            initialKind = item.kind.entryKind
            initialPlanned = true
            initialAccount = item.accountID
            initialDate = item.date
            identifier = item.id
        case let .fulfillOccurrence(occurrence):
            let item = occurrence.plan
            entry = nil
            plan = item
            initialKind = item.kind.entryKind
            initialPlanned = false
            initialAccount = item.accountID
            initialDate = now
            identifier = UUID()
        }

        let occurrence = route.fixedOccurrence
        let initialAmount = entry?.amount ?? occurrence.map {
            max(0, $0.plan.amount - store.book.actual(for: $0, through: now))
        } ?? plan?.amount
        let previousLink = entry.flatMap { entry -> PlanOccurrence.ID? in
            guard let template = store.book.plans.first(where: { $0.id == entry.planID }) else { return nil }
            return PlanOccurrence(plan: template, date: entry.planOccurrenceDate ?? template.date).id
        }
        let initialAllocations = entry?.allocations ?? plan?.allocations ?? []
        let existingContribution = entry?.goalContribution
        _openedAt = State(initialValue: now)
        _id = State(initialValue: identifier)
        _kind = State(initialValue: initialKind)
        _planned = State(initialValue: initialPlanned)
        _amountText = State(initialValue: initialAmount.map(Self.amountInput) ?? "")
        _title = State(initialValue: entry?.title ?? plan?.title ?? "")
        _date = State(initialValue: initialDate)
        _accountID = State(initialValue: initialAccount)
        _destinationID = State(initialValue: entry?.destinationID ?? store.book.activeAccounts.first(where: { $0.id != initialAccount })?.id)
        _categoryID = State(initialValue: entry?.categoryID ?? plan?.categoryID)
        _planLink = State(initialValue: occurrence?.id ?? previousLink)
        _recurrence = State(initialValue: plan?.recurrence)
        _note = State(initialValue: entry?.note ?? plan?.note ?? "")
        _distributes = State(initialValue: !initialAllocations.isEmpty || existingContribution != nil)
        _allocationRows = State(initialValue: initialAllocations.map(AllocationRow.init))
        _savesForGoal = State(initialValue: existingContribution != nil)
        _goalID = State(initialValue: existingContribution?.goalID)
        _dueDate = State(initialValue: Calendar.current.date(byAdding: .day, value: 7, to: initialDate) ?? initialDate)
    }

    var body: some View {
        let evaluation = evaluate()
        let matches = matchingOccurrences
        return editorContent(evaluation, matches: matches)
        .onChange(of: kind) { _, value in
            if value != .income {
                distributes = false
                savesForGoal = false
            }
            if categoryID != nil && !categories.contains(where: { $0.id == categoryID }) {
                categoryID = nil
            }
            if let planID = planLink?.planID,
               !store.book.plans.contains(where: { $0.id == planID && $0.kind == categoryKind }) {
                planLink = nil
            }
        }
        .onChange(of: accountID) { _, value in
            if destinationID == value {
                destinationID = store.book.activeAccounts.first { $0.id != value }?.id
            }
        }
        .onChange(of: planLink) { _, selected in
            guard let item = store.book.plans.first(where: { $0.id == selected?.planID }) else { return }
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = item.title }
            if categoryID == nil { categoryID = item.categoryID }
        }
        .onChange(of: date) { _, newDate in
            let calendar = Calendar.current
            if calendar.startOfDay(for: dueDate) < calendar.startOfDay(for: newDate) {
                dueDate = newDate
            }
        }
        .onChange(of: savesForGoal) { _, enabled in
            if enabled && goalID == nil { goalID = store.book.goals.first?.id }
        }
        .onChange(of: goalID) { _, _ in
            customGoalAmount = false
            goalAmountText = ""
        }
    }

    @ViewBuilder
    private func editorContent(_ evaluation: Evaluation, matches: [PlanOccurrence]) -> some View {
        #if os(iOS)
        PhoneEditorForm(title: editorTitle, submitTitle: saveTitle, issue: $savingError, submit: {
            if let problem = evaluation.message {
                savingError = problem
            } else {
                save(evaluation)
            }
        }) {
            if let fixed = route.fixedOccurrence {
                factFields(fixed, evaluation: evaluation)
            } else {
                operationFields(evaluation, matches: matches)
            }
            if let before = evaluation.before, let after = evaluation.after {
                impactPreview(before: before, after: after)
            } else if let problem = evaluation.message {
                Text(problem)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case let .editOperation(entry) = route {
                OperationDeletionButton(entry: entry, store: store, onDelete: { dismiss() }) {
                    deletionLabel("Удалить операцию")
                }
                .buttonStyle(.plain)
            } else if case let .editPlan(occurrence) = route {
                PlanDeletionButton(occurrence: occurrence, store: store, onDelete: { dismiss() }) {
                    deletionLabel("Удалить план")
                }
                .buttonStyle(.plain)
            }
        }
        #else
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let fixed = route.fixedOccurrence {
                        factFields(fixed, evaluation: evaluation)
                    } else {
                        operationFields(evaluation, matches: matches)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .defaultScrollAnchor(.top)
            Divider().overlay(Palette.line)
            footer(evaluation)
        }
        .background(Palette.canvas)
        .financeSheetFrame(width: route.fixedOccurrence == nil ? 540 : 446, height: sheetHeight(showsPlanPicker: !matches.isEmpty))
        .defaultFocus($amountFocused, true)
        #endif
    }

    #if os(iOS)
    private func deletionLabel(_ text: String) -> some View {
        Label(text, systemImage: "trash")
            .font(.body)
            .foregroundStyle(Palette.negative)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect)
    }
    #else
    private func sheetHeight(showsPlanPicker: Bool) -> CGFloat {
        var height: CGFloat
        if route.fixedOccurrence != nil {
            height = kind == .income ? 287 : 255
            if kind == .income && showFactDistribution {
                height += 38 + distributionHeight
            }
        } else {
            height = planned ? 385 : 390
            if kind == .income { height += 39 + distributionHeight }
            if showsDebtSetup { height += 35 }
            if showsPlanPicker { height += 46 }
        }
        if savingError != nil { height += 22 }
        return min(height, 610)
    }

    private var distributionHeight: CGFloat {
        guard distributes else { return 0 }
        var height = CGFloat(allocationRows.count) * 40 + 63
        if !planned {
            height += savesForGoal ? (customGoalAmount ? 130 : 100) : 31
        }
        return height
    }

    private var header: some View {
        HStack(spacing: 9) {
            Glyph(editorSymbol, tint: kindTint(kind), size: 29)
            Text(editorTitle)
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 10)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 27, height: 27)
                    .background(Palette.raised, in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.muted)
            .accessibilityLabel("Закрыть")
            .keyboardShortcut(.cancelAction)
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Palette.surface)
    }

    #endif

    @ViewBuilder
    private func operationFields(_ evaluation: Evaluation, matches: [PlanOccurrence]) -> some View {
        let showsCategory = kind == .income || kind == .expense
        let showsSeparateDateRow = kind == .transfer || showsDebtSetup || showsCategory
        if canChooseKind {
            FinanceSegments(selection: $kind, choices: kindOptions, label: "Вид операции")
        }

        #if os(iOS)
        if planKindIsLocked {
            Text("Вид плана закреплён за записанными операциями.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        } else if kind == .interest {
            Text("Для начисленных процентов счёт и дата заданы автоматически.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
        }
        #endif

        if showsDebtSetup {
            FinanceSegments(selection: $debtDirection, choices: [
                FinanceOption(.owedToMe, title: "Дал в долг"),
                FinanceOption(.iOwe, title: "Взял в долг")
            ], label: "Направление долга")
        }

        pair {
            amountField
        } beside: {
            field(needsPersonName ? "Имя" : "Название") {
                #if os(iOS)
                PhoneEditorInput(label: needsPersonName ? "Имя" : "Название",
                                 placeholder: needsPersonName ? "Имя человека" : suggestedTitle, text: $title)
                #else
                TextField(needsPersonName ? "Имя человека" : suggestedTitle, text: $title)
                    .textFieldStyle(.plain)
                    .compactFinanceField()
                    .accessibilityLabel(needsPersonName ? "Имя" : "Название")
                #endif
            }
        }

        pair {
            field(accountLabel) {
                accountPicker(accountLabel, selection: $accountID,
                              accounts: store.book.selectableAccounts(including: accountID))
                    .disabled(kind == .interest)
            }
        } beside: {
            if kind == .transfer {
                field("Куда перевести") {
                    accountPicker("Куда перевести", selection: $destinationID,
                                  accounts: store.book.selectableAccounts(including: destinationID).filter { $0.id != accountID })
                }
            } else if showsDebtSetup {
                field("Дата возврата") { dueDateField }
            } else if showsCategory {
                field("Категория") {
                    FinanceSelect(selection: $categoryID, choices: categoryOptions,
                                  placeholder: "Без категории", label: "Категория")
                }
            } else {
                actualDateField
            }
        }

        if showsSeparateDateRow {
            pair {
                actualDateField
            } beside: {
                if planned {
                    recurrencePicker
                } else {
                    noteField
                }
            }
        }

        if planned || !showsSeparateDateRow { noteField }

        if !matches.isEmpty {
            field("Связать с планом") {
                FinanceSelect(selection: $planLink, choices: planOptions(matches),
                              placeholder: "Без связи", label: "Связать с планом")
            }
        }

        if kind == .income { allocationSection(evaluation) }
    }

    private func factFields(_ occurrence: PlanOccurrence, evaluation: Evaluation) -> some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 11) {
            FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 4 : 8, alignment: .firstTextBaseline) {
                Text(occurrence.plan.title)
                    .font(FinanceLayout.isPhone ? .headline : .system(size: 13, weight: .semibold))
                    .lineLimit(FinanceLayout.isPhone ? nil : 1)
                if !FinanceLayout.isPhone { Spacer(minLength: 4) }
                Text("План на \(shortDate(occurrence.date))")
                    .font(FinanceLayout.isPhone ? .subheadline : .system(size: 11))
                    .foregroundStyle(Palette.muted)
            }
            pair {
                amountField
            } beside: {
                actualDateField
            }
            if kind == .income {
                Button {
                    showFactDistribution.toggle()
                } label: {
                    Label("Распределение", systemImage: showFactDistribution ? "chevron.up" : "chevron.down")
                        #if os(iOS)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                        #endif
                }
                .buttonStyle(.plain)
                .font(FinanceLayout.isPhone ? .body.weight(.medium) : .system(size: 11, weight: .medium))
                .foregroundStyle(Palette.accent)
                if showFactDistribution { allocationSection(evaluation) }
            }
        }
    }

    private var amountField: some View {
        field("Сумма") {
            #if os(iOS)
            PhoneEditorInput(label: "Сумма в рублях", placeholder: "0", text: $amountText,
                             unit: "₽", allowsNegative: kind == .adjustment, emphasized: true)
            #else
            HStack(spacing: 7) {
                TextField("0", text: $amountText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
                    .focused($amountFocused)
                    .accessibilityLabel("Сумма в рублях")
                Text("₽")
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .compactFinanceField()
            #endif
        }
    }

    private var actualDateField: some View {
        let label = planned && recurrence != nil ? "Первая дата" : "Дата"
        return field(label) {
            FinanceDateField(selection: $date, range: planned ? nil : Date.distantPast...openedAt,
                             quickDates: !planned, label: label)
                .disabled(kind == .interest)
        }
    }

    private var recurrencePicker: some View {
        field("Повтор") {
            let options: [FinanceOption<PlanRecurrence?>] = [.init(nil, title: "Без повтора")] + PlanRecurrence.allCases.map {
                .init($0, title: $0.title, icon: "repeat")
            }
            FinanceSelect(selection: $recurrence, choices: options, placeholder: "Без повтора", label: "Повтор")
        }
    }

    private var noteField: some View {
        field("Заметка") {
            #if os(iOS)
            PhoneEditorInput(label: "Заметка", placeholder: "Необязательно", text: $note, isNote: true)
            #else
            TextField("Необязательно", text: $note)
                .textFieldStyle(.plain)
                .compactFinanceField()
                .accessibilityLabel("Заметка")
            #endif
        }
    }

    private var dueDateField: some View {
        HStack(spacing: 5) {
            FinanceDateField(
                selection: $dueDate, range: Calendar.current.startOfDay(for: date)...Date.distantFuture,
                quickDates: false, label: "Дата возврата", placeholder: hasDueDate ? nil : "Указать дату"
            ) {
                hasDueDate = true
            }
            if hasDueDate {
                Button {
                    hasDueDate = false
                } label: {
                    Image(systemName: "xmark.circle")
                        .foregroundStyle(Palette.muted)
                        #if os(iOS)
                        .font(.title3)
                        .frame(width: 44, height: 48)
                        .contentShape(.rect)
                        #else
                        .padding(.horizontal, 3)
                        #endif
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить дату возврата")
            }
        }
    }

    private func pair<First: View, Second: View>(
        @ViewBuilder first: () -> First, @ViewBuilder beside: () -> Second
    ) -> some View {
        FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 16 : 11) {
            first().frame(maxWidth: .infinity, alignment: .leading)
            beside().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 8 : 4) {
            Text(title)
                .font(FinanceLayout.isPhone ? .subheadline.weight(.medium) : .system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func accountPicker(_ title: String, selection: Binding<UUID?>, accounts: [Account]) -> some View {
        FinanceSelect(selection: selection, choices: accounts.map { account in
            FinanceOption(Optional(account.id), title: account.name, icon: account.icon, tint: Palette.color(account.color))
        }, placeholder: "Выберите счёт", label: title)
    }

    private func allocationSection(_ evaluation: Evaluation) -> some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 12 : 8) {
            switchRow("Распределить доход", symbol: "arrow.branch", selection: distributionToggle)
            if distributes {
                ForEach($allocationRows) { $row in
                    let otherIDs = Set(allocationRows.filter { $0.id != row.id }.compactMap(\.accountID))
                    FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 8 : 7, alignment: .center) {
                        accountPicker("Счёт распределения", selection: $row.accountID,
                                      accounts: store.book.selectableAccounts(including: row.accountID).filter { !otherIDs.contains($0.id) })
                        #if os(iOS)
                        HStack(spacing: 8) {
                            PhoneEditorInput(label: "Доля в процентах", placeholder: "Доля", text: $row.percent, unit: "%")
                            Button {
                                allocationRows.removeAll { $0.id == row.id }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .font(.title3)
                                    .foregroundStyle(Palette.negative)
                                    .frame(width: 44, height: 48)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Удалить долю")
                        }
                        #else
                        HStack(spacing: 4) {
                            TextField("0", text: $row.percent)
                                .textFieldStyle(.plain)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .accessibilityLabel("Доля в процентах")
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
                        #endif
                    }
                }
                FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 4 : 10, alignment: .center) {
                    if let unused = unusedAccounts.first {
                        Button {
                            allocationRows.append(AllocationRow(accountID: unused.id))
                        } label: {
                            Label("Добавить счёт", systemImage: "plus")
                                #if os(iOS)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(.rect)
                                #endif
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.accent)
                    }
                    if !FinanceLayout.isPhone { Spacer(minLength: 0) }
                    if !allocationRows.isEmpty {
                        Button {
                            rememberAllocations.toggle()
                        } label: {
                            Label(
                                rememberAllocations ? "Сохранится как шаблон" : "Запомнить доли",
                                systemImage: rememberAllocations ? "bookmark.fill" : "bookmark"
                            )
                            #if os(iOS)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                            #endif
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(rememberAllocations ? Palette.accent : Palette.muted)
                        .accessibilityAddTraits(rememberAllocations ? .isSelected : [])
                    }
                }
                .font(FinanceLayout.isPhone ? .body.weight(.medium) : .system(size: 11, weight: .medium))

                if !planned {
                    switchRow("Отложить на цель", symbol: "target", selection: $savesForGoal)
                    if savesForGoal { goalFields(evaluation.goalSuggestion) }
                }
                if let entry = evaluation.entry, !entry.allocations.isEmpty || entry.goalContribution != nil {
                    postingPreview(entry, accounts: evaluation.accounts)
                }
            }
        }
        .padding(.horizontal, FinanceLayout.isPhone ? 12 : 10)
        .padding(.vertical, FinanceLayout.isPhone ? 8 : 7)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: FinanceLayout.isPhone ? 16 : 9))
        .overlay {
            RoundedRectangle(cornerRadius: FinanceLayout.isPhone ? 16 : 9).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
    }

    private func switchRow(_ title: String, symbol: String, selection: Binding<Bool>) -> some View {
        #if os(iOS)
        Toggle(isOn: selection) {
            Label(title, systemImage: symbol)
                .font(.body)
                .foregroundStyle(Palette.text)
        }
        .toggleStyle(PhoneEditorSwitchStyle())
        #else
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.accent)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            Toggle(title, isOn: selection)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Palette.accent)
        }
        .frame(minHeight: 25)
        #endif
    }

    @ViewBuilder
    private func goalFields(_ suggestion: GoalContributionSuggestion?) -> some View {
        if store.book.goals.isEmpty {
            Text("Сначала создайте цель в разделе «Цели».")
                .font(FinanceLayout.isPhone ? .subheadline : .system(size: 11))
                .foregroundStyle(Palette.muted)
        } else {
            FinanceSelect(selection: $goalID, choices: store.book.goals.map { goal in
                FinanceOption(Optional(goal.id), title: goal.name, icon: goal.icon, tint: Palette.color(goal.color))
            }, placeholder: "Выберите цель", label: "Цель")

            if let suggestion, let entry = proposedEntry {
                let previous = existingContribution?.amount
                let amount = previous ?? suggestion.amount
                if amount > 0 {
                    let percent = previous == nil ? suggestion.percent : Double(amount) * 100 / Double(entry.amount)
                    let percentage = percent.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "ru_RU")))
                    FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 4 : 5, alignment: .firstTextBaseline) {
                        Text(previous == nil ? "Безопасно отложить" : "Сумма на цель")
                            .foregroundStyle(Palette.muted)
                        Text("\(percentage) % · \(rub(amount))")
                            .fontWeight(.semibold)
                            .foregroundStyle(Palette.accent)
                            .monospacedDigit()
                        if !FinanceLayout.isPhone { Spacer(minLength: 2) }
                        Button {
                            customGoalAmount.toggle()
                            goalAmountText = customGoalAmount ? Self.amountInput(min(amount, suggestion.amount)) : ""
                        } label: {
                            Text(customGoalAmount ? "По подсказке" : "Своя сумма")
                                #if os(iOS)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(.rect)
                                #endif
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.accent)
                        .disabled(suggestion.amount <= 0)
                    }
                    .font(FinanceLayout.isPhone ? .subheadline : .system(size: 11))
                    .help("Подсказка сохраняет не менее 90 % дневного лимита на 30 дней.")
                } else {
                    Text(suggestion.remaining == 0 ? "На цель уже накоплена нужная сумма." : "Сейчас безопасная сумма на цель — 0 ₽.")
                        .font(FinanceLayout.isPhone ? .subheadline : .system(size: 11))
                        .foregroundStyle(Palette.muted)
                }
                if customGoalAmount {
                    field("Сумма на цель") {
                        #if os(iOS)
                        PhoneEditorInput(label: "Сумма на цель в рублях", placeholder: "0", text: $goalAmountText, unit: "₽")
                        #else
                        HStack(spacing: 5) {
                            TextField("0", text: $goalAmountText)
                                .textFieldStyle(.plain)
                                .monospacedDigit()
                                .accessibilityLabel("Сумма на цель в рублях")
                            Text("₽").foregroundStyle(Palette.muted)
                        }
                        .compactFinanceField()
                        #endif
                    }
                    .frame(maxWidth: FinanceLayout.isPhone ? nil : 140)
                }
            }
        }
    }

    private func postingPreview(_ entry: Entry, accounts: [Account]) -> some View {
        VStack(spacing: FinanceLayout.isPhone ? 8 : 3) {
            ForEach(entry.postings) { posting in
                HStack(spacing: FinanceLayout.isPhone ? 8 : 6) {
                    if let account = accounts.first(where: { $0.id == posting.accountID }) {
                        Circle().fill(Palette.color(account.color)).frame(width: 5, height: 5)
                        Text(account.name).lineLimit(FinanceLayout.isPhone ? nil : 1)
                    }
                    Spacer(minLength: 4)
                    Text(rub(posting.amount)).monospacedDigit().fontWeight(.semibold)
                }
                .font(FinanceLayout.isPhone ? .subheadline : .system(size: 11))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(Palette.muted)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
    }

    #if os(macOS)
    private func footer(_ evaluation: Evaluation) -> some View {
        VStack(spacing: 8) {
            if let before = evaluation.before, let after = evaluation.after {
                impactPreview(before: before, after: after)
            } else if let problem = evaluation.message {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, minHeight: 27, alignment: .leading)
            }
            if let savingError {
                Label(savingError, systemImage: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.negative)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 7) {
                if case let .editOperation(entry) = route {
                    OperationDeletionButton(entry: entry, store: store, onDelete: { dismiss() }) {
                        Label("Удалить", systemImage: "trash")
                            .foregroundStyle(Palette.negative)
                    }
                    .buttonStyle(FinanceButtonStyle())
                    .accessibilityLabel("Удалить операцию")
                } else if case let .editPlan(occurrence) = route {
                    PlanDeletionButton(occurrence: occurrence, store: store, onDelete: { dismiss() }) {
                        Label("Удалить", systemImage: "trash")
                            .foregroundStyle(Palette.negative)
                    }
                    .buttonStyle(FinanceButtonStyle())
                }
                Spacer()
                Button("Отмена") { dismiss() }
                    .buttonStyle(FinanceButtonStyle())
                Button(saveTitle) { save(evaluation) }
                    .buttonStyle(FinanceButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(evaluation.message != nil)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(Palette.surface)
    }

    #endif

    private func impactPreview(before: Forecast, after: Forecast) -> some View {
        let shortfall = after.firstShortfall
        let checkedAccount = kind == .transfer || kind == .expense || isDebt ? accountID : nil
        let accountShortfall = checkedAccount.flatMap { id in
            after.days.first { $0.accountBalances[id, default: 0] < 0 }?.date
        }
        let tint = shortfall == nil && accountShortfall == nil ? Palette.accent : Palette.negative
        let outOfHorizon = planned && after.days.last.map { $0.date < Calendar.current.startOfDay(for: date) } == true

        return VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 12 : 4) {
            FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 4 : 6, alignment: .center) {
                Label("Влияние на 30 дней", systemImage: tint == Palette.accent ? "waveform.path" : "exclamationmark.circle.fill")
                    .foregroundStyle(tint)
                if !FinanceLayout.isPhone { Spacer(minLength: 4) }
                if let shortfall {
                    Text("Нехватка с \(shortDate(shortfall))")
                        .foregroundStyle(tint)
                } else if let accountShortfall {
                    Text("Минус на счёте с \(shortDate(accountShortfall))")
                        .foregroundStyle(tint)
                } else if outOfHorizon {
                    Text("Дата за пределами прогноза")
                        .foregroundStyle(Palette.muted)
                }
            }
            .font(FinanceLayout.isPhone ? .headline : .system(size: 10, weight: .semibold))

            FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 12 : 9, alignment: .center) {
                impactMetric("Лимит в день", before: before.safeDaily, after: after.safeDaily)
                impactMetric("Мин. остаток", before: before.lowestBalance, after: after.lowestBalance)
            }
        }
        .padding(.horizontal, FinanceLayout.isPhone ? 16 : 8)
        .padding(.vertical, FinanceLayout.isPhone ? 16 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.075), in: RoundedRectangle(cornerRadius: FinanceLayout.isPhone ? 16 : 7))
        .accessibilityElement(children: .contain)
    }

    private func impactMetric(_ label: String, before: Money, after: Money) -> some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(Palette.muted)
            let amount = Text(rub(after))
                .foregroundStyle(after < before ? Palette.negative : (after > before ? Palette.positive : Palette.text))
                .fontWeight(.semibold)
            if before == after {
                amount
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(rub(before)).foregroundStyle(Palette.muted)
                        Image(systemName: "arrow.right").font(.footnote).foregroundStyle(Palette.muted)
                        amount
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Было \(rub(before))").foregroundStyle(Palette.muted)
                        amount
                    }
                }
            }
        }
        .font(.body)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityValue(before == after ? rub(after) : "Было \(rub(before)), станет \(rub(after))")
        #else
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Palette.muted)
            if before != after {
                Text(rub(before)).foregroundStyle(Palette.muted)
                Image(systemName: "arrow.right").font(.system(size: 8)).foregroundStyle(Palette.faint)
            }
            Text(rub(after))
                .fontWeight(.semibold)
                .foregroundStyle(after < before ? Palette.negative : (after > before ? Palette.positive : Palette.text))
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
        #endif
    }

    private var isDebt: Bool { kind == .debtIn || kind == .debtOut }

    private var originalOperation: Entry? {
        if case let .editOperation(entry) = route { return entry }
        return nil
    }

    private var isEditingDebtPosting: Bool {
        originalOperation.map { $0.kind == .debtIn || $0.kind == .debtOut } ?? false
    }

    private var showsDebtSetup: Bool { isDebt && !isEditingDebtPosting }

    private var needsPersonName: Bool {
        if let originalOperation, let debt = store.book.debts.first(where: { $0.id == originalOperation.debtID }) {
            return originalOperation.kind == debt.direction.principalKind
        }
        return showsDebtSetup
    }

    private var canChooseKind: Bool {
        if isEditingDebtPosting || kind == .adjustment || kind == .interest {
            return false
        }
        return !planKindIsLocked
    }

    private var planKindIsLocked: Bool {
        guard case let .editPlan(occurrence) = route else { return false }
        return store.book.entries.contains { $0.planID == occurrence.plan.id }
    }

    private var kindOptions: [FinanceOption<EntryKind>] {
        let incomeAndExpense: [FinanceOption<EntryKind>] = [
            .init(.expense, title: "Расход", icon: "arrow.up.right", tint: Palette.negative),
            .init(.income, title: "Доход", icon: "arrow.down.left", tint: Palette.positive)
        ]
        if planned { return incomeAndExpense }
        return incomeAndExpense + [
            .init(.transfer, title: "Перевод", icon: "arrow.left.arrow.right"),
            .init(.debtIn, title: "Долги", icon: "person.2")
        ]
    }

    private var accountLabel: String {
        if kind == .adjustment { return "Счёт" }
        if kind == .income || kind == .interest || (isEditingDebtPosting && kind == .debtIn)
            || (showsDebtSetup && debtDirection == .iOwe) {
            return "Счёт зачисления"
        }
        return "Счёт списания"
    }

    private var categoryKind: CategoryKind { kind == .income ? .income : .expense }
    private var categories: [FinanceCore.Category] { store.book.categories.filter { $0.kind == categoryKind } }

    private var categoryOptions: [FinanceOption<UUID?>] {
        [.init(nil, title: "Без категории")] + categories.map { category in
            .init(category.id, title: category.name, icon: category.icon, tint: Palette.color(category.color))
        }
    }

    private var matchingOccurrences: [PlanOccurrence] {
        guard !planned, route.fixedOccurrence == nil, kind == .income || kind == .expense else { return [] }

        let book = store.book
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let start = calendar.date(byAdding: .month, value: -1, to: day) ?? day
        let end = calendar.date(byAdding: .month, value: 1, to: day) ?? day
        let window = start...end
        var occurrences = book.plannedOccurrences(from: start, through: end, calendar: calendar)
        // Keep one-off plans available and put a bound on the choices from repeating plans.
        for plan in book.plans where plan.recurrence == nil && !window.contains(calendar.startOfDay(for: plan.date)) {
            occurrences.append(PlanOccurrence(plan: plan, date: plan.date, calendar: calendar))
        }
        if let planLink, !occurrences.contains(where: { $0.id == planLink }),
           let plan = book.plans.first(where: { $0.id == planLink.planID }) {
            occurrences.append(PlanOccurrence(plan: plan, date: planLink.date, calendar: calendar))
        }

        let actuals = book.actualsByOccurrence(through: openedAt, calendar: calendar)
        return occurrences.filter {
            $0.plan.kind == categoryKind
                && ($0.id == planLink || ($0.isScheduled && !$0.isSkipped && actuals[$0.id, default: 0] < $0.plan.amount))
        }.sorted { $0.date < $1.date }
    }

    private func planOptions(_ occurrences: [PlanOccurrence]) -> [FinanceOption<PlanOccurrence.ID?>] {
        [.init(nil, title: "Без связи")] + occurrences.map {
            let status = $0.isSkipped ? " · Пропущено" : ""
            return .init($0.id, title: "\($0.plan.title) · \(shortDate($0.date))\(status)", icon: "link")
        }
    }

    private var editorTitle: String {
        switch route {
        case .new: planned ? "Новый план" : "Новая операция"
        case .editOperation: "Изменить операцию"
        case .editPlan(let occurrence): occurrence.plan.recurrence == nil ? "Изменить план" : "Изменить серию"
        case .fulfillOccurrence: "Записать факт"
        }
    }

    private var editorSymbol: String {
        if planned || route.fixedOccurrence != nil { return "calendar" }
        switch kind {
        case .income: return "arrow.down.left"
        case .transfer: return "arrow.left.arrow.right"
        case .debtIn, .debtOut: return "person.2"
        case .adjustment: return "equal.circle"
        case .interest: return "percent"
        default: return "arrow.up.right"
        }
    }

    private var saveTitle: String {
        switch route {
        case .new: planned ? "Запланировать" : isDebt ? "Записать долг" : "Записать операцию"
        case .fulfillOccurrence: "Записать факт"
        case .editOperation, .editPlan: "Сохранить изменения"
        }
    }

    private var suggestedTitle: String {
        if let category = categories.first(where: { $0.id == categoryID }) { return category.name }
        if let plan = store.book.plans.first(where: { $0.id == planLink?.planID }) { return plan.title }
        switch kind {
        case .income: return "Доход"
        case .transfer: return "Перевод"
        case .debtIn, .debtOut: return originalOperation?.title ?? "Долг"
        case .adjustment: return "Сверка"
        case .interest: return "Проценты"
        default: return "Расход"
        }
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var normalizedTitle: String { cleanTitle.isEmpty ? suggestedTitle : cleanTitle }
    private var unusedAccounts: [Account] {
        let selected = Set(allocationRows.compactMap(\.accountID))
        return store.book.activeAccounts.filter { !selected.contains($0.id) }
    }

    private var parsedAllocations: [Allocation]? {
        guard kind == .income && distributes else { return [] }
        let selected = allocationRows.compactMap(\.accountID)
        guard Set(selected).count == allocationRows.count else { return nil }

        var sum = Decimal.zero
        var amounts: [Allocation] = []
        for row in allocationRows {
            guard let accountID = row.accountID, let percent = Self.decimal(row.percent, maxFraction: 6),
                  percent > 0, percent <= 100 else { return nil }
            sum += percent
            amounts.append(Allocation(accountID: accountID, percent: NSDecimalNumber(decimal: percent).doubleValue))
        }
        guard sum <= 100 else { return nil }
        return amounts
    }

    private var parsedAmount: Money? {
        let input = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .adjustment, let sign = input.first, sign == "+" || sign == "-" || sign == "−" {
            guard let amount = Self.parseMoney(String(input.dropFirst())) else { return nil }
            return sign == "+" ? amount : -amount
        }
        return Self.parseMoney(input)
    }

    private static func parseMoney(_ text: String) -> Money? {
        guard let value = decimal(text, maxFraction: 2) else { return nil }
        let kopecks = NSDecimalNumber(decimal: value * 100)
        guard kopecks.compare(NSDecimalNumber(value: Money.max)) != .orderedDescending else { return nil }
        return kopecks.int64Value
    }

    private var proposedEntry: Entry? {
        guard let amount = parsedAmount, let accountID, let allocations = parsedAllocations else { return nil }
        let entryKind = showsDebtSetup ? debtDirection.principalKind : kind
        let supportsCategory = kind == .income || kind == .expense
        let link = supportsCategory && !planned ? planLink : nil
        return Entry(
            id: id, kind: entryKind, title: normalizedTitle, amount: amount, date: date, accountID: accountID,
            categoryID: supportsCategory ? categoryID : nil, destinationID: kind == .transfer ? destinationID : nil,
            allocations: allocations, planID: link?.planID,
            debtID: isEditingDebtPosting ? originalOperation?.debtID : (isDebt ? debtID : nil),
            note: note, planOccurrenceDate: scheduledDate(for: link)
        )
    }

    private func scheduledDate(for link: PlanOccurrence.ID?) -> Date? {
        guard let link, let plan = store.book.plans.first(where: { $0.id == link.planID }) else { return nil }
        let calendar = Calendar.current
        if plan.recurrence != nil || !calendar.isDate(link.date, inSameDayAs: plan.date) {
            return link.date
        }
        if case let .editOperation(entry) = route, entry.planID == link.planID,
           let scheduled = entry.planOccurrenceDate, calendar.isDate(scheduled, inSameDayAs: link.date) {
            return scheduled
        }
        return nil
    }

    private var existingContribution: GoalContribution? {
        guard let contribution = originalOperation?.goalContribution, contribution.goalID == goalID else { return nil }
        return contribution
    }

    private func validateFields() -> String? {
        if accountID == nil && store.book.activeAccounts.isEmpty { return "Создайте счёт, чтобы записать операцию." }
        if accountID == nil { return "Выберите счёт." }
        if kind == .transfer && destinationID == nil { return "Выберите второй счёт для перевода." }
        if amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Введите сумму, чтобы увидеть влияние на бюджет."
        }
        let amount = parsedAmount ?? 0
        if kind == .adjustment {
            if amount == 0 { return "Укажите ненулевую сумму сверки с точностью до копеек." }
        } else if amount <= 0 {
            return "Введите положительную сумму с точностью до копеек."
        }
        if needsPersonName && cleanTitle.isEmpty { return "Укажите имя." }
        if parsedAllocations == nil { return "Укажите положительные доли. Их сумма не может превышать 100 %." }
        return nil
    }

    private struct Evaluation {
        var message: String?
        var draft: Entry?
        var entry: Entry?
        var goalAmount: Money?
        var goalSuggestion: GoalContributionSuggestion?
        var before: Forecast?
        var after: Forecast?
        var accounts: [Account] = []
    }

    private func evaluate() -> Evaluation {
        if let problem = validateFields() {
            return Evaluation(message: problem)
        }
        guard let draft = proposedEntry else { return Evaluation(message: "Проверьте поля операции.") }
        var result = Evaluation(draft: draft)
        if kind == .income && !planned && distributes && savesForGoal {
            guard let goalID else {
                result.message = "Выберите цель."
                return result
            }
            result.goalSuggestion = store.book.suggestedGoalContribution(for: goalID, from: draft, now: openedAt)
            if customGoalAmount {
                let maximum = result.goalSuggestion?.amount ?? 0
                guard let amount = Self.parseMoney(goalAmountText), amount > 0, amount <= maximum else {
                    result.message = "Для цели введите сумму до \(rub(maximum))."
                    return result
                }
                result.goalAmount = amount
            } else {
                result.goalAmount = existingContribution?.amount ?? result.goalSuggestion?.amount
            }
            guard let amount = result.goalAmount, amount > 0 else {
                result.message = "Сейчас перевод на цель снизит доступные деньги ниже безопасного уровня."
                return result
            }
        }

        var candidate = store.book
        do {
            result.entry = try applyEdit(draft, goalAmount: result.goalAmount, to: &candidate)
            result.before = store.book.forecast(now: openedAt)
            result.after = candidate.forecast(now: openedAt)
            result.accounts = candidate.accounts
        } catch {
            result.message = error.localizedDescription
        }
        return result
    }

    @discardableResult
    private func applyEdit(_ entry: Entry, goalAmount: Money?, to ledger: inout Ledger) throws -> Entry {
        if case let .editPlan(occurrence) = route,
           !ledger.plans.contains(where: { $0.id == occurrence.plan.id }) {
            throw LedgerError.deletedPlanOccurrence
        }
        var result = entry
        if planned {
            try ledger.add(Plan(
                id: id, kind: categoryKind, title: entry.title, amount: entry.amount, date: entry.date,
                accountID: entry.accountID, categoryID: entry.categoryID, allocations: entry.allocations, note: entry.note,
                recurrence: recurrence
            ))
        } else if showsDebtSetup {
            if let originalOperation, !ledger.entries.contains(originalOperation) { throw LedgerError.changedEntry }
            var updated = ledger
            updated.debts.append(Debt(
                id: debtID, name: entry.title, direction: debtDirection, amount: entry.amount, date: entry.date,
                dueDate: hasDueDate ? dueDate : nil, note: entry.note, accountID: entry.accountID
            ))
            try updated.add(entry)
            ledger = updated
        } else if let originalOperation {
            if let goalAmount, let goalID, goalAmount != existingContribution?.amount {
                result = try ledger.updateEntry(entry, expecting: originalOperation,
                                                contributingToGoal: (goalID, goalAmount), now: openedAt)
            } else {
                if goalAmount != nil { result.goalContribution = existingContribution }
                result = try ledger.updateEntry(result, expecting: originalOperation, now: openedAt)
            }
        } else if let goalAmount, let goalID {
            result = try ledger.addIncome(entry, to: goalID, contribution: goalAmount, now: openedAt)
        } else {
            try ledger.add(entry)
        }
        if rememberAllocations && kind == .income && distributes { ledger.allocations = entry.allocations }
        return result
    }

    private func save(_ evaluation: Evaluation) {
        guard evaluation.message == nil, let draft = evaluation.draft else { return }
        #if os(iOS)
        do {
            try store.commitChanges { try applyEdit(draft, goalAmount: evaluation.goalAmount, to: &$0) }
            dismiss()
        } catch {
            savingError = error.localizedDescription
        }
        #else
        if store.commit({ try applyEdit(draft, goalAmount: evaluation.goalAmount, to: &$0) }) {
            dismiss()
        } else {
            savingError = store.errorMessage
        }
        #endif
    }

    private var distributionToggle: Binding<Bool> {
        Binding(get: { distributes }, set: { enabled in
            #if os(iOS)
            let animation: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.16)
            #else
            let animation: Animation? = .easeInOut(duration: 0.16)
            #endif
            withAnimation(animation) {
                distributes = enabled
                if enabled && allocationRows.isEmpty {
                    let all = Set(store.book.activeAccounts.map(\.id))
                    allocationRows = store.book.allocations.filter { all.contains($0.accountID) }.map(AllocationRow.init)
                }
            }
        })
    }

    private func kindTint(_ value: EntryKind) -> Color {
        switch value {
        case .expense: Palette.negative
        case .income: Palette.positive
        default: Palette.accent
        }
    }

    private static func decimal(_ input: String, maxFraction: Int) -> Decimal? {
        let normalized = input.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        let pattern = #"^(?:[0-9]+(?:\.[0-9]{0,"# + String(maxFraction) + #"})?|\.[0-9]{1,"# + String(maxFraction) + #"})$"#
        guard normalized.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func amountInput(_ amount: Money) -> String {
        (Decimal(amount) / 100).formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "ru_RU")))
    }
}
