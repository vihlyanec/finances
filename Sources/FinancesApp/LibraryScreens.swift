import FinanceCore
import SwiftUI

struct LibraryScreen: View {
    let page: FinancePage
    @ObservedObject var store: AppStore
    var openEditor: (EditorRoute) -> Void

    @State private var activeSheet: LibrarySheet?
    @State private var search = ""
    @State private var selectedAccount: UUID?
    @State private var filter = OperationFilter.all
    @State private var expandedEntries: Set<UUID> = []
    @State private var month = Date.now
    @State private var isReorderingAccounts = false
    @State private var accountRemoval: (account: Account, mode: AccountRemoval)?
    @State private var debtRemoval: (debt: Debt, entries: [Entry])?

    var body: some View {
        Group {
            switch page {
            case .operations: operations
            case .plan: plan
            case .accounts: accounts
            case .goals: goals
            case .debts: debts
            case .categories: categories
            default: EmptyView()
            }
        }
        .sheet(item: $activeSheet) { sheet in
            LibraryForm(sheet: sheet, store: store)
        }
    }

    private var book: Ledger { store.book }
    private var ledgerToday: Date { store.today }

    // MARK: Operations

    private var operations: some View {
        let groups = Dictionary(grouping: visibleEntries) { Calendar.current.startOfDay(for: $0.date) }
        let skipped = visibleSkippedPlans
        return VStack(alignment: .leading, spacing: 10) {
            FinanceLayout.rowOnDesktop(spacing: 8, alignment: .center) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                    TextField("Поиск по операциям", text: $search)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Поиск по операциям")
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Очистить поиск")
                    }
                }
                .compactFinanceField()
                .frame(maxWidth: FinanceLayout.isPhone ? .infinity : 250)

