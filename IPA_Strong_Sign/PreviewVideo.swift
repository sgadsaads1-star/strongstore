import SwiftUI
import AVFoundation

// فيديو المعاينة الأصلي من App Store (مثل اللي يشتغل بأعلى صفحة التطبيق هناك).
// iTunes Lookup ما يعطي روابط الفيديو، فنقرأها من صفحة التطبيق بموقع App Store (رابط HLS .m3u8).
// إذا ما إله فيديو أو ما اشتغل: تبقى الصور المتحركة (MotionMedia) مثل ما هي.

actor VideoLookup {
    static let shared = VideoLookup()
    private var memory: [String: URL?] = [:]
    private var inflight: [String: Task<URL?, Never>] = [:]
    private let defaults = UserDefaults.standard
    private let key = "previewVideos.v2" // v1 حفظ «ماكو فيديو» غلط لكل التطبيقات

    func video(bundleID: String) async -> URL? {
        guard !bundleID.isEmpty else { return nil }
        if let m = memory[bundleID] { return m }
        // كاش على الجهاز: الموجود 3 أيام، وغير الموجود يوم واحد (حتى ما نعيد قراءة الصفحة كل مرة)
        if let saved = (defaults.dictionary(forKey: key) as? [String: [String: Any]])?[bundleID],
           let at = saved["at"] as? Double {
            let url = (saved["url"] as? String).flatMap(URL.init(string:))
            if Date().timeIntervalSince1970 - at < (url == nil ? 86400 : 3 * 86400) {
                memory[bundleID] = url
                return url
            }
        }
        if let t = inflight[bundleID] { return await t.value }
        let task = Task<URL?, Never> {
            guard let page = await StoreLookup.shared.info(bundleID: bundleID)?.pageURL else { return nil }
            return await Self.find(in: page)
        }
        inflight[bundleID] = task
        let url = await task.value
        inflight[bundleID] = nil
        memory[bundleID] = url
        var all = (defaults.dictionary(forKey: key) as? [String: [String: Any]]) ?? [:]
        if all.count > 400 { all.removeAll() }
        var entry: [String: Any] = ["at": Date().timeIntervalSince1970]
        if let url { entry["url"] = url.absoluteString }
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

        func start(url: URL, onReady: @escaping () -> Void) {
            // صوت التطبيق الافتراضي يوقف موسيقى المستخدم: نخليه يمتزج (إذا التنزيل بالخلفية غيّره، نتركه)
            let session = AVAudioSession.sharedInstance()
            if session.category == .soloAmbient { try? session.setCategory(.ambient, options: [.mixWithOthers]) }
            let item = AVPlayerItem(url: url)
            item.preferredPeakBitRate = 4_000_000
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
        }

        func stop() {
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
