import Foundation

@MainActor
final class SourceService: ObservableObject {
    @Published private(set) var apps: [AppEntry] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    @Published private(set) var lastUpdated: Date?

    // Precomputed shelves (the catalog has ~5k entries; avoid recomputing in views).
    @Published private(set) var games: [AppEntry] = []
    @Published private(set) var nonGames: [AppEntry] = []
    @Published private(set) var recent: [AppEntry] = []
    @Published private(set) var featured: [AppEntry] = []

    func load() async {
        loading = true
        defer { loading = false }
        // Main source is required; extra sources are best-effort and never block the store.
        async let main = Self.fetch(Config.sourceURL)
        async let extras = Self.fetchAll(Config.extraSources)
        do {
            let ours = try await main
            let more = await extras
            let list = await Task.detached(priority: .userInitiated) { Self.merge(ours, more) }.value
            apply(list)
            error = nil
            lastUpdated = Date()
        } catch {
            if apps.isEmpty { self.error = "تعذّر تحميل المصدر. تحقّق من الاتصال وأعد المحاولة." }
        }
    }

    private static func fetch(_ url: URL) async throws -> [AppEntry] {
        var req = URLRequest(url: url, timeoutInterval: 40)
        req.cachePolicy = .reloadRevalidatingCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(Source.self, from: data).apps.filter { !$0.name.isEmpty }
        }.value
    }

    private static func fetchAll(_ urls: [URL]) async -> [[AppEntry]] {
        await withTaskGroup(of: [AppEntry].self) { group in
            for u in urls { group.addTask { (try? await fetch(u)) ?? [] } }
            var out: [[AppEntry]] = []
            for await list in group { out.append(list) }
            return out
        }
    }

    /// Our entries win; an extra entry is skipped when its download link or
    /// bundle+version is already in the store.
    nonisolated static func merge(_ ours: [AppEntry], _ extras: [[AppEntry]]) -> [AppEntry] {
        var result = ours
        var urls = Set(ours.compactMap { $0.latest?.downloadURL })
        var keys = Set(ours.map { $0.bundleIdentifier.lowercased() + "|" + ($0.latest?.version ?? "") })
        for list in extras {
            for a in list {
                let url = a.latest?.downloadURL ?? ""
                let key = a.bundleIdentifier.lowercased() + "|" + (a.latest?.version ?? "")
                guard !url.isEmpty, !urls.contains(url), !keys.contains(key) else { continue }
                urls.insert(url); keys.insert(key)
                result.append(a)
            }
        }
        return result
    }

    private func apply(_ list: [AppEntry]) {
        apps = list
        games = list.filter(\.isGame)
        nonGames = list.filter { !$0.isGame }
        recent = list.sorted { $0.dateValue > $1.dateValue }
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
