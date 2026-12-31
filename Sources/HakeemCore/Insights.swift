import CHakeem
import Foundation

/// Something large that only the user can judge. Hakeem never removes these on its own.
public struct Decision: Identifiable, Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case oldDownload(days: Int)
        case emulator
        case driveCache
        case idleApp(hours: Int)
        case restart(days: Int)
        case sharedCopy
        case forgotten(days: Int)
    }
    public enum Action: Equatable, Sendable { case trash([String]), show([String]), quit(pid: Int32), none }
    public var id: String
    public var name: String
    public var bytes: Int64
    public var reason: Reason
    public var action: Action
    public init(id: String, name: String, bytes: Int64, reason: Reason, action: Action) {
        self.id = id; self.name = name; self.bytes = bytes; self.reason = reason; self.action = action
    }

    public static func onDisk(home: String, now: Date = Date()) -> [Decision] {
        var out: [Decision] = []
        let downloads = URL(fileURLWithPath: home + "/Downloads")
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .addedToDirectoryDateKey, .isRegularFileKey]
        for url in (try? FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? [] {
            guard let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
            let date = max(v.contentModificationDate ?? now, v.addedToDirectoryDate ?? .distantPast)
            let days = Int(now.timeIntervalSince(date) / 86400)
            let bytes = TreeInfo.scan(url.path).bytes
            if bytes >= gigabyte, days >= 7 {
                out.append(.init(id: url.path, name: url.lastPathComponent, bytes: bytes, reason: .oldDownload(days: days), action: .trash([url.path])))
            }
        }
        let emulator = ["/Applications/BlueStacks.app", "/Users/Shared/Library/Application Support/BlueStacks"]
            .filter { FileManager.default.fileExists(atPath: $0) }
        if !emulator.isEmpty {
            out.append(.init(id: "bluestacks", name: "BlueStacks", bytes: emulator.map { TreeInfo.scan($0).bytes }.reduce(0, +),
                             reason: .emulator, action: .trash(emulator)))
        }
        let drive = TreeInfo.scan(home + "/Library/Application Support/Google/DriveFS").bytes
        if drive >= 5 * gigabyte {
            out.append(.init(id: "drive", name: "Google Drive", bytes: drive, reason: .driveCache, action: .none))
        }
        return out.sorted { ($0.action != .none ? 1 : 0, $0.bytes) > ($1.action != .none ? 1 : 0, $1.bytes) }
    }

    /// Only shown, never offered for removal: Hakeem cannot know which of two copies is the original.
    public static func sharedCopies(in roots: [String]) -> [Decision] {
        SharedCopies.find(in: roots).map {
            .init(id: "shared-" + $0.path, name: ($0.path as NSString).lastPathComponent, bytes: $0.shared, reason: .sharedCopy, action: .show([$0.path]))
        }
    }

    /// Very large files in project folders that nobody touched for two weeks. Only shown.
    public static func forgotten(in roots: [String], now: Date = Date(), minimum: Int64 = 2 * gigabyte) -> [Decision] {
        final class Box { var found: [(String, hk_file)] = [] }
        let box = Box()
        for root in roots {
            hk_each_file(root, minimum, Int64(now.timeIntervalSince1970) - 14 * 86400, { path, info, ctx in
                guard let path, let info, let ctx else { return }
                Unmanaged<Box>.fromOpaque(ctx).takeUnretainedValue().found.append((String(cString: path), info.pointee))
            }, Unmanaged.passUnretained(box).toOpaque())
        }
        return box.found.sorted { $0.1.size > $1.1.size }.prefix(3).map { path, f in
            .init(id: "file-" + path, name: (path as NSString).lastPathComponent, bytes: f.size,
                  reason: .forgotten(days: Int(now.timeIntervalSince1970 - Double(f.mtime)) / 86400), action: .show([path]))
        }
    }

    public static func restart(_ memory: Memory, uptime: TimeInterval = Decision.uptime) -> Decision? {
        let days = Int(uptime / 86400)
        guard days >= 5, memory.swap > memory.total / 3 else { return nil }
        return .init(id: "restart", name: "", bytes: memory.swap, reason: .restart(days: days), action: .none)
    }
    public static var uptime: TimeInterval {
        var boot = timeval(), size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return 0 }
        return Date().timeIntervalSince1970 - Double(boot.tv_sec)
    }
}

public enum ProcessMemory {
    /// Memory of an app together with its helpers, for each bundle folder.
    public static func footprints(of bundles: [String], in snapshot: ProcessSnapshot) -> [String: (bytes: Int64, cpu: Double)] {
        var out: [String: (bytes: Int64, cpu: Double)] = [:]
        for e in snapshot.executables {
            guard let b = bundles.first(where: { e.value.hasPrefix($0 + "/") }) else { continue }
            var bytes: Int64 = 0, cpu = 0.0, age = 0.0
            if hk_proc_usage(e.pid, &bytes, &cpu, &age) == 0 { let o = out[b] ?? (0, 0); out[b] = (o.bytes + bytes, o.cpu + cpu) }
        }
        return out
    }
}

