import Foundation

/// Decides what is worth removing now: what frees the most and will be missed the least comes first, and it
/// stops as soon as the disk is comfortable. Everything not needed for that stays, so tools stay fast.
public struct Planner: Sendable {
    public enum Verdict: Equatable, Sendable { case take, enoughSpace, comesBack, tooRecent, tooSmall }
    public struct Choice: Equatable, Sendable { public var candidate: Candidate; public var verdict: Verdict }

    public var disk: Disk
    public var level: Level
    public var habits: Habits
    public init(disk: Disk, level: Level, habits: Habits) { self.disk = disk; self.level = level; self.habits = habits }

    /// Work to get one gigabyte back: a rebuild is quick, packages must be downloaded again.
    static func effort(_ kind: Candidate.Kind) -> Double {
        switch kind { case .temp: 0; case .app, .build: 1; case .packages: 2; case .cache: 3; case .archive: 6 }
    }

    /// Space gained for the trouble it may cause.
    func worth(_ c: Candidate, now: Date) -> Double {
        let effort = Self.effort(c.kind)
        guard effort > 0 else { return .infinity }
        let idleDays = min(60, max(0, now.timeIntervalSince(c.lastUsed) / 86400))
        // Work touched today will most likely be needed tomorrow, so idle time weighs heavily.
        return Double(c.bytes) / Double(gigabyte) * (0.1 + idleDays) / (effort * Double(1 + habits.returns(c)))
    }

    public func choose(_ candidates: [Candidate], now: Date = Date()) -> [Choice] {
        let policy = Policy.automatic(level), goal = Level.goal(disk)
        var free = disk.free
        return candidates.map { ($0, worth($0, now: now)) }.sorted { $0.1 > $1.1 }.map { c, _ in
            let verdict: Verdict = if !c.allowed(by: policy, now: now) { .tooRecent }
                else if c.kind != .temp && c.bytes < 50_000_000 { .tooSmall }
                else if habits.resting(c, level: level, now: now) { .comesBack }
                else if c.kind != .temp && free >= goal { .enoughSpace }
                else { .take }
            if verdict == .take { free += c.bytes }
            return Choice(candidate: c, verdict: verdict)
        }
    }
}

/// When to look through the disk again. Each check that finds nothing to do doubles the wait, up to three
/// hours; losing a gigabyte or closing an app that holds a cache ends the wait.
public struct Rhythm: Equatable, Sendable {
    static let longest: TimeInterval = 3 * 3600
    private var last: (date: Date, free: Int64)?
    private var wait: TimeInterval = 0
    public init() {}

    public static func == (a: Rhythm, b: Rhythm) -> Bool { a.wait == b.wait && a.last?.date == b.last?.date }

    public func isDue(level: Level, free: Int64, now: Date = Date()) -> Bool {
        guard let last else { return true }
        let passed = now.timeIntervalSince(last.date)
        if level == .calm { return passed >= 86400 }
        // A little slack, so a timer that fires slightly early is not turned away.
        return passed >= wait - 60 || last.free - free >= gigabyte
    }
    public mutating func looked(foundWork: Bool, free: Int64, interval: TimeInterval, now: Date = Date()) {
        wait = foundWork || wait == 0 ? interval : max(interval, min(wait * 2, Self.longest))
        last = (now, free)
    }
    /// Something changed that may allow more cleaning.
    public mutating func wake() { wait = 0 }
}

/// What the last automatic check came to, in the user's terms.
public enum Outcome: Codable, Equatable, Sendable {
    case comfortable
    case cleaned(Int64)
    case nothingSafe
    case waitingBusy
    case waitingBattery
}
