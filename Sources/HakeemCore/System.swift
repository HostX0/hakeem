import CHakeem
import Darwin
import Foundation
import IOKit.ps

/// Decimal, the way macOS shows disk sizes.
public let gigabyte: Int64 = 1_000_000_000

public struct Disk: Equatable, Sendable {
    public var free: Int64
    public var total: Int64
    public init(free: Int64, total: Int64) { self.free = free; self.total = total }

    /// Real free space: what `df` reports, without the "purgeable" amount macOS adds.
    public static func read(_ path: String = NSHomeDirectory()) -> Disk? {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return nil }
        let block = Int64(s.f_bsize)
        return Disk(free: Int64(s.f_bavail) * block, total: Int64(s.f_blocks) * block)
    }
}

public enum Level: Int, Comparable, Sendable {
    case calm, watch, tight, critical
    public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }

    static func scale(_ disk: Disk) -> Double { min(2.0, max(0.5, Double(disk.total) / Double(494 * gigabyte))) }
    /// Free space at which the disk is comfortable again: cleaning stops there.
    public static func goal(_ disk: Disk) -> Int64 { Int64(40 * scale(disk) * Double(gigabyte)) }

    /// 40 / 20 / 8 GB on a 500 GB disk, scaled for other sizes within sensible limits.
    public init(disk: Disk) {
        let scale = Self.scale(disk)
        let free = Double(disk.free) / Double(gigabyte)
        switch free {
        case ..<(8 * scale): self = .critical
        case ..<(20 * scale): self = .tight
        case ..<(40 * scale): self = .watch
        default: self = .calm
        }
    }
}

/// How long something must have been untouched before Hakeem removes it on its own. nil: never.
public struct Policy: Equatable, Sendable {
    public var project: TimeInterval?
    public var cache: TimeInterval?
    /// Caches of closed apps such as browsers.
    public var app: TimeInterval?
    public var temp: TimeInterval = 2 * 86400
    public var archive: TimeInterval?

    public static func automatic(_ level: Level) -> Policy {
        switch level {
        case .calm: Policy(project: nil, cache: nil)
        case .watch: Policy(project: 3 * 86400, cache: 7 * 86400, app: 86400, archive: 14 * 86400)
        case .tight, .critical: manual
        }
    }
    /// Also what the "Clean now" button uses.
    public static let manual = Policy(project: 3 * 3600, cache: 3 * 3600, app: 600, archive: 14 * 86400)
}

public struct Memory: Equatable, Sendable {
    public enum State: Sendable { case comfortable, pressured, choking }
    public var used: Int64
    public var total: Int64
    public var swap: Int64
    public var kernelLevel: Int32

    public init(used: Int64, total: Int64, swap: Int64, kernelLevel: Int32) {
        self.used = used; self.total = total; self.swap = swap; self.kernelLevel = kernelLevel
    }
    public var state: State {
        if kernelLevel >= 4 { return .choking }
        return kernelLevel >= 2 || swap > total / 3 ? .pressured : .comfortable
    }

    public static func read() -> Memory? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let page = Int64(sysconf(_SC_PAGESIZE))
        // The same three parts Activity Monitor adds up: apps, wired, compressed.
        let app = Int64(stats.internal_page_count) - Int64(stats.purgeable_count)
        let used = (app + Int64(stats.wire_count) + Int64(stats.compressor_page_count)) * page
        var swap = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        return Memory(used: min(used, total), total: total, swap: Int64(swap.xsu_used), kernelLevel: level)
    }
}

public enum Machine {
    /// True when a clean-up could get in the way of what the user is doing.
    public static var isBusy: Bool {
        var load = [Double](repeating: 0, count: 1)
        guard getloadavg(&load, 1) == 1 else { return true }
        return load[0] > Double(ProcessInfo.processInfo.activeProcessorCount) * 0.8
            || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }
    public static var isLowBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return list.contains { source in
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { return false }
            return now * 100 / max < 30
        }
    }
}

/// One look at what the user's processes are doing.
public struct ProcessSnapshot: Sendable {
    public struct Entry: Sendable { public var pid: Int32; public var value: String }
    public var executables: [Entry] = []
    public var folders: [Entry] = []
    public var files: [Entry] = []
    public var arguments: [Entry] = []
    /// False when the system did not let us look: nothing counts as unused then.
    public var reliable = false
    public init() {}

    public static func take() -> ProcessSnapshot {
        final class Box { var s = ProcessSnapshot() }
        let box = Box()
        let seen = hk_proc_each({ pid, kind, value, ctx in
            guard let value, let ctx else { return }
            let box = Unmanaged<Box>.fromOpaque(ctx).takeUnretainedValue()
            let entry = Entry(pid: pid, value: String(cString: value))
            switch Int(kind) {
            case Int(HK_PROC_EXE): box.s.executables.append(entry)
            case Int(HK_PROC_CWD): box.s.folders.append(entry)
            case Int(HK_PROC_FILE): box.s.files.append(entry)
            default: box.s.arguments.append(entry)
            }
        }, Unmanaged.passUnretained(box).toOpaque())
        let me = getpid()
        box.s.reliable = seen > 5 && box.s.folders.contains { $0.pid == me } && box.s.executables.contains { $0.pid == me }
        return box.s
    }

    /// Someone works in this folder: a process started in it, runs from it, or has a file of it open.
    public func uses(_ path: String) -> Bool {
        guard reliable else { return true }
        let inside = path + "/"
        func hit(_ e: Entry) -> Bool { e.value == path || e.value.hasPrefix(inside) }
        return folders.contains(where: hit) || files.contains(where: hit) || executables.contains(where: hit)
    }

    public func isOpen(app: String) -> Bool {
        guard reliable else { return true }
        return executables.contains { $0.value.contains("/\(app).app/") }
    }

    public func isRunning(names: [String], arguments patterns: [String]) -> Bool {
        guard reliable else { return true }
        if executables.contains(where: { e in names.contains((e.value as NSString).lastPathComponent) }) { return true }
        return patterns.contains { p in
            arguments.contains { $0.value.range(of: p, options: .regularExpression) != nil }
        }
    }
}
