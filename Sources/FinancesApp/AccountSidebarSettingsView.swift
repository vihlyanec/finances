import FinanceCore
import SwiftUI

struct AccountSidebarSettingsView: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AccountSidebarSettings
    @State private var editingGroupID: UUID?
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

            if FinanceLayout.isPhone {
                if editingGroupID == nil {
                    accountColumn.frame(maxHeight: 208)
                    Divider().overlay(Palette.line)
                }
                groupColumn.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    accountColumn
                        .frame(width: 218)
                    Divider().overlay(Palette.line)
                    groupColumn
                        .frame(maxWidth: .infinity)
                }
                .frame(height: 310)
            }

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
        .financeSheetFrame(width: 555, height: FinanceLayout.isPhone ? 555 : nil)
        .background(Palette.surface)
        .foregroundStyle(Palette.text)
        .onChange(of: store.isDemo) { _, _ in dismiss() }
        .onChange(of: draft) { _, _ in saveError = nil }
    }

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

    private func editable(_ group: SidebarAccountGroup) -> Binding<SidebarAccountGroup> {
        Binding {
            draft.groups.first { $0.id == group.id } ?? group
        } set: { updated in
            if let index = draft.groups.firstIndex(where: { $0.id == group.id }) {
                draft.groups[index] = updated
            }
        }
    }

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

    private func addGroup() {
        let group = SidebarAccountGroup(name: "")
        draft.groups.append(group)
        editingGroupID = group.id
    }

    private func save() {
        guard store.isDemo == openedInDemo else { dismiss(); return }
        guard validationMessage == nil else { return }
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
