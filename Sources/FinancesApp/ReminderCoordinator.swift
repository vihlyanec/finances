#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
import FinanceCore
import SwiftUI
import UserNotifications

enum ReminderPermission {
    case checking, available, needsPermission, blocked, unavailable
}

@MainActor
final class ReminderCoordinator: NSObject, UNUserNotificationCenterDelegate, ObservableObject {
    #if os(macOS)
    static let platformName = "macOS"
    #elseif os(iOS)
    static let platformName = "iOS"
    #endif

    @Published private(set) var permission: ReminderPermission = .checking
    @Published private(set) var enabled = UserDefaults.standard.object(forKey: "financeRemindersEnabled") as? Bool ?? true
    @Published private(set) var isRequestingPermission = false
    @Published private(set) var error: String?
    @Published private(set) var destination: FinancePage?

    private static let identifierPrefix = "finance.reminder."
    private var center: UNUserNotificationCenter?
    private var ledger: Ledger?
    private var syncTask: Task<Void, Never>?
    private var needsSync = false

    private func start() {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else {
            permission = .unavailable
            return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        self.center = center
        refresh()
    }

    func update(book: Ledger?) {
        ledger = book
        refresh()
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        UserDefaults.standard.set(enabled, forKey: "financeRemindersEnabled")
        refresh()
    }

    func requestPermission() {
        guard let center, !isRequestingPermission else { return }
        isRequestingPermission = true
        error = nil
        Task {
            defer { isRequestingPermission = false }
            do {
                if try await center.requestAuthorization(options: [.alert, .sound]) {
                    setEnabled(true)
                } else {
                    refresh()
                }
            } catch {
                self.error = "Не удалось запросить разрешение \(Self.platformName)."
            }
        }
    }

    func openSystemSettings() {
        #if os(macOS)
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
        #elseif os(iOS)
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(url)
        #endif
    }

    func refresh() {
        needsSync = true
        guard syncTask == nil, center != nil else { return }
        syncTask = Task { [weak self] in await self?.syncUntilCurrent() }
    }

    func takeDestination() -> FinancePage? {
        defer { destination = nil }
        return destination
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let route = response.notification.request.content.userInfo["page"] as? String,
              let page = FinancePage(rawValue: route) else { return }
        await MainActor.run { destination = page }
    }

    private func syncUntilCurrent() async {
        defer { syncTask = nil }
        while needsSync {
            needsSync = false
            await sync()
        }
    }

    private func sync() async {
        guard let center else { return }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: permission = .needsPermission
        case .denied: permission = .blocked
        case .authorized, .provisional: permission = .available
        #if os(iOS)
        case .ephemeral: permission = .available
        #endif
        @unknown default: permission = .unavailable
        }
        guard !needsSync, !enabled || (permission == .available && ledger != nil) else { return }

        let pending = await center.pendingNotificationRequests().filter {
            $0.identifier.hasPrefix(Self.identifierPrefix)
        }
        guard !needsSync else { return }
        let desired: [UNNotificationRequest]
        if enabled, let ledger {
            desired = requests(for: ledger, now: .now, calendar: .current)
        } else {
            desired = []
        }
        let desiredIDs = Set(desired.map(\.identifier))
        let stale = pending.map(\.identifier).filter { !desiredIDs.contains($0) }
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }

        let existing = Dictionary(pending.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        var failed = false
        for request in desired {
            guard !needsSync else { return }
            if let current = existing[request.identifier], equivalent(current, request) { continue }
            guard (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() != nil else {
                if existing[request.identifier] != nil {
                    center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
                }
                continue
            }
            do {
                try await center.add(request)
            } catch {
                failed = true
            }
        }
        error = failed ? "Не удалось поставить часть напоминаний в очередь \(Self.platformName)." : nil
    }

    private func equivalent(_ current: UNNotificationRequest, _ desired: UNNotificationRequest) -> Bool {
        guard let currentTrigger = current.trigger as? UNCalendarNotificationTrigger,
              let desiredTrigger = desired.trigger as? UNCalendarNotificationTrigger else { return false }
        return currentTrigger.dateComponents == desiredTrigger.dateComponents
            && current.content.title == desired.content.title
            && current.content.body == desired.content.body
            && current.content.userInfo["page"] as? String == desired.content.userInfo["page"] as? String
    }

    private func requests(for ledger: Ledger, now: Date, calendar: Calendar) -> [UNNotificationRequest] {
        let today = calendar.startOfDay(for: now)
        let repeatLimit = calendar.date(byAdding: .day, value: 90, to: today) ?? today
        let upcoming = ledger.reminders(from: today, through: .distantFuture, repeatingThrough: repeatLimit, calendar: calendar)
        let byDay = Dictionary(grouping: upcoming, by: \.date)
        return byDay.keys.sorted().lazy.compactMap { day in
            guard let due = byDay[day],
                  let delivery = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day),
                  calendar.isDate(delivery, inSameDayAs: day) else { return nil }
            var components = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: delivery)
            components.calendar = calendar
            components.timeZone = calendar.timeZone
            let id = Self.identifierPrefix + String(day.timeIntervalSinceReferenceDate)
            return UNNotificationRequest(
                identifier: id,
                content: Self.content(for: due),
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )
        }.prefix(60).map { $0 }
    }

    private static func content(for due: [LedgerReminder]) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        let incomes = due.filter { $0.kind == .income }.count
        let expenses = due.filter { $0.kind == .expense }.count
        let debts = due.count - incomes - expenses
        let page: FinancePage = debts == 0 ? .plan : debts == due.count ? .debts : .overview
        content.userInfo = ["page": page.rawValue]
        content.sound = .default
        if due.count == 1, let item = due.first {
            content.title = switch item.kind {
            case .income: "Ожидается доход"
            case .expense: "Запланирован расход"
            case .debtOwed: "Пора вернуть долг"
            case .debtReceivable: "Ожидается возврат долга"
            }
            content.body = "\(item.title) · \(rub(item.amount))"
        } else {
            content.title = "Финансовые напоминания на сегодня"
            content.body = [("Доходы", incomes), ("Расходы", expenses), ("Долги", debts)]
                .filter { $0.1 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
        }
        return content
    }
}

#if os(macOS)
extension ReminderCoordinator: NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        start()
    }
}
#elseif os(iOS)
extension ReminderCoordinator: UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        start()
        return true
    }
}
#endif
