import Foundation
import UIKit
import ZIPFoundation

/// An IPA kept on the phone (المكتبة): downloaded from the store, a link, or Files.
struct LibraryItem: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var bundleID: String
    var version: String
    var size: Int64
    var addedAt: Date
    var signedAt: Date?
}

/// A running job shown under العمليات.
struct LibraryOperation: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var detail: String
    var progress: Double?
    var failed = false
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []
    @Published private(set) var operations: [LibraryOperation] = []

    let root: URL
    private var indexURL: URL { root.appendingPathComponent("index.json") }

    init() {
        let docs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([LibraryItem].self, from: d) {
            items = list.filter { FileManager.default.fileExists(atPath: ipaURL($0).path) }
        }
    }

    func folder(_ i: LibraryItem) -> URL { root.appendingPathComponent(i.id.uuidString, isDirectory: true) }
    func ipaURL(_ i: LibraryItem) -> URL { folder(i).appendingPathComponent("app.ipa") }
    func iconURL(_ i: LibraryItem) -> URL { folder(i).appendingPathComponent("icon.png") }
    func icon(_ i: LibraryItem) -> UIImage? { UIImage(contentsOfFile: iconURL(i).path) }

    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

    /// Download from a URL into the library (store "تنزيل للمكتبة" or "إضافة من رابط").
    @discardableResult
    func download(_ url: URL, title: String, sha256: String? = nil, size: Int? = nil) async throws -> LibraryItem {
        let op = LibraryOperation(title: title, detail: "جاري التحميل…", progress: 0)
        operations.append(op)
        let opID = op.id
        defer { operations.removeAll { $0.id == opID } }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString).ipa")
        do {
            try await Downloader().download(url, to: tmp) { p in
                Task { @MainActor in
                    if let i = self.operations.firstIndex(where: { $0.id == opID }) { self.operations[i].progress = p }
                }
            }
            try Signer.verify(tmp, sha256: sha256, size: size)
            return try add(file: tmp, move: true)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    /// Add an IPA file (imported from Files or just downloaded).
    @discardableResult
    func add(file: URL, move: Bool) throws -> LibraryItem {
        let meta = try Self.readMeta(file)
        let item = LibraryItem(id: UUID(), name: meta.name, bundleID: meta.bundleID, version: meta.version,
                               size: (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0,
                               addedAt: Date(), signedAt: nil)
        try FileManager.default.createDirectory(at: folder(item), withIntermediateDirectories: true)
        if move { try FileManager.default.moveItem(at: file, to: ipaURL(item)) }
        else { try FileManager.default.copyItem(at: file, to: ipaURL(item)) }
        if let png = meta.icon { try? png.write(to: iconURL(item)) }
        items.insert(item, at: 0)
        save()
        return item
    }

    func markSigned(_ i: LibraryItem) {
        guard let k = items.firstIndex(of: i) else { return }
        items[k].signedAt = Date(); save()
    }

    func delete(_ i: LibraryItem) {
        try? FileManager.default.removeItem(at: folder(i))
        items.removeAll { $0.id == i.id }
        save()
    }

    func deleteAll() {
        items.forEach { try? FileManager.default.removeItem(at: folder($0)) }
        items.removeAll(); save()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: indexURL, options: .atomic) }
    }

    // MARK: - IPA metadata

    struct Meta { let name: String; let bundleID: String; let version: String; let icon: Data? }

    nonisolated static func readMeta(_ ipa: URL) throws -> Meta {
        let archive: Archive
        do { archive = try Archive(url: ipa, accessMode: .read) } catch { throw SignError.notIPA }
        guard let plistEntry = archive.first(where: {
            let p = $0.path.split(separator: "/")
            return p.count == 3 && p[0] == "Payload" && p[1].hasSuffix(".app") && p[2] == "Info.plist"
        }) else { throw SignError.noApp }
        var data = Data()
        _ = try archive.extract(plistEntry, skipCRC32: true) { data.append($0) }
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw SignError.noInfo }
        let appDir = plistEntry.path.split(separator: "/").prefix(2).joined(separator: "/")
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? "App"
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""

        var icon: Data?
        let iconNames = Self.iconNames(info)
        if let entry = archive.filter({ e in
            guard e.path.hasPrefix(appDir + "/"), e.path.hasSuffix(".png") else { return false }
            let file = String(e.path.dropFirst(appDir.count + 1))
            return !file.contains("/") && iconNames.contains { file.hasPrefix($0) }
        }).max(by: { $0.uncompressedSize < $1.uncompressedSize }) {
            var d = Data(); _ = try? archive.extract(entry, skipCRC32: true) { d.append($0) }
            // iOS-crushed PNGs decode fine with UIImage; re-encode to a normal PNG.
            icon = UIImage(data: d)?.pngData() ?? d
        }
        return Meta(name: name, bundleID: info["CFBundleIdentifier"] as? String ?? "", version: version, icon: icon)
    }

    nonisolated private static func iconNames(_ info: [String: Any]) -> [String] {
        var names: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = info[key] as? [String: Any], let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let files = primary["CFBundleIconFiles"] as? [String] { names += files }
        }
        if let files = info["CFBundleIconFiles"] as? [String] { names += files }
        return names.isEmpty ? ["AppIcon", "Icon"] : names
    }
}
