import Foundation
import XCTest
@testable import Poem_of_the_Day

/// Keep the first fetch suspended until a second caller has had a chance to
/// enter the repository. Each actual fetch returns a different poem so an
/// unintended second fetch cannot pass by returning identical mock data.
private actor GatedPoemNetwork: NetworkServiceProtocol {
    private(set) var callCount = 0
    private var released = false
    private var error: PoemError?
    private var started: [CheckedContinuation<Void, Never>] = []
    private var pending: [CheckedContinuation<Void, Never>] = []

    func fetchRandomPoem() async throws -> Poem {
        callCount += 1
        let request = callCount
        let failure = error
        started.forEach { $0.resume() }
        started.removeAll()
        if !released {
            await withCheckedContinuation { pending.append($0) }
        }
        try Task.checkCancellation()
        if let failure { throw failure }
        return Poem(title: "Fixture \(request)", lines: ["Synthetic poem"], author: "Fixture")
    }

    func waitForFirstCall() async {
        if callCount > 0 { return }
        await withCheckedContinuation { started.append($0) }
    }

    func release() {
        released = true
        let waiters = pending
        pending.removeAll()
        waiters.forEach { $0.resume() }
    }

    func setError(_ error: PoemError?) {
        self.error = error
    }
}

private actor ConcurrencyTelemetrySink: TelemetryServiceProtocol {
    private var events: [AnyTelemetryEvent] = []
    func track(_ event: TelemetryEvent) async { events.append(AnyTelemetryEvent(event)) }
    func flush() async {}
    func configure(with configuration: TelemetryConfiguration) async {}
    func isEnabled() async -> Bool { true }
    func getEventCount() async -> Int { events.count }
    func getEventSummary() async -> TelemetryEventSummary { TelemetryEventSummary() }
    func exportAllEvents() async -> [AnyTelemetryEvent] { events }
    func exportEventsAsJSON() async -> String? { nil }
}

final class PoemRepositoryConcurrencyTests: XCTestCase {
    private struct Fixture {
        let suite = "PoemRepositoryConcurrencyTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let network = GatedPoemNetwork()
        let history: PoemHistoryService
        let telemetry = ConcurrencyTelemetrySink()
        let widget = MockWidgetReloader()
        let repository: PoemRepository

        init() {
            defaults = UserDefaults(suiteName: suite)!
            defaults.set("api", forKey: StorageKeys.preferredPoemSource)
            history = PoemHistoryService(userDefaults: defaults)
            repository = PoemRepository(
                networkService: network,
                newsService: MockNewsService(),
                vibeAnalyzer: MockVibeAnalyzer(),
                aiService: MockPoemGenerationService(),
                telemetryService: telemetry,
                historyService: history,
                userDefaults: defaults,
                widgetReloader: widget
            )
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
        }
    }

    /// The network remains gated; this is only a scheduling opportunity for
    /// the second task, not a timed network response or real network access.
    private func allowOtherCallerToEnter() async throws {
        try await Task.sleep(nanoseconds: 80_000_000)
    }

    func testConcurrentDailyLoadsShareOnePoemAndSideEffects() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let repo = fixture.repository
        let first = Task { try await repo.getDailyPoem() }
        await fixture.network.waitForFirstCall()
        let second = Task { try await repo.getDailyPoem() }
        try await allowOtherCallerToEnter()
        await fixture.network.release()

