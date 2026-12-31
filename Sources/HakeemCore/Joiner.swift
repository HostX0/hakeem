import CHakeem
import CryptoKit
import Foundation

/// Finds files that hold exactly the same bytes and lets them share one copy on the disk (APFS clones).
/// Nothing is removed: every file stays where it is and can be changed on its own afterwards.
public struct Joiner: Sendable {
    public struct Result: Equatable, Sendable {
        public var files = 0
        /// What it gave back.
        public var bytes: Int64 = 0
        /// False when it was stopped early and more may be left.
        public var finished = true
        public init() {}
    }
    struct File { var path: String; var info: hk_file; var block: Int64 = 0 }

    public let env: Environment
    public var minimum: Int64 = 256 * 1024
    /// Files changed or moved into place in the last day are left alone.
    public var rest: TimeInterval = 86400
    public init(env: Environment) { self.env = env }

    /// Databases are rewritten in place, so sharing them would not last.
    static let changing: Set<String> = ["sqlite", "sqlite3", "db", "sqlite-wal", "sqlite-shm", "db-wal", "db-shm", "realm", "mdb", "log"]

    public func run(shouldStop: @Sendable () -> Bool = { false }) -> Result {
        var result = Result()
        let before = Int64(env.now().timeIntervalSince1970 - rest)
        var sizes: [Int64: [File]] = [:]
        for f in files(before: before) { sizes[f.info.size, default: []].append(f) }
        var snapshot = env.processes(), taken = Date()

        for (_, group) in sizes.filter({ $0.value.count > 1 }).sorted(by: { $0.key > $1.key }) {
            if shouldStop() { result.finished = false; return result }
            for same in Self.alike(group) {
                // What is shared by most files already stays; the others are compared with it byte by byte.
                var kept: [File] = []
                for f in same {
                    if kept.contains(where: { $0.block == f.block }) { continue }
                    if shouldStop() { result.finished = false; return result }
                    if Date().timeIntervalSince(taken) > 20 { snapshot = env.processes(); taken = Date() }
                    var joined = false
                    for k in kept.prefix(4) {
                        if inUse(f.path, snapshot) { break }
                        var seen = f.info, freed: Int64 = 0
                        let answer = hk_join(k.path, f.path, &seen, &freed)
                        if answer == 1 { result.files += 1; result.bytes += freed; joined = true }
                        if answer != 0 { break }
                    }
                    if !joined { kept.append(f) }
                }
            }
        }
        return result
    }

    private func files(before: Int64) -> [File] {
        final class Box { var files: [File] = [] }
        let box = Box()
        for root in env.roots {
            hk_each_file(root, minimum, before, { path, info, ctx in
                guard let path, let info, let ctx else { return }
                Unmanaged<Box>.fromOpaque(ctx).takeUnretainedValue().files.append(File(path: String(cString: path), info: info.pointee))
            }, Unmanaged.passUnretained(box).toOpaque())
        }
        return box.files.filter { !Self.changing.contains(($0.path as NSString).pathExtension.lowercased()) }
    }

    /// Splits files of one size by their beginning and end, and leaves out groups that already share their data.
    static func alike(_ group: [File]) -> [[File]] {
        let placed = group.compactMap { f -> File? in
            var f = f
            f.block = hk_first_block(f.path)
            return f.block > 0 ? f : nil
        }
        guard Set(placed.map(\.block)).count > 1 else { return [] }
        let popular = Dictionary(grouping: placed, by: \.block).mapValues(\.count)
        return Dictionary(grouping: placed) { edges($0.path, $0.info.size) }.compactMap { key, files in
            guard key != nil, Set(files.map(\.block)).count > 1 else { return nil }
            return files.sorted { (popular[$0.block]!, $1.path) > (popular[$1.block]!, $0.path) }
        }
    }

    private static func edges(_ path: String, _ size: Int64) -> Data? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var hash = SHA256()
        guard let head = try? h.read(upToCount: 65536) else { return nil }
        hash.update(data: head)
        if size > 131072 {
            guard (try? h.seek(toOffset: UInt64(size - 65536))) != nil, let tail = try? h.read(upToCount: 65536) else { return nil }
            hash.update(data: tail)
        }
        return Data(hash.finalize())
    }

    /// A program that works in this file's project, or has the file open, comes first.
    private func inUse(_ path: String, _ processes: ProcessSnapshot) -> Bool {
        guard processes.reliable else { return true }
        if processes.files.contains(where: { $0.value == path }) || processes.executables.contains(where: { $0.value == path }) { return true }
        return processes.folders.contains { e in env.roots.contains { e.value.hasPrefix($0 + "/") } && path.hasPrefix(e.value + "/") }
    }
}
