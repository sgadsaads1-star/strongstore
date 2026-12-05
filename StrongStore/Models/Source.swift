import Foundation

/// AltStore / ESign / Feather compatible source (ipastrong.json).
struct Source: Decodable {
    let name: String
    let sourceURL: String?
    let iconURL: String?
    let apps: [AppEntry]
}

struct AppEntry: Decodable, Identifiable, Hashable {
    var id: String { bundleIdentifier + "|" + name + "|" + (version ?? "") + "|" + (pinned?.version ?? "") }
    let name: String
    let bundleIdentifier: String
    let developerName: String?
    let subtitle: String?
    let localizedDescription: String?
    let iconURL: String?
    let version: String?
    let versionDate: String?
    let downloadURL: String?
    let size: Int?
    let category: String?
    let mainCategory: String?
    let subCategory: String?
    let screenshotURLs: [String]?
    let featured: Bool?
    let popular: Bool?
    let minOSVersion: String?
    let versions: [AppVersion]?
    /// Set when the user picks an older version; not part of the JSON.
    var pinned: AppVersion? = nil

    enum CodingKeys: String, CodingKey {
        case name, bundleIdentifier, developerName, subtitle, localizedDescription, iconURL, version,
             versionDate, downloadURL, size, category, screenshotURLs, minOSVersion, versions
        case mainCategory = "_category", subCategory = "_subcategory", featured = "_featured", popular = "_popular"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        bundleIdentifier = (try? c.decode(String.self, forKey: .bundleIdentifier)) ?? ""
        developerName = try? c.decode(String.self, forKey: .developerName)
        subtitle = try? c.decode(String.self, forKey: .subtitle)
        localizedDescription = (try? c.decode(String.self, forKey: .localizedDescription)).map(CreditFilter.clean)
        iconURL = try? c.decode(String.self, forKey: .iconURL)
        version = try? c.decode(String.self, forKey: .version)
        versionDate = try? c.decode(String.self, forKey: .versionDate)
        downloadURL = try? c.decode(String.self, forKey: .downloadURL)
        size = (try? c.decode(Int.self, forKey: .size)) ?? (try? c.decode(Double.self, forKey: .size)).map(Int.init)
        category = try? c.decode(String.self, forKey: .category)
        mainCategory = try? c.decode(String.self, forKey: .mainCategory)
        subCategory = try? c.decode(String.self, forKey: .subCategory)
        screenshotURLs = try? c.decode([String].self, forKey: .screenshotURLs)
        featured = try? c.decode(Bool.self, forKey: .featured)
        popular = try? c.decode(Bool.self, forKey: .popular)
        minOSVersion = try? c.decode(String.self, forKey: .minOSVersion)
        versions = try? c.decode([AppVersion].self, forKey: .versions)
    }

    /// Newest version first; falls back to the top-level fields.
    var latest: AppVersion? {
        if let p = pinned { return p }
        if let v = versions?.first { return v }
        guard let url = downloadURL else { return nil }
        return AppVersion(version: version ?? "", downloadURL: url, size: size, sha256: nil, date: versionDate, minOSVersion: minOSVersion)
    }

    var isGame: Bool {
        mainCategory == "Games" || category?.lowercased() == "games" || subCategory != nil
    }

    /// One-line text under the name, like the old store.
    var tagline: String {
        if let s = subtitle, !s.isEmpty { return s }
        if let d = localizedDescription?.split(separator: "\n").first { return String(d) }
        return developerName ?? ""
    }

    var shelf: Shelf { Shelf.of(self) }
    var screenshots: [URL] { (screenshotURLs ?? []).compactMap(URL.init(string:)) }
    var dateValue: Date { Self.iso.date(from: latest?.date ?? versionDate ?? "") ?? Self.iso2.date(from: latest?.date ?? versionDate ?? "") ?? .distantPast }

    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let iso2: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]; return f }()
}

struct AppVersion: Decodable, Hashable {
    let version: String
    let downloadURL: String
    let size: Int?
    let sha256: String?
    let date: String?
    let minOSVersion: String?

