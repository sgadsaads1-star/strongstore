import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

/// منتقي ملفات iOS مباشرةً (بدل fileImporter اللي يتعارض لما تنفتح ورقة من ورقة).
/// asCopy: true يعني النظام ينسخ الملف لنا، فما نحتاج صلاحيات security-scoped.
struct DocumentPicker: UIViewControllerRepresentable {
    var types: [UTType] = [.item]
    var multiple = false
    var onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.allowsMultipleSelection = multiple
        vc.shouldShowFileExtensions = true
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
    }
}

/// ملفات الشهادة بعد الفرز
struct CertFiles {
    var p12: URL?
    var profile: URL?
    var password: String?
    var skipped: [String] = []
}

enum CertImporter {
    static let p12Exts: Set<String> = ["p12", "pfx"]
    static let profileExts: Set<String> = ["mobileprovision", "provisionprofile"]

    /// نسخة خاصة بنا من الملف (لو جاي من "فتح بواسطة" أو من الملفات)
    static func localCopy(_ url: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(url.lastPathComponent)
        do { try FileManager.default.copyItem(at: url, to: dest); return dest } catch { return nil }
    }

    /// يفرز الملفات: p12 / mobileprovision / zip (يفكّه ويقرأ كلمة المرور من ملف txt إذا موجود)
    static func collect(_ urls: [URL], into files: inout CertFiles) {
        for url in urls {
            let ext = url.pathExtension.lowercased()
            if p12Exts.contains(ext) { files.p12 = localCopy(url) ?? url }
            else if profileExts.contains(ext) { files.profile = localCopy(url) ?? url }
            else if ext == "zip" { unzip(url, into: &files) }
            else if ext == "txt", files.password == nil { files.password = readPassword(url) }
            else { files.skipped.append(url.lastPathComponent) }
        }
    }

    private static func unzip(_ url: URL, into files: inout CertFiles) {
        guard let local = localCopy(url), let archive = try? Archive(url: local, accessMode: .read) else {
            files.skipped.append(url.lastPathComponent); return
        }
        let dir = local.deletingLastPathComponent().appendingPathComponent("unzipped", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var found: [URL] = []
        for entry in archive where entry.type == .file {
            let path = entry.path
            if path.hasPrefix("__MACOSX") || (path as NSString).lastPathComponent.hasPrefix("._") { continue }
            let name = (path as NSString).lastPathComponent
            let ext = (name as NSString).pathExtension.lowercased()
            guard p12Exts.contains(ext) || profileExts.contains(ext) || ext == "txt" else { continue }
            let dest = dir.appendingPathComponent(UUID().uuidString + "-" + name)
            if (try? archive.extract(entry, to: dest)) != nil { found.append(dest) }
        }
        // الأولوية لملف p12 و mobileprovision، ثم txt لكلمة المرور
        collect(found.filter { $0.pathExtension.lowercased() != "txt" }, into: &files)
        if files.password == nil, let txt = found.first(where: { $0.pathExtension.lowercased() == "txt" }) {
            files.password = readPassword(txt)
        }
    }

    /// يقرأ كلمة المرور من ملف نصي: "Password: 1234" أو "الرمز : 1234" أو سطر واحد بس
    static func readPassword(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let keys = ["password", "pass", "pwd", "كلمة المرور", "كلمة السر", "الباسورد", "الرمز", "باسورد"]
        for l in lines {
            let low = l.lowercased()
            if keys.contains(where: { low.contains($0) }), let sep = l.lastIndex(where: { $0 == ":" || $0 == "：" || $0 == "=" }) {
                let v = l[l.index(after: sep)...].trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { return v }
            }
        }
        return lines.count == 1 && lines[0].count <= 64 ? lines[0] : nil
    }
}
