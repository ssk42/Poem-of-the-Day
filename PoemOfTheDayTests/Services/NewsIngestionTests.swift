import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import Poem_of_the_Day

final class RSSParserTests: XCTestCase {
    private func parse(_ xml: String, with parser: RSSParser = RSSParser()) throws -> [RSSItem] {
        try parser.parse(data: Data(xml.utf8))
    }

    func testCDATAPreservesTitleAndContent() throws {
        let items = try parse("""
        <rss version="2.0" xmlns:body="http://purl.org/rss/1.0/modules/content/">
          <channel><title>Feed name</title>
            <item><title><![CDATA[New & noteworthy — café 🌅]]></title>
              <description><![CDATA[Full description.]]></description>
              <body:encoded><![CDATA[Content goes here.]]></body:encoded>
            </item>
          </channel>
        </rss>
        """)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(item.title, "New & noteworthy — café 🌅")
        XCTAssertEqual(item.description, "Full description.")
        XCTAssertEqual(item.content, "Content goes here.")
    }

    func testNestedTitleDoesNotChangeItemHeadline() throws {
        let items = try parse("""
        <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/">
          <channel><item>
            <title>Actual title</title><description>One <b>bold</b> three &amp; four.</description>
            <source><title>Publisher title</title></source>
            <media:group><media:title>Image caption title</media:title></media:group>
          </item></channel>
        </rss>
        """)
        XCTAssertEqual(items.first?.title, "Actual title")
        XCTAssertEqual(items.first?.description, "One bold three & four.")
    }

