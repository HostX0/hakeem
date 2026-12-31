import Darwin
import Foundation

public struct Plan: Sendable {
    public struct Skipped: Identifiable, Sendable { public var path: String; public var reason: Refusal; public var id: String { path } }
    public var candidates: [Candidate] = []
    public var skipped: [Skipped] = []
    public init() {}
    public func allowed(by policy: Policy, now: Date = Date()) -> [Candidate] {
        candidates.filter { $0.allowed(by: policy, now: now) }.sorted { $0.bytes > $1.bytes }
    }
}

public struct Scanner: Sendable {
    public let env: Environment
    public var minimumBytes: Int64 = 5 << 20
    public init(env: Environment) { self.env = env }

    public func plan() -> Plan {
        var plan = Plan()
        let safety = Safety(env: env), processes = env.processes()
        var found: [Candidate] = env.roots.flatMap { projectCandidates(root: $0) }
        found += cacheCandidates() + tempCandidates() + (env.oldArchives ? Archives.old(env) : [])
        for var c in found {
            if let r = safety.use(c, processes) { plan.skipped.append(.init(path: c.path, reason: r)); continue }
            if !c.allowed(by: .manual, now: env.now()) { plan.skipped.append(.init(path: c.path, reason: .recent)); continue }
            if let r = safety.shape(c) { plan.skipped.append(.init(path: c.path, reason: r)); continue }
            let (info, refusal) = safety.contents(c)
            if let refusal { plan.skipped.append(.init(path: c.path, reason: refusal)); continue }
            c.bytes = info.bytes
            c.lastUsed = max(c.lastUsed, info.newest)
            if !c.allowed(by: .manual, now: env.now()) { plan.skipped.append(.init(path: c.path, reason: .recent)); continue }
            if c.bytes >= minimumBytes { plan.candidates.append(c) }
        }
        return plan
    }

    /// Walks a project folder once: finds build output and the last change of everything else.
    /// A project is the nearest folder with a .git entry, or else a top-level folder of the root.
    func projectCandidates(root: String) -> [Candidate] {
        var hits: [(path: String, rule: BuildRule, owner: String)] = []
        var newest: [String: Int] = [:]
        Walker<(owner: String, top: Bool)>([.init(path: root, modified: 0, tag: (root, true))]).run { f, info, children in
            let owner = info.has_git != 0 ? f.path : f.tag.owner
            Self.note(&newest, owner, Int(info.newest_mtime))
            var next: [Walker<(owner: String, top: Bool)>.Folder] = []
            for c in children {
                let path = f.path + "/" + c.name
                if c.name == ".git" { Self.note(&newest, owner, Self.gitActivity(path)); continue }
                // Without a repository of its own, a top-level folder is the project.
                let childOwner = f.tag.top && info.has_git == 0 ? path : owner
                switch Self.role(c.name, in: f.path) {
                case .build(let rule): hits.append((path, rule, f.tag.top && info.has_git == 0 ? root : owner))
                case .skip: continue
                case .source: next.append(.init(path: path, modified: c.modified, tag: (childOwner, false)))
                }
            }
            return next
        }
        return hits.map { hit in
            // Directly under the root there is no project folder: any change below the root counts.
            let last = hit.owner == root ? newest.values.max() ?? 0 : newest[hit.owner] ?? 0
            return Candidate(path: hit.path, kind: hit.rule.kind, label: String(hit.path.dropFirst(root.count + 1)), bytes: 0,
                             lastUsed: Date(timeIntervalSince1970: Double(last)), owner: hit.owner, root: root)
        }
    }

    /// Last change of a project, ignoring its build output.
    func projectActivity(_ owner: String) -> Date? {
        guard Safety.isRealFolder(owner) else { return nil }
        var newest = 0
        Walker<Void>([.init(path: owner, modified: 0, tag: ())]).run { f, info, children in
            newest = max(newest, Int(info.newest_mtime))
            return children.compactMap { c in
                let path = f.path + "/" + c.name
                if c.name == ".git" { newest = max(newest, Self.gitActivity(path)); return nil }
                guard case .source = Self.role(c.name, in: f.path) else { return nil }
                return .init(path: path, modified: c.modified, tag: ())
            }
        }
        return Date(timeIntervalSince1970: Double(newest))
    }

    enum Role { case build(BuildRule), skip, source }
    static func role(_ name: String, in folder: String) -> Role {
        if let rule = BuildRule.matching(name, in: folder) { return .build(rule) }
        return BuildRule.neverEnter.contains(name) || Safety.isProtected(name) ? .skip : .source
    }
    static func gitActivity(_ path: String) -> Int { ["index", "HEAD", "logs/HEAD"].map { mtime(path + "/" + $0) }.max() ?? 0 }

    func cacheCandidates() -> [Candidate] {
        CacheRule.all.flatMap { rule -> [Candidate] in
            let paths: [(String, String)]
            if rule.path.hasSuffix("/*") {
                let base = env.home + "/" + rule.path.dropLast(2)
                paths = ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []).filter { !$0.hasPrefix(".") }
                    .map { (base + "/" + $0, "\(rule.label): \($0.split(separator: "-").first ?? "")") }
            } else { paths = [(env.home + "/" + rule.path, rule.label)] }
            return paths.filter { Safety.isRealFolder($0.0) }.map {
                Candidate(path: $0.0, kind: rule.kind, label: $0.1, bytes: 0, lastUsed: .distantPast, owner: $0.0, root: nil)
            }
        }
    }

    func tempCandidates() -> [Candidate] {
        let known = ((try? FileManager.default.contentsOfDirectory(atPath: env.temp)) ?? [])
            .filter { n in TempRule.prefixes.contains(where: n.hasPrefix) }
            .map { env.temp + "/" + $0 }.filter(Safety.isRealFolder)
        let browsers = ([env.temp] + env.sharedTemp).flatMap { testBrowsers(in: $0, depth: TempRule.depth) }
        return (known + browsers).map {
            Candidate(path: $0, kind: .temp, label: ($0 as NSString).lastPathComponent, bytes: 0, lastUsed: .distantPast, owner: $0, root: nil)
        }
    }

    private func testBrowsers(in folder: String, depth: Int) -> [String] {
        guard depth > 0 else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).flatMap { name -> [String] in
            let path = folder + "/" + name
            guard Safety.isRealFolder(path), !BuildRule.neverEnter.contains(name), name != ".git" else { return [] }
            return TempRule.isTestBrowser(path) ? [path] : testBrowsers(in: path, depth: depth - 1)
        }
    }

    static func note(_ map: inout [String: Int], _ key: String, _ value: Int) {
        if value > map[key] ?? 0 { map[key] = value }
    }
    static func mtime(_ path: String) -> Int {
        var s = stat()
        return lstat(path, &s) == 0 ? s.st_mtimespec.tv_sec : 0
    }
}
