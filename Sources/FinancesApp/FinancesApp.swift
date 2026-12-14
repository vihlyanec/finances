#if os(macOS)
import AppKit
import Security
#endif
import FinanceCore
import SwiftUI

#if os(macOS)
@main
struct FinancesApplication: App {
    @NSApplicationDelegateAdaptor(ReminderCoordinator.self) private var reminders
    @StateObject private var store = AppStore()
    @StateObject private var quickEntry = QuickEntryController()
    @StateObject private var updates = ReleaseUpdateCoordinator()

    var body: some Scene {
        Window("Финансы", id: "main") {
            FinanceWindow(store: store, reminders: reminders, updates: updates)
                .frame(minWidth: 1020, minHeight: 680)
                .onAppear {
                    quickEntry.start(store: store)
                    store.connectReminders(reminders)
                }
                .task { await updates.monitor() }
                .alert(updates.notice?.title ?? "Обновление", isPresented: Binding(
                    get: { updates.notice != nil },
                    set: { if !$0 { updates.notice = nil } }
                ), presenting: updates.notice) { notice in
                    if let downloadURL = notice.downloadURL {
                        Button("Скачать ZIP") { NSWorkspace.shared.open(downloadURL) }
                        Button("Позже", role: .cancel) {}
                    } else {
                        Button("Закрыть", role: .cancel) {}
                    }
                } message: { notice in
                    Text(notice.message)
                }
        }
        .defaultSize(width: 1260, height: 860)
        .windowStyle(.hiddenTitleBar)
        .commands {
            ReleaseUpdateCommands(updates: updates)
            CommandGroup(replacing: .newItem) {
                Button("Быстрая операция") { quickEntry.show(store: store) }
                    .keyboardShortcut(.space, modifiers: [.control, .shift])
            }
        }
    }
}
#elseif os(iOS)
@main
struct FinancesApplication: App {
    @UIApplicationDelegateAdaptor(ReminderCoordinator.self) private var reminders
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            MobileFinanceWindow(store: store, reminders: reminders)
                .onAppear { store.connectReminders(reminders) }
        }
    }
}
#endif

@MainActor
final class AppStore: ObservableObject {
    private struct DriveFolder: Codable {
        let name: String
        let path: String
        let bookmark: Data
        let baselineID: UUID

        static let defaultsKey = "financeDriveFolder"

        static func load() -> Self? {
            guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
            return try? PropertyListDecoder().decode(Self.self, from: data)
        }
    }

    @Published private(set) var book: Ledger
    @Published private(set) var isDemo = false
    @Published private(set) var today = Date()
    @Published var errorMessage: String?
    @Published private(set) var cloudSyncEnabled = UserDefaults.standard.bool(forKey: "financeCloudSyncEnabled")
    @Published private(set) var cloudSyncRunning = false
    @Published private(set) var lastCloudSync: Date?
    @Published private(set) var cloudSyncMessage: String?
    @Published private var driveFolder = DriveFolder.load()

    private let persistence: LedgerPersistence
    private let usesDefaultStorage: Bool
    private var personalBook: Ledger
    private var hasSavedPersonalBook = false
    private var loadFailed = false
    private weak var reminders: ReminderCoordinator?
    private lazy var cloudSync = CloudLedgerSync()
    private let driveSync = DriveLedgerSync()
    private var cloudSyncTask: Task<Void, Never>?
    private var needsCloudSync = false

    var isBookAvailable: Bool { isDemo || !loadFailed }
    var canChooseDriveFolder: Bool { usesDefaultStorage && !loadFailed }
    var driveFolderName: String? { driveFolder?.name }
    var isCloudSyncAvailable: Bool {
        canChooseDriveFolder && (driveFolder != nil || Self.hasCloudEntitlement)
    }

