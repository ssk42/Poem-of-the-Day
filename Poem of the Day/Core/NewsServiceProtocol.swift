import Foundation

/// Protocol for news services
protocol NewsServiceProtocol: Sendable {
    func fetchDailyNews() async throws -> [NewsArticle]
}
