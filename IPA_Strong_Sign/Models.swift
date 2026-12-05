import SwiftUI

// MARK: - الأقسام

enum AppCategory: String, CaseIterable, Identifiable, Codable {
    case games, social, tools, media, education, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .games: return "الألعاب"
        case .social: return "التواصل"
        case .tools: return "الأدوات"
        case .media: return "الترفيه"
        case .education: return "التعليم"
        case .other: return "أخرى"
        }
    }
    var symbol: String {
        switch self {
        case .games: return "gamecontroller.fill"
        case .social: return "bubble.left.and.bubble.right.fill"
        case .tools: return "wrench.and.screwdriver.fill"
        case .media: return "play.rectangle.fill"
        case .education: return "graduationcap.fill"
        case .other: return "square.grid.2x2.fill"
        }
    }
    var tint: Color {
        switch self {
        case .games: return Theme.games
        case .social: return Theme.social
        case .tools: return Theme.gold
        case .media: return Theme.purple
        case .education: return Theme.blue
        case .other: return Theme.accent
        }
    }

    /// نفس منطق التصنيف المستخدم بالموقع
    static func from(_ raw: Any?) -> AppCategory {
        let s = (raw as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if ["games", "game", "ألعاب", "العاب", "الألعاب"].contains(s) { return .games }
        if ["social", "social networking", "تواصل", "التواصل", "تواصل اجتماعي"].contains(s) { return .social }
        if ["utilities", "utility", "tools", "أدوات", "ادوات", "أدوات النظام", "productivity"].contains(s) { return .tools }
        if ["entertainment", "photo-video", "photo & video", "music", "ترفيه", "الترفيه", "تصوير"].contains(s) { return .media }
        if ["education", "تعليم", "دراسة وذكاء اصطناعي"].contains(s) { return .education }
        return .other
    }
}

// MARK: - تجميع إصدارات نفس التطبيق

enum VersionGrouping {
    static let maxOlder = 40

    /// مفتاح "نفس التطبيق": الاسم بدون رقم الإصدار وبدون الوصف اللي بين أقواس بآخره.
    /// "RyukGram (iOS 15)" و"RyukGram (Duplicate)" يدخلون تحت "RyukGram" حتى لو معرّف الحزمة مختلف.
    /// "WhatsApp gold" و"WhatsApp++" يبقون منفصلين لأن الاسم نفسه مختلف.
    static func key(_ a: CatalogApp) -> String {
        let b = baseName(a.name)
        return b.isEmpty ? "id|" + a.bundleID.lowercased() : b
    }

    /// رقم إصدار بآخر الاسم: " v5" أو "-4.3.1" أو "(2.1)". ما يشيل رقم وحيد مثل "Minecraft 2".
    private static let tail = try! NSRegularExpression(
        pattern: "(?:[\\s\\-_—–:]+(?:v\\d+(?:\\.\\d+)*|\\d+(?:\\.\\d+)+)|\\s*\\((?:v\\d+(?:\\.\\d+)*|\\d+(?:\\.\\d+)+)\\))\\s*$",
        options: [.caseInsensitive])

    static func baseName(_ name: String) -> String {
        var s = SearchNormalizer.normalize(name).trimmingCharacters(in: .whitespaces)
        // يشيل رقم الإصدار من آخر الاسم: "Instagram — 430.0.0"، "Beegram-454.0.0"، "سينمانا v5"، "PicsArtGold_21.8.6"
        while true {
            let r = NSRange(s.startIndex..., in: s)
            guard let m = tail.firstMatch(in: s, range: r), m.range.length > 0, m.range.location > 0,
                  let rr = Range(m.range, in: s) else { break }
            s.removeSubrange(rr)
        }
        // يشيل وصف النسخة بين أقواس بآخر الاسم: "(iOS 15)"، "(Duplicate)"، "[No Plugins]"
        while let r = s.range(of: "\\s*[\\(\\[][^\\(\\)\\[\\]]*[\\)\\]]\\s*$", options: .regularExpression),
              r.lowerBound > s.startIndex {
            s.removeSubrange(r)
            s = s.trimmingCharacters(in: .whitespaces)
            // ممكن يبقى رقم إصدار قبل القوس: "Tool v2 (iOS 15)"
            let rn = NSRange(s.startIndex..., in: s)
            if let m = tail.firstMatch(in: s, range: rn), m.range.length > 0, m.range.location > 0,
               let rr = Range(m.range, in: s) { s.removeSubrange(rr) }
        }
        return s.trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
    }

