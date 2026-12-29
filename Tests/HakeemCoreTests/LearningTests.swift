import XCTest
@testable import HakeemCore

final class LearningTests: XCTestCase {
    let now = Date()
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
    func item(_ kind: Candidate.Kind = .cache) -> Candidate {
        Candidate(path: "/c", kind: kind, label: "c", bytes: 1, lastUsed: ago(30), owner: "/c", root: nil)
    }
    func history(_ days: [Double]) -> [HistoryEntry] {
        days.map { HistoryEntry(date: ago($0), gained: 1, automatic: true, items: [.init(label: "c", path: "/c", bytes: 1)]) }
    }
    func forecast(hours: Int, _ free: (Double) -> Double) -> Forecast {
        var f = Forecast()
        for h in 0...hours { f.add(free: Int64(free(Double(h) / 24) * 1e9), now: ago(Double(hours - h) / 24)) }
        return f
    }

    func testWhatKeepsComingBackIsLeftAloneLonger() {
        func resting(_ days: [Double], _ level: Level = .tight, _ kind: Candidate.Kind = .cache) -> Bool {
            Habits(history: history(days), now: now).resting(item(kind), level: level, now: now)
        }
        XCTAssertFalse(resting([]))
        XCTAssertTrue(resting([0.5])); XCTAssertFalse(resting([2]))
        XCTAssertTrue(resting([2, 9])); XCTAssertFalse(resting([4, 9]))
        XCTAssertTrue(resting([10, 20, 30, 40])); XCTAssertFalse(resting([15, 20, 30, 40]))
        XCTAssertFalse(resting([2, 70, 80, 90]), "old cleanings are forgotten")
        XCTAssertFalse(resting([2, 9, 20], .critical), "short of space, one day is enough")
        XCTAssertFalse(resting([0.1], .tight, .temp))
    }

    func testForecastFollowsThePace() throws {
        XCTAssertEqual(try XCTUnwrap(forecast(hours: 96) { 50 - 4 * $0 }.daysLeft(free: 34_000_000_000, now: now)), 8)
        XCTAssertNil(forecast(hours: 96) { _ in 50 }.daysLeft(free: 50_000_000_000, now: now), "steady")
        XCTAssertNil(forecast(hours: 96) { 50 + $0 }.daysLeft(free: 50_000_000_000, now: now), "getting emptier")
        XCTAssertNil(forecast(hours: 20) { 50 - 20 * $0 }.daysLeft(free: 30_000_000_000, now: now), "too early to say")
    }
    func testOneLargeDownloadIsNotATrend() {
        XCTAssertNil(forecast(hours: 144) { $0 < 5 ? 60 : 30 }.daysLeft(free: 30_000_000_000, now: now))
    }
    func testForecastKeepsOneReadingAnHour() {
        var f = Forecast()
        XCTAssertTrue(f.add(free: 1, now: now)); XCTAssertFalse(f.add(free: 2, now: now.addingTimeInterval(600)))
        XCTAssertTrue(f.add(free: 3, now: now.addingTimeInterval(15 * 86400))); XCTAssertEqual(f.samples.count, 1)
    }
    func testActsEarlierOnlyWhenFillingUpSoon() {
        XCTAssertEqual(Level.watch.anticipating(daysLeft: 4), .tight)
        XCTAssertEqual(Level.calm.anticipating(daysLeft: 4), .watch)
        XCTAssertEqual(Level.watch.anticipating(daysLeft: 9), .watch)
        XCTAssertEqual(Level.watch.anticipating(daysLeft: nil), .watch)
        XCTAssertEqual(Level.tight.anticipating(daysLeft: 1), .tight)
    }

    func testFindsFoldersThatShareTheirData() throws {
        let fm = FileManager.default
        let root = Environment.canonical(NSTemporaryDirectory())! + "/hakeem-shared-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: root) }
        try fm.createDirectory(atPath: root + "/work/original", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/alone", withIntermediateDirectories: true)
        let data = Data((0..<4_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try data.write(to: URL(fileURLWithPath: root + "/work/original/a")); try data.write(to: URL(fileURLWithPath: root + "/alone/b"))
        XCTAssertEqual(SharedCopies.find(in: [root], minimum: 1_000_000), [])
        try fm.copyItem(atPath: root + "/work/original", toPath: root + "/work/copy") // a clone on APFS
        let found = SharedCopies.find(in: [root], minimum: 1_000_000).map(\.path).sorted()
        XCTAssertEqual(found, [root + "/work/copy", root + "/work/original"])
    }

    func testBuildHelpersStopOnlyAfterAQuietHour() {
        var helpers = IdleHelpers()
        var s = ProcessSnapshot(); s.reliable = true
        s.arguments = [.init(pid: 7, value: "java org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.9")]
        func idle(_ hours: Double, cpu: Double) -> [Int32] {
            helpers.idle(in: s, now: now.addingTimeInterval(hours * 3600)) { _ in (cpu, 9999) }
        }
        XCTAssertEqual(idle(0, cpu: 10), []); XCTAssertEqual(idle(0.5, cpu: 10.5), [])
        XCTAssertEqual(idle(1.1, cpu: 11), [7])
        XCTAssertEqual(idle(1.2, cpu: 40), [], "it worked again")
        s.arguments.append(.init(pid: 8, value: "java org.gradle.wrapper.GradleWrapperMain build"))
        XCTAssertEqual(idle(3, cpu: 40), [], "a build is waiting for it")
    }
}
