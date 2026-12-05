import SwiftUI

/// App page: header art, icon, name, StrongStore · @yk5y5, احصل, info row, المعاينة, description.
struct AppDetailView: View {
    let app: AppEntry
    @EnvironmentObject private var nav: StoreNavigation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                infoRow
                if !app.screenshots.isEmpty {
                    Text("المعاينة").font(.system(size: 22, weight: .bold)).padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(app.screenshots, id: \.self) { url in
                                RemoteImage(url: url)
                                    .frame(width: 200, height: 360)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                        }.padding(.horizontal, 16)
                    }
                }
                if let d = app.localizedDescription, !d.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("الوصف").font(.system(size: 22, weight: .bold))
                        Text(d).font(.body).foregroundColor(.white.opacity(0.85))
                    }.padding(.horizontal, 16)
                }
                if let versions = app.versions, versions.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("إصدارات أخرى").font(.system(size: 22, weight: .bold))
                        ForEach(versions.dropFirst().prefix(5), id: \.self) { v in
                            HStack {
                                Text(v.version).font(.subheadline.weight(.semibold))
                                if let s = v.size { Text(fileSize(s)).font(.caption).foregroundColor(Theme.secondary) }
                                Spacer()
                                GetPill { nav.getTarget = app.with(version: v) }
                            }
                        }
                    }.padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 120)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        ZStack(alignment: .bottom) {
            RemoteImage(url: app.screenshots.first ?? app.iconURL.flatMap(URL.init(string:)))
                .frame(height: 330).frame(maxWidth: .infinity).clipped()
                .blur(radius: app.screenshots.isEmpty ? 30 : 0)
                .allowsHitTesting(false)
            LinearGradient(colors: [.clear, Theme.bg], startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)
            HStack(alignment: .bottom, spacing: 14) {
                AppIcon(url: app.iconURL, size: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Text(app.name).font(.system(size: 22, weight: .bold)).lineLimit(2)
                    Text("StrongStore · \(Config.developerHandle)").font(.caption).foregroundColor(Theme.accent)
                    HStack {
                        GetPill(filled: true) { nav.get(app) }
                        Spacer()
                        Button { share() } label: {
                            Image(systemName: "square.and.arrow.up").foregroundColor(Theme.accent)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var infoRow: some View {
        HStack {
            info("الإصدار", "v" + (app.latest?.version ?? app.version ?? "—"))
            divider
            info("القسم", app.isGame ? (GameGenre(rawValue: app.subCategory ?? "")?.title ?? "ألعاب") : app.shelf.title)
            divider
            info("iOS", (app.latest?.minOSVersion ?? app.minOSVersion).map { "+\($0)" } ?? "—")
            divider
            info("الحجم", app.latest?.size.map(fileSize) ?? "—")
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
    }

    private func share() {
        let text = "\(app.name) — StrongStore\n\(Config.websiteURL)"
        let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let p = top?.presentedViewController { top = p }
        vc.popoverPresentationController?.sourceView = top?.view
        top?.present(vc, animated: true)
    }

    private var divider: some View { Rectangle().fill(Theme.separator).frame(width: 1, height: 30) }

    private func info(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2).foregroundColor(Theme.secondary)
            Text(value).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity)
    }
}

func fileSize(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

extension AppEntry {
    /// Same app pinned to an older version (for "إصدارات أخرى").
    func with(version v: AppVersion) -> AppEntry {
        var copy = self
        copy.pinned = v
        return copy
    }
}
