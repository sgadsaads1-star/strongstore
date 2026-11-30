import Foundation
import SwiftUI
import SafariServices
import Network
import UIKit
import Compression

// MARK: - Semi-Local OTA installation
//
// Signed IPA stays on the device and is streamed from http://127.0.0.1:8080/<UUID>.ipa.
// The only external dependency is the HTTPS manifest generator (api.palera.in/genPlist),
// which receives app metadata + the local URL only — never the IPA, .p12 or .mobileprovision.

enum InstallLinkError: Error { case invalidURL }

struct SemiLocalInstallLinks {
    static let host = "127.0.0.1"
    static let port = 8080

    let packageURL: URL
    let manifestURL: URL
    let installURL: URL

    init(sessionID: UUID, bundleID: String, appName: String, bundleVersion: String) throws {
        var payload = URLComponents()
        payload.scheme = "http"
        payload.host = Self.host
        payload.port = Self.port
        payload.path = "/\(sessionID.uuidString).ipa"
        guard let packageURL = payload.url else { throw InstallLinkError.invalidURL }

        var manifest = URLComponents()
        manifest.scheme = "https"
        manifest.host = "api.palera.in"
        manifest.path = "/genPlist"
        manifest.queryItems = [
            URLQueryItem(name: "bundleid", value: bundleID),
            URLQueryItem(name: "name", value: appName),
            URLQueryItem(name: "version", value: bundleVersion),
            URLQueryItem(name: "fetchurl", value: packageURL.absoluteString)
        ]
        // URLComponents leaves "&"-safe but not "+"-safe values; form parsers read "+" as space.
        manifest.percentEncodedQuery = manifest.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let manifestURL = manifest.url,
              let encodedManifest = manifestURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let installURL = URL(string: "itms-services://?action=download-manifest&url=\(encodedManifest)")
        else { throw InstallLinkError.invalidURL }

        self.packageURL = packageURL
        self.manifestURL = manifestURL
        self.installURL = installURL
    }
}

// MARK: - Metadata from the final signed IPA

struct SignedAppMetadata: Equatable {
    var name: String
    var bundleID: String
    var version: String
}

enum IPAMetadataError: LocalizedError {
    case unreadable, notZip, noInfoPlist, unsupportedCompression, badPlist, missingBundleID
    var errorDescription: String? {
        switch self {
        case .unreadable: return "تعذّر فتح ملف IPA."
        case .notZip: return "الملف ليس IPA صالحاً (ليس أرشيف ZIP)."
        case .noInfoPlist: return "لم يُعثر على Info.plist داخل Payload."
        case .unsupportedCompression: return "ضغط Info.plist غير مدعوم."
        case .badPlist: return "تعذّرت قراءة Info.plist."
        case .missingBundleID: return "Info.plist لا يحتوي CFBundleIdentifier."
        }
    }
}

