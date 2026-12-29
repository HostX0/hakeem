#if DEBUG
import AppKit
import HakeemCore
import SwiftUI

/// `Hakeem --shots <folder>`: draws every page with sample data over a backdrop. Development builds only.
@MainActor
enum Shots {
    static func run(into folder: String) async {
        let m = Model()
        let gb = gigabyte, home = NSHomeDirectory()
        func c(_ label: String, _ kind: Candidate.Kind, _ mb: Int64) -> Candidate {
            Candidate(path: home + "/Projects/" + label, kind: kind, label: label, bytes: mb * 1_000_000, lastUsed: .distantPast, owner: "", root: nil)
        }
        var plan = Plan()
        plan.candidates = [c("shop/web/node_modules", .packages, 1840), c("Gradle", .cache, 2710), c("clinic/mobile/.dart_tool", .build, 820),
                           c("api/src/Api/bin", .build, 412), c("Google Chrome", .app, 1310), c("npm", .cache, 244), c("flutter_tools.eDvDke", .temp, 131)]
        let decisions: [Decision] = [
            .init(id: "a", name: "BlueStacks", bytes: 11 * gb, reason: .emulator, action: .trash(["/x"])),
            .init(id: "b", name: "export-2026-12-20.zip", bytes: 9_400_000_000, reason: .oldDownload(days: 9), action: .trash(["/y"])),
            .init(id: "c", name: "", bytes: 26 * gb, reason: .driveCache, action: .none)]
        func fill() {
            m.started = true; m.disk = Disk(free: 9_200_000_000, total: 494 * gb); m.plan = plan; m.diskDecisions = decisions; m.phase = .idle
            m.memory = Memory(used: 13_800_000_000, total: 16 * gb, swap: 8 * gb, kernelLevel: 1)
            m.sharedDecisions = [.init(id: "s", name: "old-snapshot", bytes: 110 * gb, reason: .sharedCopy, action: .show(["/z"]))]
            m.appDecisions = [.init(id: "r", name: "", bytes: 8_600_000_000, reason: .restart(days: 9), action: .none)]
            m.history = [HistoryEntry(date: .now, gained: 5_100_000_000, automatic: true, items: [.init(label: "Gradle", path: "a", bytes: 1), .init(label: "shop/web/node_modules", path: "b", bytes: 1)])]
        }
        let saved = (m.lang, m.started, m.interval, m.automatic)
        for lang in ["ar", "en"] {
            for dark in [false, true] {
                for page in ["first", "main", "cleaning", "done", "plan", "decide", "settings", "log"] {
                    if (lang == "en") != dark { continue } // one look per language is enough
                    fill(); m.lang = lang; m.page = Page(rawValue: page) ?? .main; m.open = true
                    if page == "first" { m.plan = nil; m.started = false; m.diskDecisions = []; m.appDecisions = []; m.sharedDecisions = [] }
                    m.automatic = page == "main"; m.lastCheck = (.now, .cleaned(3_400_000_000))
                    if page == "cleaning" { m.phase = .cleaning("Gradle") }
                    if page == "done" { m.plan = Plan(); m.phase = .done(6_100_000_000); m.disk.free = 15_300_000_000 }
                    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 384, height: 660), styleMask: [.borderless], backing: .buffered, defer: false)
                    w.isReleasedWhenClosed = false
                    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    let back = LinearGradient(colors: dark ? [Color(light: 0, dark: 0x3F5A62), Color(light: 0, dark: 0x6E5A45), Color(light: 0, dark: 0x12262F)]
                                                           : [Color(light: 0x7FA9B4, dark: 0), Color(light: 0xE8C799, dark: 0), Color(light: 0x2C5A69, dark: 0)], startPoint: .top, endPoint: .bottom)
                    w.contentView = NSHostingView(rootView: Root(m: m).background(back))
                    w.orderFrontRegardless()
                    try? await Task.sleep(for: .milliseconds(900))
                    if let image = capture(w), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: "\(folder)/\(lang)-\(page).png"))
                    }
                    w.close()
                }
            }
        }
        (m.lang, m.started, m.interval, m.automatic) = saved
        exit(0)
    }
    /// The app's own window, so no screen recording permission is involved.
    static func capture(_ w: NSWindow) -> CGImage? {
        typealias F = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(p, to: F.self)(.null, 8, UInt32(w.windowNumber), 1)?.takeRetainedValue()
    }
}
#endif