    init(version: String, downloadURL: String, size: Int?, sha256: String?, date: String?, minOSVersion: String?) {
        self.version = version; self.downloadURL = downloadURL; self.size = size
        self.sha256 = sha256; self.date = date; self.minOSVersion = minOSVersion
    }

    enum CodingKeys: String, CodingKey { case version, downloadURL, size, sha256, date, minOSVersion }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(String.self, forKey: .version)) ?? ""
        downloadURL = (try? c.decode(String.self, forKey: .downloadURL)) ?? ""
        size = (try? c.decode(Int.self, forKey: .size)) ?? (try? c.decode(Double.self, forKey: .size)).map(Int.init)
        sha256 = try? c.decode(String.self, forKey: .sha256)
        date = try? c.decode(String.self, forKey: .date)
        minOSVersion = try? c.decode(String.self, forKey: .minOSVersion)
    }
}

/// Arabic shelves shown as chips and section rows (التواصل، الترفيه، …).
enum Shelf: String, CaseIterable, Identifiable {
    case social, entertainment, design, tools, education, games, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .social: return "التواصل"
        case .entertainment: return "الترفيه"
        case .design: return "تصميم وتصوير"
        case .tools: return "الأدوات"
        case .education: return "التعليم"
        case .games: return "الألعاب"
        case .other: return "أخرى"
        }
    }

    var symbol: String {
        switch self {
        case .social: return "bubble.left.and.bubble.right.fill"
        case .entertainment: return "play.rectangle.fill"
        case .design: return "paintbrush.pointed.fill"
        case .tools: return "wrench.and.screwdriver.fill"
        case .education: return "graduationcap.fill"
        case .games: return "gamecontroller.fill"
        case .other: return "square.grid.2x2.fill"
        }
    }

    static func of(_ a: AppEntry) -> Shelf {
        if a.isGame { return .games }
        let c = (a.mainCategory ?? a.category ?? "").lowercased()
        switch c {
        case "social", "social media", "messaging": return .social
        case "entertainment", "music & audio": return .entertainment
        case "photo editing", "video editing", "photo & video", "photo-video": return .design
        case "utilities", "productivity", "security & privacy", "browsers", "customization", "downloads", "business": return .tools
        case "education": return .education
        default: return c.contains("music") || c.contains("entertainment") ? .entertainment : .other
        }
    }
}

/// Game sub-genres from _subcategory.
enum GameGenre: String, CaseIterable, Identifiable {
    case Action, Racing, Sports, RPG, Puzzle, Simulation, Adventure, Strategy, Arcade, Horror
    var id: String { rawValue }
    var title: String {
        switch self {
        case .Action: return "حركة وأكشن"
        case .Racing: return "سباقات"
        case .Sports: return "رياضة"
        case .RPG: return "تقمّص أدوار"
        case .Puzzle: return "ألغاز"
        case .Simulation: return "محاكاة"
        case .Adventure: return "مغامرات"
        case .Strategy: return "استراتيجية"
        case .Arcade: return "آركيد"
        case .Horror: return "رعب"
        }
    }
    var symbol: String {
        switch self {
        case .Action: return "flame.fill"
        case .Racing: return "car.fill"
        case .Sports: return "sportscourt.fill"
        case .RPG: return "shield.lefthalf.filled"
        case .Puzzle: return "puzzlepiece.fill"
        case .Simulation: return "airplane"
        case .Adventure: return "map.fill"
        case .Strategy: return "checkerboard.rectangle"
        case .Arcade: return "arcade.stick"
        case .Horror: return "moon.fill"
        }
    }
}

/// Drops other stores' upload credits from descriptions, whatever source they came from.
/// App names are never touched (e.g. "Hitv Kira" stays).
enum CreditFilter {
    private static let patterns: [NSRegularExpression] = [
        #"^.*(?:كيرا\s*بلس|@?ikira\s*plus).*$"#,
        #"^\s*تم\s+الرفع(?:\s+والنشر)?\s+بواسطة.*$"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    static func clean(_ text: String) -> String {
        let kept = text.components(separatedBy: "\n").filter { line in
            let r = NSRange(line.startIndex..., in: line)
            return !patterns.contains { $0.firstMatch(in: line, range: r) != nil }
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
