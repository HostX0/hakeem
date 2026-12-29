import Foundation

public struct CleanResult: Sendable {
    public var removed: [Candidate] = []
    public var refused: [Plan.Skipped] = []
    /// Difference in real free space, measured after the disk settled.
    public var gained: Int64 = 0
}

public struct Cleaner: Sendable {
    public let env: Environment
    static let suffix = ".hakeem-removing"
    public init(env: Environment) { self.env = env }

    /// Checks every candidate again right before removing it.
    public func clean(_ candidates: [Candidate], policy: Policy, shouldStop: @Sendable () -> Bool = { false },
                      progress: @Sendable (Candidate, Int) -> Void = { _, _ in }) -> CleanResult {
        var result = CleanResult()
        let before = Disk.read(env.home)?.free ?? 0
        for (i, c) in candidates.enumerated() {
            if shouldStop() { break }
            progress(c, i)
            if let refusal = recheck(c, policy: policy) { result.refused.append(.init(path: c.path, reason: refusal)); continue }
            do { try remove(c.path); result.removed.append(c) }
            catch { result.refused.append(.init(path: c.path, reason: .failed)) }
        }
        if !result.removed.isEmpty {
            // APFS frees blocks a moment after the files are gone.
            var last = Disk.read(env.home)?.free ?? before
            for _ in 0..<6 {
                Thread.sleep(forTimeInterval: 0.7)
                let now = Disk.read(env.home)?.free ?? last
                if now <= last { last = max(last, now); break }
                last = now
            }
            result.gained = max(0, last - before)
        }
        return result
    }

    func recheck(_ c: Candidate, policy: Policy) -> Refusal? {
        let safety = Safety(env: env)
        if let r = safety.shape(c) { return r }
        var fresh = c
        if c.root != nil {
            guard let same = Scanner(env: env).projectActivity(c.owner) else { return .missing }
            fresh.lastUsed = same
        } else { fresh.lastUsed = .distantPast }
        let (info, refusal) = safety.contents(c)
        if let refusal { return refusal }
        fresh.lastUsed = max(fresh.lastUsed, info.newest)
        guard fresh.allowed(by: policy, now: env.now()) else { return .recent }
        return safety.use(c, env.processes())
    }

    /// Renames first, so an interrupted removal never leaves a half-empty folder a tool would trust.
    func remove(_ path: String) throws {
        let aside = path + "." + UUID().uuidString.prefix(8) + Self.suffix
        guard rename(path, aside) == 0 else { throw CocoaError(.fileWriteUnknown) }
        Journal(env: env).add(aside)
        try FileManager.default.removeItem(atPath: aside)
        Journal(env: env).remove(aside)
    }

    /// Finishes removals that were cut short by a restart.
    public func finishInterrupted() {
        let journal = Journal(env: env)
        for path in journal.all() {
            if path.hasSuffix(Self.suffix), Safety.isRealFolder(path), Environment.canonical(path) == path {
                try? FileManager.default.removeItem(atPath: path)
            }
            if !FileManager.default.fileExists(atPath: path) { journal.remove(path) }
        }
    }
}

struct Journal {
    let file: URL
    init(env: Environment) { file = Store.folder(home: env.home).appendingPathComponent("removing.json") }
    func all() -> [String] { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: file))) ?? [] }
    private func save(_ list: [String]) { try? JSONEncoder().encode(list).write(to: file, options: .atomic) }
    func add(_ p: String) { save(all() + [p]) }
    func remove(_ p: String) { save(all().filter { $0 != p }) }
}

public enum Store {
    public static func folder(home: String) -> URL {
        let url = URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Hakeem")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
