//
//  NewsService.swift
//  Poem of the Day
//
//  Created by Claude Code on 2025-06-19.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

// RSS Feed Sources - Free and reliable
struct RSSSource: Decodable, Sendable {
    let name: String
    let url: URL
    let category: String

    static func loadSources(bundle: Bundle = .main) throws -> [RSSSource] {
        try loadSources(resourceURL: bundle.url(forResource: "RSSFeeds", withExtension: "json"))
    }

    private struct Entry: Decodable {
        let source: RSSSource?
        init(from decoder: Decoder) {
            source = try? RSSSource(from: decoder)
        }
    }

    static func loadSources(resourceURL: URL?) throws -> [RSSSource] {
        guard let resourceURL else { throw NewsError.configurationUnavailable }
        do {
            let data = try Data(contentsOf: resourceURL)
            let sources = try JSONDecoder().decode([Entry].self, from: data)
                .compactMap(\.source)
                .filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isWebURL($0.url) }
            guard !sources.isEmpty else { throw NewsError.configurationUnavailable }
            return sources
        } catch {
            throw NewsError.configurationUnavailable
        }
    }
}

private func isWebURL(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
          let host = url.host, !host.isEmpty else { return false }
    return url.user == nil && url.password == nil
}

enum NewsError: Error, LocalizedError, Equatable {
    case invalidURL
    case configurationUnavailable
    case noArticles
    case invalidResponse
    case networkUnavailable
    case parsingFailed
    case unknownError
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid news URL"
        case .configurationUnavailable:
            return "News sources are unavailable"
        case .noArticles:
            return "No news articles found"
        case .invalidResponse:
            return "Invalid response from news service"
        case .networkUnavailable:
            return "Network connection unavailable"
        case .parsingFailed:
            return "Failed to parse news data"
        case .unknownError:
            return "An unknown error occurred"
        }
    }
    
    var recoverySuggestion: String? {
        switch self {
        case .noArticles:
            return "Try again later or check different news sources"
        case .networkUnavailable:
            return "Check your internet connection"
        default:
            return "Please try again later"
        }
    }
}