/// Minimal ZIP central-directory reader: extracts only Payload/*.app/Info.plist without loading the IPA into RAM.
enum IPAMetadataReader {
    static func read(_ url: URL) throws -> SignedAppMetadata {
        guard let fh = try? FileHandle(forReadingFrom: url) else { throw IPAMetadataError.unreadable }
        defer { try? fh.close() }
        let size = try fh.seekToEnd()
        guard size >= 22 else { throw IPAMetadataError.notZip }

        // End of central directory (possibly followed by a comment up to 65535 bytes).
        let tailLen = min(size, 65_557)
        try fh.seek(toOffset: size - tailLen)
        let tail = try fh.read(upToCount: Int(tailLen)) ?? Data()
        guard let eocd = lastIndex(of: [0x50, 0x4b, 0x05, 0x06], in: tail) else { throw IPAMetadataError.notZip }
        var cdCount = UInt64(tail.u16(eocd + 10))
        var cdSize = UInt64(tail.u32(eocd + 12))
        var cdOffset = UInt64(tail.u32(eocd + 16))

        // ZIP64 (large IPAs > 4 GB or > 65535 entries).
        if cdOffset == 0xFFFF_FFFF || cdCount == 0xFFFF,
           eocd >= 20, tail.u32(eocd - 20) == 0x0706_4b50 {
            let loc = tail.u64(eocd - 20 + 8)
            try fh.seek(toOffset: loc)
            let z = try fh.read(upToCount: 56) ?? Data()
            guard z.count == 56, z.u32(0) == 0x0606_4b50 else { throw IPAMetadataError.notZip }
            cdCount = z.u64(32); cdSize = z.u64(40); cdOffset = z.u64(48)
        }
        guard cdSize < 64 * 1024 * 1024 else { throw IPAMetadataError.notZip }
        try fh.seek(toOffset: cdOffset)
        let cd = try fh.read(upToCount: Int(cdSize)) ?? Data()

        var p = 0
        for _ in 0..<cdCount {
            guard p + 46 <= cd.count, cd.u32(p) == 0x0201_4b50 else { break }
            let method = cd.u16(p + 10)
            var compSize = UInt64(cd.u32(p + 20))
            var uncompSize = UInt64(cd.u32(p + 24))
            let nameLen = Int(cd.u16(p + 28)), extraLen = Int(cd.u16(p + 30)), commentLen = Int(cd.u16(p + 32))
            var localOffset = UInt64(cd.u32(p + 42))
            let name = String(decoding: cd.subdata(in: p + 46 ..< p + 46 + nameLen), as: UTF8.self)
            // ZIP64 extra field.
            var e = p + 46 + nameLen
            let eEnd = e + extraLen
            while e + 4 <= eEnd {
                let id = cd.u16(e), len = Int(cd.u16(e + 2)); var q = e + 4
                if id == 0x0001 {
                    if uncompSize == 0xFFFF_FFFF { uncompSize = cd.u64(q); q += 8 }
                    if compSize == 0xFFFF_FFFF { compSize = cd.u64(q); q += 8 }
                    if localOffset == 0xFFFF_FFFF { localOffset = cd.u64(q) }
                }
                e += 4 + len
            }
            p = eEnd + commentLen

            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"), parts[2] == "Info.plist" else { continue }
            guard uncompSize < 16 * 1024 * 1024 else { throw IPAMetadataError.badPlist }

            try fh.seek(toOffset: localOffset)
            let lh = try fh.read(upToCount: 30) ?? Data()
            guard lh.count == 30, lh.u32(0) == 0x0403_4b50 else { throw IPAMetadataError.notZip }
            try fh.seek(toOffset: localOffset + 30 + UInt64(lh.u16(26)) + UInt64(lh.u16(28)))
            let raw = try fh.read(upToCount: Int(compSize)) ?? Data()
            let plistData: Data
            switch method {
            case 0: plistData = raw
            case 8: plistData = try inflate(raw, expected: Int(uncompSize))
            default: throw IPAMetadataError.unsupportedCompression
            }
            return try parse(plistData, fallbackName: String(parts[1].dropLast(4)))
        }
        throw IPAMetadataError.noInfoPlist
    }

    static func parse(_ data: Data, fallbackName: String) throws -> SignedAppMetadata {
        guard let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw IPAMetadataError.badPlist }
        guard let bundleID = dict["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { throw IPAMetadataError.missingBundleID }
        let name = (dict["CFBundleDisplayName"] as? String).nonEmpty
            ?? (dict["CFBundleName"] as? String).nonEmpty ?? fallbackName
        // Prefer the bundle version (CFBundleVersion), consistently.
        let version = (dict["CFBundleVersion"] as? String).nonEmpty
            ?? (dict["CFBundleShortVersionString"] as? String).nonEmpty ?? "1.0"
        return SignedAppMetadata(name: name, bundleID: bundleID, version: version)
    }

