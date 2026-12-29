import XCTest
@testable import HakeemCore

final class PlannerTests: XCTestCase {
    let now = Date()
    func c(_ path: String, _ kind: Candidate.Kind, gb: Double, idleDays: Double) -> Candidate {
        Candidate(path: path, kind: kind, label: path, bytes: Int64(gb * 1e9), lastUsed: now.addingTimeInterval(-idleDays * 86400), owner: path, root: nil)
    }
    func plan(free: Double, history: [HistoryEntry] = [], level: Level? = nil, _ list: [Candidate]) -> [String: Planner.Verdict] {
        let disk = Disk(free: Int64(free * 1e9), total: 494 * gigabyte)
        let p = Planner(disk: disk, level: level ?? Level(disk: disk), habits: Habits(history: history, now: now))
        return Dictionary(uniqueKeysWithValues: p.choose(list, now: now).map { ($0.candidate.path, $0.verdict) })
    }

    func testStopsWhenTheDiskIsComfortable() {
        let v = plan(free: 30, level: .tight, [c("old build", .build, gb: 11, idleDays: 30), c("packages", .cache, gb: 6, idleDays: 1)])
        XCTAssertEqual(v, ["old build": .take, "packages": .enoughSpace])
    }
    func testTakesWhatIsMissedLeastFirst() {
        let disk = Disk(free: 10 * gigabyte, total: 494 * gigabyte)
        let order = Planner(disk: disk, level: .tight, habits: Habits(history: [])).choose([
            c("download cache", .cache, gb: 2, idleDays: 1), c("recent build", .build, gb: 2, idleDays: 0.2),
            c("leftovers", .temp, gb: 0.01, idleDays: 3), c("old build", .build, gb: 2, idleDays: 20)], now: now).map(\.candidate.path)
        XCTAssertEqual(order, ["leftovers", "old build", "download cache", "recent build"])
    }
    func testCalmDiskKeepsEverythingButLeftovers() {
        XCTAssertEqual(plan(free: 200, [c("build", .build, gb: 9, idleDays: 90), c("temp", .temp, gb: 1, idleDays: 3)]),
                       ["build": .tooRecent, "temp": .take])
    }
    func testLeavesActiveSmallAndReturningThings() {
        let e = HistoryEntry(date: now.addingTimeInterval(-3600), gained: 1, automatic: true, items: [.init(label: "x", path: "returns", bytes: 1)])
        XCTAssertEqual(plan(free: 10, history: [e], [c("active", .build, gb: 5, idleDays: 0.05), c("small", .cache, gb: 0.01, idleDays: 9), c("returns", .cache, gb: 5, idleDays: 9)]),
                       ["active": .tooRecent, "small": .tooSmall, "returns": .comesBack])
    }

    func testLooksLessOftenWhenThereIsNothingToDo() {
        var r = Rhythm(), t = now
        let half = 1800.0, free = 15 * gigabyte
        XCTAssertTrue(r.isDue(level: .tight, free: free, now: t))
        var gaps: [Double] = []
        for _ in 0..<6 {
            r.looked(foundWork: false, free: free, interval: half, now: t)
            var gap = 0.0
            repeat { gap += half } while !r.isDue(level: .tight, free: free, now: t.addingTimeInterval(gap))
            gaps.append(gap / half); t = t.addingTimeInterval(gap)
        }
        XCTAssertEqual(gaps, [1, 2, 4, 6, 6, 6])
        XCTAssertTrue(r.isDue(level: .tight, free: free - gigabyte, now: t.addingTimeInterval(60)), "a gigabyte was lost")
        r.looked(foundWork: false, free: free, interval: half, now: t); r.wake()
        XCTAssertTrue(r.isDue(level: .tight, free: free, now: t.addingTimeInterval(60)))
        XCTAssertFalse(r.isDue(level: .calm, free: free, now: t.addingTimeInterval(7200)), "a calm disk is looked at once a day")
        r.looked(foundWork: true, free: free, interval: 6 * 3600, now: t)
        XCTAssertFalse(r.isDue(level: .tight, free: free, now: t.addingTimeInterval(3 * 3600)), "never more often than chosen")
    }

    func testClosesOnlyAppsWithNothingToDo() {
        func app(_ name: String, _ category: String, windows: Bool = false, hours: Double = 5, id: String = "x") -> IdleApps.App {
            .init(bundleID: id, category: "public.app-category." + category, bundle: name, hasWindows: windows, idle: hours * 3600)
        }
        let apps = [app("Drawing", "graphics-design"), app("Open drawing", "graphics-design", windows: true), app("Recent", "graphics-design", hours: 1),
                    app("Chat", "social-networking"), app("Music", "music"), app("Database", "developer-tools"), app("Unknown", ""),
                    app("Xcode", "developer-tools", id: "com.apple.dt.Xcode"), app("Exporting", "graphics-design"), app("Chess", "board-games")]
        var idle = IdleApps()
        let cpu = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundle, 100.0) })
        XCTAssertEqual(idle.closable(apps, cpu: cpu, now: now), [], "one look is not enough")
        var later = cpu; later["Exporting"] = 400; later["Drawing"] = 101
        XCTAssertEqual(idle.closable(apps, cpu: later, now: now.addingTimeInterval(60)), [], "too soon to tell")
        XCTAssertEqual(idle.closable(apps, cpu: later, now: now.addingTimeInterval(1800)).sorted(), ["Chess", "Drawing", "Xcode"])
    }
}
