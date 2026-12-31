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
    /// Where the folder sits below the project, such as "build/app". The markers are then looked for in the project.
    var under = ""
    /// Something the tool itself always writes inside.
    var inside: String?
    /// Holds package checkouts the tool made, so a repository inside is not someone's work.
    var ownCheckouts = false

    /// The folder that must hold the markers, or nil when this one is not in its usual place.
    func project(of parent: String) -> String? {
        guard !under.isEmpty else { return parent }
        return parent.hasSuffix("/" + under) ? String(parent.dropLast(under.count + 1)) : nil
    }
    func matches(_ name: String, in parent: String) -> Bool {
        guard name == folder, let project = project(of: parent), Safety.hasMarker(markers, in: project) else { return false }
        return inside.map { FileManager.default.fileExists(atPath: "\(parent)/\(name)/\($0)") } ?? true
    }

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
        .init(folder: ".build", markers: ["Package.swift"], ownCheckouts: true),
        // Steps between source and app. The finished apps in build/app/outputs stay.
        .init(folder: "intermediates", markers: ["pubspec.yaml"], under: "build/app"),
        .init(folder: "intermediates", markers: ["build.gradle", "build.gradle.kts"], under: "build"),
        .init(folder: "test_cache", markers: ["pubspec.yaml"], under: "build"),
        .init(folder: "Intermediates.noindex", markers: ["Products"]),
        .init(folder: "SourcePackages", markers: ["*"], inside: "workspace-state.json", ownCheckouts: true),
    ]
    static let byFolder = Dictionary(grouping: all, by: \.folder)
    static func matching(_ name: String, in parent: String) -> BuildRule? {
        byFolder[name]?.first { $0.matches(name, in: parent) }
    }

    /// Installed packages without a project file beside them are not searched for smaller pieces.
    static let neverEnter: Set<String> = ["node_modules", "Pods"]

    static let precious = ["sqlite", "sqlite3", "db", "mdf", "realm", "p12", "pfx", "key", "pem", "keystore", "jks",
                           "mobileprovision", "env", "bak", "dump", "sql", "ipa", "apk", "aab", "dmg", "pkg", "xcarchive"]
}

/// A download or build cache that its tool fills again when needed.
public struct CacheRule: Sendable {
    var label: String
    /// Relative to the home folder. A trailing "/*" means each folder inside.
    var path: String
    var names: [String] = []
    var arguments: [String] = []
    /// Bundle names of the app that owns it. It may be removed only while none of them is open.
    var apps: [String] = []
    /// Whether closing this app lets a cache be cleaned.
    public static func belongs(toAppNamed name: String) -> Bool { all.contains { $0.apps.contains(name) } }
    var kind: Candidate.Kind { apps.isEmpty ? .cache : .app }

    static let all: [CacheRule] = [
        .init(label: "Gradle", path: ".gradle/caches", names: ["studio"], arguments: ["org\\.gradle", "gradlew"]),
        .init(label: "npm", path: ".npm/_cacache", arguments: ["npm(-cli\\.js)? (ci|i|install|add|update|exec)\\b"]),
        .init(label: "Yarn", path: "Library/Caches/Yarn", arguments: ["\\byarn\\b"]),
        .init(label: "NuGet", path: ".local/share/NuGet/http-cache", names: ["dotnet"]),
        .init(label: "NuGet packages", path: ".nuget/packages", names: ["dotnet", "MSBuild", "rider"], arguments: ["OmniSharp", "\\.dll"]),
        .init(label: "Dart packages", path: ".pub-cache/hosted/pub.dev", names: ["dart", "dartvm", "dartaotruntime", "flutter", "studio"],
              arguments: ["flutter_tools", "\\b(dart|flutter) "]),
        .init(label: "Dart analysis", path: ".dartServer/.analysis-driver", names: ["dart", "dartvm", "dartaotruntime"], arguments: ["analysis_server"]),
        .init(label: "uv", path: ".cache/uv", names: ["uv", "uvx"]),
        .init(label: "CocoaPods", path: "Library/Caches/CocoaPods/Pods", arguments: ["\\bpod (install|update|repo)\\b"]),
        .init(label: "SwiftPM", path: "Library/Caches/org.swift.swiftpm",
              names: ["Xcode", "xcodebuild", "swift-build", "swift-package", "swift-test", "swift-run"]),
        .init(label: "Go", path: "Library/Caches/go-build", names: ["go", "gopls"]),
        .init(label: "pip", path: "Library/Caches/pip", arguments: ["\\bpip3?(\\.\\d+)? (install|download)\\b"]),
        .init(label: "Homebrew", path: "Library/Caches/Homebrew/downloads", arguments: ["brew(\\.rb|\\.sh)? "]),
        .init(label: "Xcode", path: "Library/Developer/Xcode/DerivedData/*",
              names: ["Xcode", "xcodebuild", "swift-build", "XCBBuildService", "SWBBuildService"]),
        .init(label: "Google Chrome", path: "Library/Caches/Google/Chrome", apps: ["Google Chrome"]),
        .init(label: "Microsoft Edge", path: "Library/Caches/Microsoft Edge", apps: ["Microsoft Edge"]),
        .init(label: "Brave", path: "Library/Caches/BraveSoftware/Brave-Browser", apps: ["Brave Browser"]),
        .init(label: "Firefox", path: "Library/Caches/Firefox", apps: ["Firefox"]),
        .init(label: "ChatGPT", path: "Library/Caches/Codex", apps: ["ChatGPT", "Codex"]),
    ]
}

/// Folders that tools leave in the temporary folders.
enum TempRule {
    static let prefixes = ["XcodeDistPipeline.", "flutter_tools."]

    /// A throwaway Chrome profile, made by a test that drives a browser. Recognised by what Chrome itself writes.
    static func isTestBrowser(_ path: String) -> Bool {
        ["Local State", "Last Version", "Default/Preferences"].allSatisfy { FileManager.default.fileExists(atPath: path + "/" + $0) }
    }
    /// How far below a temporary folder such a profile is looked for.
    static let depth = 6
}

public struct Candidate: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case packages, build, cache, app, temp, archive }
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
        case .app: policy.app
        case .temp: policy.temp
        case .archive: policy.archive
        }
        guard let limit else { return false }
        return now.timeIntervalSince(lastUsed) >= limit
    }
}

public enum Refusal: String, Codable, Error, Sendable {
    case outsideAllowed, link, protectedName, noMarker, noLockfile, tracked, notIgnored, gitUnknown
    case nestedRepository, precious, privateSource, unreadable, inUse, recent, cloud, missing, failed
}

public struct Environment: Sendable {
    public var home: String
    public var temp: String
    public var roots: [String]
    /// Temporary folders shared by all programs, where only test browsers are looked for.
    public var sharedTemp: [String] = []
    /// Whether old Xcode archives may go once a newer one of the same app exists. They do not come back.
    public var oldArchives = false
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
        var env = Environment(home: home, temp: canonical(NSTemporaryDirectory()) ?? NSTemporaryDirectory(),
                              roots: mergeRoots(usual + extraRoots))
        env.sharedTemp = ["/private/tmp"]
        return env
    }

    /// Keeps existing folders once, without ones nested in another.
    static func mergeRoots(_ paths: [String]) -> [String] {
        let found = Set(paths.compactMap(canonical)).sorted()
        return found.filter { p in !found.contains { $0 != p && p.hasPrefix($0 + "/") } }
    }
}
