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
    /// The last automatic check and what it came to.
    @Published var lastCheck: (date: Date, outcome: Outcome)?
    @Published var closed: [String] = []
    @Published var page = Page.main
    @Published var open = false

    @AppStorage("lang") var lang = Locale.preferredLanguages.first?.hasPrefix("ar") == true ? "ar" : "en"
    @AppStorage("interval") var interval = 1 { didSet { schedule() } }
    @AppStorage("automatic") var automatic = false
    @AppStorage("notify") var notify = true
    @AppStorage("started") var started = false
    @AppStorage("oldArchives") var oldArchives = false { didSet { rhythm.wake() } }
    @AppStorage("roots") private var rootsText = ""

    private var timer: Timer?
    private var rhythm = Rhythm()
    private var idleApps = IdleApps()
    private var retry: Task<Void, Never>?
    private var lastSharedSearch = Date.distantPast
    private var nextJoin = Date.distantPast
    private var joining = false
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
    private var environment: HakeemCore.Environment {
        var env = HakeemCore.Environment.live(extraRoots: extraRoots)
        env.oldArchives = oldArchives
        return env
    }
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
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let name = app.bundleURL?.deletingPathExtension().lastPathComponent, CacheRule.belongs(toAppNamed: name) else { return }
            // Its cache can be cleaned now, once it is clear the app was not just restarting.
            MainActor.assumeIsolated { self?.rhythm.wake(); self?.check(after: 11 * 60) }
        }
        history = HistoryEntry.load(home: NSHomeDirectory())
        forecast = Forecast.load(home: NSHomeDirectory())
        schedule()
        guard started else { return }
        let env = environment
        Task.detached(priority: .background) { Cleaner(env: env).finishInterrupted() }
        Task { await tick() }
    }

    private func schedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        timer?.tolerance = every * 0.1
    }

    func refresh() {
        if let d = Disk.read() { disk = d }
        memory = Memory.read()
    }

    /// Looks again later, on top of the regular timer.
    private func check(after seconds: TimeInterval) {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { await self?.tick() }
        }
    }

    /// One automatic round: look, decide, act, and note what came of it.
    func tick() async {
        refresh()
        guard started, !isWorking else { return }
        if forecast.add(free: disk.free) { forecast.save(home: NSHomeDirectory()) }
        await checkMemory()
        if Machine.isLowBattery { return note(.waitingBattery) }
        if Machine.isBusy { check(after: 300); return note(.waitingBusy) }
        let looked = rhythm.isDue(level: plannedLevel, free: disk.free)
        if looked { await scan() }
        var gained: Int64?
        if automatic { gained = await cleanAutomatically() }
        if looked { rhythm.looked(foundWork: gained != nil, free: disk.free, interval: every) }
        if let gained { note(.cleaned(gained)) } else if level <= .watch || !automatic { note(.comfortable) } else { note(.nothingSafe) }
        if level == .critical { warn() }
        join()
    }

    /// Once a day, lets identical files share one copy. It only reads until it finds some, and stops when the Mac is needed.
    private func join() {
        guard automatic, !joining, Date() >= nextJoin else { return }
        joining = true
        let env = environment, end = Date().addingTimeInterval(15 * 60)
        Task {
            let result = await Task.detached(priority: .background) {
                Joiner(env: env).run { Date() > end || Machine.isBusy || Machine.isLowBattery }
            }.value
            HistoryEntry.add(result, home: env.home)
            history = HistoryEntry.load(home: env.home)
            nextJoin = Date().addingTimeInterval(result.finished ? 86400 : 3600)
            joining = false
            refresh()
        }
    }
    /// The same round, asked for by the user.
    func checkNow() async { rhythm.wake(); await tick() }
    private func note(_ o: Outcome) { lastCheck = (Date(), o) }
    private var every: TimeInterval { Self.intervals[min(max(interval, 0), Self.intervals.count - 1)] }

    func scan() async {
        guard !isWorking else { return }
        started = true
        phase = .scanning
        let env = environment, home = env.home
        let work = Task.detached(priority: .utility) { () -> (Plan, [Decision]) in
            async let decisions = Decision.onDisk(home: home)
            let plan = Scanner(env: env).plan()
            return (plan, await decisions)
        }
        let (p, d) = await work.value
        plan = p; diskDecisions = d
        refresh()
        await checkMemory()
        phase = .idle
        dailyWork(roots: env.roots, home: home)
    }

    /// Reads every file's private size, so it runs once a day, after the scan, without holding anything up.
    private func dailyWork(roots: [String], home: String) {
        guard Date().timeIntervalSince(lastSharedSearch) >= 86400, !Machine.isLowBattery else { return }
        lastSharedSearch = Date()
        Task {
            (sharedDecisions, grew) = await Task.detached(priority: .background) {
                var growth = Growth.load(home: home)
                growth.record(home: home)
                return (Decision.forgotten(in: roots) + Decision.sharedCopies(in: roots), growth.biggest)
            }.value
        }
    }

    func clean() async { await run(ready, policy: .manual, automatic: false) }

    /// Returns what was gained, or nil when nothing was worth removing.
    private func cleanAutomatically() async -> Int64? {
        let level = plannedLevel
        let planner = Planner(disk: disk, level: level, habits: Habits(history: history))
        let list = planner.choose(plan?.candidates ?? []).filter { $0.verdict == .take }.map(\.candidate)
        guard !list.isEmpty else { return nil }
        let before = history.count
        await run(list, policy: .automatic(level), automatic: true)
        phase = .idle
        return history.count > before ? history.last?.gained : nil
    }

    private func run(_ list: [Candidate], policy: Policy, automatic: Bool) async {
        guard !list.isEmpty, !isWorking else { return }
        phase = .cleaning(list[0].label)
        let env = environment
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

    /// Processes that have a normal window, on any desktop, minimised or hidden. nil when it cannot be read.
    private static func windowOwners() -> Set<pid_t>? {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]], !list.isEmpty else { return nil }
        return Set(list.compactMap { w in
            guard w[kCGWindowLayer as String] as? Int == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? [String: Double], (b["Width"] ?? 0) > 60, (b["Height"] ?? 0) > 60 else { return nil }
            return pid
        })
    }

    private func checkMemory() async {
        let snapshot = await Task.detached(priority: .utility) { ProcessSnapshot.take() }.value
        for pid in helpers.idle(in: snapshot) where automatic { kill(pid, SIGTERM) }
        guard let memory else { return }
        var out: [Decision] = []
        if let r = Decision.restart(memory) { out.append(r) }
        if memory.state != .comfortable {
            let now = Date(), windows = Self.windowOwners()
            let apps = NSWorkspace.shared.runningApplications.filter { a in
                a.activationPolicy == .regular && !a.isActive && a.processIdentifier != getpid() && a.bundleURL != nil
            }
            func idle(_ a: NSRunningApplication) -> TimeInterval {
                now.timeIntervalSince(used[a.processIdentifier] ?? max(launched, a.launchDate ?? launched))
            }
            let sizes = ProcessMemory.footprints(of: apps.compactMap { $0.bundleURL?.path }, in: snapshot)
            let closable = idleApps.closable(apps.map { a in
                .init(bundleID: a.bundleIdentifier ?? "", category: a.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary?["LSApplicationCategoryType"] as? String } ?? "",
                      bundle: a.bundleURL!.path, hasWindows: windows?.contains(a.processIdentifier) ?? true, idle: idle(a))
            }, cpu: sizes.mapValues(\.cpu))
            for a in apps {
                guard let path = a.bundleURL?.path, let bytes = sizes[path]?.bytes else { continue }
                // A normal quit, so the app can still refuse or ask. It has no window, so there is nothing to lose sight of.
                if automatic, closable.contains(path), bytes >= 200_000_000, a.terminate() {
                    closed = (closed + [a.localizedName ?? ""]).suffix(5)
                    continue
                }
                guard bytes >= 700_000_000, idle(a) >= 3 * 3600, !Self.keepOpen.contains(where: { a.bundleIdentifier?.hasPrefix($0) ?? true }) else { continue }
                out.append(.init(id: "app-\(a.processIdentifier)", name: a.localizedName ?? "", bytes: bytes,
                                 reason: .idleApp(hours: Int(idle(a) / 3600)), action: .quit(pid: a.processIdentifier)))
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
        // Looking after the Mac means being there after a restart. Turning it off leaves that as it is.
        if on, !opensAtLogin { opensAtLogin = true }
        if on { rhythm.wake() }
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
        rhythm.wake()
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