actor NewsService: NewsServiceProtocol {
    private let session: URLSession
    private let sources: [RSSSource]?
    private let dateParser = RSSDateParser()

    init(session: URLSession = .shared, sources: [RSSSource]? = nil) {
        self.session = session
        self.sources = sources
    }

    private struct FeedBatch: Sendable {
        let index: Int
        let articles: [NewsArticle]
        let networkUnavailable: Bool
    }

    func fetchDailyNews() async throws -> [NewsArticle] {
        try Task.checkCancellation()
        // Return mock data for UI testing unless a test explicitly injects real feed fixtures.
        if sources == nil, AppConfiguration.Testing.isUITesting {
            return [
                NewsArticle(
                    title: "Technology Advances in AI",
                    description: "New breakthroughs in artificial intelligence promise a brighter future.",
                    content: "AI is changing the world...",
                    publishedAt: Date(),
                    source: NewsSource(name: "Tech News", id: "tech-news"),
                    url: URL(string: "https://example.com/ai")
                ),
                NewsArticle(
                    title: "Global Peace Summit Success",
                    description: "World leaders agree on new peace treaty.",
                    content: "Peace is on the horizon...",
                    publishedAt: Date(),
                    source: NewsSource(name: "World News", id: "world-news"),
                    url: URL(string: "https://example.com/peace")
                ),
                NewsArticle(
                    title: "Climate Change Solutions",
                    description: "Scientists discover new way to capture carbon.",
                    content: "The planet is healing...",
                    publishedAt: Date(),
                    source: NewsSource(name: "Science Daily", id: "science-daily"),
                    url: URL(string: "https://example.com/climate")
                )
            ]
        }
        
        let configuredSources = try sources ?? RSSSource.loadSources()
        // Preserve configured source order even when network requests finish in a different order.
        let batches = await withTaskGroup(of: FeedBatch.self) { group in
            for (index, source) in configuredSources.enumerated() {
                group.addTask {
                    do {
                        return FeedBatch(index: index, articles: try await self.fetchRSSFeed(from: source), networkUnavailable: false)
                    } catch {
                        // A failed feed should not discard articles from healthy feeds.
                        if !Task.isCancelled {
                            print("Failed to fetch from \(source.name): \(error)")
                        }
                        return FeedBatch(index: index, articles: [], networkUnavailable: (error as? NewsError) == .networkUnavailable)
                    }
                }
            }
            var batches: [FeedBatch] = []
            for await batch in group {
                batches.append(batch)
            }
            return batches.sorted { $0.index < $1.index }
        }
        try Task.checkCancellation()
        let selected = Self.selectArticles(from: batches)
        guard !selected.isEmpty else {
            if !batches.isEmpty, batches.allSatisfy(\.networkUnavailable) {
                throw NewsError.networkUnavailable
            }
            throw NewsError.noArticles
        }
        return selected
    }

    private func fetchRSSFeed(from source: RSSSource) async throws -> [NewsArticle] {
        do {
            try Task.checkCancellation()
            guard isWebURL(source.url) else { throw NewsError.invalidURL }
            let request = URLRequest(url: source.url, timeoutInterval: AppConfiguration.Network.requestTimeout)
            let (data, response) = try await session.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  httpResponse.statusCode == 200 else {
                throw NewsError.invalidResponse
            }
            try Task.checkCancellation()
            return try parseRSSFeed(data: data, source: source)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if error.isNetworkError { throw NewsError.networkUnavailable }
            throw error
        }
    }

    private func parseRSSFeed(data: Data, source: RSSSource) throws -> [NewsArticle] {
        let items = try RSSParser().parse(data: data)
        let articles = items.compactMap { item -> NewsArticle? in
            guard let title = item.title, !title.isEmpty else { return nil }
            // Unknown dates are useful as a fallback, but should never outrank known news.
            let publishedDate = item.pubDate.flatMap(dateParser.parse)
                ?? item.updatedDate.flatMap(dateParser.parse)
                ?? .distantPast
            let articleURL = item.link.flatMap(URL.init(string:)).flatMap { isWebURL($0) ? $0 : nil }

            return NewsArticle(
                title: title,
                description: item.description,
                content: item.content,
                publishedAt: publishedDate,
                source: NewsSource(name: source.name, id: source.name.lowercased().replacingOccurrences(of: " ", with: "-")),
                url: articleURL
            )
        }
        return articles
    }

    private struct Candidate {
        let sourceIndex: Int
        let article: NewsArticle
    }

    private static func selectArticles(from batches: [FeedBatch]) -> [NewsArticle] {
        let candidates = batches.flatMap { batch in
            batch.articles.map { Candidate(sourceIndex: batch.index, article: $0) }
        }
        let ranked = candidates.enumerated().sorted { lhs, rhs in
            let leftDate = lhs.element.article.publishedAt
            let rightDate = rhs.element.article.publishedAt
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.offset < rhs.offset
        }.map(\.element)

        var seenLinks = Set<URL>()
        var selected: [NewsArticle] = []
        var sourceCounts: [Int: Int] = [:]
        for candidate in ranked {
            guard selected.count < AppConfiguration.News.totalArticleLimit else { break }
            guard sourceCounts[candidate.sourceIndex, default: 0] < AppConfiguration.News.maxArticlesPerSource else { continue }
            let article = candidate.article
            if let url = article.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                // Fragment identifiers do not identify a separate news article. Keep query parameters intact.
                components.fragment = nil
                components.scheme = components.scheme?.lowercased()
                components.host = components.host?.lowercased()
                if (components.scheme == "https" && components.port == 443)
                    || (components.scheme == "http" && components.port == 80) {
                    components.port = nil
                }
                if let identity = components.url, !seenLinks.insert(identity).inserted { continue }
            }
            // Count only selected articles, so duplicates never consume a source's quota.
            selected.append(article)
            sourceCounts[candidate.sourceIndex, default: 0] += 1
        }
        return selected
    }
}

