import SwiftUI
import AVFoundation
import CryptoKit

// فيديو المعاينة الأصلي من App Store (مثل اللي يشتغل بأعلى صفحة التطبيق هناك).
// iTunes Lookup ما يعطي روابط الفيديو، فنقرأها من صفحة التطبيق بموقع App Store (رابط HLS .m3u8).
// إذا ما إله فيديو أو ما اشتغل: تبقى الصور المتحركة (MotionMedia) مثل ما هي.

/// الجودة العالية → الملف الرئيسي (جودة تلقائية)، حتى المشغّل يرجع له إذا الجودة العالية علگت
final class VideoMasters {
    private static let lock = NSLock()
    private static var map: [URL: URL] = [:]
    static func remember(_ master: URL, for variant: URL) { lock.lock(); map[variant] = master; lock.unlock() }
    static func master(for variant: URL) -> URL? { lock.lock(); defer { lock.unlock() }; return map[variant] }
}

actor VideoLookup {
    static let shared = VideoLookup()
    private var memory: [String: URL?] = [:]
    private var inflight: [String: Task<URL?, Never>] = [:]
    private let defaults = UserDefaults.standard
    private let key = "previewVideos.v4" // v1 حفظ «ماكو فيديو» غلط، v2 حفظ رابط الجودة التلقائية

    func video(bundleID: String) async -> URL? {
        guard !bundleID.isEmpty else { return nil }
        if let m = memory[bundleID] { return m }
        // كاش على الجهاز: الموجود 3 أيام، وغير الموجود يوم واحد (حتى ما نعيد قراءة الصفحة كل مرة)
        if let saved = (defaults.dictionary(forKey: key) as? [String: [String: Any]])?[bundleID],
           let at = saved["at"] as? Double {
            let url = (saved["url"] as? String).flatMap(URL.init(string:))
            if let url, let m = (saved["master"] as? String).flatMap(URL.init(string:)) { VideoMasters.remember(m, for: url) }
            if Date().timeIntervalSince1970 - at < (url == nil ? 86400 : 3 * 86400) {
                memory[bundleID] = url
                return url
            }
        }
        if let t = inflight[bundleID] { return await t.value }
        let task = Task<URL?, Never> {
            guard let page = await StoreLookup.shared.info(bundleID: bundleID)?.pageURL,
                  let master = await Self.find(in: page) else { return nil }
            guard let best = await Self.bestVariant(of: master) else { return master }
            VideoMasters.remember(master, for: best)
            return best
        }
        inflight[bundleID] = task
        let url = await task.value
        inflight[bundleID] = nil
        memory[bundleID] = url
        var all = (defaults.dictionary(forKey: key) as? [String: [String: Any]]) ?? [:]
        if all.count > 400 { all.removeAll() }
        var entry: [String: Any] = ["at": Date().timeIntervalSince1970]
        if let url {
            entry["url"] = url.absoluteString
            if let m = VideoMasters.master(for: url) { entry["master"] = m.absoluteString }
        }
        all[bundleID] = entry
        defaults.set(all, forKey: key)
        return url
    }

    private static func find(in page: URL) async -> URL? {
        var r = URLRequest(url: page, timeoutInterval: 15)
        // لازم نطلب الصفحة كمتصفح كمبيوتر: بهوية آيفون الموقع يحوّل لتطبيق App Store (itms-appss://) وما يرجّع صفحة
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                   forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: r),
              ((resp as? HTTPURLResponse)?.statusCode ?? 200) < 400,
              let html = String(data: data, encoding: .utf8) else { return nil }
        return firstVideo(in: html)
    }

    /// ملف HLS الرئيسي فيه كل الجودات، والمشغّل يبدأ بالأضعف ويختار على حجم الإطار الصغير → صورة مشوشة.
    /// نختار نحن أعلى جودة لحد 1080p ونشغّلها مباشرة.
    static func bestVariant(of master: URL) async -> URL? {
        guard master.pathExtension.lowercased() == "m3u8",
              let (data, _) = try? await URLSession.shared.data(from: master),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return pickVariant(text, base: master)
    }

    static func pickVariant(_ playlist: String, base: URL) -> URL? {
        let lines = playlist.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var best: (score: Int, url: URL)?
        for (i, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            guard let uri = lines.dropFirst(i + 1).first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
                  let url = URL(string: uri, relativeTo: base)?.absoluteURL else { continue }
            var short = 0, bandwidth = 0
            if let r = line.range(of: "RESOLUTION=\\d+x\\d+", options: .regularExpression) {
                let wh = line[r].dropFirst("RESOLUTION=".count).split(separator: "x").compactMap { Int($0) }
                if wh.count == 2 { short = min(wh[0], wh[1]) }   // الضلع القصير: يصلح للعرضي والعمودي
            }
            if let r = line.range(of: "(?<![-A-Z])BANDWIDTH=\\d+", options: .regularExpression) {
                bandwidth = Int(line[r].split(separator: "=").last ?? "") ?? 0
            }
            // أكبر حجم لحد 1080p، وبنفس الحجم الأخف (أبل تعطي 1920 بأربع نسخ من 5 لـ 13 ميگابت:
            // الأثقل يوقف على أول إطار وينتظر التحميل). الأكبر من 1080 (4K) ينحسب بس إذا ماكو غيره
            let score = short <= 1080 ? short * 100_000_000 - bandwidth / 100 : -bandwidth
            if best == nil || score > best!.score { best = (score, url) }
        }
        return best?.url
    }

    /// أول رابط فيديو بالصفحة. الروابط تجي أحياناً مهرّبة داخل JSON (\/ أو /)
    static func firstVideo(in html: String) -> URL? {
        let text = html.replacingOccurrences(of: "\\u002F", with: "/").replacingOccurrences(of: "\\/", with: "/")
        // الأدق: "videoUrl" بقسم صور التطبيق نفسه (product_media)
        if let r = text.range(of: "\"videoUrl\":\"https://[^\"]+\"", options: .regularExpression) {
            let v = text[r].dropFirst("\"videoUrl\":\"".count).dropLast()
            if let u = URL(string: String(v)) { return u }
        }
        for ext in ["m3u8", "mp4"] {
            let pattern = "https://[^\"'\\s<>\\\\]+?\\.\(ext)"
            if let r = text.range(of: pattern, options: .regularExpression), let u = URL(string: String(text[r])) { return u }
        }
        return nil
    }
}

