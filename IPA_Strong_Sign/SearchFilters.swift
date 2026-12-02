import SwiftUI

/// تخصيص البحث: فلاتر جاهزة (تواصل، ترفيه، إسلامية، معدلة، ذكاء اصطناعي...).
/// أغلب السورس تصنيفه "other"، فالفلتر يعتمد على التصنيف + كلمات من الاسم والمعرّف.
enum SearchFilter: String, CaseIterable, Identifiable {
    case all, social, media, design, islamic, modded, ai, gps, emulators, jailbreak, tools, games

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "الكل"
        case .social: return "تطبيقات التواصل"
        case .media: return "تطبيقات الترفيه"
        case .design: return "تطبيقات التصميم والتصوير"
        case .islamic: return "التطبيقات الإسلامية"
        case .modded: return "التطبيقات المعدلة (بلس)"
        case .ai: return "تطبيقات الذكاء الاصطناعي"
        case .gps: return "تطبيقات GPS والخرائط"
        case .emulators: return "المحاكيات"
        case .jailbreak: return "الجلبريك وأدوات التوقيع"
        case .tools: return "الأدوات"
        case .games: return "الألعاب"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .social: return "bubble.left.and.bubble.right"
        case .media: return "play.rectangle"
        case .design: return "paintbrush"
        case .islamic: return "moon.stars"
        case .modded: return "plus.app"
        case .ai: return "sparkles"
        case .gps: return "location"
        case .emulators: return "arcade.stick"
        case .jailbreak: return "lock.open"
        case .tools: return "wrench.and.screwdriver"
        case .games: return "gamecontroller"
        }
    }

    /// كلمات تنطابق كجزء من النص (طويلة كفاية حتى ما تطلع نتائج غلط)
    private var contains: [String] {
        switch self {
        case .all, .tools, .games: return []
        case .social: return ["instagram", "burbn", "whatsapp", "telegram", "snapchat", "tiktok", "musically", "twitter",
                              "facebook", "messenger", "discord", "threads", "reddit", "bereal", "signal", "viber", "wechat",
                              "pinterest", "tumblr", "linkedin", "imo.", "ugc.aweme", "انستا", "واتس", "تلكرام", "تيليجرام", "سناب", "تيك توك"]
        case .media: return ["youtube", "netflix", "spotify", "soundcloud", "deezer", "anghami", "shahid", "cinemana", "disney",
                             "hbo", "primevideo", "anime", "movie", "film", "iptv", "twitch", "podcast", "player",
                             "يوتيوب", "سينمانا", "شاهد", "افلام", "مسلسلات", "انمي", "موسيقى"]
        case .design: return ["photo", "editor", "capcut", "picsart", "lightroom", "vsco", "canva", "procreate", "snapseed",
                              "facetune", "inshot", "alight", "prequel", "remini", "airbrush", "meitu", "camera", "design",
                              "sketch", "filter", "kinemaster", "videoleap", "splice", "تصميم", "تصوير", "كاب كات"]
        case .islamic: return ["quran", "muslim", "athan", "adhan", "prayer", "salat", "islam", "hadith", "azkar", "tarteel",
                               "qibla", "قران", "صلاه", "اذان", "اذكار", "مسلم", "حديث", "دعاء", "قبله", "اسلام", "ختمه"]
        case .modded: return ["++", "plus", "gold", "premium", "unlocked", "hack", "tweak", "vip", "بلس", "مهكر", "معدل", "ذهبي", "مدفوع"]
        case .ai: return ["chatgpt", "openai", "gemini", "perplexity", "deepseek", "copilot", "midjourney", "ذكاء"]
        case .gps: return ["gps", "waze", "location", "spoof", "maps", "joystick", "pokemon go", "pokemongo", "خرائط"]
        case .emulators: return ["emulator", "ppsspp", "provenance", "retroarch", "dolphin", "melonds", "pojav", "citra",
                                 "flycast", "gamma", "محاكي"]
        case .jailbreak: return ["jailbreak", "trollstore", "trollinstaller", "dopamine", "palera1n", "unc0ver", "taurine",
                                 "odyssey", "chimera", "checkra1n", "sileo", "filza",
                                 "scarlet", "sidestore", "altstore", "misaka", "cowabunga", "nugget", "جلبريك", "توقيع"]
        }
    }

    /// كلمات قصيرة لازم تكون كلمة كاملة ("ai" مو جزء من "mail")
    private var words: [String] {
        switch self {
        case .ai: return ["ai", "gpt", "claude", "grok", "llm"]
        case .modded: return ["pro", "mod", "+"]
        case .emulators: return ["emu", "delta", "utm", "nds", "gba", "psp"]
        case .gps: return ["map"]
        case .media: return ["music", "musi"]
        case .jailbreak: return ["feather", "ksign", "esign", "gbox"]
        default: return []
        }
    }

    private var category: AppCategory? {
        switch self {
        case .social: return .social
        case .media: return .media
        case .tools: return .tools
        case .games: return .games
        default: return nil
        }
    }

    func matches(_ a: CatalogApp) -> Bool {
        if self == .all { return true }
        if let c = category, a.category == c { return true }
        let key = a.searchKey   // الاسم + المطوّر + المعرّف، مطبّع
        if contains.contains(where: { key.contains($0) }) { return true }
        if words.isEmpty { return false }
        let tokens = Set(key.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "+" }).map(String.init))
        return words.contains(where: { tokens.contains($0) })
    }

    static func apply(_ f: SearchFilter, to apps: [CatalogApp]) -> [CatalogApp] {
        f == .all ? apps : apps.filter(f.matches)
    }
}

/// زر تخصيص البحث: قائمة الفلاتر (مثل قائمة الأقسام)
struct SearchFilterMenu: View {
    @Binding var selection: SearchFilter

    var body: some View {
        Menu {
            Picker("تخصيص البحث", selection: $selection) {
                ForEach(SearchFilter.allCases) { f in
                    Label(f.title, systemImage: f.symbol).tag(f)
                }
            }
        } label: {
            Image(systemName: selection == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Theme.accent)
                .accessibilityLabel("تخصيص البحث")
        }
    }
}
