import Foundation
import XCTest
@testable import Poem_of_the_Day

/// Exercise the real NetworkService. Each ephemeral URLSession carries an
/// independent fixture ID, so concurrent tests cannot replace another test's
/// response and no unmatched request is ever allowed to reach the network.
private final class PoetryHTTPFixtureProtocol: URLProtocol, @unchecked Sendable {
    enum Reply {
        case http(Int, Data)
        case nonHTTP(Data)
        case error(URLError)
        case held(XCTestExpectation, XCTestExpectation)
    }

    private static let lock = NSLock()
    private static var replies: [String: Reply] = [:]
    private let lifecycleLock = NSLock()
    private var stopped: XCTestExpectation?
    static let fixtureHeader = "X-Poetry-Test-Fixture"

    static func register(_ reply: Reply, id: String) {
        lock.lock()
        defer { lock.unlock() }
        replies[id] = reply
    }

    static func remove(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        replies.removeValue(forKey: id)
    }

    private static func reply(for id: String) -> Reply? {
        lock.lock()
        defer { lock.unlock() }
        return replies[id]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              url.absoluteString == "https://poetrydb.org/random",
              let id = request.value(forHTTPHeaderField: Self.fixtureHeader),
              let reply = Self.reply(for: id) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        switch reply {
        case .http(let status, let data):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .nonHTTP(let data):
            let response = URLResponse(url: url, mimeType: "application/json", expectedContentLength: data.count, textEncodingName: "utf-8")
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .error(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case .held(let started, let stopped):
            lifecycleLock.lock()
            self.stopped = stopped
            lifecycleLock.unlock()
            started.fulfill()
            // Stay suspended until URLSession cancels this protocol instance.
        }
    }

    override func stopLoading() {
        lifecycleLock.lock()
        let expectation = stopped
        stopped = nil
        lifecycleLock.unlock()
        expectation?.fulfill()
    }
}

final class PoetryDBNetworkTests: XCTestCase {
    private typealias Reply = PoetryHTTPFixtureProtocol.Reply
    private let validJSON = Data(#"[{"title":"Fixture title","author":"Fixture author","lines":[" First line ","","  Last line"]}]"#.utf8)
    private let blankJSON = Data(#"[{"title":"   ","author":"Fixture","lines":["text"]},{"title":"Blank body","author":"Fixture","lines":[" ","\t",""]}]"#.utf8)

    private func withService<T>(_ reply: Reply, _ body: (NetworkService) async throws -> T) async rethrows -> T {
        let id = UUID().uuidString
        PoetryHTTPFixtureProtocol.register(reply, id: id)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PoetryHTTPFixtureProtocol.self]
        configuration.httpAdditionalHeaders = [PoetryHTTPFixtureProtocol.fixtureHeader: id]
        let session = URLSession(configuration: configuration)
        defer {
            session.invalidateAndCancel()
            PoetryHTTPFixtureProtocol.remove(id)
        }
        return try await body(NetworkService(session: session))
    }

    private func expectPoemError(_ expected: PoemError, reply: Reply, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await withService(reply) { try await $0.fetchRandomPoem() }
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as PoemError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Expected \(expected), got \(error)", file: file, line: line)
        }
    }

    func testRealServicePreservesPoemFormattingAndAuthor() async throws {
        let poem = try await withService(.http(200, validJSON)) { try await $0.fetchRandomPoem() }
        XCTAssertEqual(poem.title, "Fixture title")
        XCTAssertEqual(poem.author, "Fixture author")
        XCTAssertEqual(poem.content, " First line \n\n  Last line")
    }

    func testRealServiceMapsHTTPStatusBeforeDecoding() async {
        // A well-formed poem body on an HTTP error is still not a success.
        await expectPoemError(.noPoems, reply: .http(404, validJSON))
        await expectPoemError(.rateLimited, reply: .http(429, validJSON))
        await expectPoemError(.serverError(503), reply: .http(503, validJSON))
        await expectPoemError(.unknownError, reply: .http(403, validJSON))
    }

