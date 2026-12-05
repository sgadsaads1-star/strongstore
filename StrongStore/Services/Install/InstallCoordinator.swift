import Foundation
import UIKit

/// Owns one install session at a time: sign → local server → manifest → iOS.
/// Long-lived (app-wide) so the server is not torn down while iOS downloads.
@MainActor
final class InstallCoordinator: ObservableObject {
    enum State: Equatable {
        case idle
        case downloading(Double)
        case verifying, extracting, signing, packaging
        case preparingServer
        case readyToInstall
        case waitingForIOS
        case sending(Double)
        case handedOff
        case signedOnly
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var currentTitle: String = ""

    private var server: LocalIPAServer?
    private var package: SignedPackage?
    private var links: InstallLinks?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var expiry: Task<Void, Never>?

    var isBusy: Bool {
        switch state { case .idle, .handedOff, .failed, .readyToInstall, .signedOnly: return false; default: return true }
    }

    /// Store "تحميل وتثبيت مباشر": download → sign → install.
    func install(title: String, url: URL, sha256: String?, size: Int?, certificates: CertificateStore) async {
        await perform(title: title, certificates: certificates) { paths, progress in
            try await Signer().run(downloadURL: url, expectedSHA256: sha256, expectedSize: size,
                                   certificate: paths, progress: progress)
        }
    }

    /// Library "توقيع": sign a local IPA with overrides; install only if asked.
    func signLocal(title: String, ipa: URL, options: SignOptions, install: Bool,
                   certificates: CertificateStore, onSigned: @escaping @MainActor (SignedPackage) -> Void = { _ in }) async {
        await perform(title: title, certificates: certificates, install: install, onSigned: onSigned) { paths, progress in
            try await Signer().runLocal(ipa: ipa, certificate: paths, options: options, progress: progress)
        }
    }

    private func perform(title: String, certificates: CertificateStore, install: Bool = true,
                         onSigned: @escaping @MainActor (SignedPackage) -> Void = { _ in },
                         work: @escaping ((p12: String, provision: String, password: String),
                                          @escaping (Signer.Stage) -> Void) async throws -> SignedPackage) async {
        guard !isBusy else { return }
        cleanup()
        currentTitle = title
        guard let cert = certificates.defaultCertificate else { return fail(SignError.noCertificate) }

        beginBackground()
        do {
            let paths = try certificates.paths(for: cert)
            let pkg = try await work(paths) { [weak self] stage in
                Task { @MainActor in self?.apply(stage) }
            }
            package = pkg
            onSigned(pkg)
            if install {
                try await serve(pkg)
            } else {
                state = .signedOnly
                endBackground()
            }
        } catch {
            fail(error)
        }
    }

    /// Re-open the iOS prompt for the current session (user tapped Install again).
    func openInstallPrompt() {
        guard let links else { return }
        state = .waitingForIOS
        UIApplication.shared.open(links.installURL) { [weak self] opened in
            Task { @MainActor in
                if !opened { self?.state = .failed("ما گدر iOS يفتح رابط التثبيت.") }
            }
        }
    }

    func cancel() {
        cleanup()
        state = .idle
    }

    // MARK: - Private

    private func serve(_ pkg: SignedPackage) async throws {
        state = .preparingServer
        let session = UUID()
        let srv = try LocalIPAServer(fileURL: pkg.ipaURL, sessionID: session)
        srv.onEvent = { [weak self] e in
            Task { @MainActor in self?.serverEvent(e) }
        }
        do { try await srv.start() } catch LocalIPAServer.ServerError.portInUse {
            throw NSError(domain: "install", code: 1, userInfo: [NSLocalizedDescriptionKey: "المنفذ 8080 مشغول. سكّر التطبيقات الثانية وحاول مرة ثانية."])
        }
        server = srv

        let l = try InstallLinks(sessionID: session, bundleID: pkg.bundleID, appName: pkg.name,
                                 bundleVersion: pkg.version)
        guard await Self.localRouteWorks(l.packageURL) else {
            throw NSError(domain: "install", code: 2, userInfo: [NSLocalizedDescriptionKey: "السيرفر المحلي ما اشتغل."])
        }
        links = l
        state = .readyToInstall

        // Session expires after 15 minutes.
        expiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
            await MainActor.run { self?.cleanup() }
        }
        openInstallPrompt()
    }

    private func serverEvent(_ e: LocalIPAServer.Event) {
        switch e {
        case .requested: if case .waitingForIOS = state { state = .sending(0) }
        case .bytesSent(let s, let t): state = .sending(t > 0 ? Double(s) / Double(t) : 0)
        case .finished: state = .handedOff; endBackground()
        case .failed(let m): if case .sending = state { state = .failed("انقطع الإرسال لـ iOS: \(m)") }
        }
    }

    private func apply(_ s: Signer.Stage) {
        switch s {
        case .downloading(let p): state = .downloading(p)
        case .verifying: state = .verifying
        case .extracting: state = .extracting
        case .signing: state = .signing
        case .packaging: state = .packaging
        }
    }

    private func fail(_ error: Error) {
        state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        cleanup(keepState: true)
    }

    private func cleanup(keepState: Bool = false) {
        expiry?.cancel(); expiry = nil
        server?.stop(); server = nil
        if let pkg = package { try? FileManager.default.removeItem(at: pkg.workDir) }
        package = nil
        links = nil
        endBackground()
    }

    private func beginBackground() {
        endBackground()
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "install") { [weak self] in
            Task { @MainActor in self?.endBackground() }
        }
    }

    private func endBackground() {
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid }
    }

    private static func localRouteWorks(_ url: URL) async -> Bool {
        var req = URLRequest(url: url, timeoutInterval: 3)
        req.httpMethod = "HEAD"
        let resp = try? await URLSession.shared.data(for: req).1 as? HTTPURLResponse
        return resp?.statusCode == 200
    }
}
