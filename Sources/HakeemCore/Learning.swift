import Foundation

/// Learns from what was already cleaned: something that keeps coming back is in use, and cleaning it
/// often only costs downloads and build time.
public struct Habits: Sendable {
    private var cleaned: [String: [Date]] = [:]
    public init(history: [HistoryEntry], now: Date = Date()) {
        for e in history where now.timeIntervalSince(e.date) < 60 * 86400 {
            for i in e.items { cleaned[i.path, default: []].append(e.date) }
        }
    }

    /// Days to leave it alone after cleaning it 1, 2, 3, or more times in the last 60 days.
    static let rest: [Double] = [1, 3, 7, 14]

    /// How many times it was cleaned and came back in the last 60 days.
    public func returns(_ c: Candidate) -> Int { cleaned[c.path]?.count ?? 0 }

    /// Whether automatic cleaning should leave this for now. Short of space, one day is enough.
    public func resting(_ c: Candidate, level: Level, now: Date = Date()) -> Bool {
        guard c.kind != .temp, let dates = cleaned[c.path], let last = dates.max() else { return false }
        let days = level == .critical ? Self.rest[0] : Self.rest[min(dates.count, Self.rest.count) - 1]
        return now.timeIntervalSince(last) < days * 86400
    }
}

/// Follows free space over two weeks to say when the disk will be full at the current pace.
public struct Forecast: Codable, Sendable {
    public struct Sample: Codable, Sendable { public var date: Date; public var free: Int64 }
    public private(set) var samples: [Sample] = []
    public init() {}

    static func file(_ home: String) -> URL { Store.folder(home: home).appendingPathComponent("space.json") }
    public static func load(home: String) -> Forecast {
        (try? JSONDecoder().decode(Forecast.self, from: Data(contentsOf: file(home)))) ?? Forecast()
    }
    public func save(home: String) { try? JSONEncoder().encode(self).write(to: Self.file(home), options: .atomic) }

    /// Keeps one reading an hour. Returns whether it was kept.
    @discardableResult
    public mutating func add(free: Int64, now: Date = Date()) -> Bool {
        if let last = samples.last, now.timeIntervalSince(last.date) < 3600 { return false }
        samples = samples.filter { now.timeIntervalSince($0.date) < 14 * 86400 } + [Sample(date: now, free: free)]
        return true
    }

    /// Bytes lost per day, or nil when there is too little to go on. The median of all pairs, so one large
    /// download or one cleaning does not decide the answer.
    public func perDay(now: Date = Date()) -> Double? {
        let recent = samples.filter { now.timeIntervalSince($0.date) < 7 * 86400 }
        guard recent.count >= 12, let a = recent.first, let b = recent.last, b.date.timeIntervalSince(a.date) >= 2 * 86400 else { return nil }
        var slopes: [Double] = []
        for i in recent.indices {
            for j in recent.indices.dropFirst(i + 1) {
                let days = recent[j].date.timeIntervalSince(recent[i].date) / 86400
                if days >= 0.5 { slopes.append(Double(recent[i].free - recent[j].free) / days) }
            }
        }
        guard !slopes.isEmpty else { return nil }
        return slopes.sorted()[slopes.count / 2]
    }

    /// Whole days until the disk is full, when that is within a month.
    public func daysLeft(free: Int64, now: Date = Date()) -> Int? {
        guard let pace = perDay(now: now), pace >= Double(gigabyte) / 4 else { return nil }
        let days = Double(free) / pace
        return days <= 30 ? Int(days) : nil
    }
}

extension Level {
    /// Filling up within days: act one step earlier than the free space alone asks for.
    public func anticipating(daysLeft: Int?) -> Level {
        guard let d = daysLeft, d <= 5, self < .tight else { return self }
        return Level(rawValue: rawValue + 1) ?? self
    }
}

/// Folders whose data is shared with copies elsewhere (APFS clones). Deleting the other copy frees nothing
/// while these exist, which is why a disk can stay full after a large cleaning.
public enum SharedCopies {
    public struct Folder: Equatable, Sendable { public var path: String; public var shared: Int64 }

    public static func find(in roots: [String], minimum: Int64 = 10 * gigabyte, limit: Int = 2) -> [Folder] {
        roots.flatMap { find($0, minimum) }.sorted { $0.shared > $1.shared }.prefix(limit).map { $0 }
    }

    private static func find(_ root: String, _ minimum: Int64) -> [Folder] {
        var own: [String: Int64] = [:]
        Walker<Void>([.init(path: root, modified: 0, tag: ())], wantPrivate: true).run { f, info, children in
            let shared = info.disk_bytes - info.private_bytes
            if shared > 0 { own[f.path] = shared }
            return children.filter { !BuildRule.neverEnter.contains($0.name) }
                .map { .init(path: f.path + "/" + $0.name, modified: 0, tag: ()) }
        }
        // Add every folder's shared data to its parents, then keep the deepest folders that still reach the minimum.
        var total: [String: Int64] = [:]
        for (path, bytes) in own {
            var p = path
            while true {
                total[p, default: 0] += bytes
                guard p.count > root.count, let slash = p.lastIndex(of: "/") else { break }
                p = String(p[..<slash])
            }
        }
        let large = total.filter { $0.value >= minimum && $0.key != root }
        let parents = Set(large.keys.map { ($0 as NSString).deletingLastPathComponent })
        return large.filter { !parents.contains($0.key) }.map { Folder(path: $0.key, shared: $0.value) }
    }
}
