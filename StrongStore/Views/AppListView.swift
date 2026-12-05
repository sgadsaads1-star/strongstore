import SwiftUI

struct AppListView: View {
    @EnvironmentObject private var source: SourceService
    @EnvironmentObject private var updates: UpdateChecker
    @State private var query = ""

    private var filtered: [AppEntry] {
        guard !query.isEmpty else { return source.apps }
        return source.apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationView {
            Group {
                if source.loading && source.apps.isEmpty {
                    ProgressView("جاري تحميل السورس…")
                } else if let error = source.error, source.apps.isEmpty {
                    VStack(spacing: 12) {
                        Text(error).multilineTextAlignment(.center)
                        Button("إعادة المحاولة") { Task { await source.load() } }
                    }.padding()
                } else {
                    List(filtered) { app in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.name).font(.headline)
                            if let v = app.latest?.version, !v.isEmpty {
                                Text(v).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    .searchable(text: $query, prompt: "ابحث عن تطبيق")
                    .refreshable { await source.load() }
                }
            }
            .navigationTitle("StrongStore")
            .safeAreaInset(edge: .top) {
                if let u = updates.available {
                    Text("تحديث متوفر: \(u.version)")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background(Color.cyan.opacity(0.25))
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