    /// مقارنة إصدارات رقمية (5.10 أحدث من 5.9). إذا تساوت: الأحدث تاريخاً.
    static func isNewer(_ a: CatalogApp, than b: CatalogApp) -> Bool {
        let c = compare(a.version, b.version)
        if c != 0 { return c > 0 }
        return (a.date ?? .distantPast) > (b.date ?? .distantPast)
    }

    static func compare(_ x: String, _ y: String) -> Int {
        func parts(_ s: String) -> [Int] {
            s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0.prefix(9)) }
        }
        let a = parts(x), b = parts(y)
        for i in 0..<max(a.count, b.count) {
            let p = i < a.count ? a[i] : 0, q = i < b.count ? b[i] : 0
            if p != q { return p < q ? -1 : 1 }
        }
        return 0
    }

    /// يرجّع نسخة أساسية وحدة من كل تطبيق، وباقي نسخه (إصدارات أقدم أو نسخ معدّلة مثل iOS 15) داخل صفحته.
    /// الأساسية: الأحدث إصداراً؛ إذا تساوت فالي اسمها بدون إضافات (مثلاً "RyukGram" مو "RyukGram (iOS 15)").
    static func group(_ all: [CatalogApp]) -> [CatalogApp] {
        var groups: [String: [CatalogApp]] = [:]
        var order: [String] = []
        for a in all {
            let k = key(a)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(a)
        }
        var out: [CatalogApp] = []
        for k in order {
            let sorted = groups[k]!.sorted { a, b in
                let c = compare(a.version, b.version)
                if c != 0 { return c > 0 }
                if a.name.count != b.name.count { return a.name.count < b.name.count }
                return (a.date ?? .distantPast) > (b.date ?? .distantPast)
            }
            var head = sorted[0]
            func identity(_ a: CatalogApp) -> String {
                a.downloadURL?.absoluteString ?? "\(a.name)|\(a.version)"
            }
            var seen: Set<String> = [identity(head)]
            var older: [CatalogApp] = []
            for a in sorted.dropFirst() where older.count < maxOlder {
                if seen.insert(identity(a)).inserted { older.append(a) }
            }
            head.olderVersions = older
            out.append(head)
        }
        // الترتيب الأصلي حسب موقع النسخة الأساسية بالسورس
        return out.sorted { $0.index < $1.index }
    }
}

// MARK: - تطبيق من السورس

struct CatalogApp: Identifiable, Hashable {
    let id: String
    /// باقي نسخ نفس التطبيق (إصدارات أقدم أو نسخ معدّلة) — تظهر بس داخل صفحة التطبيق
    var olderVersions: [CatalogApp] = []
    let index: Int
    let name: String
    let bundleID: String
    let version: String
    let developer: String
    let description: String
    let iconURL: URL?
    let downloadURL: URL?
    let size: Int64
    let date: Date?
    let category: AppCategory
    let parsed: ParsedDescription
    let searchKey: String
    /// الاسم مطبّع مسبقاً (للترتيب بالبحث بدون حساب كل مرة)
    let nameKey: String
    /// صور من السورس نفسه (screenshotURLs) إذا موجودة
    let screenshots: [URL]

    var subtitle: String { parsed.features.first ?? (parsed.summary.isEmpty ? category.title : parsed.summary) }

