#if os(macOS)
@testable import FinanceApp
import Foundation
import Testing

private let publicKey = Data(repeating: 1, count: 32).base64EncodedString()
private let feedURL = "https://github.com/owner/repo/releases/latest/download/appcast.xml"

@Test func acceptsAnHTTPSFeedAndAnEd25519PublicKey() {
    #expect(ReleaseUpdateConfiguration.isValid(feedURL: feedURL, publicKey: publicKey))
}

@Test(arguments: [
    "http://github.com/owner/repo/releases/latest/download/appcast.xml",
    "https://username:password@github.com/owner/repo/releases/latest/download/appcast.xml",
    "file:///tmp/appcast.xml",
    "https:/appcast.xml",
])
func rejectsAnInsecureOrIncompleteUpdateFeed(url: String) {
    #expect(!ReleaseUpdateConfiguration.isValid(feedURL: url, publicKey: publicKey))
}

@Test func requiresACompletePublicUpdateKey() {
    #expect(!ReleaseUpdateConfiguration.isValid(feedURL: nil, publicKey: publicKey))
    #expect(!ReleaseUpdateConfiguration.isValid(feedURL: feedURL, publicKey: nil))
    #expect(!ReleaseUpdateConfiguration.isValid(feedURL: feedURL, publicKey: "invalid"))
    #expect(!ReleaseUpdateConfiguration.isValid(feedURL: feedURL, publicKey: "AQ=="))
}
#endif