    private static func inflate(_ input: Data, expected: Int) throws -> Data {
        let capacity = max(expected, 1)
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                          nil, COMPRESSION_ZLIB) // COMPRESSION_ZLIB = raw DEFLATE
            }
        }
        guard written == expected else { throw IPAMetadataError.unsupportedCompression }
        return out.prefix(written)
    }

    private static func lastIndex(of sig: [UInt8], in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        var i = data.count - 22
        while i >= 0 {
            if data[data.startIndex + i] == sig[0], data[data.startIndex + i + 1] == sig[1],
               data[data.startIndex + i + 2] == sig[2], data[data.startIndex + i + 3] == sig[3] { return i }
            i -= 1
        }
        return nil
    }
}

private extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let s = self?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}

private extension Data {
    func u16(_ o: Int) -> UInt16 { UInt16(self[startIndex + o]) | UInt16(self[startIndex + o + 1]) << 8 }
    func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }
    func u64(_ o: Int) -> UInt64 { UInt64(u32(o)) | UInt64(u32(o + 4)) << 32 }
}

// MARK: - Loopback HTTP server (Network.framework, no third-party dependency)

/// Serves exactly one file at /<UUID>.ipa and a tiny /install page, bound to 127.0.0.1 only.
final class LoopbackPackageServer {
    struct Progress { var bytesSent: Int64; var total: Int64 }

    let fileURL: URL
    let fileSize: Int64
    let packagePath: String
    let installPageHTML: String
    var onRequest: (() -> Void)?
    var onProgress: ((Progress) -> Void)?
    var onFinished: (() -> Void)?

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let queue = DispatchQueue(label: "ipastrong.loopback-server")
    private var sentTotal: Int64 = 0

