import Foundation
import ObjectiveC

/// يسأل iOS: هل هذا التطبيق مثبت؟ ومن أي فريق (Team ID) وبأي إصدار؟
/// يستخدم سجل التطبيقات بالنظام (LSApplicationWorkspace) — يشتغل بالتطبيقات المثبتة خارج App Store.
/// إذا النظام ما جاوب، النتيجة "غير معروف" وما نستنتج منها شي.
enum DeviceApps {
    struct Installed: Equatable {
        var team: String?
        var version: String?
        var shortVersion: String?
    }

    enum State: Equatable {
        case absent
        case installed(Installed)
        case unknown
    }

    static func state(of bundleID: String) -> State {
        guard !bundleID.isEmpty, let ws = workspace() else { return .unknown }

        let all = NSSelectorFromString("allInstalledApplications")
        guard ws.responds(to: all), let apps = ws.perform(all)?.takeUnretainedValue() as? [NSObject] else { return .unknown }
        guard !apps.isEmpty else { return .unknown }   // سجل فارغ = النظام ما جاوب، مو "ماكو تطبيقات"

        for p in apps where string(p, "bundleIdentifier") == bundleID {
            return .installed(Installed(team: string(p, "teamID"),
                                        version: string(p, "bundleVersion"),
                                        shortVersion: string(p, "shortVersionString")))
        }
        return .absent
    }

    /// [LSApplicationWorkspace defaultWorkspace] عبر الـ runtime مباشرة
    private static func workspace() -> NSObject? {
        guard let cls = NSClassFromString("LSApplicationWorkspace") else { return nil }
        let sel = NSSelectorFromString("defaultWorkspace")
        guard let m = class_getClassMethod(cls, sel) else { return nil }
        typealias Fn = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        return fn(cls, sel)?.takeUnretainedValue() as? NSObject
    }

    /// قراءة خاصية بأمان (بدون كراش إذا الخاصية مو موجودة بهذا الإصدار من iOS)
    private static func string(_ o: NSObject, _ key: String) -> String? {
        guard o.responds(to: NSSelectorFromString(key)) else { return nil }
        guard let v = o.value(forKey: key) as? String, !v.isEmpty else { return nil }
        return v
    }

    /// معرّف بديل ثابت لكل تطبيق (للتثبيت كنسخة منفصلة) — نفس المعرّف كل مرة، حتى التحديث يستبدل نفس النسخة
    static func duplicateID(for bundle: String) -> String {
        var map = UserDefaults.standard.dictionary(forKey: "autoDuplicateIDs") as? [String: String] ?? [:]
        if let s = map[bundle] { return s }
        let id = AppModel.duplicateID(bundle)
        map[bundle] = id
        UserDefaults.standard.set(map, forKey: "autoDuplicateIDs")
        return id
    }

    /// iOS راح يرفض التثبيت: نفس المعرّف مثبت من فريق (شهادة) ثاني
    static func conflicts(_ bundleID: String, ourTeam: String) -> Bool {
        guard !ourTeam.isEmpty, case .installed(let i) = state(of: bundleID), let team = i.team else { return false }
        return team != ourTeam
    }
}
