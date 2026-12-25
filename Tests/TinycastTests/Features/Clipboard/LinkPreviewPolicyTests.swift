import Foundation
import Testing

@testable import Tinycast

extension ClipboardSuite {
    @Suite("Link previews")
    struct LinkPreviewPolicyTests {
        @Test(arguments: [
            ("https://tinycast.dev/roadmap", true),
            ("tinycast.dev/roadmap", true),
            ("https://example.com/post?utm_source=x&id=4", true),
            ("https://example.com/auth/magic?token=abc", false),
            ("https://example.com/reset-password/abc123", false),
            ("https://s3.example.com/file.zip?X-Amz-Signature=deadbeef", false),
            ("https://app.example.com/?code=xyz", false),
            ("https://user:pass@example.com/", false),
            ("http://localhost:3000/", false),
            ("http://192.168.1.10/admin", false),
            ("http://10.0.0.2/", false),
            ("http://printer.local/", false),
            ("http://intranet/", false)
        ])
        func automaticFetchSkipsLinksThatLookOneTimeOrPrivate(_ text: String, allowed: Bool) throws {
            let url = try #require(LinkPreviewPolicy.url(for: text))
            #expect(LinkPreviewPolicy.allowsAutomaticFetch(url) == allowed)
        }

        @Test func onlyWebSchemesAreLinksToPreview() {
            #expect(LinkPreviewPolicy.url(for: "mailto:a@b.com") == nil)
            #expect(LinkPreviewPolicy.url(for: "vscode://file/x") == nil)
            #expect(LinkPreviewPolicy.url(for: "two words") == nil)
            #expect(LinkPreviewPolicy.url(for: "www.apple.com")?.absoluteString == "https://www.apple.com")
        }

        @Test func cardPrefersOpenGraphAndResolvesRelativeImages() throws {
            let html = """
                <html><head><title>Fallback &amp; Title</title>
                <meta name="twitter:image" content="https://cdn.example.com/tw.png">
                <meta content='/img/card.png' property='og:image'>
                <meta property="og:title" content="Talk to your agents">
                </head><body>ignored</body></html>
                """
            let card = LinkPreviewPolicy.card(
                inHTML: html, baseURL: try #require(URL(string: "https://yipp.vibe/interactions/talk")))
            #expect(card.title == "Talk to your agents")
            #expect(card.imageURL?.absoluteString == "https://yipp.vibe/img/card.png")
        }

        @Test func cardFallsBackToTwitterAndThePageTitle() throws {
            let html = """
                <head><TITLE>Run Claude Code &amp; more</TITLE>
                <meta name="twitter:image" content="https://cdn.example.com/tw.png"></head>
                """
            let card = LinkPreviewPolicy.card(inHTML: html, baseURL: try #require(URL(string: "https://a.com")))
            #expect(card.title == "Run Claude Code & more")
            #expect(card.imageURL?.absoluteString == "https://cdn.example.com/tw.png")
        }
    }
}
