#if os(macOS)
import Combine
import Foundation
import Sparkle
import SwiftUI

enum ReleaseUpdateConfiguration {
    static func isValid(feedURL: String?, publicKey: String?) -> Bool {
        guard let feedURL, let url = URL(string: feedURL), url.scheme == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil, let publicKey else { return false }
        return Data(base64Encoded: publicKey)?.count == 32
    }
}

@MainActor
final class ReleaseUpdateCoordinator: NSObject, ObservableObject, SPUUpdaterDelegate {
    @Published private(set) var canCheck = false
    @Published private(set) var availableVersion: String?
    let installedVersion: String?
    private(set) var status = "Канал обновлений доступен в релизной сборке."

    private var controller: SPUStandardUpdaterController?
    private var readiness: AnyCancellable?

    init(bundle: Bundle = .main) {
        installedVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        super.init()

        guard ReleaseUpdateConfiguration.isValid(
            feedURL: bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            publicKey: bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        ) else { return }

        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
        )
        do {
            try controller.updater.start()
            self.controller = controller
            status = "Проверить обновления"
            readiness = controller.updater.publisher(for: \.canCheckForUpdates).sink { [weak self] canCheck in
                MainActor.assumeIsolated { self?.canCheck = canCheck }
            }
        } catch {
            status = "Не удалось включить обновления. \(error.localizedDescription)"
        }
    }

    func check() {
        guard canCheck else { return }
        controller?.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        availableVersion = item.displayVersionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        availableVersion = nil
    }
}

struct ReleaseUpdateButton: View {
    @ObservedObject var updates: ReleaseUpdateCoordinator

    var body: some View {
        Button(action: updates.check) {
            HStack(spacing: 6) {
                Label("Обновления", systemImage: "arrow.down.circle")
                Spacer(minLength: 4)
                if let version = updates.availableVersion ?? updates.installedVersion {
                    Text(version)
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(updates.availableVersion == nil ? Palette.muted : Palette.onSolidAccent)
                }
            }
            .lineLimit(1)
        }
        .buttonStyle(FinanceButtonStyle(primary: updates.availableVersion != nil))
        .disabled(!updates.canCheck)
        .accessibilityLabel("Обновления")
        .accessibilityValue(accessibilityStatus)
        .help(updates.status)
    }

    private var accessibilityStatus: String {
        if let version = updates.availableVersion { return "Доступна версия \(version)" }
        return updates.installedVersion.map { "Установлена версия \($0)" } ?? ""
    }
}

struct ReleaseUpdateCommands: Commands {
    @ObservedObject var updates: ReleaseUpdateCoordinator
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Проверить обновления…") {
                openWindow(id: "main")
                updates.check()
            }
            .disabled(!updates.canCheck)
        }
    }
}
#endif
