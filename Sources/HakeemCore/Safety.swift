import Foundation

/// Every check a folder must pass before it may be removed. Anything unclear is a refusal.
struct Safety {
    let env: Environment

    static let protectedWords = ["backup", "signing", "preserved", "archive", "secret", "keystore", "credential"]
    static let protectedNames: Set<String> = ["private", ".git", ".ssh", ".gnupg", "Mobile Documents", "CloudStorage"]

    private static let lowerNames = Set(protectedNames.map { $0.lowercased() })
    static func isProtected(_ component: String) -> Bool {
        let lower = component.lowercased()
        return lowerNames.contains(lower) || protectedWords.contains { lower.contains($0) }
    }

    static func isRealFolder(_ path: String) -> Bool {
        var s = stat()
        return lstat(path, &s) == 0 && s.st_mode & S_IFMT == S_IFDIR && s.st_uid == getuid()
    }

    static func isInCloud(_ path: String) -> Bool {
        var s = stat()
        if lstat(path, &s) == 0, s.st_flags & UInt32(SF_DATALESS) != 0 { return true }
        return (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) ?? false
    }

    static func hasMarker(_ names: [String], in folder: String) -> Bool {
        let list = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.contains { m in m.hasPrefix("*") ? list.contains { $0.hasSuffix(m.dropFirst()) } : list.contains(m) }
    }

    /// Nearest folder up to `root` that holds a .git entry.
    static func repository(of path: String, root: String) -> String? {
        var p = path
        while p == root || p.hasPrefix(root + "/") {
            var s = stat()
            if lstat(p + "/.git", &s) == 0 { return p }
            p = (p as NSString).deletingLastPathComponent
        }
        // A project folder may itself sit inside a larger repository.
        while p != "/" && !p.isEmpty {
            var s = stat()
            if lstat(p + "/.git", &s) == 0 { return p }
            p = (p as NSString).deletingLastPathComponent
        }
        return nil
    }

    static let git: String? = ["/Applications/Xcode.app/Contents/Developer/usr/bin/git",
                               "/Library/Developer/CommandLineTools/usr/bin/git",
                               "/opt/homebrew/bin/git", "/usr/local/bin/git"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    static func runGit(_ arguments: [String], in folder: String) -> (status: Int32, output: Data)? {
        guard let git else { return nil }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: git)
        // fsmonitor can start a program chosen by the repository, so it is switched off.
        p.arguments = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", folder] + arguments
        p.environment = ["GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let stop = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: stop)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        return p.terminationReason == .exit ? (p.terminationStatus, data) : nil
    }

    static func gitRefusal(_ path: String, root: String) -> Refusal? {
        let parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
        guard repository(of: parent, root: root) != nil else { return nil }
        guard let listed = runGit(["ls-files", "-z", "--", name], in: parent), listed.status == 0 else { return .gitUnknown }
        if !listed.output.isEmpty { return .tracked }
        guard let ignored = runGit(["check-ignore", "-q", "--", name], in: parent) else { return .gitUnknown }
        return switch ignored.status { case 0: nil; case 1: .notIgnored; default: .gitUnknown }
    }

    /// The part that does not depend on time or running programs.
    func shape(_ c: Candidate) -> Refusal? {
        guard Self.isRealFolder(c.path) else { return .missing }
        guard Environment.canonical(c.path) == c.path else { return .link }
        if Self.isInCloud(c.path) { return .cloud }
        switch c.kind {
        case .packages, .build:
            guard let root = c.root, env.roots.contains(root), c.path.hasPrefix(root + "/") else { return .outsideAllowed }
            let inner = c.path.dropFirst(root.count + 1).split(separator: "/").map(String.init)
            guard let name = inner.last, BuildRule.byFolder[name] != nil else { return .outsideAllowed }
            if inner.contains(where: Self.isProtected) { return .protectedName }
            let parent = (c.path as NSString).deletingLastPathComponent
            guard let rule = BuildRule.matching(name, in: parent) else { return .noMarker }
            if !rule.locks.isEmpty {
                var p = parent, found = false
                while !found, p == root || p.hasPrefix(root + "/") {
                    found = Self.hasMarker(rule.locks, in: p)
                    if p == c.owner { break }
                    p = (p as NSString).deletingLastPathComponent
                }
                if !found { return .noLockfile }
            }
            return Self.gitRefusal(c.path, root: root)
        case .cache, .app:
            let known = CacheRule.all.contains { rule in
                rule.path.hasSuffix("/*")
                    ? (c.path as NSString).deletingLastPathComponent == env.home + "/" + rule.path.dropLast(2)
                    : c.path == env.home + "/" + rule.path
            }
            return known ? nil : .outsideAllowed
        case .archive:
            return Archives.refusal(c, env)
        case .temp:
            let name = (c.path as NSString).lastPathComponent
            if ([env.temp] + env.sharedTemp).contains(where: { c.path.hasPrefix($0 + "/") }), TempRule.isTestBrowser(c.path) { return nil }
            guard (c.path as NSString).deletingLastPathComponent == env.temp,
                  TempRule.prefixes.contains(where: name.hasPrefix) else { return .outsideAllowed }
            return nil
        }
    }

    func contents(_ c: Candidate) -> (TreeInfo, Refusal?) {
        let rule = c.kind == .build || c.kind == .packages ? BuildRule.matching((c.path as NSString).lastPathComponent, in: (c.path as NSString).deletingLastPathComponent) : nil
        let info = TreeInfo.scan(c.path, precious: rule?.refusePrecious == true ? BuildRule.precious : [])
        if !info.complete { return (info, .unreadable) }
        if info.precious > 0 { return (info, .precious) }
        if c.path == env.home + "/.nuget/packages", !Self.allFromNuget(c.path) { return (info, .privateSource) }
        // Package tools keep checkouts of their own; anywhere else a repository inside means someone's work.
        if let rule, !rule.ownCheckouts, info.hasGit { return (info, .nestedRepository) }
        return (info, nil)
    }

    /// A package that came from a private feed or a local folder might not be there to download again.
    static func allFromNuget(_ folder: String) -> Bool {
        struct Metadata: Decodable { var source: String? }
        let files = FileManager.default
        for package in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where !package.hasPrefix(".") {
            for version in (try? files.contentsOfDirectory(atPath: folder + "/" + package)) ?? [] where !version.hasPrefix(".") {
                guard let data = files.contents(atPath: "\(folder)/\(package)/\(version)/.nupkg.metadata"),
                      let source = try? JSONDecoder().decode(Metadata.self, from: data).source,
                      source.hasPrefix("https://api.nuget.org/") else { return false }
            }
        }
        return true
    }

    func use(_ c: Candidate, _ processes: ProcessSnapshot) -> Refusal? {
        if processes.uses(c.owner) || processes.uses(c.path) { return .inUse }
        if c.kind == .temp, processes.arguments.contains(where: { $0.value.contains(c.path) }) { return .inUse }
        if c.kind == .cache || c.kind == .app {
            let rules = CacheRule.all.filter { r in
                r.path.hasSuffix("/*") ? c.path.hasPrefix(env.home + "/" + r.path.dropLast(1)) : c.path == env.home + "/" + r.path
            }
            if rules.contains(where: { processes.isRunning(names: $0.names, arguments: $0.arguments) || $0.apps.contains(where: processes.isOpen) }) { return .inUse }
        }
        return nil
    }
}
