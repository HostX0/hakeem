import Foundation

/// Xcode archives (.xcarchive). The newest of every app stays, and so does the newest one that was sent out,
/// because its symbols are needed to read crash reports. Older ones may go.
enum Archives {
    struct Archive { var path: String; var app: String; var date: Date; var sent: Bool }

    static func read(_ path: String) -> Archive? {
        struct Info: Decodable {
            struct App: Decodable { var CFBundleIdentifier: String? }
            struct Sent: Decodable {}
            var ApplicationProperties: App?, CreationDate: Date?, Distributions: [Sent]?
        }
        guard let data = FileManager.default.contents(atPath: path + "/Info.plist"),
              let info = try? PropertyListDecoder().decode(Info.self, from: data),
              let app = info.ApplicationProperties?.CFBundleIdentifier, !app.isEmpty, let date = info.CreationDate else { return nil }
        return Archive(path: path, app: app, date: date, sent: !(info.Distributions ?? []).isEmpty)
    }

    static func places(_ env: Environment) -> [String] {
        Environment.mergeRoots(env.roots + [env.home + "/Library/Developer/Xcode/Archives"])
    }

    /// Each old archive with, as its owner, the newer one that makes it unnecessary.
    static func old(_ env: Environment) -> [Candidate] {
        var found: [Archive] = []
        Walker<Void>(places(env).map { .init(path: $0, modified: 0, tag: ()) }).run { f, _, children in
            children.compactMap { c in
                let path = f.path + "/" + c.name
                if c.name.hasSuffix(".xcarchive") { read(path).map { found.append($0) }; return nil }
                return BuildRule.neverEnter.contains(c.name) || c.name == ".git" ? nil : .init(path: path, modified: 0, tag: ())
            }
        }
        return Dictionary(grouping: found, by: \.app).values.flatMap { group -> [Candidate] in
            let sorted = group.sorted { ($0.date, $0.path) > ($1.date, $1.path) }
            let newest = sorted[0], sent = sorted.first(where: \.sent)
            return sorted.dropFirst().filter { $0.path != sent?.path }.map {
                Candidate(path: $0.path, kind: .archive, label: ($0.path as NSString).lastPathComponent, bytes: 0, lastUsed: $0.date, owner: newest.path, root: nil)
            }
        }
    }

    static func refusal(_ c: Candidate, _ env: Environment) -> Refusal? {
        guard env.oldArchives, c.path.hasSuffix(".xcarchive"),
              let place = places(env).first(where: { c.path.hasPrefix($0 + "/") }) else { return .outsideAllowed }
        // A folder named "archives" is where archives belong; the other protected names still count.
        let folders = c.path.dropFirst(place.count + 1).split(separator: "/").dropLast().map { $0.lowercased().replacingOccurrences(of: "archive", with: "") }
        if folders.contains(where: Safety.isProtected) { return .protectedName }
        guard let mine = read(c.path) else { return .unreadable }
        guard c.owner != c.path, Safety.isRealFolder(c.owner), let newer = read(c.owner), newer.app == mine.app, newer.date >= mine.date else { return .missing }
        return Safety.gitRefusal(c.path, root: place)
    }
}
