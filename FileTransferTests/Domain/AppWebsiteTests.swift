@testable import Domain
@testable import FileTransfer
import Foundation
import Testing

/// The folders are fixed by the web site (qstrnd.github.io): a wrong one would
/// open a missing page.
struct AppWebsiteTests {
    @Test(arguments: [
        ("en", "https://iakovlev.blog/filetransfer/privacy/"),
        ("de", "https://iakovlev.blog/filetransfer/de/privacy/"),
        ("pt-BR", "https://iakovlev.blog/filetransfer/pt-br/privacy/"),
        ("zh-Hans", "https://iakovlev.blog/filetransfer/zh-hans/privacy/"),
    ])
    func privacyPolicyOpensInTheAppsLanguage(localization: String, address: String) {
        #expect(AppWebsite.privacyPolicy.url(localization: localization).absoluteString == address)
    }

    @Test func feedbackOpensItsPlaceOnThePage() {
        #expect(AppWebsite.feedback.url(localization: "fr").absoluteString == "https://iakovlev.blog/filetransfer/fr/#feedback")
        #expect(AppWebsite.feedback.url(localization: nil).absoluteString == "https://iakovlev.blog/filetransfer/#feedback")
    }
}