    private static let hasCloudEntitlement: Bool = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let identifiers = SecTaskCopyValueForEntitlement(
                  task, "com.apple.developer.icloud-container-identifiers" as CFString, nil
              ) as? [String] else { return false }
        return identifiers.contains(CloudLedgerSync.containerIdentifier)
        #elseif os(iOS) && !targetEnvironment(simulator)
        return Bundle.main.object(forInfoDictionaryKey: "FinanceCloudSyncAvailable") as? Bool == true
        #else
        return false
        #endif
    }()

    init(persistence: LedgerPersistence? = nil, useDemo: Bool = ProcessInfo.processInfo.arguments.contains("--demo")) {
        let customPath = ProcessInfo.processInfo.environment["FINANCES_DATA_FILE"]
        let url = customPath.map { URL(fileURLWithPath: $0) } ?? LedgerPersistence.defaultURL
        let storage = persistence ?? LedgerPersistence(url: url)
        self.persistence = storage
        self.usesDefaultStorage = customPath == nil && persistence == nil
        let starter = Ledger.starter()
        self.personalBook = starter
        self.book = starter

        do {
            if let saved = try storage.load() {
                personalBook = saved
                hasSavedPersonalBook = true
                book = saved
                refreshInterest()
            }
        } catch {
            loadFailed = true
            errorMessage = "Не удалось открыть хранилище. Проверьте доступ к файлу и перезапустите приложение. \(error.localizedDescription)"
        }

        if useDemo { setDemo(true) }
    }

    @discardableResult
    func commit(_ edit: (inout Ledger) throws -> Void) -> Bool {
        do {
            try commitChanges(edit)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func commitChanges(_ edit: (inout Ledger) throws -> Void) throws {
        guard isDemo || !loadFailed else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Изменения недоступны, пока не откроется локальное хранилище."
            ])
        }
        var updated = book
        try edit(&updated)
        updated.accrueInterest()
        if !isDemo {
            try persistence.save(updated)
            personalBook = updated
            hasSavedPersonalBook = true
            refreshReminders()
            requestCloudSync()
        }
        book = updated
    }

    func connectReminders(_ reminders: ReminderCoordinator) {
        self.reminders = reminders
        refreshReminders()
    }

    func refreshReminders() {
        guard usesDefaultStorage, !loadFailed else { return }
        reminders?.update(book: personalBook)
    }

    func setDemo(_ value: Bool) {
        guard value != isDemo else { return }
        book = value ? .demo() : personalBook
        isDemo = value
    }

    func refreshInterest() {
        let now = Date()
        if !Calendar.current.isDate(now, inSameDayAs: today) { today = now }
        guard !isDemo, !loadFailed else { return }
        var updated = book
        updated.accrueInterest(through: now)
        guard updated != book else { return }
        commit { $0 = updated }
    }

    func setCloudSyncEnabled(_ enabled: Bool) {
        guard !cloudSyncRunning, !enabled || isCloudSyncAvailable else { return }
        cloudSyncEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "financeCloudSyncEnabled")
        cloudSyncMessage = nil
        if enabled { requestCloudSync() }
    }

    func selectDriveFolder(_ url: URL) throws {
        guard canChooseDriveFolder, !cloudSyncRunning else { return }
        let path = url.standardizedFileURL.path
        let priorSelection = driveFolder.flatMap { $0.path == path ? $0.baselineID : nil }
        let folder = DriveFolder(
            name: url.lastPathComponent,
            path: path,
            bookmark: try DriveLedgerSync.bookmark(for: url),
            baselineID: priorSelection ?? UUID()
        )
        let data = try PropertyListEncoder().encode(folder)
        UserDefaults.standard.set(data, forKey: DriveFolder.defaultsKey)
        driveFolder = folder
        lastCloudSync = nil
        setCloudSyncEnabled(true)
    }

    func requestCloudSync() {
        guard cloudSyncEnabled, isCloudSyncAvailable else { return }
        needsCloudSync = true
        guard cloudSyncTask == nil else { return }
        cloudSyncTask = Task { [weak self] in await self?.syncCloudUntilCurrent() }
    }

    func monitorCloudSync() async {
        while !Task.isCancelled {
            requestCloudSync()
            do {
                try await Task.sleep(for: .seconds(45))
            } catch {
                return
            }
        }
    }

    private var cloudBaselineURL: URL {
        let filename = driveFolder.map { "icloud-drive-baseline-\($0.baselineID.uuidString).json" }
            ?? "icloud-baseline.json"
        return persistence.url.deletingLastPathComponent().appending(path: filename)
    }

    private func cloudBaseline(at url: URL) throws -> LedgerSyncBaseline? {
        do {
            let bytes = try Data(contentsOf: url)
            return try JSONDecoder().decode(LedgerSyncBaseline.self, from: bytes)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private func syncCloudUntilCurrent() async {
        defer {
            cloudSyncTask = nil
            cloudSyncRunning = false
        }
        cloudSyncRunning = true
        while needsCloudSync && cloudSyncEnabled {
            needsCloudSync = false
            do {
                let local = personalBook
                let baselineURL = cloudBaselineURL
                let baseline = try cloudBaseline(at: baselineURL)
                let result: LedgerSyncBaseline?
                if let driveFolder {
                    result = try await driveSync.synchronize(
                        in: driveFolder.bookmark, local: local, hasLocalData: hasSavedPersonalBook, baseline: baseline
                    )
                } else {
                    result = try await cloudSync.synchronize(
                        local: local, hasLocalData: hasSavedPersonalBook, baseline: baseline
                    )
                }
                guard let result else {
                    cloudSyncMessage = "Записей в iCloud пока нет."
                    continue
                }

                let merged = personalBook == local
                    ? result.ledger
                    : try Ledger.reconcilingSync(local: personalBook, remote: result.ledger, baseline: local)
                if merged != personalBook || !hasSavedPersonalBook {
                    if baseline == nil && hasSavedPersonalBook {
                        let backup = persistence.url.deletingLastPathComponent()
                            .appending(path: "ledger-before-icloud.json")
                        if !FileManager.default.fileExists(atPath: backup.path) {
                            try LedgerPersistence(url: backup).save(personalBook)
                        }
                    }
                    try persistence.save(merged)
                    personalBook = merged
                    hasSavedPersonalBook = true
                    if !isDemo { book = merged }
                    refreshReminders()
                }
                if result != baseline {
                    try JSONEncoder().encode(result).write(to: baselineURL, options: .atomic)
                }
                if merged != result.ledger { needsCloudSync = true }
                lastCloudSync = .now
                cloudSyncMessage = nil
            } catch {
                cloudSyncMessage = error.localizedDescription
            }
        }
    }
}

enum FinancePage: String, CaseIterable {
    case overview, operations, plan, accounts, goals, debts, categories, analytics, advisor

    var title: String {
        switch self {
        case .overview: "Обзор"
        case .operations: "Операции"
        case .plan: "План-факт"
        case .accounts: "Счета"
        case .goals: "Цели"
        case .debts: "Долги"
        case .categories: "Категории"
        case .analytics: "Аналитика"
        case .advisor: "ИИ-помощник"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .operations: "arrow.left.arrow.right"
        case .plan: "calendar"
        case .accounts: "wallet.bifold"
        case .goals: "target"
        case .debts: "person.2"
        case .categories: "tag"
        case .analytics: "chart.xyaxis.line"
        case .advisor: "bubble.left"
        }
    }

    var tint: Color {
        switch self {
        case .overview: Palette.accent
        case .operations: Palette.color("blue")
        case .plan: Palette.accent
        case .analytics: Palette.color("cyan")
        case .accounts: Palette.color("blue")
        case .goals: Palette.amber
        case .debts: Palette.color("coral")
        case .categories: Palette.positive
        case .advisor: Palette.accent
        }
    }
}

enum FinanceAppearance: String {
    case white
    case black

    var symbol: String {
        self == .white ? "sun.max" : "moon"
    }

    var colorScheme: ColorScheme {
        self == .white ? .light : .dark
    }

    #if os(macOS)
    var windowAppearance: NSAppearance? {
        NSAppearance(named: self == .white ? .aqua : .darkAqua)
    }
    #endif
}

#if os(macOS)
private struct FinanceWindow: View {
    @ObservedObject var store: AppStore
    @ObservedObject var reminders: ReminderCoordinator
    let updates: ReleaseUpdateCoordinator
    @StateObject private var advisor = FinanceAdvisor()
    @AppStorage("financeAppearance") private var savedAppearance: FinanceAppearance?
    @AppStorage("financeSidebarWorkspaceExpanded") private var workspaceExpanded = true
    @AppStorage("financeSidebarMoneyExpanded") private var moneyExpanded = true
    @AppStorage("financeSidebarAccountsExpanded") private var accountsExpanded = true
    @State private var page: FinancePage = .overview
    @State private var editor: EditorRoute?
    @State private var showsAccountSidebarSettings = false
    @State private var showsCloudSettings = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isOverview: Bool { page == .overview }

    private var otherAppearance: FinanceAppearance {
        let current = savedAppearance ?? (colorScheme == .dark ? .black : .white)
        return current == .black ? .white : .black
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                header
                if page == .advisor {
                    FinanceAdvisorView(
                        advisor: advisor, connection: advisor.connection, store: store
                    )
                } else {
                    pageContent
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 12)
        .background(Palette.canvas)
        .foregroundStyle(Palette.text)
        .tint(Palette.accent)
        .sheet(item: $editor) { route in
            OperationEditor(route: route, store: store)
        }
        .sheet(isPresented: $showsAccountSidebarSettings) {
            AccountSidebarSettingsView(store: store)
        }
        .sheet(isPresented: $showsCloudSettings) {
            CloudSettingsView(store: store)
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
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            store.refreshReminders()
        }
        .onChange(of: reminders.destination, initial: true) { _, _ in
            if let destination = reminders.takeDestination() {
                if store.isDemo { store.setDemo(false) }
                select(destination)
            }
        }
        .onChange(of: savedAppearance, initial: true) { _, selected in
            NSApplication.shared.appearance = selected?.windowAppearance
        }
        .onChange(of: store.isDemo) { _, _ in
            advisor.resetConversation()
        }
        .preferredColorScheme(savedAppearance?.colorScheme)
    }

    private var pageContent: some View {
        ScrollView {
            VStack(spacing: isOverview ? 16 : 11) {
                if store.isDemo { demoBanner }
                switch page {
                case .overview:
                    OverviewScreen(book: store.book, isDemo: store.isDemo, today: store.today, select: select) {
                        editor = $0
                    } showDemo: {
                        store.setDemo(true)
                    }
                case .analytics:
                    AnalyticsScreen(book: store.book, today: store.today)
                default:
                    LibraryScreen(page: page, store: store) { editor = $0 }
                        .id(page)
                }
            }
            .frame(maxWidth: 1320)
            .padding(.horizontal, isOverview ? 32 : 26)
            .padding(.top, 5)
            .padding(.bottom, isOverview ? 18 : 12)
            .frame(maxWidth: .infinity)
        }
        .id(page)
    }

    private var sidebar: some View {
        let outline = RoundedRectangle(cornerRadius: 16)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                appMark
                Text("Финансы")
                    .font(.system(size: 21, weight: .semibold))
                    .tracking(-0.7)
            }
            .padding(.leading, 7)
            .padding(.bottom, 14)
            .accessibilityAddTraits(.isHeader)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    navigationGroup(
                        "Рабочее пространство", [.overview, .operations, .plan, .analytics, .advisor],
                        isExpanded: $workspaceExpanded
                    )
                    navigationGroup("Мои деньги", [.goals, .debts, .categories], isExpanded: $moneyExpanded)
                }
                .padding(.bottom, 1)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(.bottom, 10)

            sidebarAccounts.padding(.bottom, 10)

            if store.isDemo {
                Button {
                    store.setDemo(false)
                    select(.overview)
                } label: {
                    Label("К моим финансам", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(FinanceButtonStyle())
                .padding(.bottom, 10)
            } else {
                Menu {
                    Button("Посмотреть пример…") { store.setDemo(true); select(.overview) }
                    Button("Синхронизация iCloud Drive…") { showsCloudSettings = true }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: store.cloudSyncEnabled ? "icloud" : "lock")
                            .foregroundStyle(Palette.accent)
                        Text(store.cloudSyncEnabled ? (store.driveFolderName == nil ? "iCloud" : "iCloud Drive")
                             : "На этом Mac")
                            .foregroundStyle(Palette.muted)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 11, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .help("Хранилище, iCloud и демонстрационный пример")
            }

            ReleaseUpdateButton(updates: updates)
                .padding(.top, store.isDemo ? 0 : 10)
        }
        .padding(.top, 18)
        .padding(.horizontal, 14)
        .padding(.bottom, 18)
        .frame(width: 211)
        .background(Palette.sidebar, in: outline)
        .overlay {
            outline.strokeBorder(Palette.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .padding(.leading, 10)
    }

    private var sidebarAccounts: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Button { select(.accounts) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: FinancePage.accounts.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(FinancePage.accounts.tint)
                        Text(FinancePage.accounts.title)
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .contentShape(.rect)
                }
                .buttonStyle(NavigationButtonStyle(selected: page == .accounts, tint: FinancePage.accounts.tint))
                .accessibilityAddTraits(page == .accounts ? .isSelected : [])
                .help("Открыть счета")

                Button {
                    showsAccountSidebarSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.faint)
                        .frame(width: 26, height: 28)
                        .contentShape(.rect)
                }
                .buttonStyle(RowHighlightStyle())
                .accessibilityLabel("Настроить блок счетов")
                .help("Настроить блок счетов")

                sidebarDisclosure("Остатки по счетам", isExpanded: $accountsExpanded) { expanded in
                    disclosureChevron(expanded)
                        .frame(width: 28, height: 28)
                        .contentShape(.rect)
                }
            }

            if accountsExpanded {
                sidebarBalances
            }
        }
        .padding(3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Palette.line)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Текущие остатки по счетам")
    }

    @ViewBuilder
    private var sidebarBalances: some View {
        let book = store.book
        let active = book.activeAccounts
        let settings = book.accountSidebarSettings?.normalized(for: active) ?? AccountSidebarSettings()
        let accounts = settings.visibleAccounts(in: active)
        if accounts.isEmpty && settings.groups.isEmpty {
            Text(active.isEmpty ? "Нет счетов" : "Нет отображаемых счетов")
                .font(.system(size: 11))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
        } else {
            Rectangle().fill(Palette.line)
                .frame(height: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .accessibilityHidden(true)
            let balances = book.balances(through: store.today)
            let rows = VStack(spacing: 0) {
                ForEach(settings.groups) { group in
                    sidebarBalanceRow(group.name, icon: "square.stack", tint: Palette.accent,
                                      balance: group.balance(in: balances))
                }
                ForEach(accounts) { account in
                    sidebarBalanceRow(account.name, icon: account.icon, tint: Palette.color(account.color),
                                      balance: balances[account.id, default: 0])
                }
            }
            if accounts.count + settings.groups.count <= 3 {
                rows
            } else {
                ScrollView { rows }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 108)
            }
        }
    }

    private func sidebarBalanceRow(_ title: String, icon: String, tint: Color, balance: Money) -> some View {
        let balanceLabel = rub(balance)
        return HStack(spacing: 6) {
            FinanceIcon(icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(balanceLabel)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(balance < 0 ? Palette.negative : Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .layoutPriority(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .frame(minHeight: 25)
        .help("\(title) · \(balanceLabel)")
        .accessibilityElement(children: .combine)
    }

    private var appMark: some View {
        Group {
            if let icon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 43, height: 43)
            } else {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 35, height: 35)
                    .foregroundStyle(Palette.heroText)
                    .background(Palette.heroStart, in: RoundedRectangle(cornerRadius: 10))
                    .padding(4)
            }
        }
        .accessibilityHidden(true)
    }

    private func navigationGroup(_ name: String, _ pages: [FinancePage], isExpanded: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            sidebarDisclosure(name, isExpanded: isExpanded) { expanded in
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.faint)
                    Spacer(minLength: 0)
                    disclosureChevron(expanded)
                }
                .padding(.horizontal, 10)
                .frame(height: 20)
                .contentShape(.rect)
            }
            .accessibilityAddTraits(.isHeader)

            if isExpanded.wrappedValue {
                ForEach(pages, id: \.self) { item in
                    Button { select(item) } label: {
                        HStack(spacing: 11) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(item.tint)
                                .frame(width: 19)
                            Text(item.title).font(.system(size: 13, weight: page == item ? .semibold : .medium))
                            Spacer(minLength: 0)
                            if page == item {
                                Circle().fill(item.tint)
                                    .frame(width: 5, height: 5)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .contentShape(.rect)
                    }
                    .buttonStyle(NavigationButtonStyle(selected: page == item, tint: item.tint))
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
        }
    }

    private func sidebarDisclosure<Label: View>(
        _ name: String, isExpanded: Binding<Bool>, @ViewBuilder label: (Bool) -> Label
    ) -> some View {
        let expanded = isExpanded.wrappedValue
        let action = expanded ? "Свернуть" : "Развернуть"
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            label(expanded)
        }
        .buttonStyle(RowHighlightStyle())
        .accessibilityLabel(name)
        .accessibilityValue(expanded ? "Развёрнуто" : "Свёрнуто")
        .help("\(action) «\(name)»")
    }

    private func disclosureChevron(_ expanded: Bool) -> some View {
        Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Palette.faint)
            .frame(width: 12, height: 12)
            .accessibilityHidden(true)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            headerRow
            if isOverview {
                Text("Доступные деньги, ближайшие платежи и прогноз")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
            }
        }
        .frame(maxWidth: 1320, alignment: .leading)
        .padding(.horizontal, isOverview ? 32 : 26)
        .padding(.bottom, isOverview ? 15 : 10)
        .frame(maxWidth: .infinity)
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(page.title)
                .font(.system(size: isOverview ? 34 : 26, weight: .semibold))
                .tracking(isOverview ? -1.35 : -0.75)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 10)
                .frame(height: 42)
                .contentShape(.rect)
                .gesture(WindowDragGesture())
            if isOverview {
                HStack(spacing: 7) {
                    Image(systemName: "calendar")
                    Text(monthTitle(store.today))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Palette.sidebar, in: Capsule())
                .accessibilityLabel("Текущий месяц, \(monthTitle(store.today))")
            }

            Button {
                editor = .new()
            } label: {
                Label("Операция", systemImage: "plus")
                    .padding(.horizontal, 8)
                    .foregroundStyle(Palette.onSolidAccent)
            }
            .buttonStyle(.glassProminent)
            .controlSize(isOverview ? .large : .regular)
            .tint(Palette.solidAccent)
            .keyboardShortcut("n", modifiers: .command)
            .help("Добавить операцию (⌘N)")

            ReminderSettingsButton(reminders: reminders)

            let theme = otherAppearance
            let themeLabel = theme == .white ? "Включить белую тему" : "Включить чёрную тему"
            Button {
                savedAppearance = theme
            } label: {
                Image(systemName: theme.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 30, height: 30)
                    .contentShape(.rect)
            }
            .buttonStyle(RowHighlightStyle())
            .accessibilityLabel(themeLabel)
            .help(themeLabel)
        }
    }

    private var demoBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "eye").foregroundStyle(Palette.accent)
            Text("Пример с вымышленными данными")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Button("Закрыть пример") { store.setDemo(false) }
                .buttonStyle(FinanceButtonStyle())
        }
        .padding(.leading, 13)
        .padding(.trailing, 5)
        .padding(.vertical, 4)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 13))
    }

    private func select(_ item: FinancePage) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { page = item }
    }
}

private struct NavigationButtonStyle: ButtonStyle {
    let selected: Bool
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, selected: selected, tint: tint)
    }

    private struct Row: View {
        let configuration: Configuration
        let selected: Bool
        let tint: Color
        @Environment(\.colorScheme) private var colorScheme
        @State private var hovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(selected ? Palette.text : Palette.muted)
                .background(background, in: RoundedRectangle(cornerRadius: 9))
                .opacity(configuration.isPressed ? 0.72 : 1)
                .onHover { hovered = $0 }
        }

        private var background: Color {
            if colorScheme == .dark {
                if selected { return Palette.raised }
                return hovered ? Palette.surface : .clear
            }
            return tint.opacity(selected ? 0.17 : hovered ? 0.09 : 0)
        }
    }
}
#endif
