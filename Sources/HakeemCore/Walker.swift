import CHakeem
import Foundation

struct Child { var name: String; var modified: Int }
private final class ChildBox { var children: [Child] = [] }

/// Reads a folder tree with a few threads at once. Only folder names become Swift strings, which keeps
/// a tree of a million files cheap.
final class Walker<Tag>: @unchecked Sendable {
    struct Folder { var path: String; var modified: Int; var tag: Tag }

    private let gate = NSCondition()
    private var waiting: [Folder]
    private var active = 0
    private let precious: [String]
    private let wantPrivate: Bool

    init(_ start: [Folder], wantPrivate: Bool = false, precious: [String] = []) {
        waiting = start; self.precious = precious; self.wantPrivate = wantPrivate
    }

    /// `visit` runs for one folder at a time and returns the subfolders to go into.
    func run(visit: (Folder, hk_dir_info, [Child]) -> [Folder]) {
        // Work nobody is waiting for stays on one core.
        let threads = qos_class_self() == QOS_CLASS_BACKGROUND ? 1 : max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))
        withoutActuallyEscaping(visit) { visit in
            DispatchQueue.concurrentPerform(iterations: threads) { _ in worker(visit) }
        }
    }

    private func worker(_ visit: (Folder, hk_dir_info, [Child]) -> [Folder]) {
        let list: [UnsafePointer<CChar>?] = precious.map { UnsafePointer(strdup($0)) } + [nil]
        defer { list.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        let box = ChildBox()
        while true {
            gate.lock()
            while waiting.isEmpty && active > 0 { gate.wait() }
            guard let folder = waiting.popLast() else { gate.broadcast(); gate.unlock(); return }
            active += 1
            gate.unlock()

            var info = hk_dir_info()
            box.children.removeAll(keepingCapacity: true)
            let context = Unmanaged.passUnretained(box).toOpaque()
            list.withUnsafeBufferPointer { words in
                hk_list_dir(folder.path, wantPrivate ? 1 : 0, precious.isEmpty ? nil : words.baseAddress, &info, { name, time, ctx in
                    guard let name, let ctx else { return }
                    Unmanaged<ChildBox>.fromOpaque(ctx).takeUnretainedValue().children.append(Child(name: String(cString: name), modified: Int(time)))
                }, context)
            }

            gate.lock()
            waiting += visit(folder, info, box.children)
            active -= 1
            gate.broadcast()
            gate.unlock()
        }
    }
}

public struct TreeInfo: Sendable {
    /// What deleting it gives back.
    public var bytes: Int64 = 0
    /// Size on paper, counting data shared with copies elsewhere.
    public var onPaper: Int64 = 0
    public var newest = Date.distantPast
    public var precious = 0
    public var hasGit = false
    public var complete = true

    public static func scan(_ path: String, precious: [String] = []) -> TreeInfo {
        var s = stat(), out = TreeInfo()
        guard lstat(path, &s) == 0 else { out.complete = false; return out }
        if s.st_mode & S_IFMT == S_IFREG { return file(path) }
        var newest = s.st_mtimespec.tv_sec
        Walker<Void>([.init(path: path, modified: newest, tag: ())], wantPrivate: true, precious: precious).run { f, info, children in
            out.bytes += info.private_bytes
            out.onPaper += info.disk_bytes
            out.precious += Int(info.precious)
            if info.has_git != 0 { out.hasGit = true }
            // A finished app or archive is a folder, not a file.
            if !precious.isEmpty { out.precious += children.count { precious.contains(($0.name as NSString).pathExtension.lowercased()) } }
            if info.complete == 0 { out.complete = false }
            newest = max(newest, Int(info.newest_mtime), f.modified)
            return children.map { .init(path: f.path + "/" + $0.name, modified: $0.modified, tag: ()) }
        }
        out.newest = Date(timeIntervalSince1970: Double(newest))
        return out
    }

    private static func file(_ path: String) -> TreeInfo {
        var s = stat(), out = TreeInfo()
        lstat(path, &s)
        out.onPaper = Int64(s.st_blocks) * 512
        out.bytes = out.onPaper
        out.newest = Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec))
        return out
    }
}