    init(fileURL: URL, sessionID: UUID, installPageHTML: String) throws {
        self.fileURL = fileURL
        self.packagePath = "/\(sessionID.uuidString).ipa"
        self.installPageHTML = installPageHTML
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        self.fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Starts listening on 127.0.0.1:8080 and resolves once the listener is `.ready`.
    func start(timeout: TimeInterval = 5) async throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(SemiLocalInstallLinks.host),
                                                 port: NWEndpoint.Port(rawValue: UInt16(SemiLocalInstallLinks.port))!)
        params.acceptLocalOnly = true
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            let finish: (Result<Void, Error>) -> Void = { r in
                guard !resumed else { return }; resumed = true; cont.resume(with: r)
            }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.success(()))
                case .failed(let err): finish(.failure(InstallError.portUnavailable(err.localizedDescription)))
                case .waiting(let err): finish(.failure(InstallError.portUnavailable(err.localizedDescription)))
                case .cancelled: finish(.failure(InstallError.cancelled))
                default: break
                }
            }
            listener.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(.failure(InstallError.portUnavailable("انتهت مهلة تشغيل الخادم")))
            }
        }
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel(); listener = nil
            connections.values.forEach { $0.cancel() }
            connections.removeAll()
        }
    }

    // MARK: connection handling

    private func accept(_ conn: NWConnection) {
        // Defence in depth: only loopback peers.
        if case let .hostPort(host, _) = conn.endpoint {
            let loopback: Bool
            switch host {
            case .ipv4(let a): loopback = a.isLoopback
            case .ipv6(let a): loopback = a.isLoopback
            default: loopback = false
            }
            guard loopback else { conn.cancel(); return }
        }
        let id = ObjectIdentifier(conn)
        connections[id] = conn
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.queue.async { self?.connections[id] = nil }
            default: break
            }
        }
        conn.start(queue: queue)
        readRequest(conn, buffer: Data())
    }

    private func readRequest(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(conn, head: String(decoding: buf[..<end.lowerBound], as: UTF8.self))
            } else if error != nil || complete || buf.count > 32 * 1024 {
                conn.cancel()
            } else {
                self.readRequest(conn, buffer: buf)
            }
        }
    }

    private func handle(_ conn: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return respond(conn, status: "400 Bad Request", body: "") }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1].split(separator: "?").first ?? "")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let c = line.firstIndex(of: ":") {
                headers[line[..<c].lowercased()] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            }
        }
        guard method == "GET" || method == "HEAD" else {
            return respond(conn, status: "405 Method Not Allowed", body: "", extra: ["Allow": "GET, HEAD"])
        }

        if path == "/install" {
            let body = Data(installPageHTML.utf8)
            return respond(conn, status: "200 OK", body: method == "HEAD" ? "" : installPageHTML,
                           extra: ["Content-Type": "text/html; charset=utf-8", "Content-Length": "\(body.count)"])
        }
        guard path == packagePath else { return respond(conn, status: "404 Not Found", body: "Not Found") }

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return respond(conn, status: "410 Gone", body: "Gone")
        }

        var start: Int64 = 0, end: Int64 = fileSize - 1, status = "200 OK"
        if let range = headers["range"] {
            guard let r = Self.parseRange(range, size: fileSize) else {
                return respond(conn, status: "416 Range Not Satisfiable", body: "",
                               extra: ["Content-Range": "bytes */\(fileSize)"])
            }
            (start, end, status) = (r.0, r.1, "206 Partial Content")
        }
        let length = fileSize == 0 ? 0 : end - start + 1
        var h = ["Content-Type": "application/octet-stream",
                 "Content-Length": "\(length)",
                 "Accept-Ranges": "bytes",
                 "Cache-Control": "no-store"]
        if status.hasPrefix("206") { h["Content-Range"] = "bytes \(start)-\(end)/\(fileSize)" }

        let header = Self.headerData(status: status, headers: h)
        if method == "HEAD" {
            conn.send(content: header, completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        DispatchQueue.main.async { self.onRequest?() }
        conn.send(content: header, completion: .contentProcessed { [weak self] err in
            guard let self, err == nil else { conn.cancel(); return }
            guard let fh = try? FileHandle(forReadingFrom: self.fileURL) else { conn.cancel(); return }
            do { try fh.seek(toOffset: UInt64(start)) } catch { try? fh.close(); conn.cancel(); return }
            self.stream(conn, fh: fh, remaining: length)
        })
    }

    /// Streams in 256 KB chunks; never holds the full IPA in memory.
    private func stream(_ conn: NWConnection, fh: FileHandle, remaining: Int64) {
        guard remaining > 0 else {
            try? fh.close()
            conn.send(content: nil, contentContext: .finalMessage, isComplete: true,
                      completion: .contentProcessed { _ in conn.cancel() })
            DispatchQueue.main.async { self.onFinished?() }
            return
        }
        let chunk = Int(min(remaining, 256 * 1024))
        let data: Data
        do { data = try fh.read(upToCount: chunk) ?? Data() } catch { try? fh.close(); conn.cancel(); return }
        guard !data.isEmpty else { try? fh.close(); conn.cancel(); return }
        conn.send(content: data, completion: .contentProcessed { [weak self] err in
            guard let self, err == nil else { try? fh.close(); conn.cancel(); return }
            self.sentTotal += Int64(data.count)
            let p = Progress(bytesSent: min(self.sentTotal, self.fileSize), total: self.fileSize)
            DispatchQueue.main.async { self.onProgress?(p) }
            self.stream(conn, fh: fh, remaining: remaining - Int64(data.count))
        })
    }

    private func respond(_ conn: NWConnection, status: String, body: String, extra: [String: String] = [:]) {
        var h = extra
        let b = Data(body.utf8)
        if h["Content-Length"] == nil { h["Content-Length"] = "\(b.count)" }
        if h["Content-Type"] == nil { h["Content-Type"] = "text/plain; charset=utf-8" }
        var out = Self.headerData(status: status, headers: h)
        out.append(b)
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }

    private static func headerData(status: String, headers: [String: String]) -> Data {
        var s = "HTTP/1.1 \(status)\r\nConnection: close\r\n"
        for (k, v) in headers { s += "\(k): \(v)\r\n" }
        s += "\r\n"
        return Data(s.utf8)
    }

    /// Single byte range: "bytes=a-b", "bytes=a-", "bytes=-n".
    static func parseRange(_ value: String, size: Int64) -> (Int64, Int64)? {
        guard size > 0, value.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = value.dropFirst(6).split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        let bits = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard bits.count == 2 else { return nil }
        if bits[0].isEmpty {
            guard let n = Int64(bits[1]), n > 0 else { return nil }
            return (max(0, size - n), size - 1)
        }
        guard let a = Int64(bits[0]), a < size else { return nil }
        let b = bits[1].isEmpty ? size - 1 : min(Int64(bits[1]) ?? -1, size - 1)
        guard b >= a else { return nil }
        return (a, b)
    }
}

