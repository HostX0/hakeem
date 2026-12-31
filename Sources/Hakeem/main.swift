import AppKit
import CHakeem
import Combine
import HakeemCore
import SwiftUI

hk_stay_local()

/// `Hakeem --copies` lists folders that share their data with copies elsewhere. It changes nothing.
if CommandLine.arguments.contains("--copies") {
    let start = Date()
    for f in SharedCopies.find(in: Environment.live(extraRoots: []).roots) { print("\(f.shared / 1_000_000_000) GB shared  \(f.path)") }
    print("took \(Int(Date().timeIntervalSince(start))) s")
    exit(0)
}

/// `Hakeem --join` lets identical files in the project folders share one copy, as the app does once a day.
if CommandLine.arguments.contains("--join") {
    let start = Date(), before = Disk.read()!.free, env = Environment.live(extraRoots: [])
    let r = Joiner(env: env).run()
    HistoryEntry.add(r, home: env.home)
    print("joined \(r.files) files, \(r.bytes / 1_000_000) MB; free \(gb(before)) -> \(gb(Disk.read()!.free)) GB; took \(Int(Date().timeIntervalSince(start))) s")
    exit(0)
}

/// `Hakeem --scan` prints what would be removed and why the rest is left. It never removes anything.
if CommandLine.arguments.contains("--scan") {
    let extra = CommandLine.arguments.drop { $0 != "--scan" }.dropFirst().filter { !$0.hasPrefix("-") }
    var env = Environment.live(extraRoots: Array(extra)); let start = Date()
    env.oldArchives = CommandLine.arguments.contains("--archives") || UserDefaults(suiteName: "io.github.hostx0.hakeem")?.bool(forKey: "oldArchives") == true
    let plan = Scanner(env: env).plan()
    let disk = Disk.read()!, space = Forecast.load(home: env.home)
    let level = Level(disk: disk).anticipating(daysLeft: space.daysLeft(free: disk.free))
    print("folders: \(env.roots.joined(separator: ", "))\nlevel: \(level), \(gb(disk.free)) GB free, goal \(gb(Level.goal(disk))) GB\n\nwhat it would decide on its own, in this order:")
    let choices = Planner(disk: disk, level: level, habits: Habits(history: HistoryEntry.load(home: env.home))).choose(plan.candidates)
    for c in choices {
        print(String(format: "  %@ %7.0f MB  %@", "\(c.verdict)".padding(toLength: 12, withPad: " ", startingAt: 0), Double(c.candidate.bytes) / 1e6, c.candidate.path.replacingOccurrences(of: env.home, with: "~")))
    }
    print(String(format: "total %.1f GB\n\nleft alone:", Double(choices.filter { $0.verdict == .take }.reduce(0) { $0 + $1.candidate.bytes }) / 1e9))
    for (reason, items) in Dictionary(grouping: plan.skipped, by: \.reason).sorted(by: { $0.value.count > $1.value.count }) {
        print("  \(items.count)  \(reason.rawValue)  e.g. \(items[0].path.replacingOccurrences(of: env.home, with: "~"))")
    }
    print(String(format: "took %.0f s", Date().timeIntervalSince(start)))
    exit(0)
}

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Model()
    var item: NSStatusItem!
    var panel: Panel!
    var watchers: Set<AnyCancellable> = []
    var outside: Any?
    static let size = NSSize(width: 384, height: 720)

    func applicationDidFinishLaunching(_ n: Notification) {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--shots"), CommandLine.arguments.count > i + 1 {
            Task { await Shots.run(into: CommandLine.arguments[i + 1]) }
            return
        }
        #endif
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        model.$disk.receive(on: RunLoop.main).sink { [weak self] d in self?.showLevel(d) }.store(in: &watchers)

        panel = Panel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: Root(m: model))
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.keyCode == 53, model.open else { return e }
            if model.page == .main { close() } else { withAnimation(.page) { self.model.page = .main } }
            return nil
        }
        model.start()
        // `open Hakeem.app --args --autopilot` turns the main switch on.
        if CommandLine.arguments.contains("--autopilot"), !model.automatic {
            model.started = true
            model.setAutomatic(true)
            Task { await self.model.checkNow() }
        }
        if !model.started || CommandLine.arguments.contains("--open") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.show() }
        }
    }

    func showLevel(_ d: Disk) {
        item.button?.image = Glyph.image(level: 1 - Double(d.free) / Double(max(d.total, 1)))
        item.button?.title = " " + (Double(d.free) / Double(gigabyte)).formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en")))
        item.button?.setAccessibilityLabel(model.s("الحكيم، \(gb(d.free)) كيكا فارغة", "Hakeem, \(gb(d.free)) GB free"))
    }

    @objc func toggle() { model.open ? close() : show() }

    func show() {
        guard let button = item.button, let window = button.window, let screen = window.screen ?? NSScreen.main else { return }
        let spot = window.convertToScreen(button.convert(button.bounds, to: nil)), area = screen.visibleFrame
        // Keep the 328-point card on screen; its shadow may run past the edge.
        let x = min(max(spot.midX - Self.size.width / 2, area.minX - 20), area.maxX - Self.size.width + 20)
        panel.setFrameOrigin(NSPoint(x: x, y: spot.minY - Self.size.height))
        model.page = .main
        if case .done = model.phase { model.phase = .idle }
        model.refresh()
        panel.makeKeyAndOrderFront(nil)
        button.highlight(true)
        withAnimation(.spring(duration: 0.42, bounce: 0.24)) { model.open = true }
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
    }

    func close() {
        guard model.open else { return }
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        item.button?.highlight(false)
        withAnimation(.easeIn(duration: 0.16)) { model.open = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if !self.model.open { self.panel.orderOut(nil) } }
    }
}

