import SwiftUI
import UniformTypeIdentifiers

struct CloudSettingsView: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var choosingFolder = false
    @State private var folderError: String?

    var body: some View {
        settings
            .tint(Palette.accent)
            .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
                do {
                    try store.selectDriveFolder(result.get())
                } catch let error as CocoaError where error.code == .userCancelled {
                    return
                } catch {
                    folderError = error.localizedDescription
                }
            }
    }

    private var settings: some View {
        #if os(iOS)
        NavigationStack {
            Form {
                Section {
                    if let name = store.driveFolderName {
                        Label(name, systemImage: "folder")
                            .accessibilityLabel("Папка iCloud Drive, \(name)")
                    }
                    Button {
                        folderError = nil
                        choosingFolder = true
                    } label: {
                        Text(store.driveFolderName == nil ? "Выбрать папку" : "Сменить папку")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .disabled(!store.canChooseDriveFolder || store.cloudSyncRunning)
                    if let folderError {
                        Text(folderError)
                            .foregroundStyle(Palette.negative)
                            .font(.subheadline)
                    }
                } header: {
                    Text("Папка iCloud Drive")
                } footer: {
                    Text("Выбери одну и ту же папку в iCloud Drive на Mac и iPhone. Начни с устройства, на котором уже есть книга.")
                }

                if store.isCloudSyncAvailable {
                    Section {
                        Toggle(store.driveFolderName == nil ? "Синхронизация через CloudKit" : "Автосинхронизация",
                               isOn: Binding(get: { store.cloudSyncEnabled }, set: store.setCloudSyncEnabled))
                            .disabled(store.cloudSyncRunning)
                        if store.cloudSyncEnabled {
                            if store.cloudSyncRunning {
                                HStack(spacing: 12) {
                                    ProgressView()
                                    Text("Синхронизирую записи…")
                                }
                                .frame(minHeight: 44)
                            } else {
                                Button {
                                    store.requestCloudSync()
                                } label: {
                                    Text("Синхронизировать сейчас")
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(.rect)
                                }
                            }
                        }
                    } footer: {
                        if store.cloudSyncEnabled && !store.cloudSyncRunning {
                            VStack(alignment: .leading, spacing: 4) {
                                if let message = store.cloudSyncMessage { Text(message) }
                                if let lastSync = store.lastCloudSync {
                                    Text("Последняя проверка \(lastSync.formatted(date: .abbreviated, time: .shortened))")
                                }
                            }
                        }
                    }
                }
            }
            .environment(\.locale, Locale(identifier: "ru_RU"))
            .navigationTitle("Синхронизация")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        #else
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Glyph("icloud", size: 31)
                Text("Синхронизация iCloud Drive")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button("Готово") { dismiss() }
                    .buttonStyle(FinanceButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }

            Text("Выбери одну и ту же папку в iCloud Drive на Mac и iPhone. Начни с устройства, на котором уже есть книга.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                if let folderName = store.driveFolderName {
                    Label(folderName, systemImage: "folder")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .accessibilityLabel("Папка iCloud Drive, \(folderName)")
                    Spacer(minLength: 4)
                }
                Button(store.driveFolderName == nil ? "Выбрать папку…" : "Сменить папку…") {
                    folderError = nil
                    choosingFolder = true
                }
                .buttonStyle(FinanceButtonStyle())
                .disabled(!store.canChooseDriveFolder || store.cloudSyncRunning)
            }

            if let folderError {
                Text(folderError)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.isCloudSyncAvailable {
                Toggle(store.driveFolderName == nil ? "Синхронизировать через CloudKit" : "Синхронизировать автоматически",
                       isOn: Binding(get: { store.cloudSyncEnabled }, set: store.setCloudSyncEnabled))
                    .toggleStyle(.switch)
                    .disabled(store.cloudSyncRunning)
            }

            if store.cloudSyncEnabled && store.isCloudSyncAvailable {
                if store.cloudSyncRunning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Синхронизирую записи…")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                } else {
                    if let message = store.cloudSyncMessage {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let lastSync = store.lastCloudSync {
                        Text("Последняя проверка \(lastSync.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                    }
                    Button("Синхронизировать сейчас") { store.requestCloudSync() }
                        .buttonStyle(FinanceButtonStyle())
                }
            }
        }
        .padding(18)
        .frame(width: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.canvas)
        .foregroundStyle(Palette.text)
        #endif
    }
}