// MARK: - Coordinator

enum InstallError: LocalizedError, Equatable {
    case missingFile, portUnavailable(String), serverUnreachable, manifestUnavailable(String),
         cannotOpenInstaller, cancelled, timedOut
    var errorDescription: String? {
        switch self {
        case .missingFile: return "ملف IPA الموقّع غير موجود على الجهاز."
        case .portUnavailable(let d): return "المنفذ 8080 مشغول أو تعذّر تشغيل الخادم المحلي (\(d)). أغلق التطبيقات الأخرى وأعد المحاولة."
        case .serverUnreachable: return "الخادم المحلي لا يستجيب على 127.0.0.1:8080."
        case .manifestUnavailable(let d): return "تعذّر الوصول لمولّد الـ manifest (api.palera.in): \(d). تحقق من الاتصال بالإنترنت."
        case .cannotOpenInstaller: return "النظام رفض فتح رابط التثبيت. استخدم زر التثبيت في الصفحة المحلية."
        case .cancelled: return "تم إلغاء التثبيت."
        case .timedOut: return "انتهت المهلة: لم يطلب iOS الملف. تأكد أنك وافقت على نافذة التثبيت ثم أعد المحاولة."
        }
    }
}

enum InstallPhase: Equatable {
    case idle
    case preparingServer
    case readyToInstall
    case waitingForIOS
    case sending(Double)
    case handedOff
    case failed(String)
    case cancelled

    var label: String {
        switch self {
        case .idle: return "جاهز"
        case .preparingServer: return "تجهيز الخادم المحلي…"
        case .readyToInstall: return "جاهز للتثبيت"
        case .waitingForIOS: return "بانتظار iOS… وافق على نافذة التثبيت"
        case .sending(let p): return "إرسال IPA… \(Int(p * 100))%"
        case .handedOff: return "تم التسليم لـ iOS — تحقق من الشاشة الرئيسية"
        case .failed(let m): return m
        case .cancelled: return "تم الإلغاء"
        }
    }
    var isBusy: Bool {
        switch self {
        case .preparingServer, .readyToInstall, .waitingForIOS, .sending: return true
        default: return false
        }
    }
}

/// Long-lived owner of the embedded server for one installation session at a time.
@MainActor final class InstallCoordinator: ObservableObject {
    static let shared = InstallCoordinator()

    @Published private(set) var phase: InstallPhase = .idle
    @Published private(set) var metadata: SignedAppMetadata?
    @Published private(set) var activeFile: URL?
    @Published var fallbackPageURL: URL?

    private var server: LoopbackPackageServer?
    private var links: SemiLocalInstallLinks?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var timeoutWork: Task<Void, Never>?
    private var expiryWork: Task<Void, Never>?

    /// Waiting for iOS to request the IPA after the system prompt.
    var requestTimeout: TimeInterval = 180
    /// Session lifetime after which the server is torn down.
    var sessionLifetime: TimeInterval = 15 * 60