/// ملفات الفيديو محفوظة على الجهاز: أول مرة يشتغل من النت وينحفظ بالخلفية،
/// وبعدها يشتغل من الجهاز فورًا (بدون انتظار، وما ينعاد تحميله كل ما ترجع للصفحة).
/// جودة أبل الواحدة ملف MP4 واحد (الـ m3u8 بس يقسمه بـ BYTERANGE)، فنحفظ الملف نفسه.
final class VideoCache {
    static let shared = VideoCache()
    private let dir: URL
    private let lock = NSLock()
    private var inflight = Set<URL>()
    private let limit: Int64 = 400 << 20   // 400MB، الأقدم استعمالًا ينمسح أولاً

    private init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("PreviewVideos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func file(for url: URL) -> URL {
        let h = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(h + ".mp4")
    }

    /// الملف المحفوظ إذا موجود (ونحدّث تاريخه حتى ما ينمسح وهو مستعمل)
    func local(for url: URL) -> URL? {
        let f = file(for: url)
        guard FileManager.default.fileExists(atPath: f.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: f.path)
        return f
    }

    /// ينزّل الفيديو بالخلفية إذا مو محفوظ (مرة وحدة لكل رابط)
    func prefetch(_ url: URL) {
        guard url.pathExtension.lowercased() == "m3u8", local(for: url) == nil else { return }
        lock.lock()
        guard inflight.insert(url).inserted else { lock.unlock(); return }
        lock.unlock()
        Task.detached(priority: .utility) { [self] in
            defer { lock.lock(); inflight.remove(url); lock.unlock() }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let text = String(data: data, encoding: .utf8),
                  let mp4 = Self.singleFile(in: text, base: url),
                  let (tmp, resp) = try? await URLSession.shared.download(from: mp4),
                  ((resp as? HTTPURLResponse)?.statusCode ?? 200) < 400 else { return }
            let dest = file(for: url)
            try? FileManager.default.removeItem(at: dest)
            guard (try? FileManager.default.moveItem(at: tmp, to: dest)) != nil else { return }
            trim()
        }
    }

