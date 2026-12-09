import SwiftUI
import AVFoundation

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
            let item = AVPlayerItem(url: url)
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