    /// Entry point called after signing succeeds with the final signed IPA path.
    func install(signedIPA url: URL) async {
        cleanup() // repeat tap / stale session: never run two servers
        activeFile = url
        phase = .preparingServer
        do {
            guard FileManager.default.fileExists(atPath: url.path) else { throw InstallError.missingFile }
            let meta = try IPAMetadataReader.read(url)
            metadata = meta

            let sessionID = UUID()
            let links = try SemiLocalInstallLinks(sessionID: sessionID, bundleID: meta.bundleID,
                                                  appName: meta.name, bundleVersion: meta.version)
            self.links = links

            let server = try LoopbackPackageServer(fileURL: url, sessionID: sessionID,
                                                   installPageHTML: Self.installPage(links.installURL, name: meta.name))
            server.onRequest = { [weak self] in
                guard let self else { return }
                self.timeoutWork?.cancel()
                if case .waitingForIOS = self.phase { self.phase = .sending(0) }
                if case .readyToInstall = self.phase { self.phase = .sending(0) }
            }
            server.onProgress = { [weak self] p in
                guard let self, p.total > 0 else { return }
                if case .handedOff = self.phase { return }
                self.phase = .sending(Double(p.bytesSent) / Double(p.total))
            }
            server.onFinished = { [weak self] in self?.phase = .handedOff }
            self.server = server

            beginBackgroundTime()
            try await server.start()
            try await verifyReachable(path: links.packageURL.path)
            try await verifyManifestProvider(links.manifestURL)

            phase = .readyToInstall
            scheduleExpiry()
            await openInstaller()
        } catch is CancellationError {
            fail(.cancelled)
        } catch let e as InstallError {
            fail(e)
        } catch {
            fail(nil, message: error.localizedDescription)
        }
    }

    func openInstaller() async {
        guard let links else { return }
        let opened = await UIApplication.shared.open(links.installURL)
        if opened {
            phase = .waitingForIOS
            scheduleRequestTimeout()
        } else {
            // Fallback: local page with an explicit Install button, shown in Safari view.
            fallbackPageURL = URL(string: "http://\(SemiLocalInstallLinks.host):\(SemiLocalInstallLinks.port)/install")
            phase = .readyToInstall
        }
    }

    func cancel() {
        guard activeFile != nil || phase.isBusy else { return }
        cleanup()
        phase = .cancelled
    }

    func reset() {
        cleanup()
        phase = .idle
        metadata = nil
        activeFile = nil
    }

    // MARK: private

    private func fail(_ e: InstallError?, message: String? = nil) {
        cleanup()
        phase = e == .cancelled ? .cancelled : .failed(message ?? e?.errorDescription ?? "خطأ غير معروف")
    }

    private func cleanup() {
        timeoutWork?.cancel(); timeoutWork = nil
        expiryWork?.cancel(); expiryWork = nil
        server?.stop(); server = nil
        links = nil
        fallbackPageURL = nil
        endBackgroundTime()
    }

    private func scheduleRequestTimeout() {
        timeoutWork?.cancel()
        let t = requestTimeout
        timeoutWork = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(t * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if case .waitingForIOS = self.phase { self.fail(.timedOut) }
        }
    }

    private func scheduleExpiry() {
        expiryWork?.cancel()
        let t = sessionLifetime
        expiryWork = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(t * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if case .handedOff = self.phase { self.cleanup() } else { self.fail(.timedOut) }
        }
    }

