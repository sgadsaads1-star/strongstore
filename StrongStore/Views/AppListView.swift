import SwiftUI

struct AppListView: View {
    @EnvironmentObject private var source: SourceService
    @EnvironmentObject private var updates: UpdateChecker
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var installer: InstallCoordinator
    @State private var query = ""
    @State private var selected: AppEntry?

    private var filtered: [AppEntry] {
        guard !query.isEmpty else { return source.apps }
        return source.apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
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
                        Button { selected = app } label: { AppRow(app: app) }
                            .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                    .searchable(text: $query, prompt: "ابحث عن تطبيق")
                    .refreshable { await source.load() }
                }
            }
            .navigationTitle("StrongStore")
            .safeAreaInset(edge: .top) { updateBanner }
            .sheet(item: $selected) { AppDetailView(app: $0) }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder private var updateBanner: some View {
        if let u = updates.available {
            Button {
                guard let url = URL(string: u.url) else { return }
                Task { await installer.install(title: "تحديث StrongStore \(u.version)", url: url,
                                               sha256: u.sha256, size: u.size, certificates: certificates) }
            } label: {
                HStack {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("تحديث متوفر \(u.version) — اضغط للتثبيت").font(.subheadline.bold())
                }
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(Color.cyan.opacity(0.25))
            }
            .disabled(installer.isBusy)
        }
    }
}

struct AppRow: View {
    let app: AppEntry

    var body: some View {
        HStack(spacing: 12) {
            AppIcon(url: app.iconURL)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    if let v = app.latest?.version, !v.isEmpty { Text(v) }
                    if let s = app.latest?.size { Text(ByteCountFormatter.string(fromByteCount: Int64(s), countStyle: .file)) }
                }
                .font(.caption).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct AppIcon: View {
    let url: String?
    var size: CGFloat = 52

    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            Color.gray.opacity(0.2)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}
