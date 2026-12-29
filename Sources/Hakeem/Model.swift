import AppKit
import HakeemCore
import ServiceManagement
import SwiftUI
import UserNotifications

enum Page: String { case main, plan, decide, settings, log }

@MainActor
final class Model: ObservableObject {
    enum Phase: Equatable { case idle, scanning, cleaning(String), done(Int64), nothing }
    static let intervals: [TimeInterval] = [600, 1800, 3600, 21600]

    @Published var disk = Disk.read() ?? Disk(free: 0, total: 1)
    @Published var memory = Memory.read()
    @Published var plan: Plan?
    @Published var phase = Phase.idle
    @Published var diskDecisions: [Decision] = []
    @Published var sharedDecisions: [Decision] = []
    @Published var forecast = Forecast()
    @Published var appDecisions: [Decision] = []
    @Published var grew: (name: String, bytes: Int64)?
    @Published var history: [HistoryEntry] = []
    @Published var problem: String?
    @Published var page = Page.main
    @Published var open = false

    @AppStorage("lang") var lang = Locale.preferredLanguages.first?.hasPrefix("ar") == true ? "ar" : "en"
    @AppStorage("interval") var interval = 1 { didSet { schedule() } }
    @AppStorage("automatic") var automatic = false
    @AppStorage("notify") var notify = true
    @AppStorage("started") var started = false
    @AppStorage("roots") private var rootsText = ""

    private var timer: Timer?
    private var lastScan = Date.distantPast
    private var lastSharedSearch = Date.distantPast
    private var lastNotice = Date.distantPast
    private var helpers = IdleHelpers()
    private var used: [pid_t: Date] = [:]
    let launched = Date()

