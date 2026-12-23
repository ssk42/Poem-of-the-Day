import Foundation

/// Shared wire format for the main app and the widget. The API can contain
/// well-formed entries that have no visible title or poem body.
struct PoetryDBResponse: Codable {
    let title: String
    let lines: [String]
    let author: String

    static func firstUsable(in data: Data, decoder: JSONDecoder = JSONDecoder()) throws -> PoetryDBResponse? {
        try decoder.decode([PoetryDBResponse].self, from: data).first { poem in
            !poem.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                poem.lines.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }

    /// Widgets use an optional result to keep the previous poem on failure.
    /// Do not accept a poem-shaped error body for an unsuccessful request.
    static func successfulHTTPResponse(data: Data?, response: URLResponse?, error: Error?) -> PoetryDBResponse? {
        guard error == nil, let response = response as? HTTPURLResponse,
              (200...299).contains(response.statusCode), let data else {
            return nil
        }
        return try? firstUsable(in: data)
    }
}