    func testRealServiceRejectsMalformedNonHTTPAndEmptyPayloads() async {
        await expectPoemError(.decodingFailed, reply: .http(200, Data("not JSON".utf8)))
        await expectPoemError(.noPoems, reply: .http(200, Data("[]".utf8)))
        await expectPoemError(.invalidResponse, reply: .nonHTTP(validJSON))
    }

    func testRealServiceMapsNetworkErrors() async {
        for code in [URLError.notConnectedToInternet, .timedOut, .cannotFindHost, .networkConnectionLost] {
            await expectPoemError(.networkUnavailable, reply: .error(URLError(code)))
        }
        await expectPoemError(.unknownError, reply: .error(URLError(.badURL)))
    }

    func testRealServicePreservesCancellation() async {
        do {
            _ = try await withService(.error(URLError(.cancelled))) { try await $0.fetchRandomPoem() }
            XCTFail("Expected cancellation")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        } catch is CancellationError {
            // URLSession versions may surface Swift task cancellation directly.
        } catch {
            XCTFail("Cancellation must not become an app/network error: \(error)")
        }
    }

    func testActualTaskCancellationStopsInFlightURLSessionRequest() async {
        let started = expectation(description: "synthetic URLProtocol started")
        let stopped = expectation(description: "synthetic URLProtocol stopped")
        await withService(.held(started, stopped)) { service in
            let task = Task { try await service.fetchRandomPoem() }
            await fulfillment(of: [started], timeout: 2)
            task.cancel()
            do {
                _ = try await task.value
                XCTFail("Canceled in-flight request returned a poem")
            } catch let error as URLError {
                XCTAssertEqual(error.code, .cancelled)
            } catch is CancellationError {
            } catch {
                XCTFail("Unexpected cancellation error: \(error)")
            }
            await fulfillment(of: [stopped], timeout: 2)
        }
    }

    func testRealServiceRejectsWhitespaceOnlyTitleOrBody() async {
        await expectPoemError(.noPoems, reply: .http(200, blankJSON))
    }

    func testRealServiceSelectsFirstUsablePoemInsteadOfBlankCard() async throws {
        let data = Data(#"[{"title":"Blank body","author":"Fixture","lines":[" ","\t"]},{"title":"Usable title","author":"Fixture author","lines":["A real line"]}]"#.utf8)
        let poem = try await withService(.http(200, data)) { try await $0.fetchRandomPoem() }
        XCTAssertEqual(poem.title, "Usable title")
        XCTAssertEqual(poem.content, "A real line")
    }

    func testWidgetSharedSelectorRejectsValidLookingHTTPErrorAndTransportFailure() {
        let url = URL(string: "https://poetrydb.org/random")!
        for status in [403, 404, 429, 503] {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            XCTAssertNil(PoetryDBResponse.successfulHTTPResponse(data: validJSON, response: response, error: nil))
        }
        let success = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        XCTAssertNil(PoetryDBResponse.successfulHTTPResponse(data: validJSON, response: success, error: URLError(.networkConnectionLost)))
        XCTAssertNil(PoetryDBResponse.successfulHTTPResponse(data: validJSON, response: nil, error: nil))
        XCTAssertNil(PoetryDBResponse.successfulHTTPResponse(data: nil, response: success, error: nil))
    }

    func testWidgetSharedSelectorRejectsBlankOrMalformedAndKeepsFormatting() {
        let url = URL(string: "https://poetrydb.org/random")!
        let success = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        XCTAssertNil(PoetryDBResponse.successfulHTTPResponse(data: blankJSON, response: success, error: nil))
        XCTAssertNil(PoetryDBResponse.successfulHTTPResponse(data: Data("not JSON".utf8), response: success, error: nil))
        let poem = PoetryDBResponse.successfulHTTPResponse(data: validJSON, response: success, error: nil)
        XCTAssertEqual(poem?.title, "Fixture title")
        XCTAssertEqual(poem?.author, "Fixture author")
        XCTAssertEqual(poem?.lines, [" First line ", "", "  Last line"])
        let mixed = Data(#"[{"title":"Blank","author":"Fixture","lines":[" "]},{"title":"Good","author":"Fixture","lines":["Verse"]}]"#.utf8)
        XCTAssertEqual(PoetryDBResponse.successfulHTTPResponse(data: mixed, response: success, error: nil)?.title, "Good")
    }
}
