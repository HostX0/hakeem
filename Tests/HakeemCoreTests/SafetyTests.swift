import XCTest
@testable import HakeemCore

/// Builds a pretend home folder full of traps and checks that only rebuildable output is removed.
final class SafetyTests: XCTestCase {
    var base = "", home = "", root = "", env: Environment!
    let old = Date().addingTimeInterval(-10 * 86400)

    override func setUpWithError() throws {
        base = Environment.canonical(NSTemporaryDirectory())! + "/hakeem-test-\(UUID().uuidString)"
        home = base + "/home"; root = home + "/Projects"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: base + "/tmp", withIntermediateDirectories: true)
        env = Environment(home: home, temp: base + "/tmp", roots: [root])
        env.processes = { Self.processes() }
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: base) }

    static func processes(_ change: (inout ProcessSnapshot) -> Void = { _ in }) -> ProcessSnapshot {
        var s = ProcessSnapshot(); s.reliable = true; change(&s); return s
    }
    func file(_ path: String, _ text: String = "x", at base: String? = nil) throws {
        let full = (base ?? root) + "/" + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: full, atomically: true, encoding: .utf8)
    }
    func age(_ date: Date? = nil) throws {
        let e = FileManager.default.enumerator(atPath: base)!
        for p in e.allObjects.compactMap({ $0 as? String }).reversed() {
            setTime(base + "/" + p, date ?? old)
        }
    }
    /// Changes the date of a link itself, not of what it points to.
    func setTime(_ path: String, _ date: Date) {
        let t = timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0)
        XCTAssertEqual(lutimes(path, [t, t]), 0, path)
    }
    func exists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: root + "/" + p) }
    func scan() -> Plan { var s = Scanner(env: env); s.minimumBytes = 0; return s.plan() }
    func reason(_ p: Plan, _ suffix: String) -> Refusal? { p.skipped.first { $0.path.hasSuffix(suffix) }?.reason }
    func npmProject(_ name: String) throws {
        try file("\(name)/package.json"); try file("\(name)/package-lock.json")
        try file("\(name)/src/main.js"); try file("\(name)/node_modules/a/index.js")
    }
    func git(_ args: [String], _ folder: String) { XCTAssertEqual(Safety.runGit(args, in: root + "/" + folder)?.status, 0, "\(args)") }

    func testRemovesOnlyBuildOutput() throws {
        try npmProject("app"); try age()
        let plan = scan()
        XCTAssertEqual(plan.candidates.map(\.path), [root + "/app/node_modules"])
        let r = Cleaner(env: env).clean(plan.candidates, policy: .manual)
        XCTAssertEqual(r.removed.count, 1)
        XCTAssertFalse(exists("app/node_modules"))
        for kept in ["app/package.json", "app/package-lock.json", "app/src/main.js"] { XCTAssertTrue(exists(kept), kept) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/app").sorted(), ["package-lock.json", "package.json", "src"])
        XCTAssertEqual(Journal(env: env).all(), [])
    }

    func testRefusesUnprovenFolders() throws {
        try file("nomarker/node_modules/a.js")
        try file("nolock/package.json"); try file("nolock/node_modules/a.js")
        try file("tool/bin/run.sh")                                   // a bin folder that is not .NET output
        try file("net/App.csproj"); try file("net/bin/Debug/customers.sqlite")
        try file("net2/App.csproj"); try file("net2/bin/Debug/App.dll")
        try npmProject("nested"); try file("nested/node_modules/mine/.git/HEAD")
        try npmProject("orphan/node_modules/dep")                    // packages inside unproven packages
        try npmProject("client-backup"); try npmProject("private/app")
        try age()
        let plan = scan()
        XCTAssertEqual(plan.candidates.map(\.path), [root + "/net2/bin"])
        XCTAssertEqual(reason(plan, "nolock/node_modules"), .noLockfile)
        XCTAssertEqual(reason(plan, "net/bin"), .precious)
        XCTAssertEqual(reason(plan, "nested/node_modules"), .nestedRepository)
    }

    func testGitTrackedAndUnignoredStay() throws {
        try npmProject("tracked"); try npmProject("unignored"); try npmProject("ignored")
        try file("ignored/.gitignore", "node_modules/\n")
        for p in ["tracked", "unignored", "ignored"] { git(["init", "-q"], p) }
        git(["add", "."], "tracked")
        try age()
        let plan = scan()
        XCTAssertEqual(plan.candidates.map(\.path), [root + "/ignored/node_modules"])
        XCTAssertEqual(reason(plan, "tracked/node_modules"), .tracked)
        XCTAssertEqual(reason(plan, "unignored/node_modules"), .notIgnored)
    }

    func testBrokenRepositoryStays() throws {
        try npmProject("broken"); try file("broken/.git", "gitdir: /nowhere"); try age()
        XCTAssertEqual(reason(scan(), "broken/node_modules"), .gitUnknown)
    }

    func testRecentWorkStays() throws {
        try npmProject("app"); try age(); try file("app/src/new.js")
        XCTAssertEqual(reason(scan(), "app/node_modules"), .recent)
    }

    func testRunningProjectStays() throws {
        try npmProject("app"); try age()
        let folder = root + "/app"
        env.processes = { Self.processes { $0.folders = [.init(pid: 9, value: folder)] } }
        XCTAssertEqual(reason(scan(), "app/node_modules"), .inUse)
        env.processes = { Self.processes { $0.files = [.init(pid: 9, value: folder + "/node_modules/a/index.js")] } }
        XCTAssertEqual(reason(scan(), "app/node_modules"), .inUse)
        env.processes = { ProcessSnapshot() }                         // the system refused to answer
        XCTAssertEqual(reason(scan(), "app/node_modules"), .inUse)
    }

    func testChecksAgainBeforeRemoving() throws {
        try npmProject("app"); try age()
        let plan = scan()
        XCTAssertEqual(plan.candidates.count, 1)
        try file("app/src/edited-after-scan.js")
        XCTAssertEqual(Cleaner(env: env).clean(plan.candidates, policy: .manual).refused.first?.reason, .recent)
        try age()
        let folder = root + "/app"
        env.processes = { Self.processes { $0.folders = [.init(pid: 9, value: folder)] } }
        XCTAssertEqual(Cleaner(env: env).clean(plan.candidates, policy: .manual).refused.first?.reason, .inUse)
        XCTAssertTrue(exists("app/node_modules/a/index.js"))
    }

    func testLinksAreNeverFollowed() throws {
        try file("precious/photo.jpg", at: home)
        try file("app/package.json"); try file("app/package-lock.json")
        try FileManager.default.createSymbolicLink(atPath: root + "/app/node_modules", withDestinationPath: home + "/precious")
        try npmProject("app2")
        try FileManager.default.createSymbolicLink(atPath: root + "/app2/node_modules/linked", withDestinationPath: home + "/precious")
        try age()
        let plan = scan()
        XCTAssertEqual(plan.candidates.map(\.path), [root + "/app2/node_modules"])
        _ = Cleaner(env: env).clean(plan.candidates, policy: .manual)
        XCTAssertFalse(exists("app2/node_modules"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: home + "/precious/photo.jpg"))
    }

    func testForgedCandidatesAreRefused() throws {
        try file("Documents/thesis.txt", at: home); try npmProject("app"); try age()
        for path in [home + "/Documents", home, root, root + "/app/src", "/usr/local", root + "/app/../../Documents"] {
            for kind in [Candidate.Kind.build, .packages, .cache, .temp] {
                let c = Candidate(path: path, kind: kind, label: "", bytes: 0, lastUsed: .distantPast, owner: path, root: root)
                XCTAssertNotNil(Cleaner(env: env).recheck(c, policy: .manual), "\(kind) \(path)")
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: home + "/Documents/thesis.txt"))
    }

    func testCachesWaitForTheirTool() throws {
        try file(".gradle/caches/x", at: home); try file(".npm/_cacache/x", at: home); try age()
        env.processes = { Self.processes { $0.arguments = [.init(pid: 1, value: "org.gradle.launcher.daemon.bootstrap.GradleDaemon")] } }
        XCTAssertEqual(scan().candidates.map(\.label), ["npm"])
    }

    func testPoliciesGrowWithPressure() {
        let gb = gigabyte
        func level(_ free: Int64, _ total: Int64 = 460) -> Level { Level(disk: Disk(free: free * gb, total: total * gb)) }
        XCTAssertEqual([level(60), level(30), level(12), level(5)], [.calm, .watch, .tight, .critical])
        XCTAssertEqual(level(60, 2000), .watch)
        let c = Candidate(path: "/x", kind: .packages, label: "", bytes: 1, lastUsed: Date().addingTimeInterval(-86400), owner: "/x", root: nil)
        XCTAssertFalse(c.allowed(by: .automatic(.calm), now: Date()))
        XCTAssertFalse(c.allowed(by: .automatic(.watch), now: Date()))
        XCTAssertTrue(c.allowed(by: .automatic(.tight), now: Date()))
    }

    func testInterruptedRemovalOnlyFinishesItsOwn() throws {
        try file("app/node_modules.ABCD1234.hakeem-removing/a"); try file("app/src/a")
        let j = Journal(env: env); j.add(root + "/app/node_modules.ABCD1234.hakeem-removing"); j.add(root + "/app/src")
        Cleaner(env: env).finishInterrupted()
        XCTAssertFalse(exists("app/node_modules.ABCD1234.hakeem-removing")); XCTAssertTrue(exists("app/src/a"))
    }

    func testClonesCountAsNothing() throws {
        let data = Data(count: 0) + Data((0..<4_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try file("c/seed"); let a = root + "/c/big", b = root + "/d"
        try data.write(to: URL(fileURLWithPath: a))
        XCTAssertGreaterThan(TreeInfo.scan(root + "/c").bytes, 3_900_000)
        try FileManager.default.createDirectory(atPath: b, withIntermediateDirectories: true)
        XCTAssertEqual(clonefile(a, b + "/big", 0), 0)
        XCTAssertLessThan(TreeInfo.scan(b).bytes, 100_000)
    }

    func testRealProcessSnapshot() {
        let s = ProcessSnapshot.take()
        XCTAssertTrue(s.reliable)
        XCTAssertTrue(s.uses(Environment.canonical(FileManager.default.currentDirectoryPath)!))
    }

    func testAppCacheGoesOnlyWhileItsAppIsClosed() throws {
        try file("Library/Caches/Google/Chrome/Default/Cache/a", String(repeating: "x", count: 9000), at: home)
        try file("Library/Application Support/Google/Chrome/Default/History", at: home); try age()
        env.processes = { Self.processes { $0.executables = [.init(pid: 9, value: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")] } }
        XCTAssertEqual(reason(scan(), "Google/Chrome"), .inUse)
        env.processes = { Self.processes() }
        let plan = scan()
        XCTAssertEqual(plan.candidates.map(\.kind), [.app])
        env.processes = { Self.processes { $0.executables = [.init(pid: 9, value: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")] } }
        XCTAssertEqual(Cleaner(env: env).clean(plan.candidates, policy: .manual).refused.map(\.reason), [.inUse], "opened after the scan")
        env.processes = { Self.processes() }
        XCTAssertEqual(Cleaner(env: env).clean(plan.candidates, policy: .manual).removed.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: home + "/Library/Application Support/Google/Chrome/Default/History"))
    }

    func testKeepsPackagesThatMayNotBeDownloadableAgain() throws {
        let folder = ".nuget/packages"
        try file("\(folder)/json/1.0/.nupkg.metadata", #"{"version":2,"source":"https://api.nuget.org/v3/index.json"}"#, at: home); try age()
        XCTAssertEqual(scan().candidates.map(\.label), ["NuGet packages"])
        try file("\(folder)/ours/1.0/.nupkg.metadata", #"{"version":2,"source":"/Volumes/Work/feed"}"#, at: home); try age()
        XCTAssertEqual(reason(scan(), folder), .privateSource)
        try file(".pub-cache/hosted/pub.example.com/a/b.dart", at: home); try age()
        XCTAssertFalse(scan().candidates.contains { $0.path.contains("pub-cache") })
    }

    func testRemovesOnlyThrowawayTestBrowsers() throws {
        let shared = base + "/shared"
        env.sharedTemp = [shared]
        for p in ["job/out/prof1", "job/out/busy"] {
            for f in ["Local State", "Last Version", "Default/Preferences"] { try file("\(p)/\(f)", at: shared) }
        }
        try file("job/out/notes/Local State", at: shared); try file("job/out/result.txt", at: shared)
        // A real profile outside the temporary folders is never looked at.
        for f in ["Local State", "Last Version", "Default/Preferences"] { try file("Library/Application Support/Google/Chrome/\(f)", at: home) }
        try age()
        env.processes = { [shared] in Self.processes { $0.arguments = [.init(pid: 1, value: "chrome --user-data-dir=\(shared)/job/out/busy")] } }
        let plan = scan()
        XCTAssertEqual(plan.candidates.map(\.path), [shared + "/job/out/prof1"])
        XCTAssertEqual(reason(plan, "busy"), .inUse)
        XCTAssertEqual(Cleaner(env: env).clean(plan.candidates, policy: .manual).removed.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared + "/job/out/result.txt"))
        let real = Candidate(path: home + "/Library/Application Support/Google/Chrome", kind: .temp, label: "", bytes: 0, lastUsed: .distantPast, owner: "", root: nil)
        XCTAssertEqual(Safety(env: env).shape(real), .outsideAllowed)
    }

    func testRemovesBuildStepsButNotFinishedApps() throws {
        try file("shop/pubspec.yaml"); try file("shop/lib/main.dart")
        try file("shop/build/app/intermediates/dex/a.dex"); try file("shop/build/app/intermediates/bundle/intermediary-bundle.aab")
        try file("shop/build/app/outputs/release.aab"); try file("shop/build/test_cache/x.dill")
        try file("native/build.gradle"); try file("native/build/intermediates/a.dex"); try file("native/build/outputs/a.apk")
        try file("dd/Build/Products/App.app/App"); try file("dd/Build/Intermediates.noindex/a.o")
        try file("dd/SourcePackages/workspace-state.json"); try file("dd/SourcePackages/checkouts/lib/.git/HEAD")
        // The same names without their tool around them.
        try file("notes/intermediates/essay.txt"); try file("notes/build/app/intermediates/essay.txt")
        try file("notes/SourcePackages/mine.swift"); try file("notes/Intermediates.noindex/a.txt")
        try file("net/App.csproj"); try file("net/bin/Old.xcarchive/Info.plist")
        try age()
        let plan = scan()
        XCTAssertEqual(Set(plan.candidates.map { String($0.path.dropFirst(root.count + 1)) }),
                       ["shop/build/app/intermediates", "shop/build/test_cache", "native/build/intermediates", "dd/Build/Intermediates.noindex", "dd/SourcePackages"])
        XCTAssertEqual(reason(plan, "net/bin"), .precious)
        XCTAssertEqual(Cleaner(env: env).clean(plan.candidates, policy: .manual).removed.count, 5)
        for kept in ["shop/build/app/outputs/release.aab", "native/build/outputs/a.apk", "dd/Build/Products/App.app/App", "notes/build/app/intermediates/essay.txt"] { XCTAssertTrue(exists(kept), kept) }
    }

    func archive(_ path: String, _ app: String, days: Double, sent: Bool = false) throws {
        var info: [String: Any] = ["ApplicationProperties": ["CFBundleIdentifier": app], "CreationDate": Date().addingTimeInterval(-days * 86400)]
        if sent { info["Distributions"] = [["destination": "upload"]] }
        try file(path + "/dSYMs/a"); try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: root + "/" + path + "/Info.plist"))
    }

    func testKeepsTheNewestArchiveOfEveryApp() throws {
        try archive("shop/archives/1.xcarchive", "shop", days: 90); try archive("shop/archives/2.xcarchive", "shop", days: 60, sent: true)
        try archive("shop/archives/3.xcarchive", "shop", days: 50); try archive("shop/4.xcarchive", "shop", days: 30)
        try archive("only/1.xcarchive", "only", days: 400)
        try archive("signing/1.xcarchive", "shop", days: 80); try file("odd/1.xcarchive/readme.txt")
        try archive("new/1.xcarchive", "fresh", days: 5); try archive("new/2.xcarchive", "fresh", days: 1)
        try age(Date().addingTimeInterval(-20 * 86400))
        XCTAssertEqual(scan().candidates.map(\.path), [], "off until it is turned on")
        env.oldArchives = true
        let plan = scan()
        XCTAssertEqual(Set(plan.candidates.map(\.path)), [root + "/shop/archives/1.xcarchive", root + "/shop/archives/3.xcarchive"])
        XCTAssertEqual(reason(plan, "signing/1.xcarchive"), .protectedName)
        XCTAssertEqual(reason(plan, "new/1.xcarchive"), .recent)
        // Without the newer one, nothing old may go.
        try FileManager.default.removeItem(atPath: root + "/shop/4.xcarchive")
        XCTAssertEqual(Cleaner(env: env).clean(plan.candidates, policy: .manual).removed.count, 0)
        XCTAssertEqual(Cleaner(env: env).clean(scan().candidates, policy: .manual).removed.map(\.path), [root + "/shop/archives/1.xcarchive"])
        XCTAssertTrue(exists("shop/archives/3.xcarchive")); XCTAssertTrue(exists("shop/archives/2.xcarchive")); XCTAssertTrue(exists("only/1.xcarchive"))
    }
}
