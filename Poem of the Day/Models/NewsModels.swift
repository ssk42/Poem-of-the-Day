import Foundation

// MARK: - News Data Models

struct NewsArticle: Codable, Identifiable {
    let id: UUID
    let title: String
    let description: String?
    let content: String?
    let publishedAt: Date
    let source: NewsSource
    let url: URL?

    init(title: String, description: String?, content: String?, publishedAt: Date, source: NewsSource, url: URL?) {
        self.id = UUID()
        self.title = title
        self.description = description
        self.content = content
        self.publishedAt = publishedAt
        self.source = source
        self.url = url
    }

    var fullText: String {
        var text = title
        if let description = description, !description.isEmpty {
            text += " " + description
        }
        if let content = content, !content.isEmpty {
            text += " " + content
        }
        return text
    }
}

struct NewsSource: Codable {
    let name: String
    let id: String?
}

struct NewsResponse: Codable {
    let status: String
    let totalResults: Int
    let articles: [NewsAPIArticle]
}

struct NewsAPIArticle: Codable {
    let source: NewsSource
    let title: String
    let description: String?
    let content: String?
    let publishedAt: String
    let url: String?

    func toNewsArticle() -> NewsArticle? {
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: publishedAt) else { return nil }

        return NewsArticle(
            title: title,
            description: description,
            content: content,
            publishedAt: date,
            source: source,
            url: URL(string: url ?? "")
        )
    }
}
