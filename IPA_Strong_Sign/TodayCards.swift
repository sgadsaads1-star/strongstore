import SwiftUI

// بطاقات صفحة «اليوم» بأسلوب App Store: بطاقة قائمة بأيقونات كبيرة، بطاقة مقال بصف أيقونات،
// وشريط «أهم فعاليات اليوم». كلها تفتح صفحة التطبيق أو القائمة، والتنزيل من نفس GetButton.

// MARK: - بطاقة «القوائم» (شبكة أيقونات كبيرة مائلة فوق خلفية من ألوانها)

struct CollectionCard: View {
    let title: String
    var kicker = "القوائم"
    let apps: [CatalogApp]

    var body: some View {
        let icons = Array(apps.filter { $0.iconURL != nil }.prefix(12))
        if icons.count >= 6 {
            NavigationLink { AppListView(title: title, apps: apps) } label: {
                ZStack(alignment: .bottomLeading) {
                    BlurredIcon(url: icons[0].iconURL)
                    LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.25), .black.opacity(0.72)],
                                   startPoint: .top, endPoint: .bottom)
                    grid(icons)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(kicker).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                        Text(title).font(Theme.display(27, .heavy)).foregroundStyle(.white)
                            .multilineTextAlignment(.leading).lineLimit(3)
                    }
                    .padding(22)
                }
                .frame(height: 430)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 22, y: 12)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
    }

    /// 3 صفوف أيقونات، كل صف مزاح شوية عن اللي قبله، وتطلع من أطراف البطاقة
    private func grid(_ icons: [CatalogApp]) -> some View {
        let rows = stride(from: 0, to: icons.count, by: 4).map { Array(icons[$0..<min($0 + 4, icons.count)]) }
        return VStack(spacing: 14) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 14) {
                    ForEach(rows[r]) { a in
                        AppIcon(url: a.iconURL, size: 84)
                            .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
                    }
                }
                .offset(x: r % 2 == 0 ? -30 : 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 26)
        .allowsHitTesting(false)
    }
}

// MARK: - بطاقة مقال بصف أيقونات تحت (مثل «عام تصدّر الذكاء الاصطناعي»)

struct IconStripCard: View {
    let kicker: String
    let title: String
    let apps: [CatalogApp]
    var tint: Color = Theme.blue

    var body: some View {
        let shown = Array(apps.filter { $0.iconURL != nil }.prefix(5))
        if shown.count >= 3, let lead = shown.first {
            NavigationLink { AppListView(title: title, apps: apps) } label: {
                VStack(spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        MotionMedia(app: lead)
                        LinearGradient(colors: [.clear, tint.opacity(0.55), tint], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(kicker).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                            Text(title).font(Theme.display(27, .heavy)).foregroundStyle(.white)
                                .multilineTextAlignment(.leading).lineLimit(2)
                        }
                        .padding(.horizontal, 22).padding(.bottom, 14)
                    }
                    .frame(height: 320)
                    HStack(spacing: 0) {
                        ForEach(shown) { a in
                            AppIcon(url: a.iconURL, size: 54).frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity)
                    .background(tint)
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 22, y: 12)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
    }
}

// MARK: - «أهم فعاليات اليوم»

struct EventsShelf: View {
    let apps: [CatalogApp]
    private let lines: [(String, String)] = [
        ("حدث خاص لفترة محدودة", "مميزات مفتوحة بالكامل"),
        ("متوفر الآن", "آخر تحديث صار بالمتجر"),
        ("نسخة بلس", "كل شي مفتوح من أول تشغيل"),
        ("اختيار الأسبوع", "جرّبها قبل الكل"),
    ]

    var body: some View {
        let shown = Array(apps.prefix(6))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "أهم فعاليات اليوم", subtitle: "دليلك للاستمتاع باللعب والمشاهدة.")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, a in
                            EventCard(app: a, badge: i == 0 ? "متوفر الآن" : "جديد",
                                      kicker: lines[i % lines.count].0, caption: lines[i % lines.count].1)
                                .frame(width: Shelf.pageWidth)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                    .modifier(PagingTargets())
                }
                .modifier(PagingBehavior())
            }
        }
    }
}

struct EventCard: View {
    let app: CatalogApp
    let badge: String
    let kicker: String
    let caption: String

    var body: some View {
        NavigationLink(value: app) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .bottomLeading) {
                        MotionMedia(app: app)
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(kicker).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                            Text(app.name).font(Theme.display(22, .heavy)).foregroundStyle(.white).lineLimit(2)
                            Text(caption).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                        }
                        .padding(16)
                    }
                    Text(badge).font(.system(size: 11.5, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(12)
                }
                .frame(height: 300)
                .clipped()
                HStack(spacing: 10) {
                    AppIcon(url: app.iconURL, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(app.subtitle).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    GetButton(app: app)
                }
                .padding(12)
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 8)
        }
        .buttonStyle(.plain)
    }
}