    var arabic: Bool { lang == "ar" }
    func s(_ ar: String, _ en: String) -> String { arabic ? ar : en }
    var level: Level { Level(disk: disk) }
    var daysLeft: Int? { forecast.daysLeft(free: disk.free) }
    /// What automatic work goes by: a disk that is filling up fast is treated as fuller than it is.
    var plannedLevel: Level { level.anticipating(daysLeft: daysLeft) }
    var extraRoots: [String] { rootsText.split(separator: "\n").map(String.init) }
    var ready: [Candidate] { plan?.allowed(by: .manual) ?? [] }
    var readyBytes: Int64 { ready.reduce(0) { $0 + $1.bytes } }
    var decisions: [Decision] { appDecisions + diskDecisions + sharedDecisions }
    var openDecisions: Int { decisions.filter { $0.id != "drive" }.count }
    var isWorking: Bool { switch phase { case .scanning, .cleaning: true; default: false } }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { self?.used[app.processIdentifier] = Date() }
        }
        history = HistoryEntry.load(home: NSHomeDirectory())
        forecast = Forecast.load(home: NSHomeDirectory())
        schedule()
        guard started else { return }
        let env = Environment.live(extraRoots: extraRoots)
        Task.detached(priority: .background) { Cleaner(env: env).finishInterrupted() }
        Task { await tick() }
    }

    private func schedule() {
        timer?.invalidate()
        let every = Self.intervals[min(max(interval, 0), Self.intervals.count - 1)]
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        timer?.tolerance = every * 0.1
    }

    func refresh() {
        if let d = Disk.read() { disk = d }
        memory = Memory.read()
    }

    /// The light check. A full scan and cleaning follow only when they are due.
    func tick() async {
        refresh()
        guard started, !isWorking else { return }
        if forecast.add(free: disk.free) { forecast.save(home: NSHomeDirectory()) }
        await checkMemory()
        guard !Machine.isLowBattery, !Machine.isBusy else { return }
        let due: TimeInterval = switch plannedLevel { case .calm: 86400; case .watch: 6 * 3600; case .tight, .critical: 3600 }
        if Date().timeIntervalSince(lastScan) >= due { await scan() }
        if automatic { await cleanAutomatically() }
        if level == .critical { warn() }
    }

    func scan() async {
        guard !isWorking else { return }
        started = true
        phase = .scanning
        let env = Environment.live(extraRoots: extraRoots), home = env.home
        let work = Task.detached(priority: .utility) { () -> (Plan, [Decision], Growth) in
            async let decisions = Decision.onDisk(home: home)
            let plan = Scanner(env: env).plan()
            var growth = Growth.load(home: home)
            growth.record(home: home)
            return (plan, await decisions, growth)
        }
        let (p, d, g) = await work.value
        plan = p; diskDecisions = d; grew = g.biggest
        lastScan = Date()
        refresh()
        await checkMemory()
        phase = .idle
        findSharedCopies(in: env.roots)
    }

    /// Reads every file's private size, so it runs once a day, after the scan, without holding anything up.
    private func findSharedCopies(in roots: [String]) {
        guard Date().timeIntervalSince(lastSharedSearch) >= 86400, !Machine.isLowBattery else { return }
        lastSharedSearch = Date()
        Task {
            sharedDecisions = await Task.detached(priority: .background) { Decision.sharedCopies(in: roots) }.value
        }
    }

    func clean() async { await run(ready, policy: .manual, automatic: false) }

    private func cleanAutomatically() async {
        let level = plannedLevel, policy = Policy.automatic(level), habits = Habits(history: history)
        let list = (plan?.allowed(by: policy) ?? []).filter { !habits.resting($0, level: level) }
        guard list.contains(where: { $0.kind == .temp }) || list.reduce(0, { $0 + $1.bytes }) >= gigabyte / 4 else { return }
        await run(list, policy: policy, automatic: true)
    }

    private func run(_ list: [Candidate], policy: Policy, automatic: Bool) async {
        guard !list.isEmpty, !isWorking else { return }
        phase = .cleaning(list[0].label)
        let env = Environment.live(extraRoots: extraRoots)
        let live = Task { @MainActor [weak self] in // the number on screen follows the real disk
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(400)); if let d = Disk.read() { self?.disk = d } }
        }
        let result = await Task.detached(priority: automatic ? .background : .userInitiated) {
            Cleaner(env: env).clean(list, policy: policy, shouldStop: { automatic && Machine.isBusy }) { c, _ in
                Task { @MainActor in if case .cleaning = self.phase { self.phase = .cleaning(c.label) } }
            }
        }.value
        live.cancel()
        HistoryEntry.add(result, automatic: automatic, home: env.home)
        history = HistoryEntry.load(home: env.home)
        let gone = Set(result.removed.map(\.path) + result.refused.map(\.path))
        plan?.candidates.removeAll { gone.contains($0.path) }
        plan?.skipped += result.refused
        refresh()
        phase = result.removed.isEmpty ? .nothing : .done(result.gained)
    }

    // MARK: Memory

    /// Apps that may be working while in the background are never suggested.
    private static let keepOpen = ["com.apple.", "com.anthropic.", "com.openai.", "com.googlecode.iterm2", "com.docker.",
                                   "dev.warp.", "net.kovidgoyal.kitty", "com.mitchellh.ghostty", "com.google.drivefs", "com.utmapp."]

    private func checkMemory() async {
        let snapshot = await Task.detached(priority: .utility) { ProcessSnapshot.take() }.value
        for pid in helpers.idle(in: snapshot) where automatic { kill(pid, SIGTERM) }
        guard let memory else { return }
        var out: [Decision] = []
        if let r = Decision.restart(memory) { out.append(r) }
        if memory.state != .comfortable {
            let apps = NSWorkspace.shared.runningApplications.filter { a in
                a.activationPolicy == .regular && !a.isActive && a.processIdentifier != getpid()
                    && !Self.keepOpen.contains { a.bundleIdentifier?.hasPrefix($0) ?? true }
            }
            let sizes = ProcessMemory.footprints(of: apps.compactMap { $0.bundleURL?.path }, in: snapshot)
            for a in apps {
                let since = Date().timeIntervalSince(used[a.processIdentifier] ?? max(launched, a.launchDate ?? launched))
                guard let path = a.bundleURL?.path, let bytes = sizes[path], bytes >= 700_000_000, since >= 3 * 3600 else { continue }
                out.append(.init(id: "app-\(a.processIdentifier)", name: a.localizedName ?? "", bytes: bytes,
                                 reason: .idleApp(hours: Int(since / 3600)), action: .quit(pid: a.processIdentifier)))
            }
        }
        appDecisions = out
    }

    // MARK: Decisions

    func act(on d: Decision) {
        problem = nil
        switch d.action {
        case .none, .show: return
        case .quit(let pid):
            // A normal quit: the app can still ask about unsaved work.
            guard NSRunningApplication(processIdentifier: pid)?.terminate() == true else { problem = d.name; return }
            appDecisions.removeAll { $0.id == d.id }
        case .trash(let paths):
            for p in paths where FileManager.default.fileExists(atPath: p) {
                do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil) }
                catch { problem = d.name; return }
            }
            diskDecisions.removeAll { $0.id == d.id }
        }
    }
    func reveal(_ d: Decision) {
        switch d.action {
        case .trash(let paths), .show(let paths): NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
        case .quit, .none: break
        }
    }

    // MARK: Settings

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { problem = error.localizedDescription }
        }
    }
    func setAutomatic(_ on: Bool) {
        automatic = on
        if on, notify { UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in } }
    }
    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.message = s("اختار المجلد الي بيه مشاريعك", "Choose the folder that holds your projects")
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        // The whole home folder or a disk is too broad to be "a projects folder".
        let home = NSHomeDirectory()
        let picked = panel.urls.map(\.path).filter { $0.hasPrefix(home + "/") && !$0.hasPrefix(home + "/Library") }
        rootsText = Array(Set(extraRoots + picked)).sorted().joined(separator: "\n")
        lastScan = .distantPast
    }

    private func warn() {
        guard notify, Date().timeIntervalSince(lastNotice) > 12 * 3600 else { return }
        lastNotice = Date()
        let c = UNMutableNotificationContent()
        c.title = s("المساحة قربت تخلص", "Almost out of space")
        c.body = s("باقي \(gb(disk.free)) كيكا. افتح الحكيم وشوف القرارات.", "\(gb(disk.free)) GB left. Open Hakeem to see what needs a decision.")
        UNUserNotificationCenter.current().add(.init(identifier: "space", content: c, trigger: nil))
    }
}

func gb(_ bytes: Int64) -> String {
    let v = Double(bytes) / Double(gigabyte)
    return v.formatted(.number.precision(.fractionLength(v >= 100 ? 0 : 1)).locale(Locale(identifier: "en")))
}