    static func == (a: CatalogApp, b: CatalogApp) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// قراءة مرنة لصيغة AltStore / ESign (مثل normalize بالموقع)
    init?(json a: [String: Any], index: Int) {
        let v = (a["versions"] as? [[String: Any]])?.first ?? [:]
        func str(_ keys: String...) -> String {
            for k in keys {
                if let s = a[k] as? String, !s.isEmpty { return s }
                if let s = v[k] as? String, !s.isEmpty { return s }
            }
            return ""
        }
        let name = (a["name"] as? String) ?? "تطبيق بدون اسم"
        let bundle = str("bundleIdentifier", "bundleID", "bundleId")
        let ver = str("version").isEmpty ? "1.0" : str("version")
        let dev = Credits.clean(str("developerName"))
        let rawDesc = Credits.clean(str("localizedDescription", "description", "subtitle"))
        let desc = rawDesc.isEmpty ? "تطبيق متوفر ضمن مكتبة StrongStore." : rawDesc
        let sz = (a["size"] as? NSNumber) ?? (v["size"] as? NSNumber)
        self.index = index
        self.name = name
        self.bundleID = bundle
        self.version = ver
        self.developer = dev
        self.description = desc
        self.iconURL = URL.httpURL(str("iconURL", "icon"))
        self.downloadURL = URL.httpURL(str("downloadURL", "downloadUrl", "ipaURL", "ipaUrl", "link"))
        self.size = sz?.int64Value ?? 0
        self.date = DateParser.parse(str("versionDate", "date"))
        self.category = AppCategory.from(a["category"])
        self.parsed = FeatureParser.parse(desc)
        self.id = "\(index)-\(bundle)-\(ver)"
        self.searchKey = SearchNormalizer.normalize(name + " " + dev + " " + bundle)
        self.nameKey = SearchNormalizer.normalize(name)
        let rawShots = (a["screenshotURLs"] as? [Any]) ?? (a["screenshots"] as? [Any]) ?? (v["screenshotURLs"] as? [Any]) ?? []
        self.screenshots = rawShots.compactMap { item -> URL? in
            if let s = item as? String { return URL.httpURL(s) }
            if let d = item as? [String: Any], let s = d["imageURL"] as? String { return URL.httpURL(s) }
            return nil
        }
    }
}

extension URL {
    static func httpURL(_ s: String) -> URL? {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), let sc = u.scheme?.lowercased(), sc == "https" || sc == "http" else { return nil }
        return u
    }
}

enum DateParser {
    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    private static let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    static func parse(_ s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        return iso.date(from: s) ?? isoFrac.date(from: s) ?? day.date(from: String(s.prefix(10)))
    }
}

enum SearchNormalizer {
    /// أسماء عربية شائعة ← كلمات إنجليزية تطابق الاسم أو معرّف الحزمة.
    /// مثلاً "انستغرام" يطلع كل نسخ Instagram (RyukGram، Beegram…) لأن معرّفها com.burbn.instagram.
    private static let aliases: [(keys: [String], terms: [String])] = [
        (["انستغرام", "انستقرام", "انستكرام", "انستجرام", "انستا", "انستغرم"], ["instagram"]),
        (["تيك توك", "تيكتوك", "تك توك", "تكتوك", "تيك"], ["tiktok", "musically"]),
        (["واتساب", "واتس اب", "واتس", "وتساب"], ["whatsapp"]),
        (["يوتيوب ميوزك", "يوتيوب موسيقى"], ["youtube music", "youtubemusic"]),
        (["يوتيوب", "يوتوب"], ["youtube"]),
        (["سناب شات", "سناب", "سنابشات"], ["snapchat"]),
        (["ببجي", "بوبجي", "ببجى"], ["pubg"]),
        (["ماينكرافت", "ماين كرافت", "ماين"], ["minecraft"]),
        (["سبوتيفاي", "سبوتفاي", "سبوتي"], ["spotify"]),
        (["نتفلكس", "نتفليكس", "نتفلس"], ["netflix"]),
        (["تيليجرام", "تليجرام", "تلغرام", "تلكرام", "تيليكرام", "تلجرام", "تيلي"], ["telegram"]),
        (["فيسبوك", "فيس بوك", "فيس"], ["facebook"]),
        (["ماسنجر", "مسنجر"], ["messenger"]),
        (["تويتر", "اكس"], ["twitter", "x++"]),
        (["سينمانا", "سنمانا"], ["cinemana"]),
        (["شاهد"], ["shahid"]),
        (["كاب كات", "كابكات"], ["capcut"]),
        (["ديسكورد", "دسكورد"], ["discord"]),
        (["روبلوكس", "روبلكس"], ["roblox"]),
        (["فري فاير", "فريفاير"], ["free fire", "freefire"]),
        (["كلاش", "كلاش اوف كلانس"], ["clash"]),
        (["بيس", "اي فوتبول", "ايفوتبول"], ["efootball"]),
        (["فيفا", "اف سي"], ["fifa", "fc mobile"]),
        (["سب واي", "صب واي"], ["subway"]),
        (["كار باركينج", "كار بارك"], ["car parking"]),
        (["بلياردو", "بلياردو 8"], ["8 ball", "pool"]),
        (["براول ستارز", "براول"], ["brawl"]),
        (["انمي", "أنمي"], ["anime"]),
        (["ساوند كلاود"], ["soundcloud"]),
        (["انغامي", "أنغامي"], ["anghami"]),
        (["جيميل", "جي ميل"], ["gmail"]),
        (["شات جي بي تي", "شات جبت", "جات جي بي تي"], ["chatgpt"]),
        (["ريدت", "ريديت"], ["reddit"]),
        (["بنترست"], ["pinterest"]),
        (["ثريدز"], ["threads"]),
    ]