/// Finds Gradle and Kotlin build helpers that have done nothing for an hour.
public struct IdleHelpers: Sendable {
    private var seen: [Int32: (cpu: Double, since: Date)] = [:]
    public init() {}
    static let helper = "org\\.gradle\\.launcher\\.daemon\\.bootstrap\\.GradleDaemon|org\\.jetbrains\\.kotlin\\.daemon\\.KotlinCompileDaemon"
    static let client = "GradleWrapperMain|org\\.gradle\\.launcher\\.GradleMain|gradlew"

    public mutating func idle(in s: ProcessSnapshot, now: Date = Date(),
                              usage: (Int32) -> (cpu: Double, age: Double)? = IdleHelpers.usage) -> [Int32] {
        guard s.reliable else { seen = [:]; return [] }
        func match(_ p: String) -> Set<Int32> {
            Set(s.arguments.filter { $0.value.range(of: p, options: .regularExpression) != nil }.map(\.pid))
        }
        let helpers = match(Self.helper)
        seen = seen.filter { helpers.contains($0.key) }
        for pid in helpers {
            guard let u = usage(pid) else { seen[pid] = nil; continue }
            if let old = seen[pid], u.cpu >= old.cpu, u.cpu - old.cpu < 2 { continue } // housekeeping only
            seen[pid] = (u.cpu, now)
        }
        // A waiting build keeps its client open.
        guard match(Self.client).subtracting(helpers).isEmpty else { return [] }
        return seen.filter { now.timeIntervalSince($0.value.since) >= 3600 }.map(\.key).sorted()
    }
    public static func usage(_ pid: Int32) -> (cpu: Double, age: Double)? {
        var bytes: Int64 = 0, cpu = 0.0, age = 0.0
        return hk_proc_usage(pid, &bytes, &cpu, &age) == 0 ? (cpu, age) : nil
    }
}

/// Remembers folder sizes once a day, to say what grew.
public struct Growth: Codable, Sendable {
    public struct Day: Codable, Sendable { public var date: Date; public var sizes: [String: Int64] }
    public var days: [Day] = []
    public init() {}

    static let watched = ["Codex": ".codex", "Claude": ".claude", "Google Drive": "Library/Application Support/Google/DriveFS",
                          "Xcode": "Library/Developer", "Caches": "Library/Caches"]

    static func file(_ home: String) -> URL { Store.folder(home: home).appendingPathComponent("growth.json") }
    public static func load(home: String) -> Growth {
        (try? JSONDecoder().decode(Growth.self, from: Data(contentsOf: file(home)))) ?? Growth()
    }
    public mutating func record(home: String, now: Date = Date()) {
        if let last = days.last, now.timeIntervalSince(last.date) < 20 * 3600 { return }
        let sizes = Self.watched.mapValues { TreeInfo.scan(home + "/" + $0).bytes }
        days = Array((days + [Day(date: now, sizes: sizes)]).suffix(30))
        try? JSONEncoder().encode(self).write(to: Self.file(home), options: .atomic)
    }
    /// The folder that grew most since the day before, when it matters.
    public var biggest: (name: String, bytes: Int64)? {
        guard days.count >= 2 else { return nil }
        let new = days[days.count - 1].sizes, old = days[days.count - 2].sizes
        return new.compactMap { k, v in old[k].map { (name: k, bytes: v - $0) } }
            .filter { $0.bytes >= gigabyte }.max { $0.bytes < $1.bytes }
    }
}

public struct HistoryEntry: Codable, Identifiable, Sendable {
    public struct Item: Codable, Sendable {
        public var label: String, path: String, bytes: Int64
        package init(label: String, path: String, bytes: Int64) { self.label = label; self.path = path; self.bytes = bytes }
    }
    public var date: Date
    public var gained: Int64
    public var automatic: Bool
    public var items: [Item]
    public var id: Date { date }
    package init(date: Date, gained: Int64, automatic: Bool, items: [Item]) {
        self.date = date; self.gained = gained; self.automatic = automatic; self.items = items
    }

    static func file(_ home: String) -> URL { Store.folder(home: home).appendingPathComponent("history.json") }
    public static func load(home: String) -> [HistoryEntry] {
        (try? JSONDecoder().decode([HistoryEntry].self, from: Data(contentsOf: file(home)))) ?? []
    }
    public static func add(_ r: CleanResult, automatic: Bool, home: String) {
        guard !r.removed.isEmpty else { return }
        add(HistoryEntry(date: Date(), gained: r.gained, automatic: automatic,
                         items: r.removed.map { .init(label: $0.label, path: $0.path, bytes: $0.bytes) }), home: home)
    }
    /// Identical files that now share one copy. Nothing was removed.
    public static func add(_ r: Joiner.Result, home: String) {
        guard r.files > 0 else { return }
        add(HistoryEntry(date: Date(), gained: r.bytes, automatic: true, items: [.init(label: "\(r.files)", path: joinedPath, bytes: r.bytes)]), home: home)
    }
    static let joinedPath = "joined"
    /// How many files were joined, when this entry is about that.
    public var joined: Int? { items.count == 1 && items[0].path == Self.joinedPath ? Int(items[0].label) : nil }
    private static func add(_ e: HistoryEntry, home: String) {
        try? JSONEncoder().encode(Array((load(home: home) + [e]).suffix(300))).write(to: file(home), options: .atomic)
    }
}
