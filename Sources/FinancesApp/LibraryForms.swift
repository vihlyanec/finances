import FinanceCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

enum LibrarySheet: Identifiable {
    case account(Account?)
    case reconcile(Account)
    case goal(Goal?)
    case debt(Debt?)
    case debtPayment(Debt)
    case category(FinanceCore.Category?)

    var id: String {
        switch self {
        case .account(let value): "account-" + (value?.id.uuidString ?? "new")
        case .reconcile(let value): "reconcile-" + value.id.uuidString
        case .goal(let value): "goal-" + (value?.id.uuidString ?? "new")
        case .debt(let value): "debt-" + (value?.id.uuidString ?? "new")
        case .debtPayment(let value): "payment-" + value.id.uuidString
        case .category(let value): "category-" + (value?.id.uuidString ?? "new")
        }
    }

    fileprivate var heading: String {
        switch self {
        case .account(let value): value == nil ? "Новый счёт" : "Изменить счёт"
        case .reconcile: "Сверка остатка"
        case .goal(let value): value == nil ? "Новая цель" : "Изменить цель"
        case .debt(let value): value == nil ? "Новый долг" : "Изменить долг"
        case .debtPayment: "Возврат долга"
        case .category(let value): value == nil ? "Новая категория" : "Изменить категорию"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .account: "wallet.bifold"
        case .reconcile: "checkmark.rectangle"
        case .goal: "target"
        case .debt: "person.2"
        case .debtPayment: "arrow.uturn.left"
        case .category: "tag"
        }
    }
}

struct LibraryForm: View {
    let sheet: LibrarySheet
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: LibraryDraft
    @State private var originalPrincipal: Entry?
    @State private var error: String?
    @FocusState private var focusName: Bool

    init(sheet: LibrarySheet, store: AppStore) {
        self.sheet = sheet
        self.store = store
        let principal: Entry?
        if case let .debt(debt?) = sheet {
            principal = store.book.debtPrincipal(for: debt)
        } else {
            principal = nil
        }
        _originalPrincipal = State(initialValue: principal)
        _draft = State(initialValue: LibraryDraft(sheet, book: store.book, principal: principal))
    }

    var body: some View {
        #if os(iOS)
        PhoneEditorForm(title: sheet.heading, submitTitle: sheet.isReconciliation ? "Сверить" : "Сохранить",
                        issue: $error, submit: submit) {
            formFields
        }
        .onChange(of: draft.date) { _, newDate in
            if case .debt = sheet, draft.dueDate < Calendar.current.startOfDay(for: newDate) {
                draft.dueDate = newDate
            }
        }
        #else
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Glyph(sheet.symbol, size: 30)
                Text(sheet.heading)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 25, height: 25)
                        .background(Palette.raised, in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Закрыть")
                .accessibilityLabel("Закрыть")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            Divider().overlay(Palette.line)

            ViewThatFits(in: .vertical) {
                formFields
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    formFields
                }
                .frame(maxHeight: 365)
                .defaultScrollAnchor(.top)
            }
            .frame(maxHeight: 365)