        let a = try await first.value
        let b = try await second.value
        let requests = await fixture.network.callCount
        let history = await fixture.history.getEntryCount()
        let telemetry = await fixture.telemetry.getEventCount()
        XCTAssertEqual(a.id, b.id)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(history, 1)
        XCTAssertEqual(telemetry, 1)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 1)

        // A later automatic call reads the cache, while an explicit refresh
        // issued after completion still requests a new poem.
        let cached = try await repo.getDailyPoem()
        let afterCache = await fixture.network.callCount
        XCTAssertEqual(cached.title, a.title)
        XCTAssertEqual(afterCache, 1)
        let refreshed = try await repo.refreshDailyPoem()
        let afterRefresh = await fixture.network.callCount
        XCTAssertNotEqual(refreshed.id, a.id)
        XCTAssertEqual(afterRefresh, 2)
    }

    func testOverlappingRefreshJoinsDailyLoad() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let repo = fixture.repository
        let daily = Task { try await repo.getDailyPoem() }
        await fixture.network.waitForFirstCall()
        let refresh = Task { try await repo.refreshDailyPoem() }
        try await allowOtherCallerToEnter()
        await fixture.network.release()

        let a = try await daily.value
        let b = try await refresh.value
        let requests = await fixture.network.callCount
        XCTAssertEqual(a.id, b.id)
        XCTAssertEqual(requests, 1)
    }

    func testRefreshImmediatelyAfterJoinedCallerCompletesStartsNewFetch() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let repo = fixture.repository
        let first = Task { try await repo.getDailyPoem() }
        await fixture.network.waitForFirstCall()
        let joined = Task {
            let daily = try await repo.getDailyPoem()
            let refreshed = try await repo.refreshDailyPoem()
            return (daily, refreshed)
        }
        try await allowOtherCallerToEnter()
        await fixture.network.release()

        let initial = try await first.value
        let (daily, refreshed) = try await joined.value
        let count = await fixture.network.callCount
        XCTAssertEqual(initial.id, daily.id)
        XCTAssertNotEqual(daily.id, refreshed.id)
        XCTAssertEqual(count, 2)
    }

    func testBurstOfDailyCallersOnlyCachesOnce() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let repo = fixture.repository
        let tasks = (0..<12).map { _ in Task { try await repo.getDailyPoem() } }
        await fixture.network.waitForFirstCall()
        try await allowOtherCallerToEnter()
        await fixture.network.release()

        var ids = Set<UUID>()
        for task in tasks {
            ids.insert(try await task.value.id)
        }
        let requests = await fixture.network.callCount
        let history = await fixture.history.getEntryCount()
        XCTAssertEqual(ids.count, 1)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(history, 1)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 1)
    }

    func testSharedFailureClearsPendingFetchForRetry() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        await fixture.network.setError(.rateLimited)
        let repo = fixture.repository
        let first = Task { try await repo.getDailyPoem() }
        await fixture.network.waitForFirstCall()
        let second = Task { try await repo.getDailyPoem() }
        try await allowOtherCallerToEnter()
        await fixture.network.release()

        for request in [first, second] {
            do {
                _ = try await request.value
                XCTFail("Expected shared rate-limit failure")
            } catch let error as PoemError {
                XCTAssertEqual(error, .rateLimited)
            }
        }
        let failedRequests = await fixture.network.callCount
        let historyBeforeRetry = await fixture.history.getEntryCount()
        XCTAssertEqual(failedRequests, 1)
        XCTAssertEqual(historyBeforeRetry, 0)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 0)

        await fixture.network.setError(nil)
        _ = try await repo.getDailyPoem()
        let requestsAfterRetry = await fixture.network.callCount
        XCTAssertEqual(requestsAfterRetry, 2)
    }

    func testCancelledWaiterDoesNotCancelSharedFetch() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let repo = fixture.repository
        let cancelled = Task { try await repo.getDailyPoem() }
        await fixture.network.waitForFirstCall()
        let remaining = Task { try await repo.getDailyPoem() }
        try await allowOtherCallerToEnter()
        cancelled.cancel()
        await fixture.network.release()

        do {
            _ = try await cancelled.value
            XCTFail("Expected caller cancellation")
        } catch is CancellationError {}
        _ = try await remaining.value
        let requests = await fixture.network.callCount
        let history = await fixture.history.getEntryCount()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(history, 1)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 1)
    }
}