    func testMultipleItemsHaveIndependentFields() throws {
        let items = try parse("""
        <rss><channel><item><title>First</title><description>First details</description>
          <link>https://example.test/first</link><pubDate>Fri, 25 Dec 2026 10:00:00 GMT</pubDate>
        </item><item><title>Second</title><description>  </description></item></channel></rss>
        """)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].description, "First details")
        XCTAssertEqual(items[1].title, "Second")
        XCTAssertNil(items[1].description)
        XCTAssertNil(items[1].link)
        XCTAssertNil(items[1].pubDate)
    }

    func testFirstNonemptyDirectFieldWins() throws {
        let items = try parse("""
        <rss><channel><item><title> </title><title> First </title><title>Second</title>
        <description><![CDATA[  First ]]>&amp; <![CDATA[second  ]]></description>
        <content>Unqualified content</content></item></channel></rss>
        """)
        XCTAssertEqual(items.first?.title, "First")
        XCTAssertEqual(items.first?.description, "First & second")
        XCTAssertEqual(items.first?.content, "Unqualified content")
    }

    func testRSSDateNamespaceUsesFallbackField() throws {
        let items = try parse("""
        <rss xmlns:d="http://purl.org/dc/elements/1.1/"><channel><item>
          <title>Article</title><d:date>2026-12-25T10:00:00Z</d:date>
        </item></channel></rss>
        """)
        XCTAssertNil(items.first?.pubDate)
        XCTAssertEqual(items.first?.updatedDate, "2026-12-25T10:00:00Z")
    }

    func testRSSOnlySelectsDirectChannelItems() throws {
        let items = try parse("""
        <rss><channel><metadata><item><title>Not an article</title></item></metadata>
          <item><title>Actual article</title><source><item><title>Nested</title></item></source></item>
        </channel></rss>
        """)
        XCTAssertEqual(items.compactMap(\.title), ["Actual article"])
    }

    func testRSS1RDFPreservesPreviouslySupportedEntries() throws {
        let items = try parse("""
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"
                 xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
          <channel rdf:about="https://example.test/feed">
            <title>Feed title</title>
            <items><rdf:Seq><rdf:li rdf:resource="https://example.test/one"/></rdf:Seq></items>
          </channel>
          <item rdf:about="https://example.test/one">
            <title>Headline</title><link>https://example.test/one</link>
            <description><![CDATA[Details]]></description><dc:date>2026-12-25T10:00:00Z</dc:date>
          </item>
        </rdf:RDF>
        """)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "Headline")
        XCTAssertEqual(items.first?.description, "Details")
        XCTAssertEqual(items.first?.link, "https://example.test/one")
        XCTAssertEqual(items.first?.updatedDate, "2026-12-25T10:00:00Z")
    }

    func testCDATARespectsDeclaredNonUTF8XMLSourceEncoding() throws {
        let xml = """
        <?xml version="1.0" encoding="ISO-8859-1"?>
        <rss><channel><item><title><![CDATA[café]]></title><description>naïve</description></item></channel></rss>
        """
        let data = try XCTUnwrap(xml.data(using: .isoLatin1))
        let items = try RSSParser().parse(data: data)
        XCTAssertEqual(items.first?.title, "café")
        XCTAssertEqual(items.first?.description, "naïve")
    }

    func testRSSInvalidLinkDoesNotPreventValidDirectLink() throws {
        let items = try parse("""
        <rss><channel><item><title>Headline</title><link>file:///tmp/invalid</link>
          <link>https://example.test/article</link></item></channel></rss>
        """)
        XCTAssertEqual(items.first?.link, "https://example.test/article")
    }

    func testAtomPreservesEntryAndAlternateLink() throws {
        let items = try parse("""
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Feed</title>
          <entry><title>Atom headline</title><link rel="self" href="https://example.test/feed"/>
            <link rel="alternate" href="https://example.test/article"/>
            <link rel="enclosure" href="https://example.test/file"/>
            <summary>Atom summary</summary><published>2026-12-25T10:00:00Z</published>
            <updated>2026-12-26T10:00:00Z</updated>
          </entry>
        </feed>
        """)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "Atom headline")
        XCTAssertEqual(items.first?.link, "https://example.test/article")
        XCTAssertEqual(items.first?.description, "Atom summary")
        XCTAssertEqual(items.first?.pubDate, "2026-12-25T10:00:00Z")
        XCTAssertEqual(items.first?.updatedDate, "2026-12-26T10:00:00Z")
    }

    func testPrefixedAtomAndNestedXHTML() throws {
        let items = try parse("""
        <a:feed xmlns:a="http://www.w3.org/2005/Atom"><a:entry>
          <a:title>Title</a:title>
          <a:link rel="alternate" href="file:///tmp/invalid.html"/>
          <a:link href="https://example.test/valid"/>
          <a:content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml">One <b>two</b> three.</div></a:content>
          <a:source><a:title>Source title</a:title></a:source>
        </a:entry></a:feed>
        """)
        XCTAssertEqual(items.first?.title, "Title")
        XCTAssertEqual(items.first?.content, "One two three.")
        XCTAssertEqual(items.first?.link, "https://example.test/valid")
    }

    func testAtomForeignNamespaceDoesNotShadowTitle() throws {
        let items = try parse("""
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:m="urn:metadata">
          <entry><m:title>Metadata</m:title><title>Headline</title></entry>
        </feed>
        """)
        XCTAssertEqual(items.first?.title, "Headline")
    }

    func testMalformedOrUnrecognizedDocumentFailsWithoutPartialItems() throws {
        for text in [
            "<rss><channel><item><title>Valid</title></item><item><title>Truncated",
            "<rss><channel><item><title>Mismatch</item></channel></rss>",
            "<rss><channel></channel></rss><extra/>",
            "<html><body><item><title>Error page</title></item></body></html>",
            "<feed><entry><title>Not Atom namespace</title></entry></feed>",
            ""
        ] {
            XCTAssertThrowsError(try parse(text), text) { error in
                XCTAssertEqual(error as? NewsError, .parsingFailed)
            }
        }
    }

    func testValidEmptyFeeds() throws {
        XCTAssertTrue(try parse("<rss><channel/></rss>").isEmpty)
        XCTAssertTrue(try parse("<feed xmlns=\"http://www.w3.org/2005/Atom\"/>").isEmpty)
    }

    func testGeneratedItemsKeepDirectTitleAndDescriptionAcrossNestedMarkup() throws {
        // Deterministic fixture variations exercise the actual Foundation parser.
        let parser = RSSParser()
        for index in 0..<100 {
            let text = """
            <rss><channel>
              <title>Feed \(index)</title><item>
                <title>Item \(index)</title>
                <description>Text <x><y>nested \(index)</y></x> end.</description>
                <metadata><title>Unrelated \(index)</title></metadata>
              </item><item><title>Next \(index)</title></item>
            </channel></rss>
            """
            let items = try parse(text, with: parser)
            XCTAssertEqual(items.compactMap(\.title), ["Item \(index)", "Next \(index)"])
            XCTAssertEqual(items.first?.description, "Text nested \(index) end.")
            XCTAssertNil(items.last?.description)
        }
    }

    func testParserCanBeReusedAfterMalformedFeed() throws {
        let parser = RSSParser()
        XCTAssertEqual(try parse("<rss><channel><item><title>Old</title></item></channel></rss>", with: parser).first?.title, "Old")
        XCTAssertThrowsError(try parse("<rss><channel><item><title>Broken", with: parser))
        XCTAssertTrue(try parse("<rss><channel/></rss>", with: parser).isEmpty)
        XCTAssertEqual(try parse("<rss><channel><item><title>New</title></item></channel></rss>", with: parser).first?.title, "New")
    }
}

