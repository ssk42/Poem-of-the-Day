import Foundation
import XCTest
@testable import Poem_of_the_Day

final class PoemHistoryPersistenceTests: XCTestCase {
    private struct Fixture {
        let suite = "HistoryPersistenceTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let writer: PoemHistoryService
        let reader: PoemHistoryService

        init() {
            defaults = UserDefaults(suiteName: suite)!
            writer = PoemHistoryService(userDefaults: defaults)
            reader = PoemHistoryService(userDefaults: defaults)
        }

        func cleanup() { defaults.removePersistentDomain(forName: suite) }
    }

    private func poem(_ name: String) -> Poem {
        Poem(title: name, lines: ["Synthetic verse"], author: "Fixture")
    }

    func testReaderObservesAnotherServiceAddingAndDeletingHistory() async {
        let f = Fixture()
        defer { f.cleanup() }
        let a = poem("First"), b = poem("Second")
        await f.writer.addEntry(a, source: .api, vibe: nil)
        let initial = await f.reader.getHistory()
        XCTAssertEqual(initial.map { $0.poem.id }, [a.id])

        await f.writer.addEntry(b, source: .api, vibe: nil)
        let updated = await f.reader.getHistory()
        XCTAssertEqual(updated.map { $0.poem.id }, [b.id, a.id])

        let writerHistory = await f.writer.getHistory()
        guard let first = writerHistory.first(where: { $0.poem.id == a.id }) else {
            return XCTFail("Fixture entry missing")
        }
        await f.writer.deleteEntry(first)
        let deleted = await f.reader.getHistory()
        XCTAssertEqual(deleted.map { $0.poem.id }, [b.id])
    }

    func testStaleDeleteCannotResurrectClearedHistory() async {
        let f = Fixture()
        defer { f.cleanup() }
        await f.writer.addEntry(poem("First"), source: .api, vibe: nil)
        await f.writer.addEntry(poem("Second"), source: .api, vibe: nil)
        let cached = await f.reader.getHistory()
        XCTAssertEqual(cached.count, 2)
        guard let old = cached.first else { return XCTFail("Fixture history missing") }

        await f.writer.clearHistory()
        let cleared = await f.reader.getHistory()
        XCTAssertTrue(cleared.isEmpty)
        await f.reader.deleteEntry(old)

        let fresh = PoemHistoryService(userDefaults: f.defaults)
        let persisted = await fresh.getHistory()
        XCTAssertTrue(persisted.isEmpty)
        XCTAssertNil(f.defaults.data(forKey: StorageKeys.poemHistory))
    }

    func testStaleDeleteDoesNotOverwriteNewHistoryAfterClear() async {
        let f = Fixture()
        defer { f.cleanup() }
        let old = poem("Old"), new = poem("New")
        await f.writer.addEntry(old, source: .api, vibe: nil)
        let cached = await f.reader.getHistory()
        guard let entry = cached.first else { return XCTFail("Fixture entry missing") }

        await f.writer.clearHistory()
        await f.writer.addEntry(new, source: .api, vibe: nil)
        await f.reader.deleteEntry(entry)
        let fresh = PoemHistoryService(userDefaults: f.defaults)
        let history = await fresh.getHistory()
        XCTAssertEqual(history.map { $0.poem.id }, [new.id])
    }

    func testExternallyCorruptedStorageDoesNotReturnStaleCache() async {
        let f = Fixture()
        defer { f.cleanup() }
        await f.writer.addEntry(poem("Cached"), source: .api, vibe: nil)
        let cached = await f.reader.getHistory()
        guard let entry = cached.first else { return XCTFail("Fixture entry missing") }

        f.defaults.set(Data("malformed".utf8), forKey: StorageKeys.poemHistory)
        let history = await f.reader.getHistory()
        XCTAssertTrue(history.isEmpty)
        await f.reader.deleteEntry(entry)
        XCTAssertEqual(f.defaults.data(forKey: StorageKeys.poemHistory), Data("malformed".utf8))
    }

    func testStreakRemainsActiveWhenMostRecentReadWasYesterday() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let days = [1, 1, 2, 3, 7, 8]
        let entries = days.enumerated().map { index, daysAgo in
            PoemHistoryEntry(poem: poem("Day fixture \(index)"),
                             viewedDate: calendar.date(byAdding: .day, value: -daysAgo, to: today)!,
                             source: .api)
        }
        f.defaults.set(try JSONEncoder().encode(entries), forKey: StorageKeys.poemHistory)
        let streak = await f.writer.getStreakInfo()
        XCTAssertEqual(streak.currentStreak, 3)
        XCTAssertEqual(streak.longestStreak, 3)
        XCTAssertEqual(streak.totalDaysWithPoems, 5)
    }

    func testStreakEndsAfterMissingTwoCalendarDays() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let entries = [2, 3, 4].map { daysAgo in
            PoemHistoryEntry(poem: poem("Day fixture \(daysAgo)"),
                             viewedDate: calendar.date(byAdding: .day, value: -daysAgo, to: today)!,
                             source: .api)
        }
        f.defaults.set(try JSONEncoder().encode(entries), forKey: StorageKeys.poemHistory)
        let streak = await f.writer.getStreakInfo()
        XCTAssertEqual(streak.currentStreak, 0)
        XCTAssertEqual(streak.longestStreak, 3)
        XCTAssertEqual(streak.totalDaysWithPoems, 3)
    }

    func testOneServiceSerializesConcurrentHistoryMutations() async {
        let f = Fixture()
        defer { f.cleanup() }
        let poems = (0..<40).map { poem("Poem \($0)") }
        await withTaskGroup(of: Void.self) { group in
            for p in poems { group.addTask { await f.writer.addEntry(p, source: .api, vibe: nil) } }
        }
        let all = await f.writer.getHistory()
        XCTAssertEqual(Set(all.map { $0.poem.id }), Set(poems.map(\.id)))
        let removed = Array(all.prefix(20))
        await withTaskGroup(of: Void.self) { group in
            for entry in removed { group.addTask { await f.writer.deleteEntry(entry) } }
        }
        let rest = await f.writer.getHistory()
        XCTAssertEqual(Set(rest.map(\.id)), Set(all.dropFirst(20).map(\.id)))
    }
}
