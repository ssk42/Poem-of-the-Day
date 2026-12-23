import Foundation
import XCTest
@testable import Poem_of_the_Day

final class PoemRepositoryDailyAITests: XCTestCase {
    private struct Fixture {
        let suite = "PoemRepositoryDailyAITests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let network = MockNetworkService()
        let ai = MockPoemGenerationService()
        let widget = MockWidgetReloader()
        let telemetry = MockTelemetryService()
        let history: PoemHistoryService
        let repository: PoemRepository

        init() {
            defaults = UserDefaults(suiteName: suite)!
            defaults.set("ai", forKey: StorageKeys.preferredPoemSource)
            history = PoemHistoryService(userDefaults: defaults)
            ai.isAvailableValue = true
            ai.poemToReturn = TestData.vibePoem
            network.poemToReturn = TestData.samplePoem
            repository = PoemRepository(
                networkService: network,
                newsService: MockNewsService(),
                vibeAnalyzer: MockVibeAnalyzer(),
                aiService: ai,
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

    func testAIPreferredDailyPoemPublishesOnce() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }

        let poem = try await fixture.repository.getDailyPoem()
        XCTAssertEqual(poem.id, TestData.vibePoem.id)
        XCTAssertEqual(fixture.ai.generateFromVibeCallCount, 1)
        XCTAssertEqual(fixture.network.callCount, 0)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 1)
        let history = await fixture.history.getHistory()
        let telemetry = await fixture.telemetry.getEventCount()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.poem.id, poem.id)
        XCTAssertEqual(history.first?.source, .aiGenerated)
        XCTAssertEqual(telemetry, 1)
        XCTAssertEqual(fixture.defaults.string(forKey: StorageKeys.poemTitle), poem.title)

        let cached = try await fixture.repository.getDailyPoem()
        XCTAssertEqual(cached.title, poem.title)
        XCTAssertEqual(fixture.ai.generateFromVibeCallCount, 1)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 1)
    }

    func testExplicitAIRefreshPublishesOncePerGeneration() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }

        _ = try await fixture.repository.getDailyPoem()
        let next = Poem(title: "Second synthetic AI poem", lines: ["Another verse"],
                        author: "Fixture", vibe: .hopeful, source: .aiGenerated)
        fixture.ai.poemToReturn = next
        let refreshed = try await fixture.repository.refreshDailyPoem()
        XCTAssertEqual(refreshed.id, next.id)
        XCTAssertEqual(fixture.ai.generateFromVibeCallCount, 2)
        XCTAssertEqual(fixture.network.callCount, 0)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 2)
        let history = await fixture.history.getHistory()
        let telemetry = await fixture.telemetry.getEventCount()
        XCTAssertEqual(history.map { $0.poem.id }, [next.id, TestData.vibePoem.id])
        XCTAssertEqual(telemetry, 2)
        XCTAssertEqual(fixture.defaults.string(forKey: StorageKeys.poemTitle), next.title)
    }

    func testFailedAIStillFallsBackToNetworkAndPublishesOnce() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.ai.shouldThrowError = true

        let poem = try await fixture.repository.getDailyPoem()
        XCTAssertEqual(poem.id, TestData.samplePoem.id)
        XCTAssertEqual(fixture.ai.generateFromVibeCallCount, 1)
        XCTAssertEqual(fixture.network.callCount, 1)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 1)
        let history = await fixture.history.getHistory()
        let telemetry = await fixture.telemetry.getEventCount()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.source, .api)
        XCTAssertEqual(telemetry, 2) // failed generation and successful fetch
        XCTAssertEqual(fixture.defaults.string(forKey: StorageKeys.poemTitle), poem.title)
    }

    func testDirectVibeGenerationStillPublishesOnce() async throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }

        let poem = try await fixture.repository.generateVibeBasedPoem()
        XCTAssertEqual(poem.id, TestData.vibePoem.id)
        XCTAssertEqual(fixture.widget.reloadAllTimelinesCallCount, 1)
        let history = await fixture.history.getHistory()
        let telemetry = await fixture.telemetry.getEventCount()
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(telemetry, 1)
    }
}