final class NewsSourceConfigurationTests: XCTestCase {
    func testMissingAndUnreadableConfigurationAreRecoverable() throws {
        XCTAssertThrowsError(try RSSSource.loadSources(resourceURL: nil)) { error in
            XCTAssertEqual(error as? NewsError, .configurationUnavailable)
        }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try RSSSource.loadSources(resourceURL: missing)) { error in
            XCTAssertEqual(error as? NewsError, .configurationUnavailable)
        }
    }

    func testMalformedOrEmptyConfigurationIsRecoverable() throws {
        for json in ["not json", "[]", #"[{"name":"","url":"https://example.test/feed","category":"news"}]"#,
                     #"[{"name":"Invalid","url":"file:///tmp/feed","category":"news"}]"#] {
            try withConfiguration(json) { url in
                XCTAssertThrowsError(try RSSSource.loadSources(resourceURL: url)) { error in
                    XCTAssertEqual(error as? NewsError, .configurationUnavailable)
                }
            }
        }
    }

    func testValidSourcesKeepConfiguredOrderAndIgnoreUnusableURLs() throws {
        try withConfiguration("""
        [
          {"name":"First","url":"https://example.test/feed","category":"news"},
          {"name":"Local path","url":"file:///tmp/feed","category":"news"},
          null,
          {"name":"Missing URL","category":"news"},
          {"name":"Wrong URL type","url":123,"category":"news"},
          {"name":"Relative","url":"news/feed","category":"news"},
          {"name":"User info","url":"https://name:secret@example.test/feed","category":"news"},
          {"name":"Second","url":"http://example.test/second","category":"world"}
        ]
        """) { url in
            let sources = try RSSSource.loadSources(resourceURL: url)
            XCTAssertEqual(sources.map(\.name), ["First", "Second"])
            XCTAssertEqual(sources.map(\.category), ["news", "world"])
        }
    }

    private func withConfiguration(_ json: String, body: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(json.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        try body(url)
    }
}

