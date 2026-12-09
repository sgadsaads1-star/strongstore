import SwiftUI

// MARK: - اليوم

struct TodayView: View {
    @EnvironmentObject private var source: SourceService

    private var dateLine: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateFormat = "EEEE d MMMM"
        return f.string(from: Date())
    }

    var body: some View {
        NavigationView {
            StoreScroll {
                StoreHeader(title: "اليوم", caption: dateLine).padding(.horizontal, 16)
                if source.apps.isEmpty { LoadingOrError() } else {
                    HeroCarousel(apps: Array(source.today.prefix(8)), label: "تطبيق اليوم",
                                 headline: { _ in "نسختك المفضّلة، بمميزات أكثر." })
                    ShelfCard(title: "أحدث التحديثات", caption: "أضيفت مؤخراً",
                              apps: Array(source.recent.prefix(4)), all: source.recent, allTitle: "أحدث التحديثات")
                    if let pick = source.today.dropFirst(8).first ?? source.today.last {
                        NavigationLink { AppDetailView(app: pick) } label: {
                            HeroCard(app: pick, label: "اختيارنا", headline: "تواصل بخصوصية وتحكم أكثر.")
                        }.buttonStyle(.plain).padding(.horizontal, 16)
                    }
                    ShelfCard(title: "تطبيقات نحبها", caption: "نسخ بلس من فريق StrongStore",
                              apps: Array(source.popular(games: false).prefix(4)), all: source.popular(games: false), allTitle: "تطبيقات نحبها")
                    ShelfCard(title: "ألعاب مميزة", caption: "اختيار المتجر",
                              apps: Array(source.popular(games: true).prefix(4)), all: source.popular(games: true), allTitle: "ألعاب مميزة")
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - الألعاب

struct GamesView: View {
    @EnvironmentObject private var source: SourceService
    @State private var genre: GameGenre?

    private var list: [AppEntry] { genre.map { source.games($0) } ?? source.games }

    var body: some View {
        NavigationView {
            StoreScroll {
                StoreHeader(title: "الألعاب", caption: "ألعاب بمميزات إضافية").padding(.horizontal, 16)
                ChipsRow(items: GameGenre.allCases.filter { !source.games($0).isEmpty }.map { ($0.title, $0.symbol, $0 == genre) }) { i in
                    let g = GameGenre.allCases.filter { !source.games($0).isEmpty }[i]
                    genre = genre == g ? nil : g
                }
                if source.apps.isEmpty { LoadingOrError() } else {
                    let heroes = list.filter { !$0.screenshots.isEmpty }
                    if !heroes.isEmpty {
                        HeroCarousel(apps: Array(heroes.prefix(8)), label: genre == nil ? "جديد بالمتجر" : genre!.title,
                                     headline: { $0.tagline.isEmpty ? "العب بمميزات أكثر." : $0.name })
                    }
                    ShelfCard(title: "الأحدث", caption: "أضيفت مؤخراً",
                              apps: Array(list.sorted { $0.dateValue > $1.dateValue }.prefix(3)),
                              all: list.sorted { $0.dateValue > $1.dateValue }, allTitle: "الأحدث")
                    if genre == nil {
                        ShelfCard(title: "ألعاب مميزة", caption: "اختيار المتجر",
                                  apps: Array(source.popular(games: true).prefix(3)), all: source.popular(games: true), allTitle: "ألعاب مميزة")
                    }
                    ShelfCard(title: genre?.title ?? "كل الألعاب", caption: "\(list.count) لعبة",
                              apps: Array(list.prefix(6)), all: list, allTitle: genre?.title ?? "كل الألعاب", trailing: "عرض الكل")
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - التطبيقات

struct AppsView: View {
    @EnvironmentObject private var source: SourceService
    @State private var shelf: Shelf?

    private let shelves: [Shelf] = [.social, .entertainment, .design, .tools, .education, .other]
    private var list: [AppEntry] { shelf.map { source.apps($0) } ?? source.nonGames }

    var body: some View {
        NavigationView {
            StoreScroll {
                StoreHeader(title: "التطبيقات", caption: "نسخ بلس لتطبيقاتك").padding(.horizontal, 16)
                ChipsRow(items: shelves.map { ($0.title, $0.symbol, $0 == shelf) }) { i in
                    shelf = shelf == shelves[i] ? nil : shelves[i]
                }
                if source.apps.isEmpty { LoadingOrError() } else {
                    let heroes = list.filter { !$0.screenshots.isEmpty }
                    if !heroes.isEmpty {
                        HeroCarousel(apps: Array(heroes.prefix(8)), label: "مختار لك", headline: { $0.name })
                    }
                    ShelfCard(title: "الأحدث", caption: "أضيفت مؤخراً",
                              apps: Array(list.sorted { $0.dateValue > $1.dateValue }.prefix(3)),
                              all: list.sorted { $0.dateValue > $1.dateValue }, allTitle: "الأحدث")
                    if shelf == nil {
                        ShelfCard(title: "الأكثر طلبًا", caption: "اختيار المتجر",
                                  apps: Array(source.popular(games: false).prefix(3)), all: source.popular(games: false), allTitle: "الأكثر طلبًا")
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "الأقسام")
                            RowsCard {
                                ForEach(shelves) { s in
                                    NavigationLink { AllAppsView(title: s.title, apps: source.apps(s)) } label: {
                                        HStack {
                                            Image(systemName: s.symbol).foregroundColor(.white)
                                                .frame(width: 30, height: 30)
                                                .background(RoundedRectangle(cornerRadius: 8).fill(color(s)))
                                            Text(s.title).font(.body.weight(.semibold))
                                            Spacer()
                                            Text("\(source.apps(s).count)").foregroundColor(Theme.secondary)
                                            Image(systemName: "chevron.left").font(.caption).foregroundColor(Theme.secondary)
                                        }
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.padding(.horizontal, 16)
                    } else {
                        ShelfCard(title: shelf!.title, caption: "\(list.count) تطبيق",
                                  apps: Array(list.prefix(6)), all: list, allTitle: shelf!.title, trailing: "عرض الكل")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func color(_ s: Shelf) -> Color {
        switch s {
        case .social: return .green
        case .entertainment: return .purple
        case .design: return .orange
        case .tools: return .yellow
        case .education: return .blue
        default: return .cyan
        }
    }
}

// MARK: - Shared pieces

struct StoreScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @EnvironmentObject private var source: SourceService

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) { content }
                .padding(.top, 8).padding(.bottom, 120)
        }
        .refreshable { await source.load() }
        .background(Theme.bg.ignoresSafeArea())
        .navigationBarHidden(true)
    }
}

struct ChipsRow: View {
    let items: [(String, String, Bool)]
    let tap: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items.indices, id: \.self) { i in
                    Chip(title: items[i].0, symbol: items[i].1, selected: items[i].2) { tap(i) }
                }
            }.padding(.horizontal, 16)
        }
    }
}

struct ShelfCard: View {
    let title: String
    let caption: String
    let apps: [AppEntry]
    let all: [AppEntry]
    let allTitle: String
    var trailing: String? = "عرض الكل"

    var body: some View {
        if !apps.isEmpty {
            RowsCard {
                NavigationLink { AllAppsView(title: allTitle, apps: all) } label: {
                    SectionHeader(title: title, caption: caption, chevron: true)
                }.buttonStyle(.plain)
                ForEach(apps) { AppLinkRow(app: $0) }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct AllAppsView: View {
    let title: String
    let apps: [AppEntry]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                ForEach(apps) { AppLinkRow(app: $0) }
            }
            .padding(16).padding(.bottom, 100)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LoadingOrError: View {
    @EnvironmentObject private var source: SourceService
    var body: some View {
        VStack(spacing: 12) {
            if let e = source.error {
                Text(e).multilineTextAlignment(.center).foregroundColor(Theme.secondary)
                Button("إعادة المحاولة") { Task { await source.load() } }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 80)
    }
}