/// Reused inside the NewsService actor; formatters are not shared across executors.
private final class RSSDateParser {
    private let isoWithFraction: ISO8601DateFormatter
    private let isoWithoutFraction: ISO8601DateFormatter
    private let formatters: [DateFormatter]
    // Foundation's ISO parser may accept trailing junk, out-of-range offsets and normalized
    // dates (for example February 30). Require a complete timestamp and valid components.
    private static let isoPattern = #"^([0-9]{4})-([0-9]{2})-([0-9]{2})[Tt]([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.[0-9]+)?(?:[Zz]|[+-]([0-9]{2}):?([0-9]{2}))$"#
    private let isoRegex = try? NSRegularExpression(pattern: RSSDateParser.isoPattern)

    init() {
        isoWithFraction = ISO8601DateFormatter()
        isoWithFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        isoWithoutFraction = ISO8601DateFormatter()
        isoWithoutFraction.formatOptions = [.withInternetDateTime]

        formatters = [
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss zzz",
            "d MMM yyyy HH:mm:ss Z",
            "d MMM yyyy HH:mm:ss zzz",
            "EEE, d MMM yyyy HH:mm Z",
            "d MMM yyyy HH:mm Z",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd",
            "MMM dd, yyyy"
        ].map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            // For date formats without a zone, use UTC instead of the reader's device time zone.
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.isLenient = false
            formatter.dateFormat = format
            return formatter
        }
    }

    func parse(_ value: String) -> Date? {
        if isValidISODate(value) {
            let normalized = value.uppercased()
            if let date = isoWithFraction.date(from: normalized) { return date }
            if let date = isoWithoutFraction.date(from: normalized) { return date }
        }
        for formatter in formatters {
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    private func isValidISODate(_ value: String) -> Bool {
        let inputRange = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = isoRegex?.firstMatch(in: value, range: inputRange),
              match.range == inputRange else { return false }
        func number(_ index: Int) -> Int? {
            guard let range = Range(match.range(at: index), in: value) else { return nil }
            return Int(value[range])
        }
        guard let year = number(1), year > 0,
              let month = number(2), (1...12).contains(month),
              let day = number(3), day > 0,
              let hour = number(4), hour < 24,
              let minute = number(5), minute < 60,
              let second = number(6), second < 60,
              (number(7) ?? 0) < 24, (number(8) ?? 0) < 60 else { return false }

        let leapYear = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let daysInMonth = [31, leapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= daysInMonth[month - 1]
    }
}

// MARK: - RSS and Atom Parser

struct RSSItem {
    let title: String?
    let description: String?
    let content: String?
    let link: String?
    let pubDate: String?
    let updatedDate: String?
}

/// Handles RSS 1.0/2.0 items and Atom entries. Only direct entry fields are selected;
/// nested markup contributes text to its enclosing field rather than overwriting it.
final class RSSParser: NSObject, XMLParserDelegate {
    private enum Format { case rss, rss1, atom }
    private enum Field: Hashable { case title, description, content, link, published, updated }
    private struct Element {
        let name: String
        let namespace: String
    }

    private static let rdfNamespace = "http://www.w3.org/1999/02/22-rdf-syntax-ns#"
    private static let rss1Namespace = "http://purl.org/rss/1.0/"
    private static let atomNamespace = "http://www.w3.org/2005/Atom"
    private static let contentNamespace = "http://purl.org/rss/1.0/modules/content/"
    private static let dateNamespace = "http://purl.org/dc/elements/1.1/"

    private var items: [RSSItem] = []
    private var stack: [Element] = []
    private var format: Format?
    private var rootClosed = false
    private var itemDepth: Int?
    private var fields: [Field: String] = [:]
    private var activeField: Field?
    private var fieldDepth: Int?
    private var fieldText = ""

    func parse(data: Data) throws -> [RSSItem] {
        items = []
        stack = []
        format = nil
        rootClosed = false
        itemDepth = nil
        fields = [:]
        activeField = nil
        fieldDepth = nil
        fieldText = ""

        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), parser.parserError == nil, format != nil, rootClosed,
              stack.isEmpty, itemDepth == nil else {
            throw NewsError.parsingFailed
        }
        return items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        let element = Element(name: elementName, namespace: namespaceURI ?? "")
        stack.append(element)
        let depth = stack.count
        if depth == 1 {
            if element.name == "rss", element.namespace.isEmpty {
                format = .rss
            } else if element.name == "RDF", element.namespace == Self.rdfNamespace {
                format = .rss1
            } else if element.name == "feed", element.namespace == Self.atomNamespace {
                format = .atom
            }
            return
        }
        guard let format else { return }

        if itemDepth == nil {
            let isRSSItem = format == .rss && depth == 3 && element.name == "item"
                && element.namespace.isEmpty && stack[1].name == "channel" && stack[1].namespace.isEmpty
            let isRSS1Item = format == .rss1 && depth == 2 && element.name == "item"
                && element.namespace == Self.rss1Namespace
            let isAtomEntry = format == .atom && depth == 2 && element.name == "entry"
                && element.namespace == Self.atomNamespace
            if isRSSItem || isRSS1Item || isAtomEntry {
                itemDepth = depth
                fields = [:]
            }
            return
        }

        guard let itemDepth, depth == itemDepth + 1 else { return }
        if format == .atom, element.namespace == Self.atomNamespace, element.name == "link" {
            let relation = attributeDict["rel"] ?? "alternate"
            if relation == "alternate", let href = attributeDict["href"], let url = URL(string: href), isWebURL(url) {
                store(.link, text: href)
            }
            return
        }

        guard let field = field(for: element, format: format) else { return }
        activeField = field
        fieldDepth = depth
        fieldText = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if activeField != nil { fieldText += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if activeField != nil, let text = String(data: CDATABlock, encoding: .utf8) {
            fieldText += text
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let depth = stack.count
        if let activeField, fieldDepth == depth {
            store(activeField, text: fieldText)
            self.activeField = nil
            fieldDepth = nil
            fieldText = ""
        }
        if itemDepth == depth {
            items.append(RSSItem(
                title: fields[.title],
                description: fields[.description],
                content: fields[.content],
                link: fields[.link],
                pubDate: fields[.published],
                updatedDate: fields[.updated]
            ))
            itemDepth = nil
            fields = [:]
        }
        if depth == 1 { rootClosed = true }
        if !stack.isEmpty { stack.removeLast() }
    }

    private func store(_ field: Field, text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard fields[field] == nil, !value.isEmpty else { return }
        if field == .link {
            guard let url = URL(string: value), isWebURL(url) else { return }
        }
        fields[field] = value
    }

    private func field(for element: Element, format: Format) -> Field? {
        if format == .rss || format == .rss1 {
            if element.namespace == Self.contentNamespace, element.name == "encoded" { return .content }
            if element.namespace == Self.dateNamespace, element.name == "date" { return .updated }
            let expectedNamespace = format == .rss ? "" : Self.rss1Namespace
            guard element.namespace == expectedNamespace else { return nil }
            switch element.name {
            case "title": return .title
            case "description": return .description
            case "content": return .content
            case "link": return .link
            case "pubDate": return .published
            default: return nil
            }
        }
        guard element.namespace == Self.atomNamespace else { return nil }
        switch element.name {
        case "title": return .title
        case "summary": return .description
        case "content": return .content
        case "published": return .published
        case "updated": return .updated
        default: return nil
        }
    }
}

private extension Error {
    var isNetworkError: Bool {
        if let urlError = self as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed:
                return true
            default:
                return false
            }
        }
        return false
    }
}