/// All HTTP responses are supplied by a URLProtocol fixture. These tests exercise the real
/// NewsService, not the mock news service used by the view-model tests.
final class NewsIngestionTests: XCTestCase, @unchecked Sendable {
    private func source(_ name: String, body: String, status: Int = 200, delay: Int = 0, failure: URLError.Code? = nil, held: Bool = false) -> RSSSource {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "poetry-news-fixture.invalid"
        components.path = "/feed"
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "body", value: Data(body.utf8).base64EncodedString()),
            URLQueryItem(name: "status", value: String(status)),
            URLQueryItem(name: "delay", value: String(delay)),
            URLQueryItem(name: "failure", value: failure.map { String($0.rawValue) }),
            URLQueryItem(name: "held", value: held ? "1" : "0")
        ]
        return RSSSource(name: name, url: components.url!, category: "fixture")
    }

    private func rss(_ items: String...) -> String {
        "<rss version=\"2.0\"><channel>\(items.joined())</channel></rss>"
    }

    private func item(_ title: String, date: String? = nil, link: String? = nil) -> String {
        "<item><title>\(title)</title>" +
            (date.map { "<pubDate>\($0)</pubDate>" } ?? "") +
            (link.map { "<link>\($0)</link>" } ?? "") + "</item>"
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NewsFixtureURLProtocol.self]
        return URLSession(configuration: config)
    }

    private func fetch(_ sources: [RSSSource]) async throws -> [NewsArticle] {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        return try await NewsService(session: session, sources: sources).fetchDailyNews()
    }

    func testPartialFailureKeepsValidArticlesAndDecodesRealContent() async throws {
        let result = try await fetch([
            source("Malformed", body: "<rss><channel><item>"),
            source("HTTP error", body: rss(item("Not available")), status: 503),
            source("Healthy", body: rss("<item><title><![CDATA[Real & useful]]></title><description>One <b>two</b></description></item>"))
        ])
        XCTAssertEqual(result.map(\.title), ["Real & useful"])
        XCTAssertEqual(result.first?.source.name, "Healthy")
        XCTAssertEqual(result.first?.description, "One two")
    }

    func testUnknownDateRanksBehindKnownDatesAndDoesNotPretendToBeToday() async throws {
        let result = try await fetch([source("Feed", body: rss(
            item("Missing"),
            item("Older", date: "Fri, 25 Dec 2026 09:00:00 GMT"),
            item("Invalid", date: "nonsense"),
            item("Newer", date: "2026-12-26T10:00:00.125Z")
        ))])
        XCTAssertEqual(result.map(\.title), ["Newer", "Older", "Missing", "Invalid"])
        XCTAssertEqual(result[2].publishedAt, .distantPast)
        XCTAssertEqual(result[3].publishedAt, .distantPast)
        XCTAssertEqual(result[0].publishedAt.timeIntervalSince1970, 1798279200.125, accuracy: 0.01)
    }

    func testPerFeedCapCountsValidNewestArticlesInsteadOfRawEntries() async throws {
        let result = try await fetch([source("Feed", body: rss(
            item(""), item("   "), item("Old", date: "2026-12-20"),
            item("Newest", date: "2026-12-27"), item("Second", date: "2026-12-26"),
            item("Third", date: "2026-12-25"), item("Fourth", date: "2026-12-24"),
            item("Fifth", date: "2026-12-23"), item("Sixth", date: "2026-12-22")
        ))])
        XCTAssertEqual(result.map(\.title), ["Newest", "Second", "Third", "Fourth", "Fifth"])
    }

    func testDateFormatsAndOffsetsProduceSameInstant() async throws {
        let result = try await fetch([source("Feed", body: rss(
            item("RFC", date: "Fri, 25 Dec 2026 10:00:00 +0000"),
            item("Offset", date: "2026-12-25T05:00:00-05:00"),
            item("Zone-less", date: "2026-12-25 10:00:00"),
            item("No weekday", date: "25 Dec 2026 10:00:00 GMT"),
            item("No seconds", date: "Fri, 25 Dec 2026 10:00 +0000")
        ))])
        XCTAssertEqual(result.count, 5)
        XCTAssertTrue(result.allSatisfy { $0.publishedAt.timeIntervalSince1970 == 1798192800 })
        XCTAssertEqual(result.map(\.title), ["RFC", "Offset", "Zone-less", "No weekday", "No seconds"])
    }

    func testMalformedISODateDoesNotGetNormalizedIntoAnApparentlyFreshArticle() async throws {
        let result = try await fetch([source("Feed", body: rss(
            item("Trailing junk", date: "2026-12-27T10:00:00Zjunk"),
            item("Nonexistent day", date: "2026-02-30T10:00:00Z"),
            item("Invalid offset", date: "2026-12-27T10:00:00+99:99"),
            item("Real date", date: "2026-12-25T10:00:00Z")
        ))])
        XCTAssertEqual(result.map(\.title), ["Real date", "Trailing junk", "Nonexistent day", "Invalid offset"])
        XCTAssertTrue(result.dropFirst().allSatisfy { $0.publishedAt == .distantPast })
    }

    func testLeapYearsAndLowercaseISODate() async throws {
        let result = try await fetch([source("Feed", body: rss(
            item("Leap day", date: "2028-02-29t10:00:00z"),
            item("Non-leap", date: "2027-02-29T10:00:00Z"),
            item("Century non-leap", date: "2100-02-29T10:00:00Z"),
            item("Century leap", date: "2000-02-29T10:00:00Z")
        ))])
        XCTAssertEqual(result.map(\.title), ["Leap day", "Century leap", "Non-leap", "Century non-leap"])
        XCTAssertTrue(result.suffix(2).allSatisfy { $0.publishedAt == .distantPast })
    }

    func testAtomUsesPublishedThenUpdatedRatherThanTreatingEveryEntryAsCurrent() async throws {
        let result = try await fetch([source("Atom", body: """
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry><title>Old but edited</title><published>2026-12-20T10:00:00Z</published><updated>2026-12-27T10:00:00Z</updated></entry>
          <entry><title>Updated only</title><updated>2026-12-25T10:00:00Z</updated></entry>
          <entry><title>Invalid published</title><published>invalid</published><updated>2026-12-26T10:00:00Z</updated></entry>
        </feed>
        """)])
        XCTAssertEqual(result.map(\.title), ["Invalid published", "Updated only", "Old but edited"])
    }

    func testTieOrderWithVaryingResponseDelays() async throws {
        let a = source("First", body: rss(item("A", date: "2026-12-25"), item("B", date: "2026-12-25")), delay: 60)
        let b = source("Second", body: rss(item("C", date: "2026-12-25")), delay: 0)
        for _ in 0..<3 {
            let result = try await fetch([a, b])
            XCTAssertEqual(result.map(\.title), ["A", "B", "C"])
        }
    }

    func testDeduplicationUsesArticleURLWithoutFragmentButPreservesQuery() async throws {
        let result = try await fetch([
            source("First", body: rss(
                item("Original", date: "2026-12-26", link: "https://example.test/story#top"),
                item("Same feed duplicate", date: "2026-12-25", link: "https://example.test/story"),
                item("Another page", date: "2026-12-24", link: "https://example.test/story?page=2"),
                item("No link", date: "2026-12-23")
            )),
            source("Second", body: rss(
                item("Other feed duplicate", date: "2026-12-25", link: "https://example.test/story#other"),
                item("Same headline but different URL", date: "2026-12-25", link: "https://example.test/another"),
                item("No link", date: "2026-12-23")
            ))
        ])
        XCTAssertEqual(result.map(\.title), ["Original", "Same headline but different URL", "Another page", "No link", "No link"])
        XCTAssertEqual(result.first?.url?.fragment, "top")
    }

    func testCrossFeedDuplicatesDoNotConsumeTheSecondFeedsQuota() async throws {
        let a = source("First", body: rss(
            item("Original", date: "2026-12-27", link: "https://EXAMPLE.test:443/story#intro")
        ))
        let b = source("Second", body: rss(
            item("Duplicate", date: "2026-12-26", link: "https://example.test/story"),
            item("B1", date: "2026-12-25"), item("B2", date: "2026-12-24"),
            item("B3", date: "2026-12-23"), item("B4", date: "2026-12-22"),
            item("B5", date: "2026-12-21"), item("B6", date: "2026-12-20")
        ))
        let result = try await fetch([a, b])
        XCTAssertEqual(result.map(\.title), ["Original", "B1", "B2", "B3", "B4", "B5"])
    }

    func testCappedFeedDoesNotHideSameURLFromAnotherFeed() async throws {
        let a = source("First", body: rss(
            item("A1", date: "2026-12-27"), item("A2", date: "2026-12-27"),
            item("A3", date: "2026-12-27"), item("A4", date: "2026-12-27"),
            item("A5", date: "2026-12-27"),
            item("A6", date: "2026-12-26", link: "https://example.test/story")
        ))
        let b = source("Second", body: rss(
            item("B", date: "2026-12-25", link: "https://example.test/story")
        ))
        let result = try await fetch([a, b])
        XCTAssertEqual(result.map(\.title), ["A1", "A2", "A3", "A4", "A5", "B"])
    }

    func testUnusableLinksDoNotDiscardHeadlines() async throws {
        let result = try await fetch([source("Feed", body: rss(
            item("File", link: "file:///tmp/example"),
            item("Relative", link: "/story"),
            item("Credentials", link: "https://name:secret@example.test/story"),
            item("Blank", link: ""),
            item("Good", link: "https://example.test/story")
        ))])
        XCTAssertEqual(result.count, 5)
        XCTAssertEqual(result.compactMap(\.url).map(\.absoluteString), ["https://example.test/story"])
    }

    func testGlobalLimitIsAppliedAfterOrderingAndDeduplication() async throws {
        let sources = (0..<6).map { index in
            let items = (0..<5).map { itemIndex in
                item("S\(index)-\(itemIndex)", date: String(format: "2026-12-%02d", 25 - index),
                     link: "https://example.test/s\(index)/i\(itemIndex)")
            }.joined()
            return source("Feed \(index)", body: rss(items))
        }
        let result = try await fetch(sources)
        XCTAssertEqual(result.count, 20)
        XCTAssertEqual(result.first?.title, "S0-0")
        XCTAssertEqual(result.last?.title, "S3-4")
    }

    func testGeneratedSelectionRespectsNewestUniqueAndPerFeedLimits() async throws {
        // Independent fixture model: build a known descending sequence, split it over feeds,
        // reverse each feed's XML order, and intersperse duplicate URLs and blank titles.
        for iteration in 0..<12 {
            let feedCount = 6
            var byFeed = Array(repeating: [String](), count: feedCount)
            var expected: [String] = []
            var counts = Array(repeating: 0, count: feedCount)
            var seen = Set<Int>()
            for rank in 0..<48 {
                let origin = (rank * 5 + iteration) % feedCount
                let key = (rank + iteration) % 23
                let name = "Case\(iteration)-Rank\(rank)"
                let date = String(format: "2026-12-27T12:%02d:00Z", 59 - rank)
                byFeed[origin].append(item(name, date: date, link: "https://example.test/story/\(key)#\(rank)"))
                if counts[origin] < 5, expected.count < 20, seen.insert(key).inserted {
                    expected.append(name)
                    counts[origin] += 1
                }
            }
            let sources = byFeed.enumerated().map { index, entries in
                source("F\(index)", body: rss(item("  ") + entries.reversed().joined()), delay: (feedCount - index) * 2)
            }
            let result = try await fetch(sources)
            XCTAssertEqual(result.map(\.title), expected, "Fixture \(iteration)")
        }
    }

    func testAllFailedOrEmptyFeedsHaveRecoverableNoArticlesError() async throws {
        for sources in [
            [source("Bad", body: "<html/>"), source("Unavailable", body: "", status: 404)],
            [source("Empty", body: rss(item("")))],
            []
        ] {
            do {
                _ = try await fetch(sources)
                XCTFail("Expected noArticles")
            } catch {
                XCTAssertEqual(error as? NewsError, .noArticles)
            }
        }
    }

    func testAllNetworkErrorsReportNetworkUnavailable() async throws {
        do {
            _ = try await fetch([
                source("Offline", body: "", failure: .notConnectedToInternet),
                source("DNS", body: "", failure: .cannotFindHost),
                source("Timeout", body: "", failure: .timedOut)
            ])
            XCTFail("Expected networkUnavailable")
        } catch {
            XCTAssertEqual(error as? NewsError, .networkUnavailable)
        }
    }

    func testNetworkFailureAndHealthyEmptyFeedStillReportNoArticles() async throws {
        do {
            _ = try await fetch([
                source("Offline", body: "", failure: .notConnectedToInternet),
                source("Healthy but empty", body: rss())
            ])
            XCTFail("Expected noArticles")
        } catch {
            XCTAssertEqual(error as? NewsError, .noArticles)
        }
    }

    func testCancellationIsNotConvertedToNoArticles() async throws {
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let slow = source("Slow", body: rss(item("Too late")), held: true)
        let started = expectation(description: "held news request started")
        let stopped = expectation(description: "held news request stopped")
        NewsFixtureURLProtocol.registerHold(url: slow.url, started: started, stopped: stopped)
        defer { NewsFixtureURLProtocol.removeHold(url: slow.url) }
        let service = NewsService(session: session, sources: [slow])
        let task = Task { try await service.fetchDailyNews() }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "Unexpected error: \(error)")
        }
        await fulfillment(of: [stopped], timeout: 2)
    }
}

