import Foundation
import Network

/// Minimal HTTP/1.1 server for one signed IPA.
/// - Binds to 127.0.0.1 only, so other devices on the Wi-Fi cannot reach it.
/// - Serves exactly one path (/<session>.ipa); everything else is 404.
/// - GET and HEAD, Content-Length, single Range (206). Streams from disk in chunks.
final class LocalIPAServer {
    enum ServerError: Error { case portInUse, failed(String) }

    enum Event { case requested, bytesSent(Int64, Int64), finished, failed(String) }

    private let fileURL: URL
    private let path: String
    private let fileSize: Int64
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "strongstore.localserver")
    private let chunk = 256 * 1024
    var onEvent: ((Event) -> Void)?

    init(fileURL: URL, sessionID: UUID) throws {
        self.fileURL = fileURL
        self.path = "/\(sessionID.uuidString.lowercased()).ipa"
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        self.fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Resolves once the listener is actually ready, or throws.
    func start() async throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(InstallLinks.port))!)
        let listener: NWListener
        do { listener = try NWListener(using: params) } catch { throw ServerError.portInUse }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] c in self?.accept(c) }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready: resumed = true; cont.resume()
                case .failed(let e):
                    resumed = true
                    if case .posix(let code) = e, code == .EADDRINUSE { cont.resume(throwing: ServerError.portInUse) }
                    else { cont.resume(throwing: ServerError.failed("\(e)")) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - Connections

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            guard let self, let data, let head = String(data: data, encoding: .utf8) else { c.cancel(); return }
            self.handle(head, on: c)
        }
    }

    private func handle(_ head: String, on c: NWConnection) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { return send(400, on: c) }
        let method = String(parts[0]), target = String(parts[1])
        guard method == "GET" || method == "HEAD" else { return send(405, on: c) }
        guard target == path else { return send(404, on: c) }

        var start: Int64 = 0, end: Int64 = fileSize - 1, partial = false
        if let range = lines.first(where: { $0.lowercased().hasPrefix("range:") }) {
            guard let r = Self.parseRange(range, size: fileSize) else { return send(416, on: c, extra: "Content-Range: bytes */\(fileSize)\r\n") }
            (start, end, partial) = (r.0, r.1, true)
        }
        let length = end - start + 1
        var header = "HTTP/1.1 \(partial ? "206 Partial Content" : "200 OK")\r\n"
        header += "Content-Type: application/octet-stream\r\nContent-Length: \(length)\r\nAccept-Ranges: bytes\r\nConnection: close\r\n"
        if partial { header += "Content-Range: bytes \(start)-\(end)/\(fileSize)\r\n" }
        header += "\r\n"

        onEvent?(.requested)
        c.send(content: header.data(using: .utf8), completion: .contentProcessed { [weak self] err in
            guard let self, err == nil else { c.cancel(); return }
            if method == "HEAD" { c.cancel(); return }
            guard let fh = try? FileHandle(forReadingFrom: self.fileURL) else { c.cancel(); return }
            try? fh.seek(toOffset: UInt64(start))
            self.pump(fh, remaining: length, sent: 0, total: length, on: c)
        })
    }

    private func pump(_ fh: FileHandle, remaining: Int64, sent: Int64, total: Int64, on c: NWConnection) {
        guard remaining > 0 else {
            try? fh.close(); onEvent?(.finished)
            c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            return
        }
        let n = Int(min(Int64(chunk), remaining))
        let data = (try? fh.read(upToCount: n)) ?? Data()
        guard !data.isEmpty else { try? fh.close(); onEvent?(.failed("read")); c.cancel(); return }
        c.send(content: data, completion: .contentProcessed { [weak self] err in
            guard let self else { return }
            if let err { try? fh.close(); self.onEvent?(.failed("\(err)")); c.cancel(); return }
            let s = sent + Int64(data.count)
            self.onEvent?(.bytesSent(s, total))
            self.pump(fh, remaining: remaining - Int64(data.count), sent: s, total: total, on: c)
        })
    }

    private func send(_ code: Int, on c: NWConnection, extra: String = "") {
        let reason = [400: "Bad Request", 404: "Not Found", 405: "Method Not Allowed", 416: "Range Not Satisfiable"][code] ?? "Error"
        let msg = "HTTP/1.1 \(code) \(reason)\r\nContent-Length: 0\r\nConnection: close\r\n\(extra)\r\n"
        c.send(content: msg.data(using: .utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    /// "Range: bytes=a-b" | "bytes=a-" | "bytes=-n" (single range only).
    static func parseRange(_ line: String, size: Int64) -> (Int64, Int64)? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let spec = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        guard !spec.contains(","), let dash = spec.firstIndex(of: "-") else { return nil }
        let a = String(spec[..<dash]), b = String(spec[spec.index(after: dash)...])
        if a.isEmpty {
            guard let n = Int64(b), n > 0 else { return nil }
            return (max(0, size - n), size - 1)
        }
        guard let s = Int64(a), s < size else { return nil }
        let e = b.isEmpty ? size - 1 : min(Int64(b) ?? -1, size - 1)
        return e >= s ? (s, e) : nil
    }
}
