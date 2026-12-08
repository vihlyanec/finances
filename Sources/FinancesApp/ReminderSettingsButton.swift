import SwiftUI

@MainActor
struct ReminderSettingsButton: View {
    @ObservedObject var reminders: ReminderCoordinator
    var showsLabel = false
    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen.toggle()
            if isOpen { reminders.refresh() }
        } label: {
            if showsLabel {
                Label {
                    Text("Напоминания").foregroundStyle(Palette.text)
                } icon: {
                    bell
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            } else {
                bell
                    .frame(width: FinanceLayout.isPhone ? 44 : 30, height: FinanceLayout.isPhone ? 44 : 30)
                    .contentShape(.rect)
            }
        }
        .buttonStyle(RowHighlightStyle())
        .accessibilityLabel("Напоминания")
        .accessibilityValue(isActive ? "Включены" : "Выключены")
        .help("Напоминания")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            settings
            #if os(iOS)
                .presentationDetents([.height(220), .medium])
            #endif
        }
    }

    private var bell: some View {
        Image(systemName: isActive ? "bell.fill" : "bell")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(isActive ? Palette.accent : Palette.muted)
    }

    private var isActive: Bool {
        if case .available = reminders.permission { return reminders.enabled }
        return false
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Напоминания")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)

            permissionControls

            Text("В 09:00 по местному времени. В одном уведомлении — доходы, расходы и долги к возврату за день.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)

            if let error = reminders.error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .background(Palette.surface)
    }

    @ViewBuilder
    private var permissionControls: some View {
        switch reminders.permission {
        case .checking:
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                Text("Проверяем разрешение \(ReminderCoordinator.platformName)…")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
        case .available:
            Toggle("Уведомления \(ReminderCoordinator.platformName)", isOn: Binding(
                get: { reminders.enabled },
                set: { reminders.setEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.text)
            .tint(Palette.accent)
        case .needsPermission:
            Button(reminders.isRequestingPermission ? "Ожидаем разрешение…" : "Разрешить уведомления") {
                reminders.requestPermission()
            }
            .buttonStyle(FinanceButtonStyle(primary: true))
            .disabled(reminders.isRequestingPermission)
        case .blocked:
            Text("Уведомления отключены в настройках \(ReminderCoordinator.platformName).")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
            Button("Открыть настройки \(ReminderCoordinator.platformName)") {
                reminders.openSystemSettings()
            }
            .buttonStyle(FinanceButtonStyle())
        case .unavailable:
            Text("Уведомления \(ReminderCoordinator.platformName) недоступны.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
        }
    }
}
