import Foundation

/// Build output that a tool recreates, recognised by its name and by the project file beside it.
struct BuildRule: Sendable {
    var folder: String
    /// Any one of these must sit next to the folder. A leading "*" matches a suffix.
    var markers: [String]
    /// One of these must exist beside it or further up in the same project, so the same versions come back.
    var locks: [String] = []
    /// Refuse when the folder holds a database, key or finished app.
    var refusePrecious = false
    var kind: Candidate.Kind = .build

    static let all: [BuildRule] = [
        .init(folder: "node_modules", markers: ["package.json"],
              locks: ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb", "npm-shrinkwrap.json"],
              kind: .packages),
        .init(folder: "Pods", markers: ["Podfile"], locks: ["Podfile.lock"], kind: .packages),
        .init(folder: ".dart_tool", markers: ["pubspec.yaml"]),
        .init(folder: ".next", markers: ["package.json"]),
        .init(folder: ".turbo", markers: ["package.json", "turbo.json"]),
        .init(folder: "bin", markers: ["*.csproj", "*.fsproj", "*.vbproj"], refusePrecious: true),
        .init(folder: "obj", markers: ["*.csproj", "*.fsproj", "*.vbproj"], refusePrecious: true),
        .init(folder: "target", markers: ["Cargo.toml"], refusePrecious: true),
        .init(folder: ".build", markers: ["Package.swift"], refusePrecious: false),
    ]
    static let byFolder = Dictionary(uniqueKeysWithValues: all.map { ($0.folder, $0) })

    /// Installed packages without a project file beside them are not searched for smaller pieces.
    static let neverEnter: Set<String> = ["node_modules", "Pods"]

    static let precious = ["sqlite", "sqlite3", "db", "mdf", "realm", "p12", "pfx", "key", "pem", "keystore", "jks",
                           "mobileprovision", "env", "bak", "dump", "sql", "ipa", "apk", "aab", "dmg", "pkg", "xcarchive"]
}

/// A download or build cache that its tool fills again when needed.
struct CacheRule: Sendable {
    var label: String
    /// Relative to the home folder. A trailing "/*" means each folder inside.
    var path: String
    var names: [String] = []
    var arguments: [String] = []

    static let all: [CacheRule] = [
        .init(label: "Gradle", path: ".gradle/caches", names: ["studio"], arguments: ["org\\.gradle", "gradlew"]),
        .init(label: "npm", path: ".npm/_cacache", arguments: ["npm(-cli\\.js)? (ci|i|install|add|update|exec)\\b"]),
        .init(label: "Yarn", path: "Library/Caches/Yarn", arguments: ["\\byarn\\b"]),
        .init(label: "NuGet", path: ".local/share/NuGet/http-cache", names: ["dotnet"]),
        .init(label: "CocoaPods", path: "Library/Caches/CocoaPods/Pods", arguments: ["\\bpod (install|update|repo)\\b"]),
        .init(label: "SwiftPM", path: "Library/Caches/org.swift.swiftpm",
              names: ["Xcode", "xcodebuild", "swift-build", "swift-package", "swift-test", "swift-run"]),
        .init(label: "Go", path: "Library/Caches/go-build", names: ["go", "gopls"]),
        .init(label: "pip", path: "Library/Caches/pip", arguments: ["\\bpip3?(\\.\\d+)? (install|download)\\b"]),
        .init(label: "Homebrew", path: "Library/Caches/Homebrew/downloads", arguments: ["brew(\\.rb|\\.sh)? "]),
        .init(label: "Xcode", path: "Library/Developer/Xcode/DerivedData/*",
              names: ["Xcode", "xcodebuild", "swift-build", "XCBBuildService", "SWBBuildService"]),
    ]
}

/// Folders that Xcode and Flutter leave in the temporary folder.
enum TempRule {
    static let prefixes = ["XcodeDistPipeline.", "flutter_tools."]
}

public struct Candidate: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case packages, build, cache, temp }
    public var path: String
    public var kind: Kind
    /// Short name for the list: a project path or a tool name.
    public var label: String
    public var bytes: Int64
    /// Last change of the project (build output) or of the folder itself (cache, temp).
    public var lastUsed: Date
    /// Whole project for build output, otherwise the folder itself.
    public var owner: String
    /// The project folder this was found under; nil for caches and temp.
    public var root: String?
    public var id: String { path }

    package init(path: String, kind: Kind, label: String, bytes: Int64, lastUsed: Date, owner: String, root: String?) {
        self.path = path; self.kind = kind; self.label = label; self.bytes = bytes
        self.lastUsed = lastUsed; self.owner = owner; self.root = root
    }

    public func allowed(by policy: Policy, now: Date) -> Bool {
        let limit: TimeInterval? = switch kind {
        case .packages, .build: policy.project
        case .cache: policy.cache
        case .temp: policy.temp
        }
        guard let limit else { return false }
        return now.timeIntervalSince(lastUsed) >= limit
    }
}

public enum Refusal: String, Codable, Error, Sendable {
    case outsideAllowed, link, protectedName, noMarker, noLockfile, tracked, notIgnored, gitUnknown
    case nestedRepository, precious, unreadable, inUse, recent, cloud, missing, failed
}

public struct Environment: Sendable {
    public var home: String
    public var temp: String
    public var roots: [String]
    public var now: @Sendable () -> Date = { Date() }
    public var processes: @Sendable () -> ProcessSnapshot = { ProcessSnapshot.take() }

    public init(home: String, temp: String, roots: [String]) {
        self.home = home; self.temp = temp; self.roots = roots
    }

    public static func canonical(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    public static func live(extraRoots: [String] = []) -> Environment {
        let home = canonical(NSHomeDirectory()) ?? NSHomeDirectory()
        let usual = ["Developer", "Projects", "Code", "Sites", "src", "dev", "repos", "workspace",
                     "Documents/Codex", "Documents/GitHub", "Documents/Projects"].map { home + "/" + $0 }
        return Environment(home: home, temp: canonical(NSTemporaryDirectory()) ?? NSTemporaryDirectory(),
                           roots: mergeRoots(usual + extraRoots))
    }

    /// Keeps existing folders once, without ones nested in another.
    static func mergeRoots(_ paths: [String]) -> [String] {
        let found = Set(paths.compactMap(canonical)).sorted()
        return found.filter { p in !found.contains { $0 != p && p.hasPrefix($0 + "/") } }
    }
}