                FinanceSelect(
                    selection: $selectedAccount,
                    choices: [FinanceOption(nil as UUID?, title: "Все счета")] + book.accounts.map {
                        FinanceOption(Optional($0.id), title: $0.name, icon: $0.icon, tint: Palette.color($0.color))
                    },
                    placeholder: "Все счета",
                    label: "Счёт"
                )
                .frame(width: FinanceLayout.isPhone ? nil : 174)
                if !FinanceLayout.isPhone { Spacer(minLength: 0) }
                if let selectedAccount, book.activeAccounts.contains(where: { $0.id == selectedAccount }) {
                    LibraryAction("Операция по счёту", symbol: "plus") {
                        openEditor(.new(kind: .expense, accountID: selectedAccount))
                    }
                }
            }

            FinanceSegments(
                selection: $filter,
                choices: OperationFilter.allCases.map { FinanceOption($0, title: $0.title) },
                label: "Вид операции"
            )
            .fixedSize(horizontal: !FinanceLayout.isPhone, vertical: false)

            if !skipped.isEmpty { skippedPlans(skipped) }

            if groups.isEmpty {
                LibraryTable {
                    if book.entries.isEmpty {
                        EmptyNotice("Пока нет операций", detail: "Добавьте доход, расход, перевод или долг.", symbol: "arrow.left.arrow.right")
                    } else {
                        EmptyNotice("Операции не найдены", detail: "Измените запрос или выберите другой счёт.", symbol: "magnifyingglass")
                    }
                }
            } else {
                LibraryTable {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !FinanceLayout.isPhone { operationHeadline }
                        ForEach(groups.keys.sorted(by: >), id: \.self) { date in
                            operationDay(date)
                            ForEach(groups[date, default: []]) { entry in
                                operationRow(entry)
                            }
                        }
                    }
                }
            }
        }
    }

    private var visibleEntries: [Entry] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return book.entries.filter { entry in
            let matchesAccount = selectedAccount.map { account in
                entry.accountID == account || entry.postings.contains { $0.accountID == account }
            } ?? true
            let names = [entry.title, entry.note, accountName(entry.accountID), accountName(entry.destinationID), categoryName(entry.categoryID)]
            let matchesSearch = term.isEmpty || names.contains { $0.localizedCaseInsensitiveContains(term) }
            return matchesAccount && matchesSearch && filter.includes(entry.kind)
        }
        .sorted { $0.date > $1.date }
    }

    private var visibleSkippedPlans: [PlanOccurrence] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return book.skippedPlanOccurrences().filter { occurrence in
            let plan = occurrence.plan
            let matchesAccount = selectedAccount.map { account in
                plan.accountID == account || plan.allocations.contains { $0.accountID == account }
            } ?? true
            let names = [plan.title, plan.note, accountName(plan.accountID), categoryName(plan.categoryID)]
            let matchesSearch = term.isEmpty || names.contains { $0.localizedCaseInsensitiveContains(term) }
            return matchesAccount && matchesSearch && filter.includes(plan.kind.entryKind)
        }
    }

    private func skippedPlans(_ occurrences: [PlanOccurrence]) -> some View {
        LibraryTable {
            DisclosureGroup("Пропущенные планы") {
                LazyVStack(spacing: 0) {
                    ForEach(occurrences) { occurrence in
                        let plan = occurrence.plan
                        let date = libraryDate(occurrence.date, format: "d MMM yyyy")
                        HStack(spacing: 10) {
                            Button { openEditor(.editPlan(occurrence)) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(plan.title).fontWeight(.semibold).foregroundStyle(Palette.text)
                                    Text("\(date) · \(accountName(plan.accountID))").foregroundStyle(Palette.muted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(minHeight: 34)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(LibraryRowButtonStyle())
                            .accessibilityHint(plan.recurrence == nil ? "Изменить план" : "Изменить правило повторения")

                            LibraryAction("Восстановить", symbol: "arrow.uturn.backward") {
                                store.commit { try $0.setPlanOccurrenceSkipped(occurrence, skipped: false) }
                            }
                            .accessibilityHint("Для «\(plan.title)» на \(date)")
                        }
                        if occurrence.id != occurrences.last?.id { libraryDivider }
                    }
                }
                .font(.system(size: 11))
                .padding(.top, 5)
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var operationHeadline: some View {
        HStack(spacing: 10) {
            Text("Операция").frame(maxWidth: .infinity, alignment: .leading)
            Text("Счёт").frame(width: 168, alignment: .leading)
            Text("Сумма").frame(width: 125, alignment: .trailing)
            Color.clear.frame(width: 86, height: 1)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Palette.muted)
        .padding(.leading, 50)
        .padding(.trailing, 12)
        .frame(height: 27)
    }

    private func operationDay(_ date: Date) -> some View {
        let currentYear = Calendar.current.isDate(date, equalTo: ledgerToday, toGranularity: .year)
        return Text(libraryDate(date, format: currentYear ? "EEEE, d MMMM" : "EEEE, d MMMM yyyy").capitalizedFirstLetter)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, minHeight: 23, alignment: .leading)
            .padding(.horizontal, 12)
            .background(Palette.raised)
            .accessibilityAddTraits(.isHeader)
    }

    private func operationRow(_ entry: Entry) -> some View {
        let isDistributed = !entry.allocations.isEmpty || entry.goalContribution != nil
        let expandable = isDistributed || !entry.note.isEmpty
        let expanded = expandedEntries.contains(entry.id)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { openEditor(.editOperation(entry)) } label: {
                    HStack(spacing: 10) {
                        operationColumns(entry)
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: FinanceLayout.isPhone ? 44 : 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(LibraryRowButtonStyle())
                .accessibilityHint("Изменить операцию")
                .help("Изменить операцию")

                if expandable {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            if expanded { expandedEntries.remove(entry.id) } else { expandedEntries.insert(entry.id) }
                        }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                            .frame(width: FinanceLayout.isPhone ? 30 : 22, height: FinanceLayout.isPhone ? 40 : 24)
                    }
                    .buttonStyle(LibraryRowButtonStyle())
                    .help(isDistributed ? "Распределение по счетам" : "Показать заметку")
                    .accessibilityLabel(isDistributed ? "Распределение по счетам" : "Показать заметку")
                } else if !FinanceLayout.isPhone {
                    Color.clear.frame(width: 22, height: 1)
                        .accessibilityHidden(true)
                }

                OperationDeletionButton(entry: entry, store: store, onDelete: { expandedEntries.remove(entry.id) }) {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.muted)
                        .frame(width: FinanceLayout.isPhone ? 44 : 22, height: FinanceLayout.isPhone ? 44 : 26)
                }
                .buttonStyle(LibraryRowButtonStyle())
                .accessibilityLabel("Удалить операцию «\(entry.title)»")
                .help("Удалить операцию")
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 34)

            if expanded { operationDetails(entry) }
            libraryDivider
        }
    }

    private func operationColumns(_ entry: Entry) -> some View {
        let category = book.categories.first { $0.id == entry.categoryID }
        let tint = category.map { Palette.color($0.color) } ?? entry.kind.libraryTint
        return HStack(spacing: 10) {
            Glyph(category?.icon ?? entry.kind.librarySymbol, tint: tint, size: 28)
            if FinanceLayout.isPhone {
                VStack(alignment: .leading, spacing: 3) {
                    if entry.kind == .transfer {
                        Text("\(accountName(entry.accountID)) → \(accountName(entry.destinationID))")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(2)
                    } else {
                        Text(entry.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(2)
                        Text([accountName(entry.accountID), category?.name].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if entry.kind == .transfer {
                Text("\(accountName(entry.accountID)) → \(accountName(entry.destinationID))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.text)
                    if let category, category.name != entry.title {
                        Text(category.name)
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(accountName(entry.accountID))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .frame(width: 168, alignment: .leading)
            }
            Text(entryAmount(entry))
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(entry.kind.libraryTint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: FinanceLayout.isPhone ? nil : 125, alignment: .trailing)
        }
        .frame(minHeight: FinanceLayout.isPhone ? 48 : 32)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func operationDetails(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if !entry.note.isEmpty {
                Text(entry.note)
                    .foregroundStyle(Palette.muted)
                    .textSelection(.enabled)
            }
            if let contribution = entry.goalContribution,
               let goal = book.goals.first(where: { $0.id == contribution.goalID }) {
                Label("На цель «\(goal.name)»", systemImage: "target")
                    .foregroundStyle(Palette.accent)
            }
            if !entry.allocations.isEmpty || entry.goalContribution != nil {
                ForEach(entry.postings) { posting in
                    HStack {
                        Text(accountName(posting.accountID))
                        Spacer()
                        Text(signedRub(posting.amount)).monospacedDigit()
                    }
                }
            }
        }
        .font(.system(size: 11))
        .padding(.vertical, 6)
        .padding(.leading, 50)
        .padding(.trailing, 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised.opacity(0.65))
    }

    private func entryAmount(_ entry: Entry) -> String {
        if entry.kind == .transfer { return rub(entry.amount) }
        if entry.kind == .adjustment { return signedRub(entry.amount) }
        return signedRub(entry.kind == .expense || entry.kind == .debtOut ? -entry.amount : entry.amount)
    }

    // MARK: Plan versus actual

    private var plan: some View {
        let calendar = Calendar.current
        let monthInterval = calendar.dateInterval(of: .month, for: month)
        let occurrences = monthInterval.map {
            book.plannedOccurrences(from: $0.start, through: $0.end.addingTimeInterval(-1), calendar: calendar)
        } ?? []
        let totals = monthTotals(occurrences: occurrences, calendar: calendar)
        let pending = book.pendingPlanOccurrences(occurrences, calendar: calendar)
        let facts = book.actualsByOccurrence(through: ledgerToday, calendar: calendar)
        let actualNet = totals.actualIncome - totals.actualExpense
        return VStack(alignment: .leading, spacing: 16) {
            monthStepper
            LibraryTable {
                FinanceLayout.rowOnDesktop(spacing: 0) {
                    planSummary("Доходы", plan: totals.plannedIncome, fact: totals.actualIncome, tint: Palette.positive)
                    if !FinanceLayout.isPhone { metricDivider }
                    planSummary("Расходы", plan: totals.plannedExpense, fact: totals.actualExpense, tint: Palette.negative)
                    if !FinanceLayout.isPhone { metricDivider }
                    planSummary(
                        "Чистый поток",
                        plan: totals.plannedIncome - totals.plannedExpense,
                        fact: actualNet,
                        tint: actualNet < 0 ? Palette.negative : Palette.positive
                    )
                }
            }

            planGroup("Доходы", kind: .income, occurrences: pending, facts: facts)
            planGroup("Расходы", kind: .expense, occurrences: pending, facts: facts)
        }
    }

    private func planSummary(_ title: String, plan: Money, fact: Money, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            HStack(spacing: 5) {
                Text("План").foregroundStyle(Palette.muted)
                Text(rub(plan)).fontWeight(.medium)
                Spacer(minLength: 4)
                Text("Факт").foregroundStyle(Palette.muted)
                Text(rub(fact)).fontWeight(.semibold).foregroundStyle(tint)
            }
            .font(.system(size: 11))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func planGroup(
        _ title: String,
        kind: CategoryKind,
        occurrences: [PlanOccurrence],
        facts: [PlanOccurrence.ID: Money]
    ) -> some View {
        let items = occurrences.filter { $0.plan.kind == kind }
        let isIncome = kind == .income
        let tint = isIncome ? Palette.positive : Palette.negative
        return LibraryTable {
            VStack(spacing: 0) {
                HStack {
                    Label(title, systemImage: isIncome ? "arrow.down.left" : "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    LibraryAction(isIncome ? "Добавить доход" : "Добавить расход", symbol: "plus", tint: tint) {
                        openEditor(.new(kind: isIncome ? .income : .expense, planned: true, date: selectedPlanningDate))
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(tint.opacity(0.07))

                if items.isEmpty {
                    Text("В этом месяце нет открытых планов")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                } else {
                    if !FinanceLayout.isPhone { planHeadline }
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            planRow(item, actual: facts[item.id, default: 0], tint: tint)
                            if item.id != items.last?.id {
                                libraryDivider.padding(.trailing, 14)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 9)
        }
    }

    private var planHeadline: some View {
        planLine {
            planColumns {
                Text("Название").padding(.leading, 38)
            } date: {
                Text("Дата")
            } status: {
                Text("Статус")
            } planned: {
                Text("План")
            } actual: {
                Text("Факт")
            }
        } action: {
            Color.clear.frame(height: 1).accessibilityHidden(true)
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(Palette.muted)
        .frame(height: 26)
    }

    private func planLine<Fields: View, Action: View>(
        @ViewBuilder fields: () -> Fields,
        @ViewBuilder action: () -> Action
    ) -> some View {
        FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 6 : 14, alignment: .center) {
            fields()
            action()
                .frame(width: FinanceLayout.isPhone ? nil : 178, alignment: .trailing)
                .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, FinanceLayout.isPhone ? 6 : 0)
    }

    @ViewBuilder
    private func planColumns<Name: View, DateCell: View, Status: View, Planned: View, Actual: View>(
        @ViewBuilder name: () -> Name,
        @ViewBuilder date: () -> DateCell,
        @ViewBuilder status: () -> Status,
        @ViewBuilder planned: () -> Planned,
        @ViewBuilder actual: () -> Actual
    ) -> some View {
        if FinanceLayout.isPhone {
            VStack(alignment: .leading, spacing: 6) {
                name().frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    date()
                    status()
                    Spacer(minLength: 2)
                    Text("План").foregroundStyle(Palette.muted)
                    planned()
                    Text("Факт").foregroundStyle(Palette.muted)
                    actual()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            }
        } else {
            HStack(spacing: 10) {
                name().frame(maxWidth: .infinity, alignment: .leading)
                date().frame(width: 66, alignment: .leading)
                status().frame(width: 82, alignment: .leading)
                planned().frame(width: 108, alignment: .trailing)
                actual().frame(width: 108, alignment: .trailing)
            }
        }
    }

    private var monthStepper: some View {
        HStack(spacing: 14) {
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left").frame(width: 26, height: 29) }
                .buttonStyle(LibraryRowButtonStyle())
                .accessibilityLabel("Предыдущий месяц")
            Text(libraryDate(month, format: "LLLL yyyy").capitalizedFirstLetter)
                .font(.system(size: 13, weight: .semibold))
                .frame(minWidth: 110)
                .accessibilityAddTraits(.isHeader)
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right").frame(width: 26, height: 29) }
                .buttonStyle(LibraryRowButtonStyle())
                .accessibilityLabel("Следующий месяц")
        }
        .foregroundStyle(Palette.text)
        .padding(4)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
    }

    private func shiftMonth(_ direction: Int) {
        if let revised = Calendar.current.date(byAdding: .month, value: direction, to: month) {
            withAnimation(.easeInOut(duration: 0.18)) { month = revised }
        }
    }

    private var selectedPlanningDate: Date {
        let calendar = Calendar.current
        if calendar.isDate(month, equalTo: ledgerToday, toGranularity: .month) { return ledgerToday }
        return calendar.dateInterval(of: .month, for: month)?.start ?? month
    }

    private func monthTotals(
        occurrences: [PlanOccurrence],
        calendar: Calendar
    ) -> (plannedIncome: Money, plannedExpense: Money, actualIncome: Money, actualExpense: Money) {
        let today = calendar.startOfDay(for: ledgerToday)
        let entries = book.entries.filter {
            calendar.startOfDay(for: $0.date) <= today
                && calendar.isDate($0.date, equalTo: month, toGranularity: .month)
        }
        let scheduled = occurrences.filter { $0.isScheduled && !$0.isSkipped }
        let income = scheduled.filter { $0.plan.kind == .income }.reduce(0) { $0 + $1.plan.amount }
        let expense = scheduled.filter { $0.plan.kind == .expense }.reduce(0) { $0 + $1.plan.amount }
        let actualIncome = entries.filter { $0.kind == .income || $0.kind == .interest }.reduce(0) { $0 + $1.amount }
        let actualExpense = entries.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amount }
        return (income, expense, actualIncome, actualExpense)
    }

    private func planRow(_ occurrence: PlanOccurrence, actual: Money, tint: Color) -> some View {
        let item = occurrence.plan
        let repeats = item.recurrence != nil
        let overdue = occurrence.date < Calendar.current.startOfDay(for: ledgerToday)
        let status: (title: String, tint: Color)
        if overdue { status = ("Просрочено", Palette.negative) }
        else if actual > 0 { status = ("Частично", Palette.amber) }
        else { status = ("Ожидается", Palette.muted) }
        let category = book.categories.first { $0.id == item.categoryID }
        let glyphTint = category.map { Palette.color($0.color) } ?? tint

        return planLine {
            Button { openEditor(.editPlan(occurrence)) } label: {
                planColumns {
                    HStack(spacing: 10) {
                        Glyph(category?.icon ?? (item.kind == .income ? "arrow.down.left" : "arrow.up.right"), tint: glyphTint, size: 28)
                        Text(item.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        if let recurrence = item.recurrence {
                            Image(systemName: "repeat")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Palette.accent)
                                .help(recurrence.title)
                                .accessibilityLabel("Повторяется \(recurrence.title.lowercased())")
                        }
                    }
                } date: {
                    Text(shortDate(occurrence.date))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                } status: {
                    Text(status.title)
                        .foregroundStyle(status.tint)
                        .lineLimit(1)
                } planned: {
                    planAmount(item.amount, tint: Palette.text)
                } actual: {
                    planAmount(actual, tint: actual == 0 ? Palette.muted : tint)
                }
                .font(.system(size: 11))
                .frame(minHeight: 32)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(LibraryRowButtonStyle())
            .accessibilityHint(repeats ? "Изменить правило повторения" : "Изменить план")
        } action: {
            planRowActions(occurrence, tint: tint)
        }
        .frame(minHeight: 34)
    }

    private func planRowActions(_ occurrence: PlanOccurrence, tint: Color) -> some View {
        let item = occurrence.plan
        let date = shortDate(occurrence.date)
        let actionHint = "Для «\(item.title)» на \(date)"
        return HStack(spacing: 5) {
            Button { openEditor(.fulfillOccurrence(occurrence)) } label: {
                Label("Записать факт", systemImage: "checkmark")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .buttonStyle(LibraryCompactButtonStyle(tint: tint))
            .accessibilityHint(actionHint)

            Button {
                store.commit { try $0.setPlanOccurrenceSkipped(occurrence, skipped: true) }
            } label: {
                Image(systemName: "forward.end")
                    .frame(width: 11)
            }
            .buttonStyle(LibraryCompactButtonStyle(tint: Palette.muted))
            .help("Пропустить")
            .accessibilityLabel("Пропустить")
            .accessibilityHint(actionHint)

            PlanDeletionButton(occurrence: occurrence, store: store) {
                Image(systemName: "trash")
                    .frame(width: FinanceLayout.isPhone ? 28 : 11,
                           height: FinanceLayout.isPhone ? 44 : nil)
            }
            .buttonStyle(LibraryCompactButtonStyle(tint: Palette.negative))
            .help("Удалить план")
            .accessibilityLabel("Удалить план")
            .accessibilityHint(actionHint)
        }
    }

    private func planAmount(_ value: Money, tint: Color) -> some View {
        Text(rub(value))
            .fontWeight(.semibold)
            .foregroundStyle(tint)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Accounts

    private var accounts: some View {
        let visible = book.activeAccounts
        let archived = book.accounts.filter(\.isArchived)
        let balances = book.balances()
        let available = book.availableBalance(in: balances)
        let totals = book.accounts.reduce(into: (all: Int128.zero, reserved: Int128.zero)) { totals, account in
            let balance = Int128(balances[account.id, default: 0])
            totals.all += balance
            if !account.countsTowardFreeBalance {
                totals.reserved += max(0, balance)
            }
        }
        return VStack(alignment: .leading, spacing: 10) {
            FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 8 : 0, alignment: .center) {
                HStack(spacing: 0) {
                    accountTotal("Свободно", amount: available, tint: Palette.accent)
                    metricDivider
                    accountTotal("Вне лимита", amount: Money(clamping: totals.reserved), tint: Palette.muted)
                    metricDivider
                    accountTotal("Всего", amount: Money(clamping: totals.all), tint: Palette.text)
                    if FinanceLayout.isPhone { Spacer(minLength: 0) }
                }
                if !FinanceLayout.isPhone { Spacer(minLength: 8) }
                HStack(spacing: 8) {
                    if isReorderingAccounts || visible.count > 1 {
                        LibraryAction(isReorderingAccounts ? "Готово" : "Порядок счетов",
                                      symbol: isReorderingAccounts ? "checkmark" : "arrow.up.arrow.down") {
                            isReorderingAccounts.toggle()
                        }
                    }
                    LibraryAction("Новый счёт", symbol: "plus", primary: true) { activeSheet = .account(nil) }
                }
                .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil, alignment: .trailing)
            }
            .padding(.bottom, 2)

            LibraryTable {
                if visible.isEmpty {
                    EmptyNotice("Нет счетов", detail: "Создайте первый счёт, чтобы записывать операции.", symbol: "wallet.bifold")
                } else {
                    VStack(spacing: 0) {
                        if !FinanceLayout.isPhone { accountHeadline }
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, account in
                            accountRow(account, at: index, count: visible.count)
                            if index < visible.count - 1 { libraryDivider }
                        }
                    }
                }
            }

            if !archived.isEmpty { archivedAccounts(archived) }
        }
        .alert(accountRemoval?.mode == .archive ? "Переместить счёт в архив?" : "Удалить счёт?", isPresented: Binding(
            get: { accountRemoval != nil }, set: { if !$0 { accountRemoval = nil } }
        ), presenting: accountRemoval) { removal in
            Button(removal.mode == .archive ? "В архив" : "Удалить счёт", role: .destructive) {
                store.commit { try $0.removeAccount(removal.account.id, as: removal.mode, on: ledgerToday) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { removal in
            if removal.mode == .archive {
                Text("«\(removal.account.name)» исчезнет из активных счетов. История операций сохранится. Счёт можно вернуть из архива.")
            } else {
                Text("Счёт «\(removal.account.name)» и его остаток будут убраны из учёта.")
            }
        }
    }

    private func archivedAccounts(_ accounts: [Account]) -> some View {
        LibraryTable {
            DisclosureGroup("Архив счетов") {
                ForEach(accounts) { account in
                    HStack(spacing: 10) {
                        Glyph(account.icon, tint: Palette.color(account.color), size: 28)
                        Text(account.name)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(rub(book.balance(for: account.id)))
                            .monospacedDigit()
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                        LibraryAction("Вернуть", symbol: "arrow.uturn.backward") {
                            store.commit { try $0.restoreAccount(account.id) }
                        }
                        .accessibilityLabel("Вернуть счёт «\(account.name)»")
                    }
                    .frame(minHeight: 34)
                    if account.id != accounts.last?.id { libraryDivider }
                }
                .padding(.top, 5)
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func accountTotal(_ title: String, amount: Money, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Palette.muted)
            Text(rub(amount))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }

    private var accountHeadline: some View {
        HStack(spacing: 10) {
            Text("Счёт").frame(maxWidth: .infinity, alignment: .leading)
            Text("Назначение").frame(width: 105, alignment: .leading)
            Text("Процент").frame(width: 108, alignment: .leading)
            Text("Остаток").frame(width: 125, alignment: .trailing)
            Color.clear.frame(width: 97, height: 1)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Palette.muted)
        .padding(.leading, 50)
        .padding(.trailing, 12)
        .frame(height: 27)
        .background(Palette.raised)
    }

    private func accountRow(_ account: Account, at index: Int, count: Int) -> some View {
        let tint = Palette.color(account.color)
        return FinanceLayout.rowOnDesktop(spacing: 10, alignment: .center) {
            HStack(spacing: 10) {
                Button { activeSheet = .account(account) } label: {
                    HStack(spacing: 10) {
                        Glyph(account.icon, tint: tint, size: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Palette.text)
                                .lineLimit(FinanceLayout.isPhone ? 2 : 1)
                            if FinanceLayout.isPhone {
                                HStack(spacing: 6) {
                                    Text(account.isSpendable ? "Для трат" : "Копилка")
                                        .foregroundStyle(Palette.muted)
                                    if account.annualRate > 0 { accountRate(account) }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(LibraryRowButtonStyle())
                .accessibilityHint("Изменить счёт")

                if !FinanceLayout.isPhone {
                    Text(account.isSpendable ? "Для трат" : "Копилка")
                        .foregroundStyle(Palette.muted)
                        .frame(width: 105, alignment: .leading)
                    accountRate(account)
                        .frame(width: 108, alignment: .leading)
                }
                Text(rub(book.balance(for: account.id)))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: FinanceLayout.isPhone ? nil : 125, alignment: .trailing)
            }
            Group {
                if isReorderingAccounts {
                    HStack(spacing: 4) {
                        accountMoveButton(account, up: true, isDisabled: index == 0)
                        accountMoveButton(account, up: false, isDisabled: index == count - 1)
                    }
                } else {
                    accountActions(account)
                }
            }
            .frame(width: FinanceLayout.isPhone ? nil : 97, alignment: .trailing)
            .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil, alignment: .trailing)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .padding(.vertical, FinanceLayout.isPhone ? 6 : 0)
        .frame(minHeight: 36)
    }

    private func accountMoveButton(_ account: Account, up: Bool, isDisabled: Bool) -> some View {
        let title = up ? "Переместить выше" : "Переместить ниже"
        let size: CGFloat = FinanceLayout.isPhone ? 44 : 28
        return Button {
            store.commit { $0.moveAccount(account.id, up: up) }
        } label: {
            Image(systemName: up ? "arrow.up" : "arrow.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isDisabled ? Palette.muted.opacity(0.45) : Palette.accent)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(LibraryRowButtonStyle())
        .disabled(isDisabled)
        .help(title)
        .accessibilityLabel("\(title) · \(account.name)")
    }

    private func accountActions(_ account: Account) -> some View {
        HStack(spacing: 4) {
            Button("Сверить") { activeSheet = .reconcile(account) }
                .buttonStyle(LibraryCompactButtonStyle())
            Menu {
                Button("Изменить счёт", systemImage: "pencil") { activeSheet = .account(account) }
                Button("Добавить расход", systemImage: "arrow.up.right") { openEditor(.new(kind: .expense, accountID: account.id)) }
                Button("Добавить доход", systemImage: "arrow.down.left") { openEditor(.new(kind: .income, accountID: account.id)) }
                Button("Перевести между счетами", systemImage: "arrow.left.arrow.right") { openEditor(.new(kind: .transfer, accountID: account.id)) }
                Divider()
                Button("Удалить счёт", systemImage: "trash", role: .destructive) { requestAccountRemoval(account) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .frame(width: FinanceLayout.isPhone ? 34 : nil, height: FinanceLayout.isPhone ? 36 : nil)
                    .contentShape(.rect)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Действия со счётом")
            .accessibilityLabel("Действия со счётом \(account.name)")
        }
    }

    private func requestAccountRemoval(_ account: Account) {
        do {
            accountRemoval = (account, try book.accountRemoval(for: account.id, on: ledgerToday))
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }

    private func accountRate(_ account: Account) -> some View {
        Group {
            if account.annualRate > 0 {
                Text("\(percentText(account.annualRate))% годовых")
                    .foregroundStyle(account.accruesDaily ? Palette.accent : Palette.muted)
                    .help(account.accruesDaily ? "Начисляется ежедневно" : "Начисление выключено")
            } else {
                Text("—")
                    .foregroundStyle(Palette.muted)
            }
        }
        .lineLimit(1)
    }

    // MARK: Goals

    private var goals: some View {
        VStack(alignment: .leading, spacing: 10) {
            LibraryAction("Новая цель", symbol: "plus", primary: true) { activeSheet = .goal(nil) }
                .frame(maxWidth: .infinity, alignment: .trailing)

            LibraryTable {
                if book.goals.isEmpty {
                    EmptyNotice("Пока нет целей", detail: "Укажите, на что копите и сколько нужно собрать.", symbol: "target")
                } else {
                    VStack(spacing: 0) {
                        ForEach(book.goals) { goal in
                            goalRow(goal)
                            if goal.id != book.goals.last?.id { libraryDivider }
                        }
                    }
                }
            }
        }
    }

    private func goalRow(_ goal: Goal) -> some View {
        let current = book.goalProgress(goal)
        let progress = goal.target > 0 ? min(1, max(0, Double(current) / Double(goal.target))) : 0
        let tint = Palette.color(goal.color)
        let edit = Button { activeSheet = .goal(goal) } label: {
            if FinanceLayout.isPhone {
                HStack(spacing: 10) {
                    Glyph(goal.icon, tint: tint, size: 32)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(goal.name).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                            Spacer(minLength: 4)
                            if let date = goal.date {
                                Text("К \(shortDate(date))").foregroundStyle(Palette.muted)
                            }
                        }
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .tint(tint)
                            .accessibilityLabel("Прогресс накопления")
                        Text(rub(current) + " из " + rub(goal.target))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Image(systemName: "pencil")
                        .foregroundStyle(Palette.muted)
                }
                .font(.system(size: 11))
                .foregroundStyle(Palette.text)
                .padding(12)
                .contentShape(.rect)
            } else {
                HStack(spacing: 10) {
                    Glyph(goal.icon, tint: tint, size: 28)
                    Text(goal.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(goal.date.map { "К \(shortDate($0))" } ?? "")
                        .foregroundStyle(Palette.muted)
                        .frame(width: 78, alignment: .leading)
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(tint)
                        .frame(width: 96)
                        .accessibilityLabel("Прогресс накопления")
                    Text(rub(current) + " из " + rub(goal.target))
                        .foregroundStyle(Palette.text)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 180, alignment: .trailing)
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 22)
                }
                .font(.system(size: 11))
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .contentShape(.rect)
            }
        }
        return FinanceLayout.rowOnDesktop(spacing: 0, alignment: .center) {
            edit.buttonStyle(LibraryRowButtonStyle())
                .accessibilityHint("Изменить цель")
            LibraryAction("Потратить", symbol: "arrow.up.right") { spendFromGoal(goal) }
                .accessibilityLabel("Потратить с цели «\(goal.name)»")
                .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil, alignment: .trailing)
                .padding(.trailing, 12)
                .padding(.bottom, FinanceLayout.isPhone ? 8 : 0)
        }
    }

    private func spendFromGoal(_ goal: Goal) {
        if let account = book.goalSpendingAccount(for: goal) {
            openEditor(.new(kind: .expense, accountID: account.id))
            return
        }
        var accountID: UUID?
        guard store.commit({ accountID = try $0.ensureGoalAccount(goal.id) }), let accountID else { return }
        openEditor(.new(kind: .expense, accountID: accountID))
    }

    // MARK: Debts

    private var debts: some View {
        let incoming = book.debts.filter { $0.direction == .owedToMe }
        let outgoing = book.debts.filter { $0.direction == .iOwe }
        return VStack(alignment: .leading, spacing: 10) {
            LibraryAction("Новый долг", symbol: "plus", primary: true) { activeSheet = .debt(nil) }
                .frame(maxWidth: .infinity, alignment: .trailing)

            if book.debts.isEmpty {
                LibraryTable {
                    EmptyNotice("Пока нет долгов", detail: "Запишите, кто кому должен, и укажите дату возврата.", symbol: "person.2")
                }
            } else {
                if !incoming.isEmpty { debtGroup("Мне должны", items: incoming, tint: Palette.positive) }
                if !outgoing.isEmpty { debtGroup("Я должен", items: outgoing, tint: Palette.negative) }
            }
        }
        .alert("Удалить долг «\(debtRemoval?.debt.name ?? "")»?", isPresented: Binding(
            get: { debtRemoval != nil }, set: { if !$0 { debtRemoval = nil } }
        ), presenting: debtRemoval) { removal in
            Button("Удалить долг", role: .destructive) {
                store.commit { try $0.deleteDebt(removal.debt, expectingEntries: removal.entries) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { removal in
            if !removal.entries.isEmpty {
                Text("Связанные операции будут удалены из истории. Остатки по затронутым счетам пересчитаются.")
            }
        }
    }

    private func debtGroup(_ title: String, items: [Debt], tint: Color) -> some View {
        let sorted = items.sorted { $0.date > $1.date }
        let total = sorted.reduce(0) { $0 + book.remaining(for: $1) }
        return LibraryTable {
            VStack(spacing: 0) {
                HStack {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                    Spacer()
                    Text(rub(total))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(tint.opacity(0.07))
                .accessibilityAddTraits(.isHeader)

                ForEach(sorted) { debt in
                    debtRow(debt, tint: tint)
                    if debt.id != sorted.last?.id { libraryDivider }
                }
            }
        }
    }

    private func debtRow(_ debt: Debt, tint: Color) -> some View {
        let remaining = book.remaining(for: debt)
        return FinanceLayout.rowOnDesktop(spacing: 10, alignment: .center) {
            if FinanceLayout.isPhone {
                debtDetails(debt, remaining: remaining, tint: tint, compact: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    debtDetails(debt, remaining: remaining, tint: tint, compact: false)
                    debtDetails(debt, remaining: remaining, tint: tint, compact: true)
                }
            }
            HStack(spacing: 4) {
                Group {
                    if remaining > 0 {
                        LibraryAction("Возврат", symbol: "arrow.uturn.left") {
                            activeSheet = .debtPayment(debt)
                        }
                    } else {
                        Text("Погашен")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.positive)
                    }
                }
                .frame(width: FinanceLayout.isPhone ? nil : 84, alignment: .trailing)
                deleteDebtButton(debt)
            }
            .frame(maxWidth: FinanceLayout.isPhone ? .infinity : nil, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, FinanceLayout.isPhone ? 6 : 0)
        .frame(minHeight: 35)
    }

    private func debtDetails(_ debt: Debt, remaining: Money, tint: Color, compact: Bool) -> some View {
        let subtitle = debt.dueDate.map { "К \(shortDate($0))" } ?? "Открыт \(shortDate(debt.date))"
        return HStack(spacing: 10) {
            Button { activeSheet = .debt(debt) } label: {
                HStack(spacing: 10) {
                    Glyph("person.fill", tint: tint, size: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(debt.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(compact ? 2 : 1)
                        if compact {
                            Text(subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(LibraryRowButtonStyle())
            .accessibilityHint("Изменить долг")
            if !compact {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .frame(width: 116, alignment: .leading)
            }
            Text(rub(remaining))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: compact ? nil : 125, alignment: .trailing)
                .help(remaining == debt.amount ? "Остаток долга" : "Из \(rub(debt.amount))")
        }
    }

    private func deleteDebtButton(_ debt: Debt) -> some View {
        let size: CGFloat = FinanceLayout.isPhone ? 44 : 28
        return Button(role: .destructive) {
            debtRemoval = (debt, book.entries.filter { $0.debtID == debt.id })
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.muted)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(LibraryRowButtonStyle())
        .help("Удалить долг")
        .accessibilityLabel("Удалить долг «\(debt.name)»")
    }

    // MARK: Categories

    private var categories: some View {
        VStack(alignment: .leading, spacing: 10) {
            LibraryAction("Новая категория", symbol: "plus", primary: true) { activeSheet = .category(nil) }
                .frame(maxWidth: .infinity, alignment: .trailing)

            categoryGroup("Расходы", kind: .expense)
            categoryGroup("Доходы", kind: .income)
        }
    }

    private func categoryGroup(_ title: String, kind: CategoryKind) -> some View {
        let items = book.categories.filter { $0.kind == kind }
        let tint = kind == .income ? Palette.positive : Palette.negative
        return LibraryTable {
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .background(tint.opacity(0.07))
                    .accessibilityAddTraits(.isHeader)
                if items.isEmpty {
                    Text("Пока нет категорий")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                }
                ForEach(items) { category in
                    Button { activeSheet = .category(category) } label: {
                        HStack(spacing: 10) {
                            Glyph(category.icon, tint: Palette.color(category.color), size: 27)
                            Text(category.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "pencil")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Palette.muted)
                                .frame(width: 22)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 33)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(LibraryRowButtonStyle())
                    .accessibilityHint("Изменить категорию")
                    if category.id != items.last?.id { libraryDivider }
                }
            }
        }
    }

    private var metricDivider: some View {
        Rectangle().fill(Palette.line)
            .frame(width: 1, height: 24)
            .accessibilityHidden(true)
    }

    private var libraryDivider: some View {
        Rectangle().fill(Palette.line.opacity(0.8))
            .frame(height: 1)
            .padding(.leading, 50)
            .accessibilityHidden(true)
    }

    private func accountName(_ id: UUID?) -> String {
        book.accounts.first { $0.id == id }?.name ?? "Счёт"
    }

    private func categoryName(_ id: UUID?) -> String {
        book.categories.first { $0.id == id }?.name ?? ""
    }
}

private enum OperationFilter: CaseIterable, Identifiable {
    case all, income, expense, transfer, other
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "Все"
        case .income: "Доходы"
        case .expense: "Расходы"
        case .transfer: "Переводы"
        case .other: "Долги и сверки"
        }
    }
    func includes(_ entry: EntryKind) -> Bool {
        switch self {
        case .all: true
        case .income: entry == .income || entry == .interest
        case .expense: entry == .expense
        case .transfer: entry == .transfer
        case .other: entry == .adjustment || entry == .debtIn || entry == .debtOut
        }
    }
}

private extension EntryKind {
    var librarySymbol: String {
        switch self {
        case .income: "arrow.down.left"
        case .expense: "arrow.up.right"
        case .transfer: "arrow.left.arrow.right"
        case .adjustment: "checkmark.rectangle"
        case .interest: "percent"
        case .debtIn, .debtOut: "person.2"
        }
    }
    var libraryTint: Color {
        switch self {
        case .income, .interest, .debtIn: Palette.positive
        case .expense, .debtOut: Palette.negative
        case .transfer, .adjustment: Palette.text
        }
    }
}

struct LibraryAction: View {
    let title: String
    let symbol: String
    let primary: Bool
    let tint: Color
    var action: () -> Void

    init(_ title: String, symbol: String, primary: Bool = false, tint: Color = Palette.accent, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.primary = primary
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .fixedSize()
        }
        .buttonStyle(LibraryCompactButtonStyle(primary: primary, tint: tint))
    }
}

private struct LibraryTable<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Palette.line, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

private struct LibraryCompactButtonStyle: ButtonStyle {
    var primary = false
    var tint = Palette.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(primary ? Palette.onSolidAccent : tint)
            .padding(.horizontal, 8)
            .frame(minHeight: 25)
            .background(primary ? Palette.solidAccent : tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.72 : 1)
            .contentShape(Rectangle())
    }
}

private struct LibraryRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false

        var body: some View {
            configuration.label
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Palette.accent.opacity(highlight))
                        .allowsHitTesting(false)
                }
                .onHover { hovered = $0 }
        }

        private var highlight: Double {
            guard enabled else { return 0 }
            if configuration.isPressed { return 0.095 }
            return hovered ? 0.047 : 0
        }
    }
}

func libraryDate(_ date: Date, format: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ru_RU")
    formatter.dateFormat = format
    return formatter.string(from: date)
}

func percentText(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "ru_RU")))
}

private extension String {
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}
