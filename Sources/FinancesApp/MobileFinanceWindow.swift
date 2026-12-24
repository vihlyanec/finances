#if os(iOS)
import FinanceCore
import SwiftUI

struct MobileFinanceWindow: View {
    @ObservedObject var store: AppStore
    @ObservedObject var reminders: ReminderCoordinator
    @StateObject private var advisor = FinanceAdvisor()
    @AppStorage("financeAppearance") private var savedAppearance: FinanceAppearance?
    @State private var tab = MobileTab.overview
    @State private var morePath: [FinancePage] = []
    @State private var sheet: MobileSheet?
    @State private var showBalances = false
    @Environment(\.scenePhase) private var scenePhase

    private enum MobileTab: Hashable {
        case overview, operations, plan, accounts, more
    }

    private enum MobileSheet: Identifiable {
        case operation(EditorRoute), quickEntry, sidebarAccounts, iCloud

        var id: String {
            switch self {
            case .operation(let route): "operation-" + route.id
            case .quickEntry: "quick-entry"
            case .sidebarAccounts: "sidebar-accounts"
            case .iCloud: "icloud"
            }
        }
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Обзор", systemImage: FinancePage.overview.symbol, value: MobileTab.overview) {
                NavigationStack { screen(.overview) }
            }
            Tab("Операции", systemImage: FinancePage.operations.symbol, value: MobileTab.operations) {
                NavigationStack { screen(.operations) }
            }
            Tab("План", systemImage: FinancePage.plan.symbol, value: MobileTab.plan) {
                NavigationStack { screen(.plan) }
            }
            Tab("Счета", systemImage: FinancePage.accounts.symbol, value: MobileTab.accounts) {
                NavigationStack { screen(.accounts) }
            }
            Tab("Ещё", systemImage: "ellipsis", value: MobileTab.more) {
                NavigationStack(path: $morePath) {
                    more
                        .navigationDestination(for: FinancePage.self) { screen($0) }
                }
            }
        }
        .preferredColorScheme(savedAppearance?.colorScheme)
        .tint(Palette.accent)
        .sheet(item: $sheet) { route in
            switch route {
            case .operation(let editor):
                OperationEditor(route: editor, store: store)
            case .quickEntry:
                QuickEntryView(store: store) { sheet = nil }
                    .presentationDragIndicator(.visible)
            case .sidebarAccounts:
                AccountSidebarSettingsView(store: store)
            case .iCloud:
                CloudSettingsView(store: store)
            }
        }
        .alert("Финансы", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("Закрыть", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshInterest()
                store.refreshReminders()
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await store.monitorCloudSync() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            store.refreshInterest()
            store.refreshReminders()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            store.refreshReminders()
        }
        .onChange(of: store.isDemo) { _, _ in
            sheet = nil
            advisor.resetConversation()
        }
        .onChange(of: reminders.destination, initial: true) { _, _ in
            if let destination = reminders.takeDestination() {
                if store.isDemo { store.setDemo(false) }
                open(destination)
            }
        }
        .onOpenURL { url in
            if url.scheme == "finances", url.host == "quick-entry" { sheet = .quickEntry }
        }
    }

    private func screen(_ page: FinancePage) -> some View {
        Group {
            if page == .advisor {
                FinanceAdvisorView(advisor: advisor, connection: advisor.connection, store: store)
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        if store.isDemo { demoBanner }
                        switch page {
                        case .overview:
                            OverviewScreen(book: store.book, isDemo: store.isDemo, today: store.today, select: open) {
                                sheet = .operation($0)
                            } showDemo: {
                                store.setDemo(true)
                            }
                        case .analytics:
                            AnalyticsScreen(book: store.book, today: store.today)
                        default:
                            if page == .accounts { accountSummary }
                            LibraryScreen(page: page, store: store) { sheet = .operation($0) }
                                .id(page)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Palette.canvas)
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: [.overview, .operations, .accounts, .plan].contains(page)
                        ? .topBarLeading : .topBarTrailing) {
                Button {
                    sheet = .quickEntry
                } label: {
                    Image(systemName: "bolt")
                        .font(.system(size: 20, weight: .medium))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Быстрая операция")
                .keyboardShortcut(.space, modifiers: [.control, .shift])
            }
            if page != .plan {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        sheet = .operation(.new())
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .medium))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Добавить операцию")
                    .keyboardShortcut("n")
                }
            }
        }
    }

    private var more: some View {
        List {
            Section("Анализ") {
                NavigationLink(value: FinancePage.analytics) { pageLabel(.analytics) }
                NavigationLink(value: FinancePage.advisor) { pageLabel(.advisor) }
            }
            Section("Мои деньги") {
                NavigationLink(value: FinancePage.goals) { pageLabel(.goals) }
                NavigationLink(value: FinancePage.debts) { pageLabel(.debts) }
                NavigationLink(value: FinancePage.categories) { pageLabel(.categories) }
            }
            Section("Настройки") {
                Button { sheet = .iCloud } label: {
                    Label("Синхронизация iCloud Drive", systemImage: "icloud")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                ReminderSettingsButton(reminders: reminders, showsLabel: true)
                Picker(selection: $savedAppearance) {
                    Text("Системное").tag(FinanceAppearance?.none)
                    Text("Светлое").tag(Optional(FinanceAppearance.white))
                    Text("Тёмное").tag(Optional(FinanceAppearance.black))
                } label: {
                    Label("Оформление", systemImage: "circle.lefthalf.filled")
                }
                Button {
                    store.setDemo(!store.isDemo)
                    open(.overview)
                } label: {
                    Label(store.isDemo ? "К моим финансам" : "Посмотреть пример", systemImage: "eye")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
            }
        }
        .environment(\.defaultMinListRowHeight, 52)
        .scrollContentBackground(.hidden)
        .background(Palette.canvas)
        .navigationTitle("Ещё")
    }

    private func pageLabel(_ page: FinancePage) -> some View {
        Label {
            Text(page.title)
        } icon: {
            Image(systemName: page.symbol).foregroundStyle(page.tint)
        }
    }

    private var demoBanner: some View {
        Button { store.setDemo(false) } label: {
            HStack(spacing: 12) {
                Label("Пример", systemImage: "eye").foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                Text("К моим финансам")
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
    }

    private var accountSummary: some View {
        let book = store.book
        let active = book.activeAccounts
        let settings = book.accountSidebarSettings?.normalized(for: active) ?? AccountSidebarSettings()
        let shown = settings.visibleAccounts(in: active)
        let balances = book.balances(through: store.today)
        return FinanceCard(padding: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Button {
                        showBalances.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Text("Остатки по счетам")
                                .font(.headline)
                                .foregroundStyle(Palette.text)
                            Image(systemName: showBalances ? "chevron.up" : "chevron.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(RowHighlightStyle())
                    .accessibilityValue(showBalances ? "Развёрнуто" : "Свёрнуто")
                    Button { sheet = .sidebarAccounts } label: {
                        Image(systemName: "gearshape")
                            .font(.title3)
                            .foregroundStyle(Palette.accent)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(RowHighlightStyle())
                    .accessibilityLabel("Настроить блок счетов")
                }
                if showBalances {
                    if settings.groups.isEmpty && shown.isEmpty {
                        Text("Нет отображаемых счетов")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                    }
                    ForEach(settings.groups) { group in
                        balanceRow(group.name, icon: "square.stack", tint: Palette.accent,
                                   balance: group.balance(in: balances))
                    }
                    ForEach(shown) { account in
                        balanceRow(account.name, icon: account.icon, tint: Palette.color(account.color),
                                   balance: balances[account.id, default: 0])
                    }
                }
            }
        }
    }

    private func balanceRow(_ title: String, icon: String, tint: Color, balance: Money) -> some View {
        MobileAmountRow(icon: icon, tint: tint, title: title, amount: rub(balance),
                        amountColor: balance < 0 ? Palette.negative : Palette.text)
    }

    private func open(_ page: FinancePage) {
        switch page {
        case .overview: tab = .overview
        case .operations: tab = .operations
        case .plan: tab = .plan
        case .accounts: tab = .accounts
        default:
            morePath = [page]
            tab = .more
        }
    }
}
#endif
