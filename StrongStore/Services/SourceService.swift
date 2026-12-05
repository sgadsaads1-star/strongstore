import Foundation

@MainActor
final class SourceService: ObservableObject {
    @Published private(set) var apps: [AppEntry] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = false

    func load() async {
        loading = true
        defer { loading = false }
        do {
            var req = URLRequest(url: Config.sourceURL)
            req.cachePolicy = .reloadRevalidatingCacheData
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let source = try JSONDecoder().decode(Source.self, from: data)
            apps = source.apps
            error = nil
        } catch {
            self.error = "تعذّر تحميل السورس، تأكد من الاتصال وحاول مرة ثانية."
        }
    }
}
