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
    // v2: المفتاح اسم التطبيق (مثل تجميع النسخ بالمتجر) مو معرّف الحزمة بس — نسخ كثيرة تشترك بنفس المعرّف
    // (ريوك غرام وBeegram وInstagram++ كلها com.burbn.instagram)، فتحديث وحدة منها كان يضيع تحت الثانية.
    private static let snapshotKey = "catalogSnapshot2"     // مفتاح التطبيق → إصدار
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

    /// مفتاح "نفس التطبيق": نفس اللي يجمع بيه المتجر النسخ (الاسم بدون رقم الإصدار والوصف اللي بين أقواس)
    static func appKey(_ e: Entry) -> String {
        let base = VersionGrouping.baseName(e.name)
        return base.isEmpty ? "id|" + e.bundleID.lowercased() : base
    }

    /// يقارن القائمة الجديدة بالسابقة ويرسل الإشعارات. أول مرة يحفظ بس.
    @discardableResult
    static func compare(_ entries: [Entry]) -> (added: Int, updated: Int, first: Bool) {
        let d = UserDefaults.standard
        var current: [String: String] = [:]
        var info: [String: Entry] = [:]
        for e in entries where !e.bundleID.isEmpty && !e.version.isEmpty {
            let k = appKey(e)
            // نخلي أعلى إصدار لكل تطبيق
            if let old = current[k], old.compare(e.version, options: .numeric) != .orderedAscending { continue }
            current[k] = e.version; info[k] = e
        }
        let previous = d.dictionary(forKey: snapshotKey) as? [String: String] ?? [:]
        // نحفظ القديم ويّا الجديد: إذا سورس فشل مؤقتاً تطبيقاته ما تنحسب "جديدة" لما يرجع
        d.set(previous.merging(current) { _, new in new }, forKey: snapshotKey)
        guard !previous.isEmpty else { return (0, 0, true) }

        let mine = Set(d.stringArray(forKey: myAppsKey) ?? [])
        var added: [String] = []
        var updated: [String] = []
        for (k, v) in current {
            guard let old = previous[k] else { added.append(k); continue }
            if old != v, old.compare(v, options: .numeric) == .orderedAscending { updated.append(k) }
        }
        // ترتيب ثابت (الأحدث إصداراً ما يهم هنا، بس حتى ما تتغيّر الأسماء بكل مرة)
        added.sort(); updated.sort()
        let names = info.mapValues(\.name)
        let bundles = info.mapValues(\.bundleID)

        // قسم الإشعارات داخل التطبيق: كل جديد وتحديث (حتى لو إشعارات النظام مطفية)
        let now = Date()
        Inbox.record(
            added.prefix(60).map { InboxItem(id: "new|\($0)|\(current[$0] ?? "")", kind: .new, bundleID: bundles[$0] ?? "",
                                             name: names[$0] ?? $0, version: current[$0] ?? "", date: now) } +
            updated.prefix(60).map { InboxItem(id: "upd|\($0)|\(current[$0] ?? "")", kind: .update, bundleID: bundles[$0] ?? "",
                                               name: names[$0] ?? $0, version: current[$0] ?? "", date: now) }
        )

        if notifyNew, !added.isEmpty {
            let list = added.prefix(3).compactMap { names[$0] }
            if added.count == 1, let n = list.first {
                post(id: "new-\(added[0])", title: "تطبيق جديد في StrongStore", body: "أُضيف \(n). اضغط لفتحه.",
                     info: ["bundleID": bundles[added[0]] ?? "", "name": n])
            } else {
                post(id: "new-batch-\(added.count)", title: "أُضيف \(added.count) تطبيقًا جديدًا",
                     body: list.joined(separator: "، ") + (added.count > 3 ? " وغيرها." : "."), info: ["openInbox": true])
            }
        }
        if notifyUpdates, !updated.isEmpty {
            let mineUpdated = updated.filter { mine.contains(bundles[$0] ?? "") }
            // تحديث واحد: إشعار باسمه ورقم إصداره حتى لو مو من تطبيقاتك
            let single = updated.count == 1 ? updated : Array(mineUpdated.prefix(3))
            for k in single {
                let n = names[k] ?? k, v = current[k] ?? ""
                post(id: "upd-\(k)-\(v)", title: "تحديث جديد: \(n)", body: "الإصدار \(v) انضاف الآن في StrongStore. اضغط لفتحه.",
                     info: ["bundleID": bundles[k] ?? "", "name": n])
            }
            let rest = updated.filter { !single.contains($0) }
            if !rest.isEmpty {
                let sample = rest.prefix(3).map { (names[$0] ?? $0) + " " + (current[$0] ?? "") }
                post(id: "upd-batch-\(rest.joined().hashValue)", title: "تحديثات جديدة لـ \(rest.count) \(rest.count == 1 ? "تطبيق" : "تطبيقات")",
                     body: sample.joined(separator: "، ") + (rest.count > 3 ? " وغيرها." : "."),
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
        // بالتوازي حتى تخلص ضمن وقت مهمة الخلفية
        let fetched: [(Int, Data)] = await withTaskGroup(of: (Int, Data)?.self) { group in
            for (i, u) in urls.enumerated() {
                group.addTask {
                    var req = URLRequest(url: u); req.timeoutInterval = 20; req.cachePolicy = .reloadIgnoringLocalCacheData
                    guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
                    return (i, data)
                }
            }
            var r: [(Int, Data)] = []
            for await x in group { if let x { r.append(x) } }
            return r.sorted { $0.0 < $1.0 }
        }
        var out: [Entry] = []
        for (_, data) in fetched {
            guard let obj = try? JSONSerialization.jsonObject(with: data) else { continue }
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