            Divider().overlay(Palette.line)
            VStack(alignment: .leading, spacing: 10) {
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.negative)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Spacer()
                    Button("Отмена") { dismiss() }
                        .buttonStyle(FinanceButtonStyle())
                    Button(sheet.isReconciliation ? "Сверить" : "Сохранить") { submit() }
                        .buttonStyle(FinanceButtonStyle(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .financeSheetFrame(width: 468)
        .background(Palette.surface)
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .onAppear {
            focusName = sheet.hasName
        }
        #endif
    }

    private var formFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            switch sheet {
            case .account(let account): accountFields(account)
            case .reconcile(let account): reconcileFields(account)
            case .goal(let goal): goalFields(goal)
            case .debt(let debt): debtFields(debt)
            case .debtPayment(let debt): paymentFields(debt)
            case .category(let category): categoryFields(category)
            }
        }
        #if os(macOS)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        #endif
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func accountFields(_ account: Account?) -> some View {
        let includedInFreeBalance = Binding {
            draft.freeBalanceChoice ?? account?.countsTowardFreeBalanceOverride ?? draft.isSpendable
        } set: { value in
            draft.freeBalanceChoice = value
        }
        return VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 9) {
            nameField("Название", placeholder: "Например, Резерв")
            FinanceSegments(
                selection: $draft.isSpendable,
                choices: [FinanceOption(true, title: "Для трат"), FinanceOption(false, title: "Копилка")],
                label: "Назначение"
            )
            Toggle("Учитывать в свободном остатке", isOn: includedInFreeBalance)
                .editorSwitch()
                .help("Включать положительный остаток в прогноз и расчёт лимита трат.")
            if account == nil {
                amountField("Текущий остаток", value: $draft.amount, allowsNegative: true)
            }
            appearanceField(symbols: ["wallet.bifold", "creditcard", "building.columns", "banknote", "tray.full", "shield", "lock", "suitcase", "gift", "house"])
            FinanceLayout.rowOnDesktop(spacing: 8, alignment: .center) {
                Toggle("Начислять проценты ежедневно", isOn: $draft.accruesDaily)
                    .editorSwitch()
                if !FinanceLayout.isPhone { Spacer() }
                amountField("Ставка, % годовых", value: $draft.rate, currency: "%")
                    .frame(width: FinanceLayout.isPhone ? nil : 132)
            }
        }
    }

    private func reconcileFields(_ account: Account) -> some View {
        let current = store.book.balance(for: account.id)
        return VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 9) {
            balancePanel(account.name, label: "Остаток в приложении", value: rub(current, decimals: true), symbol: account.icon)
            amountField("Фактический остаток", value: $draft.amount, allowsNegative: true)
            notesField
            if let difference = readMoney(draft.amount, allowNegative: true)?.subtractingReportingOverflow(current),
               !difference.overflow {
                let revision = difference.partialValue
                Text(revision == 0 ? "Остатки совпадают." : "В историю добавится корректировка на \(signedRub(revision)).")
                    .font(FinanceLayout.isPhone ? .subheadline.weight(.medium) : .system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.accent)
            }
        }
    }

    private func goalFields(_ goal: Goal?) -> some View {
        let dedicated = store.book.accounts.first { $0.id == goal?.savingsAccountID }
        return VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 9) {
            nameField("Название", placeholder: "Например, Отпуск")
            FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 16 : 12) {
                amountField("Сколько нужно", value: $draft.amount)
                if dedicated == nil && draft.accountID == nil {
                    amountField("Уже накоплено", value: $draft.secondAmount)
                }
            }
            if let dedicated {
                balancePanel(dedicated.name, label: "Счёт цели", value: rub(store.book.balance(for: dedicated.id)),
                             symbol: dedicated.icon)
                if goal?.accountID != nil {
                    accountPicker("Дополнительный счёт", noAccount: "Только счёт цели")
                }
            } else {
                accountPicker("Счёт цели", noAccount: "Создать отдельный счёт")
            }
            if dedicated == nil, let accountID = draft.accountID {
                Text("На привязанном счёте · \(rub(store.book.balance(for: accountID)))")
                    .font(FinanceLayout.isPhone ? .footnote : .system(size: 11)).foregroundStyle(Palette.muted)
            }
            dateToggle("Добавить срок", date: $draft.dueDate)
            appearanceField(symbols: ["target", "airplane", "house", "car", "laptopcomputer", "graduationcap", "heart", "camera", "gift", "figure.hiking"])
        }
    }

    private func debtFields(_ debt: Debt?) -> some View {
        let locked = debt.map { value in store.book.entries.contains { $0.debtID == value.id } } ?? false
        return VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 9) {
            FinanceSegments(
                selection: $draft.direction,
                choices: [FinanceOption(.owedToMe, title: "Дал в долг"), FinanceOption(.iOwe, title: "Взял в долг")],
                label: "Направление"
            )
            .disabled(locked)
            #if os(iOS)
            if locked {
                Text("Направление нельзя изменить, пока есть операции по долгу.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            #endif
            nameField("Кто и за что", placeholder: "Например, Алексей · техника")
            FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 16 : 12) {
                amountField("Первоначальная сумма", value: $draft.amount)
                dateField("Дата займа", value: $draft.date)
            }
            dateToggle("Указать дату возврата", date: $draft.dueDate)
            accountPicker("Счёт для возврата", noAccount: "Без привязки")
            if originalPrincipal == nil {
                Toggle(draft.direction == .owedToMe ? "Списать сумму займа со счёта" : "Зачислить сумму займа на счёт",
                       isOn: principalRecording)
                    .editorSwitch()
            }
            if draft.recordPrincipal {
                accountPicker(draft.direction == .owedToMe ? "Счёт списания займа" : "Счёт зачисления займа",
                              noAccount: "Выберите счёт", selection: $draft.principalAccountID)
            }
            if draft.accountID != nil && draft.hasDueDate {
                Text("Остаток долга появится в прогнозе к указанной дате.")
                    .font(FinanceLayout.isPhone ? .footnote : .system(size: 11)).foregroundStyle(Palette.muted)
            }
            notesField
        }
    }

    private var principalRecording: Binding<Bool> {
        Binding(get: { draft.recordPrincipal }, set: { recordsPrincipal in
            draft.recordPrincipal = recordsPrincipal
            if recordsPrincipal, draft.principalAccountID == nil {
                let accounts = store.book.activeAccounts
                draft.principalAccountID = accounts.first { $0.id == draft.accountID }?.id
                    ?? accounts.first(where: \.isSpendable)?.id
                    ?? accounts.first?.id
            }
        })
    }

    private func paymentFields(_ debt: Debt) -> some View {
        let remaining = store.book.remaining(for: debt)
        return VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 9) {
            balancePanel(debt.name, label: "Осталось вернуть", value: rub(remaining), symbol: "person.2")
            FinanceLayout.rowOnDesktop(spacing: FinanceLayout.isPhone ? 16 : 12) {
                amountField("Сумма возврата", value: $draft.amount)
                dateField("Дата операции", value: $draft.date)
            }
            accountPicker(debt.direction == .owedToMe ? "Зачислить на счёт" : "Списать со счёта", noAccount: "Выберите счёт")
            notesField
            if let amount = readMoney(draft.amount), amount > 0 && amount <= remaining {
                Text("После возврата останется \(rub(remaining - amount)).")
                    .font(FinanceLayout.isPhone ? .subheadline.weight(.medium) : .system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.accent)
            }
        }
    }

    private func categoryFields(_ category: FinanceCore.Category?) -> some View {
        let used = category.map { value in
            store.book.entries.contains { $0.categoryID == value.id } || store.book.plans.contains { $0.categoryID == value.id }
        } ?? false
        return VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 9) {
            FinanceSegments(
                selection: $draft.kind,
                choices: [FinanceOption(.expense, title: "Расходы"), FinanceOption(.income, title: "Доходы")],
                label: "Вид операции"
            )
            .disabled(used)
            #if os(iOS)
            if used {
                Text("Вид категории нельзя изменить, пока она используется в операциях или планах.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            #endif
            nameField("Название", placeholder: "Например, Транспорт")
            colorChoices
            categoryEmojiPicker
        }
    }

    private func nameField(_ title: String, placeholder: String) -> some View {
        fieldWrap(title) {
            #if os(iOS)
            PhoneEditorInput(label: title, placeholder: placeholder, text: $draft.name)
            #else
            TextField(placeholder, text: $draft.name)
                .textFieldStyle(.plain)
                .compactFinanceField()
                .focused($focusName)
                .accessibilityLabel(title)
            #endif
        }
    }

    private func amountField(_ title: String, value: Binding<String>, currency: String = "₽",
                             allowsNegative: Bool = false) -> some View {
        fieldWrap(title) {
            #if os(iOS)
            PhoneEditorInput(label: title, placeholder: "0", text: value, unit: currency, allowsNegative: allowsNegative)
            #else
            HStack(spacing: 8) {
                TextField("0", text: value)
                    .textFieldStyle(.plain)
                    .monospacedDigit()
                    .accessibilityLabel(title)
                Text(currency).foregroundStyle(Palette.muted)
            }
            .compactFinanceField()
            #endif
        }
    }

    private func dateField(_ title: String, value: Binding<Date>) -> some View {
        fieldWrap(title) {
            FinanceDateField(selection: value, range: dateRange, quickDates: false, label: title)
        }
    }

    private var dateRange: ClosedRange<Date>? {
        #if os(iOS)
        switch sheet {
        case .debtPayment(let debt):
            let start = Calendar.current.startOfDay(for: debt.date)
            let today = Date.now
            return start <= today ? start...today : nil
        case .debt where draft.recordPrincipal:
            return Date.distantPast...Date.now
        default: return nil
        }
        #else
        return nil
        #endif
    }

    private var dueDateRange: ClosedRange<Date>? {
        if FinanceLayout.isPhone, case .debt = sheet {
            return Calendar.current.startOfDay(for: draft.date)...Date.distantFuture
        }
        return nil
    }

    private func dateToggle(_ title: String, date: Binding<Date>) -> some View {
        FinanceLayout.rowOnDesktop(spacing: 10, alignment: .center) {
            Toggle(title, isOn: $draft.hasDueDate)
                .editorSwitch()
            if !FinanceLayout.isPhone { Spacer(minLength: 0) }
            if draft.hasDueDate {
                FinanceDateField(selection: date, range: dueDateRange, quickDates: false, label: title)
                    .frame(width: FinanceLayout.isPhone ? nil : 178)
            }
        }
        .font(FinanceLayout.isPhone ? .body : .system(size: 12))
    }

    private func accountPicker(_ title: String, noAccount: String, selection: Binding<UUID?>? = nil) -> some View {
        let selection = selection ?? $draft.accountID
        return fieldWrap(title) {
            FinanceSelect(
                selection: selection,
                choices: [FinanceOption(nil as UUID?, title: noAccount)] + store.book.selectableAccounts(including: selection.wrappedValue).map {
                    FinanceOption(Optional($0.id), title: $0.name, icon: $0.icon, tint: Palette.color($0.color))
                },
                placeholder: noAccount,
                label: title
            )
        }
    }

    private var notesField: some View {
        fieldWrap("Комментарий") {
            #if os(iOS)
            PhoneEditorInput(label: "Комментарий", placeholder: "Необязательно", text: $draft.note, isNote: true)
            #else
            TextField("Необязательно", text: $draft.note, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...3)
                .compactFinanceField()
                .accessibilityLabel("Комментарий")
            #endif
        }
    }

    private var colorChoices: some View {
        let options: [(name: String, key: String)] = [
            ("Нейтральный", "neutral"), ("Зелёный", "green"), ("Голубой", "ice"), ("Синий", "blue"),
            ("Коралловый", "coral"), ("Янтарный", "orange"),
            ("Красный", "red"), ("Серый", "slate"),
        ]
        let selectedColor = Palette.colorKey(draft.color)
        #if os(iOS)
        return fieldWrap("Цвет") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 8), count: 4), spacing: 8) {
                colorButtons(options, selectedColor: selectedColor)
            }
        }
        #else
        return HStack(spacing: 8) {
            Text("Цвет").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.muted)
            colorButtons(options, selectedColor: selectedColor)
        }
        #endif
    }

    private func colorButtons(_ options: [(name: String, key: String)], selectedColor: String) -> some View {
        ForEach(options, id: \.key) { color in
            Button { draft.color = color.key } label: {
                Circle()
                    .fill(Palette.color(color.key))
                    .overlay {
                        if selectedColor == color.key {
                            Image(systemName: "checkmark")
                                .font(FinanceLayout.isPhone ? .subheadline.weight(.semibold) : .system(size: 8, weight: .bold))
                                .foregroundStyle(Palette.surface)
                        }
                    }
                    .frame(width: FinanceLayout.isPhone ? 32 : 17, height: FinanceLayout.isPhone ? 32 : 17)
                    .padding(2)
                    #if os(iOS)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                    #endif
            }
            .buttonStyle(.plain)
            .help(color.name)
            .accessibilityLabel(color.name)
            .accessibilityAddTraits(selectedColor == color.key ? .isSelected : [])
        }
    }

    private func appearanceField(symbols: [String]) -> some View {
        let tint = Palette.color(draft.color)
        let iconOptions = symbols.contains(draft.icon) ? symbols : [draft.icon] + symbols
        return VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 7) {
            colorChoices
            fieldWrap("Значок") {
                let columns = FinanceLayout.isPhone
                    ? Array(repeating: GridItem(.flexible(minimum: 44), spacing: 8), count: 5)
                    : Array(repeating: GridItem(.fixed(28), spacing: 6), count: 10)
                LazyVGrid(columns: columns, alignment: .leading, spacing: FinanceLayout.isPhone ? 8 : 6) {
                    ForEach(iconOptions, id: \.self) { symbol in
                        Button { draft.icon = symbol } label: {
                            FinanceIcon(symbol)
                                .font(FinanceLayout.isPhone ? .title3.weight(.medium) : .system(size: 13, weight: .medium))
                                .foregroundStyle(draft.icon == symbol ? tint : Palette.muted)
                                #if os(iOS)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .contentShape(.rect)
                                #else
                                .frame(width: 28, height: 25)
                                #endif
                                .background(draft.icon == symbol ? tint.opacity(0.14) : Palette.raised,
                                            in: RoundedRectangle(cornerRadius: FinanceLayout.isPhone ? 12 : 6))
                                .overlay {
                                    if draft.icon == symbol {
                                        RoundedRectangle(cornerRadius: FinanceLayout.isPhone ? 12 : 6)
                                            .strokeBorder(tint.opacity(0.7), lineWidth: FinanceLayout.isPhone ? 2 : 1)
                                            .allowsHitTesting(false)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(iconLabel(symbol))
                        .help(iconLabel(symbol))
                        .accessibilityAddTraits(draft.icon == symbol ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var categoryEmojiPicker: some View {
        let options = categoryEmojis(for: draft.kind)
        return fieldWrap("Эмодзи") {
            HStack(spacing: 8) {
                CategoryEmojiButton(icon: $draft.icon, tint: Palette.color(draft.color), options: options)
                LibraryAction("Случайный", symbol: "shuffle") {
                    if let emoji = options.filter({ $0 != draft.icon }).randomElement() {
                        draft.icon = emoji
                    }
                }
            }
        }
    }

    private func fieldWrap<T: View>(_ title: String, @ViewBuilder content: () -> T) -> some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 8 : 4) {
            Text(title)
                .font(FinanceLayout.isPhone ? .subheadline.weight(.medium) : .system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.muted)
            content()
        }
    }

    private func balancePanel(_ title: String, label: String, value: String, symbol: String) -> some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Glyph(symbol, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(label).font(.subheadline).foregroundStyle(Palette.muted)
                }
            }
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Palette.text)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        #else
        HStack(spacing: 10) {
            Glyph(symbol, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                Text(label).font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.text)
        }
        .padding(7)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8))
        #endif
    }

    private func submit() {
        do {
            try validate()
            #if os(iOS)
            try store.commitChanges(save)
            dismiss()
            #else
            error = nil
            if store.commit(save) {
                dismiss()
            } else {
                error = store.errorMessage
            }
            #endif
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func validate() throws {
        if sheet.hasName && draft.cleanedName.isEmpty { throw LibraryIssue("Укажите название.") }
        switch sheet {
        case .account(let account):
            guard let rate = readRate(draft.rate), !draft.accruesDaily || rate > 0 else {
                throw LibraryIssue("Введите ставку от 0 до 100%. Для ежедневного начисления нужна ставка больше нуля.")
            }
            if account == nil && readMoney(draft.amount, allowNegative: true) == nil {
                throw LibraryIssue("Введите допустимый начальный остаток.")
            }
        case .reconcile:
            guard readMoney(draft.amount, allowNegative: true) != nil else {
                throw LibraryIssue("Введите допустимый фактический остаток.")
            }
        case .goal:
            guard let target = readMoney(draft.amount), target > 0 else {
                throw LibraryIssue("Сумма цели должна быть больше нуля.")
            }
            if draft.accountID == nil && readMoney(draft.secondAmount) == nil {
                throw LibraryIssue("Укажите, сколько уже накоплено.")
            }
        case .debt:
            guard let amount = readMoney(draft.amount), amount > 0 else {
                throw LibraryIssue("Сумма долга должна быть больше нуля.")
            }
            let calendar = Calendar.current
            guard !draft.hasDueDate || calendar.startOfDay(for: draft.dueDate) >= calendar.startOfDay(for: draft.date) else {
                throw LibraryIssue("Дата возврата должна быть в день займа или позже.")
            }
            if draft.recordPrincipal {
                guard draft.principalAccountID != nil else { throw LibraryIssue("Выберите счёт для операции займа.") }
                if calendar.startOfDay(for: draft.date) > calendar.startOfDay(for: .now) {
                    throw LibraryIssue("Для записи операции выберите сегодня или прошедшую дату займа.")
                }
            }
        case .debtPayment(let debt):
            guard let amount = readMoney(draft.amount), amount > 0,
                  amount <= store.book.remaining(for: debt) else {
                throw LibraryIssue("Укажите положительную сумму в пределах остатка долга.")
            }
            guard draft.accountID != nil else { throw LibraryIssue("Выберите счёт для возврата.") }
            let calendar = Calendar.current
            let day = calendar.startOfDay(for: draft.date)
            guard day >= calendar.startOfDay(for: debt.date), day <= calendar.startOfDay(for: .now) else {
                throw LibraryIssue("Выберите дату между днём займа и сегодняшним днём.")
            }
        case .category: break
        }
    }

    private func save(_ book: inout Ledger) throws {
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        switch sheet {
        case .account(let original):
            var account: Account
            if let original {
                guard let existing = book.activeAccounts.first(where: { $0.id == original.id }) else {
                    throw AccountRemovalError.changed
                }
                account = existing
            } else {
                account = Account(name: draft.cleanedName, openingBalance: readMoney(draft.amount, allowNegative: true) ?? 0)
            }
            account.name = draft.cleanedName
            account.icon = draft.icon
            account.color = draft.color
            account.isSpendable = draft.isSpendable
            if let choice = draft.freeBalanceChoice {
                account.countsTowardFreeBalanceOverride = choice
            }
            account.annualRate = readRate(draft.rate) ?? 0
            account.accruesDaily = draft.accruesDaily
            book.updateAccount(account)
        case .reconcile(let account):
            guard book.activeAccounts.contains(where: { $0.id == account.id }) else { throw AccountRemovalError.changed }
            guard let amount = readMoney(draft.amount, allowNegative: true) else { throw LedgerError.amount }
            book.accrueInterest()
            if book.balance(for: account.id) != amount && book.reconcile(accountID: account.id, balance: amount, note: note) == nil {
                throw LibraryIssue("Не удалось записать корректировку остатка.")
            }
        case .goal(let original):
            guard let target = readMoney(draft.amount) else { throw LedgerError.amount }
            let goal = Goal(
                id: original?.id ?? UUID(), name: draft.cleanedName, target: target,
                saved: readMoney(draft.secondAmount) ?? original?.saved ?? 0,
                accountID: draft.accountID, date: draft.hasDueDate ? draft.dueDate : nil,
                icon: draft.icon, color: draft.color, savingsAccountID: original?.savingsAccountID
            )
            try book.saveGoal(goal, expecting: original)
        case .debt(let original):
            guard let amount = readMoney(draft.amount) else { throw LedgerError.amount }
            let debt = Debt(
                id: original?.id ?? UUID(), name: draft.cleanedName, direction: draft.direction,
                amount: amount, date: draft.date, dueDate: draft.hasDueDate ? draft.dueDate : nil,
                note: note, accountID: draft.accountID
            )
            try book.saveDebt(debt, principalAccountID: draft.recordPrincipal ? draft.principalAccountID : nil,
                              expecting: original, expectingPrincipal: originalPrincipal)
        case .debtPayment(let debt):
            guard let amount = readMoney(draft.amount), let accountID = draft.accountID else { throw LedgerError.amount }
            try book.add(Entry(kind: debt.direction.repaymentKind, title: "Возврат · \(debt.name)", amount: amount, date: draft.date, accountID: accountID, debtID: debt.id, note: note))
        case .category(let original):
            let category = FinanceCore.Category(id: original?.id ?? UUID(), name: draft.cleanedName, kind: draft.kind, icon: draft.icon, color: draft.color)
            book.categories.upsert(category)
        }
    }
}

private extension View {
    @ViewBuilder
    func editorSwitch() -> some View {
        #if os(iOS)
        toggleStyle(PhoneEditorSwitchStyle())
        #else
        toggleStyle(.switch).tint(Palette.accent)
        #endif
    }
}

private extension LibrarySheet {
    var hasName: Bool {
        switch self {
        case .account, .goal, .debt, .category: true
        case .reconcile, .debtPayment: false
        }
    }
    var isReconciliation: Bool {
        if case .reconcile = self { return true }
        return false
    }
}

private struct LibraryDraft {
    var name = ""
    var amount = ""
    var secondAmount = "0"
    var rate = "0"
    var note = ""
    var icon = "tag"
    var color = "neutral"
    var isSpendable = true
    var freeBalanceChoice: Bool?
    var accruesDaily = false
    var hasDueDate = false
    var recordPrincipal = false
    var principalAccountID: UUID?
    var kind = CategoryKind.expense
    var direction = DebtDirection.owedToMe
    var accountID: UUID?
    var date = Date.now
    var dueDate = Calendar.current.date(byAdding: .month, value: 1, to: .now) ?? .now

    var cleanedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(_ sheet: LibrarySheet, book: Ledger, principal: Entry?) {
        switch sheet {
        case .account(let account):
            name = account?.name ?? ""
            amount = moneyInput(account?.openingBalance ?? 0)
            rate = percentText(account?.annualRate ?? 0)
            icon = account?.icon ?? "wallet.bifold"
            color = account?.color ?? "neutral"
            isSpendable = account?.isSpendable ?? true
            accruesDaily = account?.accruesDaily ?? false
        case .reconcile(let account):
            amount = moneyInput(book.balance(for: account.id))
        case .goal(let goal):
            name = goal?.name ?? ""
            amount = goal.map { moneyInput($0.target) } ?? ""
            secondAmount = moneyInput(goal?.saved ?? 0)
            icon = goal?.icon ?? "target"
            color = goal?.color ?? "neutral"
            accountID = goal?.accountID
            hasDueDate = goal?.date != nil
            dueDate = goal?.date ?? dueDate
        case .debt(let debt):
            name = debt?.name ?? ""
            amount = debt.map { moneyInput($0.amount) } ?? ""
            note = debt?.note ?? ""
            direction = debt?.direction ?? .owedToMe
            accountID = debt?.accountID
            recordPrincipal = principal != nil
            principalAccountID = principal?.accountID
            date = debt?.date ?? date
            hasDueDate = debt?.dueDate != nil
            dueDate = debt?.dueDate ?? dueDate
        case .debtPayment(let debt):
            amount = moneyInput(book.remaining(for: debt))
            accountID = debt.accountID ?? book.activeAccounts.first(where: \.isSpendable)?.id
        case .category(let category):
            name = category?.name ?? ""
            kind = category?.kind ?? .expense
            icon = category?.icon ?? categoryEmojis(for: kind).randomElement() ?? "🏷️"
            color = category?.color ?? "neutral"
        }
    }
}

private struct LibraryIssue: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

private extension Array where Element: Identifiable {
    mutating func upsert(_ value: Element) {
        if let index = firstIndex(where: { $0.id == value.id }) {
            self[index] = value
        } else {
            append(value)
        }
    }
}

private func readMoney(_ text: String, allowNegative: Bool = false) -> Money? {
    guard let value = decimalInput(text), value >= (allowNegative ? -10_000_000_000_000 : 0), value <= 10_000_000_000_000 else { return nil }
    return NSDecimalNumber(decimal: value * 100).int64Value
}

private func readRate(_ text: String) -> Double? {
    guard let amount = decimalInput(text), amount >= 0, amount <= 100 else { return nil }
    return NSDecimalNumber(decimal: amount).doubleValue
}

private func decimalInput(_ text: String) -> Decimal? {
    let cleaned = text.filter { !$0.isWhitespace }
        .replacingOccurrences(of: ",", with: ".")
        .replacingOccurrences(of: "−", with: "-")
    let digits = cleaned.hasPrefix("-") || cleaned.hasPrefix("+") ? String(cleaned.dropFirst()) : cleaned
    let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
    guard !digits.isEmpty, parts.count <= 2,
          parts.last?.count ?? 0 <= (parts.count == 2 ? 2 : 15),
          digits.contains(where: { $0.isASCII && $0.isNumber }),
          digits.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
    return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
}

private func moneyInput(_ amount: Money) -> String {
    (Decimal(amount) / 100).formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(Locale(identifier: "ru_RU")))
}

private func iconLabel(_ symbol: String) -> String {
    switch symbol {
    case "wallet.bifold", "wallet.bifold.fill": "Кошелёк"
    case "creditcard": "Карта"
    case "building.columns": "Банк"
    case "banknote": "Купюры"
    case "tray.full": "Копилка"
    case "shield", "shield.lefthalf.filled": "Защита"
    case "lock": "Замок"
    case "suitcase": "Чемодан"
    case "gift": "Подарок"
    case "house", "house.fill": "Дом"
    case "target": "Цель"
    case "airplane": "Самолёт"
    case "car": "Машина"
    case "laptopcomputer": "Ноутбук"
    case "graduationcap": "Образование"
    case "heart", "heart.fill": "Сердце"
    case "camera": "Камера"
    case "figure.hiking": "Поход"
    case "tag": "Метка"
    case "cart", "cart.fill": "Покупки"
    case "cup.and.saucer", "cup.and.saucer.fill": "Кофе"
    case "fork.knife": "Ресторан"
    case "bus": "Автобус"
    case "bolt": "Электричество"
    case "cross.case": "Здоровье"
    case "music.note": "Музыка"
    case "book": "Книга"
    case "briefcase", "briefcase.fill": "Работа"
    case "sparkles": "Искры"
    case "tshirt": "Одежда"
    case "wifi": "Связь"
    case "calendar.badge.clock": "Сроки платежей"
    case "arrow.down.circle.fill": "Поступление"
    case "play.rectangle.fill": "Видео"
    case "tram.fill": "Трамвай"
    default: symbol
    }
}

private func categoryEmojis(for kind: CategoryKind) -> [String] {
    switch kind {
    case .expense:
        ["🛒", "🏠", "🚗", "☕️", "🍽️", "💡", "🩺", "✈️", "🎁", "🎧", "👕", "📱",
         "🎮", "📚", "🐾", "💄", "🎬", "🏋️", "🚇", "🛠️", "⚡️", "🎟️", "🧾", "🌿"]
    case .income:
        ["💼", "💰", "💳", "🧾", "🪙", "🎁", "🏦", "📈", "🤝", "💻", "🎨", "⭐️"]
    }
}

private struct CategoryEmojiButton: View {
    @Binding var icon: String
    let tint: Color
    let options: [String]
    #if os(macOS)
    @State private var paletteRequest: UUID?
    #else
    @State private var isEditing = false
    @State private var emojiText = ""
    #endif

    var body: some View {
        Button {
            #if os(macOS)
            paletteRequest = UUID()
            #else
            emojiText = ""
            isEditing = true
            #endif
        } label: {
            Glyph(icon, tint: tint, size: FinanceLayout.isPhone ? 48 : 34)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Выбрать эмодзи")
        .accessibilityValue(iconLabel(icon))
        #if os(macOS)
        .help("Открыть системную панель эмодзи")
        .background {
            CategoryEmojiInput(request: paletteRequest) { icon = $0 }
                .accessibilityHidden(true)
        }
        #else
        .sheet(isPresented: $isEditing) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        PhoneEditorInput(label: "Свой эмодзи", placeholder: "Эмодзи с клавиатуры", text: $emojiText)
                            .onChange(of: emojiText) { _, value in
                                guard let emoji = firstCategoryEmoji(in: value) else { return }
                                icon = String(emoji)
                                isEditing = false
                            }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
                            ForEach(options, id: \.self) { option in
                                Button {
                                    icon = option
                                    isEditing = false
                                } label: {
                                    Text(option)
                                        .font(.title)
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .background(icon == option ? Palette.accent.opacity(0.14) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 12))
                                        .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(icon == option ? .isSelected : [])
                            }
                        }
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle("Эмодзи категории")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть", systemImage: "xmark") { isEditing = false }
                            .labelStyle(.iconOnly)
                    }
                }
            }
            .presentationBackground(Palette.surface)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        #endif
    }
}