    /// كل الكلمات اللي لازم ندوّر عليها لهذا البحث (الكلمة نفسها + مقابلها الإنجليزي)
    static func terms(for q: String) -> [String] {
        let n = normalize(q.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !n.isEmpty else { return [] }
        var out = [n]
        for (keys, terms) in aliases {
            let nk = keys.map(normalize)
            // مطابقة كاملة، أو كتابة أول الاسم (3 أحرف على الأقل)، أو الاسم ضمن جملة البحث
            if nk.contains(where: { $0 == n || (n.count >= 3 && $0.hasPrefix(n)) || n.contains($0) && $0.count >= 3 }) {
                out += terms
            }
        }
        return Array(Set(out))
    }

    static func normalize(_ s: String) -> String {
        var out = s.lowercased()
        out = out.replacingOccurrences(of: "[\u{064B}-\u{0670}\u{0640}]", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "[إأآٱ]", with: "ا", options: .regularExpression)
        out = out.replacingOccurrences(of: "ى", with: "ي").replacingOccurrences(of: "ة", with: "ه")
        return out
    }
}

// MARK: - استخراج المميزات من الوصف (نفس منطق الموقع)

struct ParsedDescription: Hashable {
    var summary: String
    var features: [String]
    var rest: String
}

enum FeatureParser {
    private static let bullets: Set<Character> = ["-", "–", "•", "▪", "●", "*", "✓", "✔", "➖"]
    private static let featureHeader = try! NSRegularExpression(pattern: "^[✨⭐️🔥•\\s]*(المميزات|مميزات|الميزات|Features)\\s*[:：]\\s*", options: [.caseInsensitive])

    private static func isEmoji(_ c: Character) -> Bool {
        guard let s = c.unicodeScalars.first else { return false }
        return s.properties.isEmojiPresentation || (s.properties.isEmoji && s.value > 0x2100)
    }
    private static func stripFeatureHeader(_ s: String) -> String? {
        let r = NSRange(s.startIndex..., in: s)
        guard let m = featureHeader.firstMatch(in: s, range: r), let rr = Range(m.range, in: s) else { return nil }
        return String(s[rr.upperBound...])
    }
    private static func splitList(_ s: String) -> [String] {
        s.components(separatedBy: CharacterSet(charactersIn: "،,|•؛;"))
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { $0.count > 1 }
    }
    private static func dropLeadingEmoji(_ s: String) -> String {
        var t = Substring(s)
        while let f = t.first, isEmoji(f) || f == " " || f == "\u{FE0F}" { t = t.dropFirst() }
        return String(t)
    }