/// The small vial in the menu bar. It fills as the disk fills.
enum Glyph {
    static func image(level: Double) -> NSImage {
        let img = NSImage(size: NSSize(width: 12, height: 17), flipped: false) { _ in
            NSColor.black.set()
            func body(_ d: CGFloat) -> NSBezierPath {
                let p = NSBezierPath()
                p.move(to: NSPoint(x: 4.2, y: 15.6)); p.line(to: NSPoint(x: 4.2, y: 12.6))
                p.curve(to: NSPoint(x: 1 + d, y: 8.4), controlPoint1: NSPoint(x: 2.3 + d, y: 11.6), controlPoint2: NSPoint(x: 1 + d, y: 10.4))
                p.line(to: NSPoint(x: 1 + d, y: 3.6)); p.appendArc(withCenter: NSPoint(x: 3.8, y: 3.6), radius: 2.8 - d, startAngle: 180, endAngle: 270)
                p.line(to: NSPoint(x: 8.2, y: 0.8 + d)); p.appendArc(withCenter: NSPoint(x: 8.2, y: 3.6), radius: 2.8 - d, startAngle: 270, endAngle: 0)
                p.line(to: NSPoint(x: 11 - d, y: 8.4))
                p.curve(to: NSPoint(x: 7.8, y: 12.6), controlPoint1: NSPoint(x: 11 - d, y: 10.4), controlPoint2: NSPoint(x: 9.7 - d, y: 11.6))
                p.line(to: NSPoint(x: 7.8, y: 15.6))
                return p
            }
            let glass = body(0); glass.lineWidth = 1.3; glass.stroke()
            let lip = NSBezierPath(); lip.lineWidth = 1.5; lip.lineCapStyle = .round
            lip.move(to: NSPoint(x: 3.4, y: 16)); lip.line(to: NSPoint(x: 8.6, y: 16)); lip.stroke()
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: 12, height: 2 + 9 * min(max(level, 0), 1))).addClip()
            body(1.5).fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        img.isTemplate = true
        return img
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared, delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