private final class NewsFixtureURLProtocol: URLProtocol {
    private final class HoldRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private var signals: [URL: (XCTestExpectation, XCTestExpectation)] = [:]

        func register(url: URL, started: XCTestExpectation, stopped: XCTestExpectation) {
            lock.withLock { signals[url] = (started, stopped) }
        }
        func remove(url: URL) {
            _ = lock.withLock { signals.removeValue(forKey: url) }
        }
        func lookup(url: URL) -> (XCTestExpectation, XCTestExpectation)? {
            lock.withLock { signals[url] }
        }
    }

    private static let holds = HoldRegistry()
    private let lifecycleLock = NSLock()
    private var stopped: XCTestExpectation?

    static func registerHold(url: URL, started: XCTestExpectation, stopped: XCTestExpectation) {
        holds.register(url: url, started: started, stopped: stopped)
    }

    static func removeHold(url: URL) { holds.remove(url: url) }

    // Intercept every request in these ephemeral sessions, including unexpected URLs.
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "poetry-news-fixture.invalid",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let text = query.first(where: { $0.name == "body" })?.value,
              let data = Data(base64Encoded: text),
              let statusText = query.first(where: { $0.name == "status" })?.value,
              let status = Int(statusText),
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/xml"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        if let value = query.first(where: { $0.name == "failure" })?.value,
           let rawCode = Int(value), let code = URLError.Code(rawValue: rawCode) {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        if query.first(where: { $0.name == "held" })?.value == "1" {
            guard let (started, finished) = Self.holds.lookup(url: url) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            lifecycleLock.withLock { stopped = finished }
            started.fulfill()
            // Leave the request suspended until URLSession cancels it. No delayed
            // callback may outlive the task and touch its protocol client.
            return
        }
        let delay = Int(query.first(where: { $0.name == "delay" })?.value ?? "") ?? 0
        // Deliver the fixture callbacks from startLoading itself. Dispatching them
        // asynchronously on a global queue can race FoundationNetworking's task
        // registry during parallel Linux tests.
        if delay > 0 { Thread.sleep(forTimeInterval: Double(delay) / 1000.0) }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        let expectation = lifecycleLock.withLock {
            let result = stopped
            stopped = nil
            return result
        }
        expectation?.fulfill()
    }
}
