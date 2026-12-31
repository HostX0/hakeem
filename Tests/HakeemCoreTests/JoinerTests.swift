import CHakeem
import XCTest
@testable import HakeemCore

/// Joining must never change what a file holds, where it is, or when it was last changed.
final class JoinerTests: XCTestCase {
    var base = "", root = "", env: Environment!
    let old = Date().addingTimeInterval(-10 * 86400)

    override func setUpWithError() throws {
        base = Environment.canonical(NSTemporaryDirectory())! + "/hakeem-join-\(UUID().uuidString)"; root = base + "/Projects"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        env = Environment(home: base, temp: base + "/tmp", roots: [root])
        // New files count as old enough: ten days from now.
        env.now = { Date().addingTimeInterval(10 * 86400) }
        env.processes = { SafetyTests.processes() }
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: base) }

    func data(_ seed: UInt8, _ size: Int = 700_000) -> Data { Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) ^ seed }) }
    func put(_ name: String, _ d: Data) throws {
        let p = root + "/" + name
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try d.write(to: URL(fileURLWithPath: p))
    }
    func read(_ name: String) -> Data? { FileManager.default.contents(atPath: root + "/" + name) }
    func shared(_ a: String, _ b: String) -> Bool { hk_first_block(root + "/" + a) == hk_first_block(root + "/" + b) }
    func stats(_ name: String) -> stat { var s = stat(); lstat(root + "/" + name, &s); return s }

    func testJoinsIdenticalFilesAndKeepsTheirIdentity() throws {
        try put("a/one.zip", data(1)); try put("b/two.zip", data(1)); sync()
        let two = root + "/b/two.zip"
        chmod(two, 0o640)
        XCTAssertEqual(setxattr(two, "test.mine", "yes", 3, 0, 0), 0)
        XCTAssertEqual(setxattr(root + "/a/one.zip", "test.other", "no", 2, 0, 0), 0)
        for p in [two, root + "/b"] { let t = timeval(tv_sec: Int(old.timeIntervalSince1970), tv_usec: 0); utimes(p, [t, t]) }
        XCTAssertFalse(shared("a/one.zip", "b/two.zip"))
        let before = stats("b/two.zip"), folder = stats("b")
        let r = Joiner(env: env).run()
        XCTAssertEqual(r.files, 1); XCTAssertTrue(r.finished); XCTAssertGreaterThan(r.bytes, 600_000)
        XCTAssertTrue(shared("a/one.zip", "b/two.zip"))
        XCTAssertEqual(read("a/one.zip"), data(1)); XCTAssertEqual(read("b/two.zip"), data(1))
        let after = stats("b/two.zip")
        XCTAssertEqual(after.st_mode, before.st_mode)
        XCTAssertEqual(after.st_mtimespec.tv_sec, before.st_mtimespec.tv_sec)
        XCTAssertEqual(after.st_birthtimespec.tv_sec, before.st_birthtimespec.tv_sec)
        XCTAssertEqual(stats("b").st_mtimespec.tv_sec, folder.st_mtimespec.tv_sec)
        // Which of the two was kept is not fixed, so each must still have its own attributes only.
        XCTAssertGreaterThan(getxattr(two, "test.mine", nil, 0, 0, 0), 0); XCTAssertLessThan(getxattr(two, "test.other", nil, 0, 0, 0), 0)
        XCTAssertGreaterThan(getxattr(root + "/a/one.zip", "test.other", nil, 0, 0, 0), 0)
        XCTAssertLessThan(getxattr(root + "/a/one.zip", "test.mine", nil, 0, 0, 0), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/b"), ["two.zip"])
        // Changing one leaves the other alone, and a second round finds nothing.
        let h = FileHandle(forWritingAtPath: two)!; try h.write(contentsOf: Data([9, 9, 9])); try h.close()
        XCTAssertEqual(read("a/one.zip"), data(1))
        XCTAssertEqual(Joiner(env: env).run().files, 0)
    }

    func testLeavesFilesThatDifferOnlyInTheMiddle() throws {
        var other = data(1); other[350_000] ^= 1
        try put("a.bin", data(1)); try put("b.bin", other); sync()
        XCTAssertEqual(Joiner(env: env).run(), Joiner.Result())
        XCTAssertEqual(read("a.bin"), data(1)); XCTAssertEqual(read("b.bin"), other)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root).sorted(), ["a.bin", "b.bin"])
    }

    func testLeavesFilesInUseDatabasesLinksAndNewFiles() throws {
        for n in ["a/x.bin", "open/x.bin", "work/x.bin"] { try put(n, data(1)) }
        for n in ["one.sqlite", "two.sqlite"] { try put(n, data(2)) }
        try put("h1.bin", data(3)); try put("h3.bin", data(3)); link(root + "/h1.bin", root + "/h2.bin"); sync()
        let root = root
        env.processes = { SafetyTests.processes { $0.files = [.init(pid: 1, value: root + "/open/x.bin")]; $0.folders = [.init(pid: 2, value: root + "/work")] } }
        // Whichever file is met first stays; the one in use is never the one that is replaced.
        let open = stats("open/x.bin").st_ino, work = stats("work/x.bin").st_ino
        XCTAssertLessThanOrEqual(Joiner(env: env).run().files, 1)
        XCTAssertEqual(stats("open/x.bin").st_ino, open); XCTAssertEqual(stats("work/x.bin").st_ino, work)
        XCTAssertFalse(shared("one.sqlite", "two.sqlite")); XCTAssertFalse(shared("h1.bin", "h3.bin"))
        env.processes = { SafetyTests.processes() }; env.now = { Date() }
        XCTAssertEqual(Joiner(env: env).run().files, 0) // changed today
        env.now = { Date().addingTimeInterval(10 * 86400) }; env.processes = { ProcessSnapshot() }
        XCTAssertEqual(Joiner(env: env).run().files, 0) // cannot see what is in use
    }

    func testAFileThatChangedSinceItWasSeenIsLeftAlone() throws {
        try put("a.bin", data(1)); try put("b.bin", data(1)); sync()
        let s = stats("b.bin"); var freed: Int64 = 0
        var seen = hk_file(size: Int64(s.st_size), mtime: Int64(s.st_mtimespec.tv_sec) - 5, inode: s.st_ino)
        XCTAssertEqual(hk_join(root + "/a.bin", root + "/b.bin", &seen, &freed), -1)
        XCTAssertEqual(stats("b.bin").st_ino, s.st_ino)
    }

    func testStopsWhenAsked() throws {
        try put("a.bin", data(1)); try put("b.bin", data(1)); sync()
        XCTAssertFalse(Joiner(env: env).run { true }.finished)
        XCTAssertFalse(shared("a.bin", "b.bin"))
    }
}