    /// إذا كل أجزاء الجودة من ملف MP4 واحد (EXT-X-MAP + BYTERANGE) نرجّع رابطه
    static func singleFile(in playlist: String, base: URL) -> URL? {
        let lines = playlist.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let map = lines.first(where: { $0.hasPrefix("#EXT-X-MAP:") }),
              let r = map.range(of: "URI=\"[^\"]+\"", options: .regularExpression) else { return nil }
        let uri = String(map[r].dropFirst(5).dropLast())
        let segments = Set(lines.filter { !$0.isEmpty && !$0.hasPrefix("#") })
        guard segments.isEmpty || segments == [uri] else { return nil }
        return URL(string: uri, relativeTo: base)?.absoluteURL
    }

    private func trim() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var items = files.compactMap { f -> (URL, Int64, Date)? in
            guard let v = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (f, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var total = items.reduce(0) { $0 + $1.1 }
        while total > limit, !items.isEmpty {
            let old = items.removeFirst()
            try? fm.removeItem(at: old.0); total -= old.1
        }
    }
}

/// فيديو صامت يعيد نفسه ويملي مكانه. يبين بس لما يجهز أول إطار (onReady)، حتى ما يطلع مربع أسود.
struct LoopingVideo: UIViewRepresentable {
    let url: URL
    var onReady: () -> Void = {}

    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.start(url: url, onReady: onReady)
        return v
    }

    func updateUIView(_ v: PlayerView, context: Context) {}

    static func dismantleUIView(_ v: PlayerView, coordinator: ()) { v.stop() }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var readyWatch: NSKeyValueObservation?
        private var observers: [NSObjectProtocol] = []
        private var watchdog: Timer?

        func start(url: URL, onReady: @escaping () -> Void) {
            // صوت التطبيق الافتراضي يوقف موسيقى المستخدم: نخليه يمتزج (إذا التنزيل بالخلفية غيّره، نتركه)
            let session = AVAudioSession.sharedInstance()
            if session.category == .soloAmbient { try? session.setCategory(.ambient, options: [.mixWithOthers]) }
            // محفوظ على الجهاز: يشتغل فورًا. مو محفوظ: يشتغل من النت وينحفظ للمرة الجاية
            let local = VideoCache.shared.local(for: url)
            if local == nil { VideoCache.shared.prefetch(url) }
            let item = AVPlayerItem(url: local ?? url)
            // بدون سقف: الجودة اختارها VideoLookup (لحد 1080p)
            item.preferredPeakBitRate = 0
            item.preferredMaximumResolution = .zero
            let p = AVQueuePlayer()
            p.isMuted = true
            p.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: p, templateItem: item)
            playerLayer.videoGravity = .resizeAspectFill
            playerLayer.player = p
            player = p
            readyWatch = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { layer, _ in
                if layer.isReadyForDisplay { DispatchQueue.main.async { onReady() } }
            }
            // يوقف بالخلفية ويرجع يشتغل من ترجع
            observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak p] _ in p?.pause() })
            observers.append(NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak p] _ in p?.play() })
            p.play()
            // إذا بعد 8 ثواني الفيديو ما تحرك (النت ما يلحق الجودة العالية): نرجع للجودة التلقائية
            guard local == nil else { return }
            let started = Date()
            watchdog = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
                guard let self, let p = self.player, p.currentTime().seconds < 1,
                      Date().timeIntervalSince(started) >= 7.9,
                      let master = VideoMasters.master(for: url), master != url else { return }
                self.stop()
                self.start(url: master, onReady: onReady)
            }
        }

        func stop() {
            watchdog?.invalidate(); watchdog = nil
            player?.pause()
            looper?.disableLooping()
            readyWatch?.invalidate()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            playerLayer.player = nil
            player = nil; looper = nil
        }
    }
}