private func firstCategoryEmoji(in text: String) -> Character? {
    text.first { character in
        character.unicodeScalars.contains {
            $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x20E3
        }
    }
}

#if os(macOS)
private struct CategoryEmojiInput: NSViewRepresentable {
    let request: UUID?
    let select: (String) -> Void

    func makeNSView(context: Context) -> EmojiInputView {
        let view = EmojiInputView(frame: .zero)
        view.drawsBackground = false
        view.textColor = .clear
        view.insertionPointColor = .clear
        view.focusRingType = .none
        view.textContainerInset = NSSize(width: 6, height: 6)
        return view
    }

    func updateNSView(_ view: EmojiInputView, context: Context) {
        view.select = select
        guard let request, request != view.handledRequest else { return }
        view.handledRequest = request

        DispatchQueue.main.async { [weak view] in
            guard let view, view.handledRequest == request, let window = view.window else { return }
            NSApplication.shared.activate()
            guard window.makeFirstResponder(view) else { return }
            NSApplication.shared.orderFrontCharacterPalette(nil)
        }
    }
}

private final class EmojiInputView: NSTextView {
    var handledRequest: UUID?
    var select: ((String) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let text = (insertString as? NSAttributedString)?.string ?? (insertString as? String) ?? ""
        acceptEmoji(from: text)
    }

    override func didChangeText() {
        let text = string
        if !text.isEmpty { string = "" }
        super.didChangeText()
        acceptEmoji(from: text)
    }

    private func acceptEmoji(from text: String) {
        if let emoji = firstCategoryEmoji(in: text) {
            select?(String(emoji))
        }
    }

    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(sender)
    }
}
#endif
