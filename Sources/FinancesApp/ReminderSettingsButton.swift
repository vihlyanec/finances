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
        #if os(macOS)
        .buttonStyle(RowHighlightStyle())
        #endif
        .accessibilityLabel("Напоминания")
        .accessibilityValue(isActive ? "Включены" : "Выключены")
        .help("Напоминания")
        #if os(iOS)
        .sheet(isPresented: $isOpen) {
            NavigationStack {
                ScrollView {
                    settings
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(Palette.surface)
                .navigationTitle("Напоминания")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") { isOpen = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        #else
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            settings
        }
        #endif
    }

    private var bell: some View {
        Image(systemName: isActive ? "bell.fill" : "bell")
            .font(FinanceLayout.isPhone ? .title3 : .system(size: 14, weight: .medium))
            .foregroundStyle(isActive ? Palette.accent : Palette.muted)
    }

    private var isActive: Bool {
        if case .available = reminders.permission { return reminders.enabled }
        return false
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: FinanceLayout.isPhone ? 16 : 10) {
            #if os(macOS)
            Text("Напоминания")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            #endif

            permissionControls

            Text("В 09:00 по местному времени. В одном уведомлении — доходы, расходы и долги к возврату за день.")
                .font(detailFont)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)

            if let error = reminders.error {
                Text(error)
                    .font(detailFont)
                    .foregroundStyle(Palette.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(FinanceLayout.isPhone ? 16 : 14)
        #if os(iOS)
        .frame(maxWidth: .infinity, alignment: .leading)
        #else
        .frame(width: 300, alignment: .leading)
        #endif
        .background(Palette.surface)
    }

    private var detailFont: Font { FinanceLayout.isPhone ? .subheadline : .system(size: 12) }

    @ViewBuilder
    private var permissionControls: some View {
        switch reminders.permission {
        case .checking:
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                Text("Проверяем разрешение \(ReminderCoordinator.platformName)…")
                    .font(detailFont)
                    .foregroundStyle(Palette.muted)
            }
        case .available:
            Toggle("Уведомления \(ReminderCoordinator.platformName)", isOn: Binding(
                get: { reminders.enabled },
                set: { reminders.setEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(FinanceLayout.isPhone ? .regular : .small)
            .font(FinanceLayout.isPhone ? .body : .system(size: 12, weight: .medium))
            .frame(minHeight: FinanceLayout.isPhone ? 44 : nil)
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
                .font(detailFont)
                .foregroundStyle(Palette.muted)
            Button("Открыть настройки \(ReminderCoordinator.platformName)") {
                reminders.openSystemSettings()
            }
            .buttonStyle(FinanceButtonStyle())
        case .unavailable:
            Text("Уведомления \(ReminderCoordinator.platformName) недоступны.")
                .font(detailFont)
                .foregroundStyle(Palette.muted)
        }
    }
}
