import Foundation
import Combine
import AVFoundation
#if canImport(ActivityKit)
import ActivityKit
#endif

// MARK: - حالة المهمة كما تظهر بالشريط

private struct BarState: Equatable {
    var progress: Double
    var status: String
    var finished: Bool
    var failed: Bool
    /// الشغل الأساسي خلص (التطبيق انسلّم لـ iOS) والتطبيق بس يتأكد من التثبيت:
    /// نسكّر الشريط فوراً بس نبقي التطبيق شغال بالخلفية لحد ما يخلص التأكد
    var quiet = false
    var busy: Bool { !finished }
}

private extension Job {
    var bar: BarState {
        switch stage {
        case .waiting: return BarState(progress: -1, status: "بالانتظار…", finished: false, failed: false)
        case .downloading: return BarState(progress: progress, status: "جارٍ التنزيل", finished: false, failed: false)
        case .preparing, .uploading: return BarState(progress: -1, status: "جارٍ التجهيز…", finished: false, failed: false)
        case .signing: return BarState(progress: -1, status: signingNote ?? "جارٍ التوقيع…", finished: false, failed: false)
        case .done: return BarState(progress: 1, status: signedFile == nil ? "اكتمل التنزيل" : "تم التوقيع", finished: true, failed: false)
        case .failed(let m), .installFailed(let m): return BarState(progress: progress, status: m, finished: true, failed: true)
        case .installing(let t):
            let sending = t.hasPrefix("جارٍ إرسال")
            let final = t.hasPrefix("تم التثبيت") || t.contains("تحقق من الشاشة")
            let handedOff = t.hasPrefix("تم التسليم")
            return BarState(progress: sending ? progress : -1, status: t, finished: final, failed: false, quiet: handedOff)
        }
    }
}

// MARK: - مدير الشرائط + إبقاء التطبيق شغال

/// يراقب مهام TransferCenter: لكل مهمة شريط بالجزيرة الديناميكية وشاشة القفل يتحدّث لحد ما تخلص،
/// ويبقي التطبيق شغال بالخلفية (صوت صامت) طول ما اكو مهمة شغالة — حتى التنزيل والتوقيع والشريط يكملون.
@MainActor
final class LiveDownloads {
    static let shared = LiveDownloads()
    private var bag: AnyCancellable?
    private var last: [String: (BarState, Date)] = [:]
    #if canImport(ActivityKit)
    private var activities: [String: Any] = [:]   // Activity<DownloadActivityAttributes> (محفوظة كـ Any بسبب التوافق مع iOS 16.0)
    #endif

    func start() {
        guard bag == nil else { return }
        bag = TransferCenter.shared.$jobs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] jobs in self?.sync(jobs) }
        // شرائط بقت من تشغيل سابق بدون مهمة: نسكّرها بعد ما ترجع المهام
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            self?.endOrphans()
        }
    }

    private func sync(_ jobs: [Job]) {
        let keys = Set(jobs.map(\.id))
        var anyBusy = false
        for j in jobs {
            let s = j.bar
            if s.busy { anyBusy = true }
            update(j, s)
        }
        // مهمة انحذفت من القائمة: نسكّر شريطها
        for k in Array(last.keys) where !keys.contains(k) {
            end(k, nil)
            last[k] = nil
        }
        KeepAlive.shared.set(anyBusy)
    }

    private func update(_ j: Job, _ s: BarState) {
        let prev = last[j.id]
        // تحديث كل ثانية بالأكثر، إلا إذا تغيّرت الحالة أو خلصت
        if let prev, prev.0 == s { return }
        if let prev, prev.0.status == s.status, prev.0.finished == s.finished, Date().timeIntervalSince(prev.1) < 1 { return }
        if prev?.0.finished == true && s.finished { last[j.id] = (s, Date()); return }
        // شريط مسكّر (انسلّم لـ iOS): ما نفتحه مرة ثانية لما تجي نتيجة التأكد
        if prev.map({ $0.0.quiet || $0.0.finished }) == true && (s.quiet || s.finished) { last[j.id] = (s, Date()); return }
        last[j.id] = (s, Date())
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        if s.quiet { end(j.id, s); return }
        let state = DownloadActivityAttributes.ContentState(progress: s.progress, status: s.status, finished: s.finished, failed: s.failed)
        if let a = activities[j.id] as? Activity<DownloadActivityAttributes> {
            Task {
                if s.finished {
                    await a.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(s.failed ? 15 : 4)))
                } else {
                    await a.update(ActivityContent(state: state, staleDate: nil))
                }
            }
            if s.finished { activities[j.id] = nil }
        } else if !s.finished {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let attrs = DownloadActivityAttributes(key: j.id, title: j.title)
            if let a = try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: nil), pushType: nil) {
                activities[j.id] = a
            }
        }
        #endif
    }

    private func end(_ key: String, _ s: BarState?) {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *), let a = activities.removeValue(forKey: key) as? Activity<DownloadActivityAttributes> else { return }
        Task { await a.end(nil, dismissalPolicy: .immediate) }
        #endif
    }

    private func endOrphans() {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        let live = Set(TransferCenter.shared.jobs.map(\.id))
        for a in Activity<DownloadActivityAttributes>.activities where activities[a.attributes.key] == nil {
            if live.contains(a.attributes.key) { activities[a.attributes.key] = a; continue }
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }
}

// MARK: - إبقاء التطبيق شغال بالخلفية

/// iOS يوقّف التطبيق بعد ثواني بالخلفية، فالتنزيل والتوقيع والشريط يوقفون.
/// الحل المستخدم بتطبيقات التوقيع: تشغيل صوت صامت (ما يوقّف موسيقاك ولا ينسمع) بس وقت ما اكو شغل.
final class KeepAlive {
    static let shared = KeepAlive()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var wanted = false
    /// الصوت الصامت شغال فعلاً (التطبيق ما راح يتوقف بالخلفية)
    var isActive: Bool { engine?.isRunning == true }
    private var observer: NSObjectProtocol?

    func set(_ on: Bool) {
        guard on != wanted else { return }
        wanted = on
        on ? start() : stop()
    }

    private func start() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch { return }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        guard format.sampleRate > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate)) else { return }
        buffer.frameLength = buffer.frameCapacity   // أصفار = صمت
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        do { try engine.start() } catch { return }
        player.play()
        self.engine = engine; self.player = player
        // مكالمة أو تطبيق ثاني قطع الصوت: نرجّعه لما ينتهي
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard let self, self.wanted,
                      let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
                self.stopEngine(); self.start()
            }
        }
    }

    private func stopEngine() {
        player?.stop(); engine?.stop()
        player = nil; engine = nil
    }

    private func stop() {
        stopEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
