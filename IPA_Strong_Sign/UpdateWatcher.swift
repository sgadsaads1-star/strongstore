import Foundation
import UIKit
import BackgroundTasks
import UserNotifications

/// وقت إضافي من النظام لما المستخدم يطلع من التطبيق أثناء التجهيز
enum BackgroundTime {
    static func begin(_ name: String) -> UIBackgroundTaskIdentifier {
        var id: UIBackgroundTaskIdentifier = .invalid
        id = UIApplication.shared.beginBackgroundTask(withName: name) {
            UIApplication.shared.endBackgroundTask(id)
        }
        return id
    }
    static func end(_ id: UIBackgroundTaskIdentifier) {
        guard id != .invalid else { return }
        DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(id) }
    }
}

/// يراقب السورس: تطبيق جديد أو تحديث → إشعار.
/// يشتغل عند فتح التطبيق، وبالخلفية عبر Background App Refresh (النظام يحدد التوقيت).
enum UpdateWatcher {
    static let taskID = "com.ipastrong.sign.refresh"
    private static let snapshotKey = "catalogSnapshot"      // bundle|اسم → إصدار
    private static let myAppsKey = "myBundleIDs"            // تطبيقات نزّلها أو وقّعها المستخدم

    static var notifyNew: Bool {
        get { UserDefaults.standard.object(forKey: "notifyNewApps") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notifyNewApps") }
    }
    static var notifyUpdates: Bool {
        get { UserDefaults.standard.object(forKey: "notifyUpdates") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notifyUpdates") }
    }

    /// يسجّل تطبيقاً استخدمه المستخدم حتى يوصله إشعار بتحديثه
    static func remember(bundleID: String) {
        guard !bundleID.isEmpty else { return }
        var s = Set(UserDefaults.standard.stringArray(forKey: myAppsKey) ?? [])
        s.insert(bundleID)
        UserDefaults.standard.set(Array(s), forKey: myAppsKey)
    }

    struct Entry { let bundleID: String; let name: String; let version: String }

    /// يقارن القائمة الجديدة بالسابقة ويرسل الإشعارات. أول مرة يحفظ بس.
    @discardableResult
    static func compare(_ entries: [Entry]) -> (added: Int, updated: Int, first: Bool) {
        let d = UserDefaults.standard
        var current: [String: String] = [:]
        var names: [String: String] = [:]
        for e in entries where !e.bundleID.isEmpty {
            let k = e.bundleID
            // نخلي أعلى إصدار لكل معرّف
            if let old = current[k], old.compare(e.version, options: .numeric) != .orderedAscending { continue }
            current[k] = e.version; names[k] = e.name
        }
        defer { d.set(current, forKey: snapshotKey) }
        guard let previous = d.dictionary(forKey: snapshotKey) as? [String: String], !previous.isEmpty else { return (0, 0, true) }

        let mine = Set(d.stringArray(forKey: myAppsKey) ?? [])
        var added: [String] = []
        var updated: [(String, String)] = []
        for (k, v) in current {
            guard let old = previous[k] else { added.append(k); continue }
            if old != v, old.compare(v, options: .numeric) == .orderedAscending { updated.append((k, v)) }
        }

        // قسم الإشعارات داخل التطبيق: كل جديد وتحديث (حتى لو إشعارات النظام مطفية)
        let now = Date()
        Inbox.record(
            added.prefix(60).map { InboxItem(id: "new|\($0)|\(current[$0] ?? "")", kind: .new, bundleID: $0,
                                             name: names[$0] ?? $0, version: current[$0] ?? "", date: now) } +
            updated.prefix(60).map { InboxItem(id: "upd|\($0.0)|\($0.1)", kind: .update, bundleID: $0.0,
                                               name: names[$0.0] ?? $0.0, version: $0.1, date: now) }
        )

        if notifyNew, !added.isEmpty {
            let list = added.prefix(3).compactMap { names[$0] }
            if added.count == 1, let n = list.first {
                post(id: "new-\(added[0])", title: "تطبيق جديد في StrongStore", body: "أُضيف \(n). اضغط لفتحه.",
                     info: ["bundleID": added[0], "name": n])
            } else {
                post(id: "new-batch-\(added.count)", title: "أُضيف \(added.count) تطبيقًا جديدًا",
                     body: list.joined(separator: "، ") + (added.count > 3 ? " وغيرها." : "."), info: ["openInbox": true])
            }
        }
        if notifyUpdates, !updated.isEmpty {
            let mineUpdated = updated.filter { mine.contains($0.0) }
            for (k, v) in mineUpdated.prefix(3) {
                post(id: "upd-\(k)-\(v)", title: "تحديث جديد: \(names[k] ?? k)", body: "الإصدار \(v) متاح الآن في StrongStore.",
                     info: ["bundleID": k, "name": names[k] ?? k])
            }
            let others = updated.count - min(3, mineUpdated.count)
            if others > 0 {
                let sample = updated.filter { !mine.contains($0.0) }.prefix(3).compactMap { names[$0.0] }
                post(id: "upd-batch-\(updated.count)", title: "تحديثات جديدة لـ \(others) تطبيقًا",
                     body: sample.isEmpty ? "افتح المتجر لعرض التحديثات." : sample.joined(separator: "، ") + (others > 3 ? " وغيرها." : "."),
                     info: ["openInbox": true])
            }
        }
        return (added.count, updated.count, false)
    }

    /// إشعار تجريبي بعد ثانيتين
    static func sendTest() {
        let c = UNMutableNotificationContent()
        c.title = "StrongStore"; c.body = "الإشعارات تعمل ✅ ستصلك التطبيقات الجديدة والتحديثات هنا."; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: c,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)))
    }

    /// حالة إذن الإشعارات
    static func authorization() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private static func post(id: String, title: String, body: String, info: [String: Any] = [:]) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        c.userInfo = info
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    // MARK: - الخلفية

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            schedule()
            let work = Task {
                let entries = await fetchEntries()
                if !entries.isEmpty { compare(entries) }
                task.setTaskCompleted(success: !entries.isEmpty)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: taskID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 2 * 60 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }

    /// قراءة خفيفة للسورسات (المعرّف + الاسم + الإصدار فقط)
    static func fetchEntries() async -> [Entry] {
        let user = UserDefaults.standard.stringArray(forKey: "userSources") ?? []
        let urls = ([Secrets.officialSource] + Secrets.builtInSources + user).compactMap(URL.init(string:))
        var out: [Entry] = []
        for u in urls {
            var req = URLRequest(url: u); req.timeoutInterval = 25; req.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let obj = try? JSONSerialization.jsonObject(with: data) else { continue }
            let apps = (obj as? [[String: Any]]) ?? ((obj as? [String: Any])?["apps"] as? [[String: Any]]) ?? []
            for a in apps {
                let v = (a["versions"] as? [[String: Any]])?.first ?? [:]
                let bundle = (a["bundleIdentifier"] as? String) ?? (a["bundleID"] as? String) ?? ""
                let version = (a["version"] as? String) ?? (v["version"] as? String) ?? ""
                out.append(Entry(bundleID: bundle, name: (a["name"] as? String) ?? bundle, version: version))
            }
        }
        return out
    }
}
