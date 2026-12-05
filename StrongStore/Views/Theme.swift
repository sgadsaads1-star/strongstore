import SwiftUI

/// Colours taken from the old StrongStore screens.
enum Theme {
    static let bg = Color(red: 0.067, green: 0.075, blue: 0.098)        // #111319
    static let card = Color(red: 0.106, green: 0.118, blue: 0.149)      // #1B1E26
    static let cardHigh = Color(red: 0.145, green: 0.157, blue: 0.192)  // #252831
    static let accent = Color(red: 0.165, green: 0.659, blue: 0.902)    // #2AA8E6
    static let pill = Color(red: 0.180, green: 0.192, blue: 0.227)      // #2E313A
    static let secondary = Color.white.opacity(0.55)
    static let separator = Color.white.opacity(0.07)
    static let radius: CGFloat = 18
}

// MARK: - Buttons

/// Grey "احصل" pill used in lists.
struct GetPill: View {
    var title = "احصل"
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(filled ? .white : Theme.accent)
                .padding(.horizontal, filled ? 26 : 20)
                .padding(.vertical, 6)
                .background(Capsule().fill(filled ? Theme.accent : Theme.pill))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Icons & images

struct AppIcon: View {
    let url: String?
    var size: CGFloat = 52

    var body: some View {
        RemoteImage(url: url.flatMap(URL.init(string:)))
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 0.5))
    }
}

struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            switch phase {
            case .success(let img): img.resizable().aspectRatio(contentMode: contentMode)
            default: Theme.cardHigh
            }
        }
    }
}

// MARK: - Sections

struct SectionHeader: View {
    let title: String
    var caption: String? = nil
    var trailing: String? = nil
    var action: (() -> Void)? = nil
    var chevron = false

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                if let caption { Text(caption).font(.caption).foregroundColor(Theme.secondary) }
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 22, weight: .bold))
                    if chevron { Image(systemName: "chevron.left").font(.system(size: 16, weight: .bold)).foregroundColor(Theme.secondary) }
                }
            }
            Spacer()
            if let trailing, let action {
                Button(trailing, action: action).font(.subheadline).foregroundColor(Theme.accent)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Icon · name · tagline · احصل
struct AppRow: View {
    let app: AppEntry
    var iconSize: CGFloat = 58
    @EnvironmentObject private var nav: StoreNavigation

    var body: some View {
        HStack(spacing: 12) {
            AppIcon(url: app.iconURL, size: iconSize)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text(app.tagline).font(.caption).foregroundColor(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            GetPill { nav.get(app) }
        }
        .contentShape(Rectangle())
    }
}

/// Row that pushes the app page.
struct AppLinkRow: View {
    let app: AppEntry
    var iconSize: CGFloat = 58
    var body: some View {
        NavigationLink { AppDetailView(app: app) } label: { AppRow(app: app, iconSize: iconSize) }
            .buttonStyle(.plain)
    }
}

struct Chip: View {
    let title: String
    let symbol: String
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold))
                Image(systemName: symbol).font(.caption).foregroundColor(Theme.accent)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(selected ? Theme.accent.opacity(0.25) : Theme.card))
        }
        .buttonStyle(.plain)
    }
}

/// Big hero card: screenshot, label, headline, and an app bar with احصل.
struct HeroCard: View {
    let app: AppEntry
    let label: String
    let headline: String
    @EnvironmentObject private var nav: StoreNavigation

    var body: some View {
        ZStack(alignment: .bottom) {
            RemoteImage(url: app.screenshots.first ?? app.iconURL.flatMap(URL.init(string:)))
                .frame(maxWidth: .infinity)
                .frame(height: 330)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(label).font(.caption.weight(.semibold)).foregroundColor(Theme.secondary)
                    Text(headline).font(.system(size: 26, weight: .heavy)).lineLimit(2)
                    Text(app.tagline).font(.caption).foregroundColor(Theme.secondary).lineLimit(2)
                }
                HStack(spacing: 10) {
                    AppIcon(url: app.iconURL, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(app.tagline).font(.caption2).foregroundColor(Theme.secondary).lineLimit(1)
                    }
                    Spacer()
                    GetPill { nav.get(app) }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14).fill(.ultraThinMaterial))
            }
            .padding(14)
        }
        .frame(height: 400)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

/// Paged carousel of hero cards that push the app page.
struct HeroCarousel: View {
    let apps: [AppEntry]
    let label: String
    var headline: (AppEntry) -> String = { _ in "نسختك بمميزات أكثر." }

    var body: some View {
        TabView {
            ForEach(apps) { app in
                NavigationLink { AppDetailView(app: app) } label: {
                    HeroCard(app: app, label: label, headline: headline(app))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: 400)
    }
}

/// Grouped card of rows with thin separators.
struct RowsCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.card))
    }
}

/// Header used by Today / Games / Apps: caption, big title, $ and bell.
struct StoreHeader: View {
    let title: String
    let caption: String
    @EnvironmentObject private var nav: StoreNavigation

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption).font(.caption).foregroundColor(Theme.secondary)
                Text(title).font(.system(size: 32, weight: .heavy))
            }
            Spacer()
            HStack(spacing: 14) {
                Button { nav.showSettings = true } label: { Image(systemName: "bell.fill") }
                Button { nav.openTelegram() } label: { Image(systemName: "dollarsign") }
            }
            .font(.system(size: 18, weight: .semibold))
            .foregroundColor(.white)
        }
    }
}
