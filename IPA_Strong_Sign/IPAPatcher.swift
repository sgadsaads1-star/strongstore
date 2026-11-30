import Foundation

/// تعديلات Info.plist والمجلدات قبل التوقيع على الجهاز:
/// المعرّف، الاسم، الإصدار، مشاركة الملفات، قيود الأجهزة، أقل iOS، حذف الإضافات وتطبيق الساعة.
enum IPAPatcher {
    /// يطبّق التعديلات على مجلد .app مفكوك (يستخدمه التوقيع على الجهاز أيضاً)
    static func apply(to app: URL, options o: SignOptions, originalBundle: String) throws {
        let fm = FileManager.default

        if o.rmExtensions { for d in ["PlugIns", "Extensions"] { try? fm.removeItem(at: app.appendingPathComponent(d)) } }
        if o.rmWatch { for d in ["Watch", "com.apple.WatchPlaceholder"] { try? fm.removeItem(at: app.appendingPathComponent(d)) } }

        let mainPlist = app.appendingPathComponent("Info.plist")
        try editPlist(mainPlist) { d in
            if !o.bundleID.isEmpty { d["CFBundleIdentifier"] = o.bundleID }
            if !o.name.isEmpty { d["CFBundleDisplayName"] = o.name; d["CFBundleName"] = o.name }
            if !o.version.isEmpty { d["CFBundleShortVersionString"] = o.version }
            if o.enableDocs { d["UIFileSharingEnabled"] = true; d["LSSupportsOpeningDocumentsInPlace"] = true; d["UISupportsDocumentBrowser"] = true }
            if o.rmUISD { d.removeValue(forKey: "UISupportedDevices") }
            if !o.minOS.isEmpty { d["MinimumOSVersion"] = o.minOS }
        }

        // المعرّفات الداخلية (الإضافات وتطبيق الساعة) لازم تبدأ بالمعرّف الجديد وإلا التثبيت يفشل
        if !o.bundleID.isEmpty, !originalBundle.isEmpty, o.bundleID != originalBundle {
            let swap: (String) -> String? = { id in id.hasPrefix(originalBundle) ? o.bundleID + id.dropFirst(originalBundle.count) : nil }
            if let it = fm.enumerator(at: app, includingPropertiesForKeys: nil) {
                for case let url as URL in it where url.lastPathComponent == "Info.plist" && url.standardizedFileURL != mainPlist.standardizedFileURL {
                    try? editPlist(url) { d in
                        if let id = d["CFBundleIdentifier"] as? String, let n = swap(id) { d["CFBundleIdentifier"] = n }
                        if let id = d["WKCompanionAppBundleIdentifier"] as? String, let n = swap(id) { d["WKCompanionAppBundleIdentifier"] = n }
                        if var ext = d["NSExtension"] as? [String: Any], var attrs = ext["NSExtensionAttributes"] as? [String: Any],
                           let id = attrs["WKAppBundleIdentifier"] as? String, let n = swap(id) {
                            attrs["WKAppBundleIdentifier"] = n; ext["NSExtensionAttributes"] = attrs; d["NSExtension"] = ext
                        }
                    }
                }
            }
        }
    }

    /// يعدّل plist ويحفظه بنفس صيغته (binary أو XML)
    static func editPlist(_ url: URL, _ change: (inout [String: Any]) -> Void) throws {
        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard var dict = try PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            throw AppError.message("Info.plist غير صالح.")
        }
        change(&dict)
        let out = try PropertyListSerialization.data(fromPropertyList: dict, format: format == .openStep ? .xml : format, options: 0)
        try out.write(to: url, options: .atomic)
    }
}