    static func parse(_ text: String) -> ParsedDescription {
        var lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var summary = lines.isEmpty ? "" : lines.removeFirst()
        var feats: [String] = []
        var rest: [String] = []

        if let tail = stripFeatureHeader(summary) { feats += splitList(tail); summary = "" }
        for l in lines {
            if let f = l.first, bullets.contains(f) {
                feats.append(String(l.drop(while: { bullets.contains($0) || $0 == " " })))
            } else if let tail = stripFeatureHeader(l) {
                feats += splitList(tail)
            } else if let f = l.first, isEmoji(f), !"✨⭐🔥".contains(f) {
                feats.append(dropLeadingEmoji(l))
            } else {
                rest.append(l)
            }
        }
        // سطر واحد تفصل بين مميزاته إيموجيات
        if feats.isEmpty {
            var parts: [String] = []; var cur = ""
            for c in summary { if isEmoji(c) { parts.append(cur); cur = "" } else { cur.append(c) } }
            parts.append(cur)
            let clean = parts.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .،,:\u{FE0F}\u{200D}")) }.filter { $0.count > 3 }
            if clean.count >= 3 { summary = clean[0]; feats += clean.dropFirst() }
        }
        // "ميزة: شرح  ميزة: شرح" بمسافات مزدوجة
        if feats.isEmpty {
            let parts = summary.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 3 }
            if parts.count >= 3 {
                // أول جزء بدون شرطة = وصف عام (مثل "سينمانا آخر إصدار V5.0.0")
                if let first = parts.first, !first.hasPrefix("-"), !first.contains(":") { summary = first; feats = Array(parts.dropFirst()) }
                else { feats = parts; summary = "" }
            }
        }
        // "الاسم: ميزة، ميزة، وميزة."
        if feats.isEmpty, let colon = summary.firstIndex(where: { $0 == ":" || $0 == "：" }) {
            let head = summary[..<colon].trimmingCharacters(in: .whitespaces)
            var tail = String(summary[summary.index(after: colon)...])
            if let dot = tail.range(of: ". ") { tail = String(tail[..<dot.lowerBound]) }
            let items = tail.components(separatedBy: CharacterSet(charactersIn: "،,"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .map { $0.hasPrefix("و") && $0.count > 4 ? String($0.dropFirst()) : $0 }
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
                .filter { $0.count > 2 }
            if head.count >= 2, head.count <= 70, items.count >= 3 { summary = head; feats = items }
        }
        // تنظيف: شيل الشرطات بالبداية، وافصل المميزات الملزوقة بـ " - " بنفس السطر
        var cleaned: [String] = []
        for f in feats {
            for part in f.components(separatedBy: " - ") {
                let t = String(part.drop(while: { bullets.contains($0) || $0 == " " || $0 == "\u{FE0F}" }))
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".،,")))
                if t.count > 1 { cleaned.append(t) }
            }
        }
        var seen = Set<String>()
        let unique = cleaned.map { $0.count > 110 ? String($0.prefix(107)) + "…" : $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }
        if summary.isEmpty, !rest.isEmpty { summary = rest.removeFirst() }
        summary = String(summary.drop(while: { bullets.contains($0) || $0 == " " }))
        return ParsedDescription(summary: summary, features: Array(unique.prefix(16)), rest: rest.joined(separator: "\n"))
    }
}

// MARK: - تطبيق بالمكتبة (IPA على الجهاز)

struct LocalApp: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var bundleID: String
    var version: String
    var fileName: String
    var iconFile: String?
    var size: Int64
    var added: Date = Date()
    var origin: String = "imported"
}

// MARK: - الشهادة (p12 + mobileprovision)

struct Certificate: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var team: String
    var expires: Date?
    var devices: Int
    var allDevices: Bool
    var appIDPrefix: String
    var p12File: String
    var profileFile: String
    var added: Date = Date()
    var ocsp: String? = nil        // valid / revoked / unknown (من فحص السيرفر)
    var checkedAt: Date? = nil

    var isExpired: Bool { (expires ?? .distantFuture) < Date() }
    var isRevoked: Bool { ocsp == "revoked" }
    var isUsable: Bool { !isExpired && !isRevoked }
    var daysLeft: Int? { expires.map { max(0, Calendar.current.dateComponents([.day], from: Date(), to: $0).day ?? 0) } }
    var kind: String { allDevices ? "Enterprise" : (devices > 0 ? "Ad Hoc" : "Development") }
}

