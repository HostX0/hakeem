import CHakeem
import Foundation

/// Decides which open app may be closed without asking. Only apps that do nothing without a window qualify:
/// chat, mail, music, sync, databases and terminals keep working in the background, so they never do.
public struct IdleApps: Sendable {
    public struct App: Sendable {
        public var bundleID: String, category: String, bundle: String
        public var hasWindows: Bool
        public var idle: TimeInterval
        public init(bundleID: String, category: String, bundle: String, hasWindows: Bool, idle: TimeInterval) {
            self.bundleID = bundleID; self.category = category; self.bundle = bundle; self.hasWindows = hasWindows; self.idle = idle
        }
    }
    static let categories: Set<String> = ["graphics-design", "photography", "education", "reference", "games"]
    static let named: Set<String> = ["com.apple.dt.Xcode", "com.apple.iWork.Pages", "com.apple.iWork.Numbers", "com.apple.iWork.Keynote",
                                     "com.apple.Preview", "com.apple.TextEdit", "com.figma.Desktop"]

    private var seen: [String: (cpu: Double, date: Date)] = [:]
    public init() {}

    static func qualifies(_ a: App) -> Bool {
        guard !a.hasWindows, a.idle >= 3 * 3600 else { return false }
        let category = a.category.replacingOccurrences(of: "public.app-category.", with: "")
        return named.contains(a.bundleID) || categories.contains(category) || category.hasSuffix("-games")
    }

    /// Bundles that may be closed. An app must also have used almost no processor time since an earlier check.
    public mutating func closable(_ apps: [App], cpu: [String: Double], now: Date = Date()) -> [String] {
        let able = apps.filter(Self.qualifies).map(\.bundle)
        var out: [String] = []
        var next: [String: (cpu: Double, date: Date)] = [:]
        for b in able {
            guard let used = cpu[b] else { continue }
            if let old = seen[b], used >= old.cpu {
                let time = now.timeIntervalSince(old.date)
                if time < 300 { next[b] = old; continue }
                if (used - old.cpu) / time < 0.01 { out.append(b) }
            }
            next[b] = (used, now)
        }
        seen = next
        return out
    }
}