    private func beginBackgroundTime() {
        endBackgroundTime()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "SemiLocalInstall") { [weak self] in
            Task { @MainActor in self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    /// Raw TCP HEAD request over loopback (avoids needing any ATS exception for the app itself).
    private func verifyReachable(path: String) async throws {
        let conn = NWConnection(host: NWEndpoint.Host(SemiLocalInstallLinks.host),
                                port: NWEndpoint.Port(rawValue: UInt16(SemiLocalInstallLinks.port))!, using: .tcp)
        let q = DispatchQueue(label: "ipastrong.probe")
        let ok: Bool = await withCheckedContinuation { cont in
            var done = false
            let finish: (Bool) -> Void = { v in guard !done else { return }; done = true; conn.cancel(); cont.resume(returning: v) }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let req = "HEAD \(path) HTTP/1.1\r\nHost: \(SemiLocalInstallLinks.host)\r\nConnection: close\r\n\r\n"
                    conn.send(content: Data(req.utf8), completion: .contentProcessed { _ in
                        conn.receive(minimumIncompleteLength: 12, maximumLength: 1024) { data, _, _, _ in
                            let s = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                            finish(s.hasPrefix("HTTP/1.1 200"))
                        }
                    })
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            conn.start(queue: q)
            q.asyncAfter(deadline: .now() + 4) { finish(false) }
        }
        if !ok { throw InstallError.serverUnreachable }
    }

    /// Confirms the HTTPS manifest provider answers with a plist referencing our exact local URL.
    private func verifyManifestProvider(_ url: URL) async throws {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "GET"
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                throw InstallError.manifestUnavailable("HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
            }
            guard let fetch = links?.packageURL.absoluteString,
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let items = plist["items"] as? [[String: Any]],
                  let assets = items.first?["assets"] as? [[String: Any]],
                  assets.contains(where: { ($0["url"] as? String) == fetch })
            else { throw InstallError.manifestUnavailable("استجابة manifest غير صالحة") }
        } catch let e as InstallError {
            throw e
        } catch {
            throw InstallError.manifestUnavailable(error.localizedDescription)
        }
    }

    static func installPage(_ itms: URL, name: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
             .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "'", with: "&#39;")
        }
        return """
        <!DOCTYPE html>
        <html lang="ar" dir="rtl">
        <head>
          <meta charset="UTF-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>Install App</title>
          <style>body{font-family:-apple-system;background:#0e1320;color:#fff;text-align:center;padding:48px 16px}
          a{display:inline-block;margin-top:24px;padding:14px 28px;border-radius:14px;background:#3aa6ff;color:#fff;text-decoration:none;font-weight:600}</style>
        </head>
        <body>
          <h1>جاهز للتثبيت</h1>
          <p>\(esc(name))</p>
          <a href="\(esc(itms.absoluteString))">Install App</a>
        </body>
        </html>
        """
    }
}

// MARK: - UI


struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

/// Single Install action for a signed IPA, with live status.
struct InstallPanel: View {
    @ObservedObject private var coordinator = InstallCoordinator.shared
    let signedIPA: URL?

    private var isThisFile: Bool { coordinator.activeFile == signedIPA }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                guard let signedIPA else { return }
                Task { await coordinator.install(signedIPA: signedIPA) }
            } label: {
                Label("تثبيت", systemImage: "arrow.down.app.fill")
                    .frame(maxWidth: .infinity).padding(16)
            }
            .buttonStyle(.borderedProminent)
            .disabled(signedIPA == nil || (coordinator.phase.isBusy && isThisFile))

            if isThisFile, coordinator.phase != .idle {
                if let meta = coordinator.metadata {
                    Text("\(meta.name) • \(meta.bundleID) • \(meta.version)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack {
                    if coordinator.phase.isBusy { ProgressView() }
                    Text(coordinator.phase.label).font(.subheadline)
                        .foregroundStyle(isError ? .red : .primary)
                }
                if case .sending(let p) = coordinator.phase { ProgressView(value: p) }
                if coordinator.phase.isBusy {
                    Button("إلغاء", role: .destructive) { coordinator.cancel() }
                }
                if case .readyToInstall = coordinator.phase, coordinator.fallbackPageURL == nil {
                    Button("فتح نافذة التثبيت مرة أخرى") { Task { await coordinator.openInstaller() } }
                }
                if case .waitingForIOS = coordinator.phase {
                    Text("أبقِ التطبيق مفتوحاً حتى يبدأ التنزيل.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: Binding(get: { coordinator.fallbackPageURL != nil && isThisFile },
                                    set: { if !$0 { coordinator.fallbackPageURL = nil } })) {
            if let url = coordinator.fallbackPageURL { SafariView(url: url) }
        }
    }

    private var isError: Bool { if case .failed = coordinator.phase { return true }; return false }
}
