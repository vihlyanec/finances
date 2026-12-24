import FinanceCore
import SwiftUI

struct AccountSidebarSettingsView: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AccountSidebarSettings
    #if os(iOS)
    @State private var groupDraft = SidebarAccountGroup(name: "")
    @State private var isEditingGroup = false
    @State private var groupError: String?
    @State private var confirmGroupRemoval = false
    #else
    @State private var editingGroupID: UUID?
    #endif
    @State private var saveError: String?
    @FocusState private var groupNameFocused: Bool
    private let openedInDemo: Bool

    init(store: AppStore) {
        self.store = store
        openedInDemo = store.isDemo
        let book = store.book
        _draft = State(initialValue: (book.accountSidebarSettings ?? AccountSidebarSettings())
            .normalized(for: book.accounts))
    }

    var body: some View {
        content
            .onChange(of: store.isDemo) { _, _ in dismiss() }
            .onChange(of: draft) { _, _ in saveError = nil }
    }

    private var content: some View {
        #if os(iOS)
        phoneSettings
        #else
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Glyph("slider.horizontal.3", size: 30)
                Text("Настройка панели счетов")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            Divider().overlay(Palette.line)

            HStack(spacing: 0) {
                accountColumn
                    .frame(width: 218)
                Divider().overlay(Palette.line)
                groupColumn
                    .frame(maxWidth: .infinity)
            }
            .frame(height: 310)

            Divider().overlay(Palette.line)

            HStack(spacing: 8) {
                if let message = saveError ?? validationMessage {
                    Text(message)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.negative)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Отмена") { dismiss() }
                    .buttonStyle(FinanceButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Сохранить", action: save)
                    .buttonStyle(FinanceButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(validationMessage != nil)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .financeSheetFrame(width: 555)
        .background(Palette.surface)
        .foregroundStyle(Palette.text)
        #endif
    }

    #if os(iOS)
    private var phoneSettings: some View {
        let accounts = store.book.activeAccounts
        let balances = store.book.balances(through: store.today)
        return PhoneEditorForm(title: "Панель счетов", submitTitle: "Сохранить", issue: $saveError, submit: save) {
            FinanceCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Отдельные счета").font(.headline).accessibilityAddTraits(.isHeader)
                    if accounts.isEmpty {
                        Text("Нет активных счетов").foregroundStyle(Palette.muted)
                    }
                    ForEach(accounts) { account in
                        phoneToggle(account, selection: visible(account.id))
                            .accessibilityLabel("Показывать счёт «\(account.name)»")
                    }
                }
            }
            FinanceCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Группы").font(.headline).accessibilityAddTraits(.isHeader)
                    if draft.groups.isEmpty {
                        Text("Группа показывает общий остаток по выбранным счетам.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(draft.groups) { group in
                        Button { editGroup(group) } label: {
                            HStack(spacing: 12) {
                                Glyph("rectangle.stack", size: 40)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(groupTitle(group))
                                        .font(.body.weight(.medium))
                                    Text(rub(group.balance(in: balances)))
                                        .font(.subheadline)
                                        .monospacedDigit()
                                        .foregroundStyle(Palette.muted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "pencil").foregroundStyle(Palette.muted)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 52)
                            .multilineTextAlignment(.leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(RowHighlightStyle())
                        .accessibilityHint("Изменить группу")
                    }
                    Button { editGroup(SidebarAccountGroup(name: "")) } label: {
                        Label("Добавить группу", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FinanceButtonStyle())
                    .disabled(accounts.isEmpty)
                }
            }
        }
        .sheet(isPresented: $isEditingGroup) { phoneGroupEditor }
    }

    private func editGroup(_ group: SidebarAccountGroup) {
        groupDraft = group
        groupError = nil
        isEditingGroup = true
    }

    private var phoneGroupEditor: some View {
        let isNew = !draft.groups.contains { $0.id == groupDraft.id }
        let balance = groupDraft.balance(in: store.book.balances(through: store.today))
        return PhoneEditorForm(title: isNew ? "Новая группа" : "Изменить группу",
                               submitTitle: "Готово", issue: $groupError, submit: applyGroup) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Название группы").font(.headline)
                TextField("Например, Карты", text: $groupDraft.name)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .financeField()
                    .contentShape(.rect)
                    .onTapGesture { groupNameFocused = true }
                    .focused($groupNameFocused)
                    .submitLabel(.done)
                    .onSubmit { groupNameFocused = false }
                    .accessibilityLabel("Название группы")
            }
            FinanceCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Счета группы").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(store.book.activeAccounts) { account in
                        phoneToggle(account, selection: membership(account.id, in: $groupDraft))
                    }
                    Divider()
                    LabeledContent("Общий остаток") {
                        Text(rub(balance))
                            .monospacedDigit()
                            .foregroundStyle(balance < 0 ? Palette.negative : Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.body.weight(.medium))
                }
            }
            if !isNew {
                Button(role: .destructive) { confirmGroupRemoval = true } label: {
                    Label("Удалить группу", systemImage: "trash")
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.negative)
                .alert("Удалить группу «\(groupTitle(groupDraft))»?", isPresented: $confirmGroupRemoval) {
                    Button("Удалить группу", role: .destructive) {
                        draft.groups.removeAll { $0.id == groupDraft.id }
                        isEditingGroup = false
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text("Все счета и операции сохранятся.")
                }
            }
        }
    }

    private func applyGroup() {
        groupDraft.name = groupDraft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !groupDraft.name.isEmpty else {
            groupError = "Укажите название группы."
            return
        }
        guard !groupDraft.accountIDs.isDisjoint(with: store.book.activeAccounts.map(\.id)) else {
            groupError = "Выберите хотя бы один счёт."
            return
        }
        if let index = draft.groups.firstIndex(where: { $0.id == groupDraft.id }) {
            draft.groups[index] = groupDraft
        } else {
            draft.groups.append(groupDraft)
        }
        isEditingGroup = false
    }

    private func phoneToggle(_ account: Account, selection: Binding<Bool>) -> some View {
        Button { selection.wrappedValue.toggle() } label: {
            HStack(spacing: 12) {
                Glyph(account.icon, tint: Palette.color(account.color), size: 40)
                Text(account.name)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selection.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(selection.wrappedValue ? Palette.accent : Palette.faint)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(RowHighlightStyle())
        .accessibilityRepresentation {
            Toggle(account.name, isOn: selection)
        }
    }
    #else
    private var accountColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Отдельные счета")
                .font(.system(size: 13, weight: .semibold))
                .frame(height: 34)
                .accessibilityAddTraits(.isHeader)

            if store.book.accounts.isEmpty {
                Text("Нет счетов")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(store.book.accounts) { account in
                            accountToggle(account, isOn: visible(account.id))
                                .accessibilityLabel("Показывать счёт «\(account.name)»")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var groupColumn: some View {
        let balances = store.book.balances(through: store.today)
        let accountIDs = Set(store.book.accounts.map(\.id))
        let currentBalances = balances.filter { accountIDs.contains($0.key) }
        if let group = draft.groups.first(where: { $0.id == editingGroupID }) {
            groupEditor(editable(group), balances: currentBalances)
                .id(group.id)
        } else {
            groupList(balances: currentBalances)
        }
    }

    private func groupList(balances: [UUID: Money]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Группы")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: addGroup) { Label("Добавить группу", systemImage: "plus") }
                    .buttonStyle(FinanceButtonStyle())
                    .disabled(store.book.accounts.isEmpty)
            }
            if draft.groups.isEmpty {
                Text("Группа показывает общий остаток по выбранным счетам.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(draft.groups) { group in
                            let name = groupTitle(group)
                            let balance = group.balance(in: balances)
                            Button { editingGroupID = group.id } label: {
                                HStack(spacing: 8) {
                                    Glyph("rectangle.stack", size: 24)
                                    Text(name)
                                        .lineLimit(1)
                                    Spacer(minLength: 6)
                                    balanceLabel(balance)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(Palette.faint)
                                        .accessibilityHidden(true)
                                }
                                .font(.system(size: 12, weight: .medium))
                                .padding(6)
                                .contentShape(.rect)
                            }
                            .buttonStyle(RowHighlightStyle())
                            .accessibilityLabel("Изменить группу «\(name)»")
                            .accessibilityValue(rub(balance))
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func groupEditor(_ group: Binding<SidebarAccountGroup>, balances: [UUID: Money]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { editingGroupID = nil } label: {
                    Label("Группы", systemImage: "chevron.left")
                }
                .buttonStyle(FinanceButtonStyle())
                .accessibilityLabel("Назад к группам")
                Spacer()
                Button {
                    let id = group.wrappedValue.id
                    editingGroupID = nil
                    draft.groups.removeAll { $0.id == id }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 28, height: 28)
                        .contentShape(.rect)
                }
                .buttonStyle(RowHighlightStyle())
                .foregroundStyle(Palette.negative)
                .accessibilityLabel("Удалить группу")
                .help("Удалить группу")
            }

            TextField("Название группы", text: group.name, prompt: Text("Например, Карты"))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .financeField()
                .focused($groupNameFocused)
                .accessibilityLabel("Название группы")

            Text("Счета группы")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.muted)
                .accessibilityAddTraits(.isHeader)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.book.accounts) { account in
                        accountToggle(account, isOn: membership(account.id, in: group))
                            .accessibilityLabel("В группу «\(account.name)»")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)

            HStack {
                Text("Общий остаток")
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 6)
                balanceLabel(group.wrappedValue.balance(in: balances))
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(8)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(12)
        .onAppear { groupNameFocused = group.wrappedValue.name.isEmpty }
    }

    private func accountToggle(_ account: Account, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 6) {
                FinanceIcon(account.icon)
                    .foregroundStyle(Palette.color(account.color))
                    .frame(width: 14)
                    .accessibilityHidden(true)
                Text(account.name)
                    .lineLimit(2)
            }
        }
        .financeCheckbox()
        .tint(Palette.accent)
        .font(.system(size: 12))
        .frame(minHeight: 27)
    }

    private func balanceLabel(_ balance: Money) -> some View {
        Text(rub(balance))
            .monospacedDigit()
            .foregroundStyle(balance < 0 ? Palette.negative : Palette.text)
            .lineLimit(1)
            .layoutPriority(1)
    }

    #endif

    private func visible(_ id: UUID) -> Binding<Bool> {
        Binding {
            !draft.hiddenAccountIDs.contains(id)
        } set: { shown in
            if shown {
                draft.hiddenAccountIDs.remove(id)
            } else {
                draft.hiddenAccountIDs.insert(id)
            }
        }
    }

    private func membership(_ id: UUID, in group: Binding<SidebarAccountGroup>) -> Binding<Bool> {
        Binding {
            group.wrappedValue.accountIDs.contains(id)
        } set: { included in
            if included {
                group.wrappedValue.accountIDs.insert(id)
            } else {
                group.wrappedValue.accountIDs.remove(id)
            }
        }
    }

    #if os(macOS)
    private func editable(_ group: SidebarAccountGroup) -> Binding<SidebarAccountGroup> {
        Binding {
            draft.groups.first { $0.id == group.id } ?? group
        } set: { updated in
            if let index = draft.groups.firstIndex(where: { $0.id == group.id }) {
                draft.groups[index] = updated
            }
        }
    }

    #endif

    private func groupTitle(_ group: SidebarAccountGroup) -> String {
        let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Новая группа" : name
    }

    private var validationMessage: String? {
        let accountIDs = Set(store.book.accounts.map(\.id))
        for group in draft.groups {
            guard !group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return "Укажите название группы."
            }
            guard !group.accountIDs.isDisjoint(with: accountIDs) else {
                return "Выберите счета для группы «\(groupTitle(group))»."
            }
        }
        return nil
    }

    #if os(macOS)
    private func addGroup() {
        let group = SidebarAccountGroup(name: "")
        draft.groups.append(group)
        editingGroupID = group.id
    }

    #endif

    private func save() {
        guard store.isDemo == openedInDemo else { dismiss(); return }
        if let validationMessage { saveError = validationMessage; return }
        do {
            try store.commitChanges { book in
                let settings = draft.normalized(for: book.accounts)
                book.accountSidebarSettings = settings == AccountSidebarSettings() ? nil : settings
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
