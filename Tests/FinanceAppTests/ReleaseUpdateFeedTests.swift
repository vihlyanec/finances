#if os(macOS)
@testable import FinanceApp
import Foundation
import Testing

private func releaseData(
    tag: String,
    draft: Bool = false,
    prerelease: Bool = false,
    assetName: String = "Finances-macOS.zip",
    assetState: String = "uploaded"
) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "tag_name": tag,
        "draft": draft,
        "prerelease": prerelease,
        "assets": [[
            "name": assetName,
            "state": assetState,
            "browser_download_url": "https://example.com/untrusted.zip"
        ]]
    ])
}

@Test func offersNewerVersionFromFixedGitHubAssetURL() throws {
    let feed = try ReleaseUpdateFeed(repository: "owner/repo", installedVersion: "1.9.9")
    let update = try #require(try feed.update(from: releaseData(tag: "v1.10.0")))
    #expect(update.version == "1.10.0")
    #expect(update.downloadURL.absoluteString == "https://github.com/owner/repo/releases/download/v1.10.0/Finances-macOS.zip")
}

@Test func ignoresOlderInstalledOrUnpublishedReleases() throws {
    let feed = try ReleaseUpdateFeed(repository: "owner/repo", installedVersion: "1.10.0")
    #expect(try feed.update(from: releaseData(tag: "v1.9.9")) == nil)
    #expect(try feed.update(from: releaseData(tag: "v1.10.0")) == nil)
    #expect(try feed.update(from: releaseData(tag: "v1.11.0", draft: true)) == nil)
    #expect(try feed.update(from: releaseData(tag: "v1.11.0-beta.1", prerelease: true)) == nil)
}

@Test func rejectsInvalidFeedConfigurationAndIncompleteReleases() throws {
    #expect(throws: (any Error).self) {
        try ReleaseUpdateFeed(repository: "owner/..", installedVersion: "1.10.0")
    }
    #expect(throws: (any Error).self) {
        try ReleaseUpdateFeed(repository: "owner/repo", installedVersion: "1.10")
    }
    let feed = try ReleaseUpdateFeed(repository: "owner/repo", installedVersion: "1.10.0")
    #expect(throws: (any Error).self) {
        try feed.update(from: releaseData(tag: "v1.11.0/files"))
    }
    #expect(throws: (any Error).self) {
        try feed.update(from: releaseData(tag: "v1.11.0", assetName: "Source.zip"))
    }
    #expect(throws: (any Error).self) {
        try feed.update(from: releaseData(tag: "v1.11.0", assetState: "starter"))
    }
}
#endif
