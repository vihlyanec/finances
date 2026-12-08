#if os(macOS)
import Foundation
import SwiftUI

struct ReleaseUpdateFeed {
    struct Update: Equatable {
        let version: String
        let downloadURL: URL
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
        }

        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    private static let assetName = "Finances-macOS.zip"
    private let repository: String
    private let installedVersion: [Int]

    init(repository: String?, installedVersion: String?) throws {
        guard let repository,
              repository.wholeMatch(of: /[A-Za-z0-9-]+\/[A-Za-z0-9_.-]+/) != nil,
              let name = repository.split(separator: "/").last, name != ".", name != ".." else {
            throw ReleaseUpdateError.unconfigured
        }
        guard let installedVersion, let version = Self.parseVersion(installedVersion) else {
            throw ReleaseUpdateError.invalidVersion
        }
        self.repository = repository
        self.installedVersion = version
    }

    func latestUpdate() async throws -> Update? {
        guard let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw ReleaseUpdateError.unconfigured
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, response.url == endpoint else {
            throw ReleaseUpdateError.invalidResponse
        }
        switch response.statusCode {
        case 200: return try update(from: data)
        case 404: throw ReleaseUpdateError.releaseUnavailable
        default: throw ReleaseUpdateError.serviceUnavailable(response.statusCode)
        }
    }

    func update(from data: Data) throws -> Update? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(Release.self, from: data)
        guard !release.draft, !release.prerelease else { return nil }
        let tag = release.tagName
        let version = String(tag.dropFirst())
        guard tag.first == "v", let components = Self.parseVersion(version) else {
            throw ReleaseUpdateError.invalidVersion
        }
        guard installedVersion.lexicographicallyPrecedes(components) else { return nil }
        guard release.assets.contains(where: { $0.name == Self.assetName && $0.state == "uploaded" }) else {
            throw ReleaseUpdateError.missingMacBuild
        }

        guard let url = URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(Self.assetName)") else {
            throw ReleaseUpdateError.invalidResponse
        }
        return Update(version: version, downloadURL: url)
    }

    private static func parseVersion(_ value: String) -> [Int]? {
        guard value.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil else { return nil }
        let parts = value.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 ? parts : nil
    }
}

private enum ReleaseUpdateError: LocalizedError {
    case unconfigured, invalidVersion, invalidResponse, releaseUnavailable, missingMacBuild
    case serviceUnavailable(Int)

    var errorDescription: String? {
        switch self {
        case .unconfigured: "В этой сборке не указан репозиторий обновлений."
        case .invalidVersion: "Не удалось прочитать номер версии."
        case .invalidResponse: "GitHub вернул неожиданный ответ."
        case .releaseUnavailable: "Публичный релиз пока недоступен."
        case .missingMacBuild: "В новом релизе пока нет архива для Mac."
        case .serviceUnavailable(let status): "GitHub вернул ошибку HTTP \(status)."
        }
    }
}

@MainActor
final class ReleaseUpdateCoordinator: ObservableObject {
    struct Notice {
        let title: String
        let message: String
        var downloadURL: URL? = nil
    }

    @Published var notice: Notice?
    @Published private(set) var isChecking = false
    @Published private(set) var availableUpdate: ReleaseUpdateFeed.Update?
    let installedVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private var nextAutomaticCheck = Date.distantPast
    private var lastOfferedVersion: String?
    private var userRequestedResult = false

    func monitor() async {
        while !Task.isCancelled {
            if Date.now >= nextAutomaticCheck {
                await check(manually: false)
            }
            do {
                try await Task.sleep(for: .seconds(3600))
            } catch {
                return
            }
        }
    }

    func openUpdates() async {
        if let availableUpdate {
            offer(availableUpdate)
        } else {
            await check(manually: true)
        }
    }

    func check(manually: Bool) async {
        if manually { userRequestedResult = true }
        guard !isChecking else { return }
        isChecking = true
        defer {
            isChecking = false
            userRequestedResult = false
        }

        do {
            let feed = try ReleaseUpdateFeed(
                repository: Bundle.main.object(forInfoDictionaryKey: "FinancesUpdateRepository") as? String,
                installedVersion: installedVersion
            )
            let update = try await feed.latestUpdate()
            try Task.checkCancellation()
            availableUpdate = update
            nextAutomaticCheck = Date.now.addingTimeInterval(24 * 3600)
            if let update {
                if userRequestedResult || update.version != lastOfferedVersion { offer(update) }
            } else if userRequestedResult {
                let message = installedVersion.map { "У вас установлена актуальная версия \($0)." }
                    ?? "У вас установлена актуальная версия."
                notice = Notice(title: "Обновлений нет", message: message)
            }
        } catch {
            guard !Task.isCancelled else { return }
            nextAutomaticCheck = Date.now.addingTimeInterval(3600)
            if userRequestedResult {
                let message = (error as? ReleaseUpdateError)?.errorDescription
                    ?? "Не удалось получить данные о релизе с GitHub. Повторите попытку позже."
                notice = Notice(title: "Не удалось проверить обновления", message: message)
            }
        }
    }

    private func offer(_ update: ReleaseUpdateFeed.Update) {
        lastOfferedVersion = update.version
        notice = Notice(
            title: "Доступна версия \(update.version)",
            message: "Скачайте и распакуйте ZIP. В «Финансах» нажмите ⌘Q, затем замените приложение в «Программах» новой копией и откройте его снова. Ваши записи сохранятся.",
            downloadURL: update.downloadURL
        )
    }
}

struct ReleaseUpdateButton: View {
    @ObservedObject var updates: ReleaseUpdateCoordinator

    var body: some View {
        let available = updates.availableUpdate
        return Button {
            Task { await updates.openUpdates() }
        } label: {
            HStack(spacing: 6) {
                Label("Обновления", systemImage: "arrow.down.circle")
                Spacer(minLength: 4)
                if updates.isChecking {
                    ProgressView().controlSize(.small)
                } else if let version = available?.version ?? updates.installedVersion {
                    Text(version)
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(available == nil ? Palette.muted : Palette.onSolidAccent)
                }
            }
            .lineLimit(1)
        }
        .buttonStyle(FinanceButtonStyle(primary: available != nil))
        .disabled(updates.isChecking)
        .accessibilityLabel("Обновления")
        .accessibilityValue(status)
        .help(available == nil ? "Проверить обновления" : "Скачать новую версию")
    }

    private var status: String {
        if updates.isChecking { return "Проверка обновлений" }
        if let update = updates.availableUpdate { return "Доступна версия \(update.version)" }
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
                Task { await updates.check(manually: true) }
            }
            .disabled(updates.isChecking)
        }
    }
}
#endif
