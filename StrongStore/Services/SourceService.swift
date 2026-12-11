import Foundation

@MainActor
final class SourceService: ObservableObject {
    @Published private(set) var apps: [AppEntry] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    @Published private(set) var lastUpdated: Date?

    // Precomputed shelves (avoid recomputing in views).
    @Published private(set) var games: [AppEntry] = []
    @Published private(set) var nonGames: [AppEntry] = []
    @Published private(set) var recent: [AppEntry] = []
    @Published private(set) var featured: [AppEntry] = []

    func load() async {
        loading = true
        defer { loading = false }
        // Main source is required; extra sources are best-effort and never block the store.
        async let main = Self.fetch(Config.sourceURL, timeout: 30)
        async let extras = Self.fetchAll(Config.extraSources)
        do {
            let ours = try await main
            let more = await extras
            let list = await Task.detached(priority: .userInitiated) {
                Self.merge(ours, more)
            }.value
            apply(list)
            error = nil
            lastUpdated = Date()
        } catch {
            if apps.isEmpty { self.error = "تعذّر تحميل المصدر. تحقّق من الاتصال وأعد المحاولة." }
        }
    }

    private static func fetch(_ url: URL, timeout: TimeInterval = 15) async throws -> [AppEntry] {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.cachePolicy = .reloadRevalidatingCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(Source.self, from: data).apps.filter { !$0.name.isEmpty }
        }.value
    }

    private static func fetchAll(_ urls: [URL]) async -> [[AppEntry]] {
        await withTaskGroup(of: [AppEntry].self) { group in
            for u in urls { group.addTask { (try? await fetch(u, timeout: 15)) ?? [] } }
            var out: [[AppEntry]] = []
            for await list in group { out.append(list) }
            return out
        }
    }

    /// Our entries are all kept as-is (variants may share a bundle ID). Extra
    /// entries are skipped when their link or bundle ID is already in our store;
    /// among extras, the newest per bundle ID wins. Final list is newest-first.
    nonisolated static func merge(_ ours: [AppEntry], _ extras: [[AppEntry]]) -> [AppEntry] {
        func dedupeKey(for a: AppEntry) -> String {
            let b = a.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !b.isEmpty { return "b:" + b }
            return "n:" + a.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        func isNewer(_ candidate: AppEntry, than current: AppEntry) -> Bool {
            let d1 = candidate.dateValue
            let d2 = current.dateValue
            if d1 != d2 { return d1 > d2 }
            let v1 = candidate.latest?.version ?? candidate.version ?? ""
            let v2 = current.latest?.version ?? current.version ?? ""
            return compareVersion(v1, v2) > 0
        }

        let ownKeys = Set(ours.map(dedupeKey))
        var seenURLs = Set(ours.compactMap { $0.latest?.downloadURL })
        var bestExtra: [String: AppEntry] = [:]
        for list in extras {
            for a in list {
                guard let dl = a.latest?.downloadURL, !dl.isEmpty, !seenURLs.contains(dl) else { continue }
                let key = dedupeKey(for: a)
                guard !ownKeys.contains(key) else { continue }
                seenURLs.insert(dl)
                if let existing = bestExtra[key], !isNewer(a, than: existing) { continue }
                bestExtra[key] = a
            }
        }

        return (ours + bestExtra.values).sorted {
            if $0.dateValue != $1.dateValue { return $0.dateValue > $1.dateValue }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    nonisolated private static func compareVersion(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb ? 1 : -1 }
        }
        return 0
    }

    private func apply(_ list: [AppEntry]) {
        apps = list
        games = list.filter(\.isGame)
        nonGames = list.filter { !$0.isGame }
        recent = list
        let hero = list.filter { ($0.featured == true || $0.popular == true) && !$0.screenshots.isEmpty }
        featured = hero.isEmpty ? Array(list.filter { !$0.screenshots.isEmpty }.prefix(8)) : hero
    }

    func games(_ genre: GameGenre) -> [AppEntry] { games.filter { $0.subCategory == genre.rawValue } }
    func apps(_ shelf: Shelf) -> [AppEntry] { nonGames.filter { $0.shelf == shelf } }
    func popular(games: Bool) -> [AppEntry] {
        let base = games ? self.games : nonGames
        let p = base.filter { $0.popular == true || $0.featured == true }
        return p.count >= 3 ? p : Array(base.filter { !$0.screenshots.isEmpty }.prefix(9))
    }
    func search(_ q: String) -> [AppEntry] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(t) || $0.bundleIdentifier.localizedCaseInsensitiveContains(t)
                || ($0.subtitle?.localizedCaseInsensitiveContains(t) ?? false)
        }
    }
}