/// حقوق المتاجر الثانية (مثل "تم الرفع والنشر بواسطة كيرا بلس - @iKiraPlus"): تنشال من الوصف واسم المطوّر
enum Credits {
    private static let line = try! NSRegularExpression(pattern: #"(كيرا\s*بلس|@?i?kira\s*plus|ikiraplus)"#, options: [.caseInsensitive])
    static func clean(_ text: String) -> String {
        guard line.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil else { return text }
        let kept = text.components(separatedBy: "\n").filter { l in
            line.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) == nil
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum Format {
    /// معرّف التطبيق للعرض بس: بدون اسم المتاجر الثانية (iKiraPlus). المعرّف الحقيقي ما يتغير
    static func bundle(_ id: String) -> String {
        id.replacingOccurrences(of: "ikiraplus", with: "ipastrong", options: .caseInsensitive)
    }
    static func size(_ n: Int64) -> String {
        guard n > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
    static let arabicDate: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "ar"); f.dateStyle = .medium; return f
    }()
    static func date(_ d: Date?) -> String { d.map { arabicDate.string(from: $0) } ?? "—" }
    static func ago(_ d: Date?) -> String {
        guard let d else { return "—" }
        let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "ar"); f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }
}

// MARK: - أخبار السورس (بطاقات اليوم)

struct NewsItem: Identifiable, Hashable {
    let id: String
    let title: String
    let caption: String
    let imageURL: URL?
    let url: URL?
    let appID: String?
    let tint: Color

    init?(json n: [String: Any], index: Int) {
        let title = (n["title"] as? String) ?? ""
        let caption = (n["caption"] as? String) ?? ""
        guard !(title.isEmpty && caption.isEmpty) else { return nil }
        self.id = (n["identifier"] as? String) ?? "news-\(index)"
        self.title = title
        self.caption = caption
        self.imageURL = URL.httpURL((n["imageURL"] as? String) ?? "")
        self.url = URL(string: (n["url"] as? String) ?? "")
        self.appID = n["appID"] as? String
        if let hex = n["tintColor"] as? String, let v = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16) { self.tint = Color(hex: v) }
        else { self.tint = Theme.ink }
    }
}

/// مصادر عامة مقترحة (معروفة بمجتمع AltStore/SideStore/Feather).
/// ممكن بعضها يتوقف؛ التطبيق يتجاهل اللي ما يفتح.
struct SuggestedSource: Identifiable {
    var id: String { url }
    let name: String
    let note: String
    let url: String

    static let all: [SuggestedSource] = [
        .init(name: "SideStore Community", note: "محاكيات وتطبيقات مفتوحة المصدر", url: "https://community-apps.sidestore.io/sidecommunity.json"),
        .init(name: "Feather", note: "مستودع تطبيق Feather الرسمي", url: "https://raw.githubusercontent.com/khcrysalis/Feather/main/app-repo.json"),
        .init(name: "Flycast", note: "محاكي Dreamcast", url: "https://flyinghead.github.io/flycast-builds/altstore.json"),
        .init(name: "iSH", note: "طرفية لينكس على الآيفون", url: "https://ish.app/altstore.json"),
        .init(name: "Odyssey", note: "أدوات Odyssey", url: "https://theodyssey.dev/altstore/odysseysource.json"),
        .init(name: "Taurine", note: "أدوات Taurine", url: "https://taurine.app/altstore/taurinestore.json"),
        .init(name: "Burrito", note: "تطبيقات متنوعة", url: "https://burritosoftware.github.io/altstore/channels/burritosource.json"),
        .init(name: "Random Source", note: "تطبيقات متنوعة", url: "https://randomblock1.com/altstore/apps.json")
    ]
}
