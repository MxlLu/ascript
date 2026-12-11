import Darwin
import Foundation
import Network
import UIKit

/// 零第三方依赖的本地 HTTP/1.1 控制服务（基于 Network.framework）。
/// 监听 0.0.0.0:8765，支持激活后拔掉 USB 通过局域网或本机 127.0.0.1 控制。
final class LocalAgentServer: ObservableObject {
    @Published private(set) var isListening: Bool = false
    @Published private(set) var localAddress: String = "127.0.0.1"
    @Published private(set) var logs: [String] = []

    let port: UInt16
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.iosagent.host.server", qos: .userInitiated)

    init(port: UInt16 = 8765) {
        self.port = port
        self.localAddress = Self.fetchWiFiIPv4() ?? "127.0.0.1"
    }

    func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        DispatchQueue.main.async {
            self.logs.append(line)
            if self.logs.count > 120 {
                self.logs.removeFirst(self.logs.count - 120)
            }
        }
    }

    func start() {
        guard listener == nil else { return }
        do {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    let ip = Self.fetchWiFiIPv4() ?? "127.0.0.1"
                    DispatchQueue.main.async {
                        self.localAddress = ip
                        self.isListening = true
                    }
                    self.appendLog("HTTP 控制服务已启动: http://\(ip):\(self.port)")
                case .failed(let err):
                    DispatchQueue.main.async {
                        self.isListening = false
                    }
                    self.appendLog("HTTP 服务启动失败: \(err.localizedDescription)")
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            appendLog("无法创建监听器: \(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        DispatchQueue.main.async {
            self.isListening = false
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self = self, let data = data, error == nil else {
                connection.cancel()
                return
            }
            self.routeRawHTTP(data: data, connection: connection)
        }
    }

    private func routeRawHTTP(data: Data, connection: NWConnection) {
        guard let raw = String(data: data, encoding: .utf8) else {
            sendJSON(status: 400, payload: ["ok": false, "error": "invalid_utf8"], on: connection)
            return
        }

        let parts = raw.components(separatedBy: "\r\n\r\n")
        let headerLines = (parts.first ?? "").components(separatedBy: "\r\n")
        guard let requestLine = headerLines.first else {
            sendJSON(status: 400, payload: ["ok": false, "error": "empty_request"], on: connection)
            return
        }

        let tokens = requestLine.components(separatedBy: " ")
        guard tokens.count >= 2 else {
            sendJSON(status: 400, payload: ["ok": false, "error": "malformed_request_line"], on: connection)
            return
        }

        let method = tokens[0].uppercased()
        let path = tokens[1].components(separatedBy: "?").first ?? "/"
        let bodyString = parts.count > 1 ? parts.dropFirst().joined(separator: "\r\n\r\n") : ""
        let jsonBody = parseJSONObject(bodyString)

        let engine = AutomationEngine.shared()

        switch (method, path) {
        case ("GET", "/health"), ("GET", "/status"):
            let status = engine.probeStatus()
            sendJSON(status: 200, payload: ["ok": true, "data": status], on: connection)

        case ("POST", "/activate"):
            appendLog("收到 /activate 请求，正在触发 Automation Running...")
            engine.activateAutomationMode { [weak self] success, message in
                self?.appendLog("激活结果: \(success ? "成功" : "失败") - \(message)")
                self?.sendJSON(
                    status: success ? 200 : 503,
                    payload: ["ok": success, "message": message, "status": engine.probeStatus()],
                    on: connection
                )
            }

        case ("GET", "/screenshot"):
            do {
                let png = try engine.captureScreenPNGData()
                sendBinary(status: 200, contentType: "image/png", body: png, on: connection)
            } catch {
                sendJSON(
                    status: 503,
                    payload: ["ok": false, "error": error.localizedDescription],
                    on: connection
                )
            }

        case ("POST", "/nodes/find"):
            do {
                let nodes = try engine.findNodes(withQuery: jsonBody)
                sendJSON(status: 200, payload: ["ok": true, "nodes": nodes], on: connection)
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/action/tap"):
            let pt = resolvePoint(x: jsonBody["x"], y: jsonBody["y"], normalized: (jsonBody["normalized"] as? Bool) ?? false)
            engine.tap(at: pt) { [weak self] success, errMsg in
                self?.sendJSON(
                    status: success ? 200 : 503,
                    payload: ["ok": success, "x": pt.x, "y": pt.y, "error": errMsg ?? NSNull()],
                    on: connection
                )
            }

        case ("POST", "/action/swipe"):
            let normalized = (jsonBody["normalized"] as? Bool) ?? false
            let start = resolvePoint(x: jsonBody["x1"], y: jsonBody["y1"], normalized: normalized)
            let end = resolvePoint(x: jsonBody["x2"], y: jsonBody["y2"], normalized: normalized)
            let durationMs = (jsonBody["duration_ms"] as? Double) ?? 350.0
            engine.swipe(from: start, to: end, duration: durationMs / 1000.0) { [weak self] success, errMsg in
                self?.sendJSON(
                    status: success ? 200 : 503,
                    payload: ["ok": success, "error": errMsg ?? NSNull()],
                    on: connection
                )
            }

        case ("POST", "/action/home"):
            engine.pressHome { [weak self] success, errMsg in
                self?.sendJSON(
                    status: success ? 200 : 503,
                    payload: ["ok": success, "error": errMsg ?? NSNull()],
                    on: connection
                )
            }

        case ("POST", "/system/app_start"):
            let scheme = (jsonBody["url_scheme"] as? String) ?? ""
            guard !scheme.isEmpty, let url = URL(string: scheme) else {
                sendJSON(status: 400, payload: ["ok": false, "error": "missing_or_invalid_url_scheme"], on: connection)
                return
            }
            DispatchQueue.main.async {
                UIApplication.shared.open(url, options: [:]) { [weak self] opened in
                    self?.sendJSON(
                        status: opened ? 200 : 400,
                        payload: ["ok": opened, "url_scheme": scheme],
                        on: connection
                    )
                }
            }

        default:
            sendJSON(status: 404, payload: ["ok": false, "error": "not_found", "path": path], on: connection)
        }
    }

    private func resolvePoint(x: Any?, y: Any?, normalized: Bool) -> CGPoint {
        let fx = (x as? Double) ?? Double(x as? Int ?? 0)
        let fy = (y as? Double) ?? Double(y as? Int ?? 0)
        if normalized {
            let bounds = UIScreen.main.bounds
            return CGPoint(x: fx * bounds.width, y: fy * bounds.height)
        }
        return CGPoint(x: fx, y: fy)
    }

    private func parseJSONObject(_ text: String) -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return [:]
        }
        return obj
    }

    private func sendJSON(status: Int, payload: [String: Any], on connection: NWConnection) {
        let sanitized = sanitizeForJSON(payload)
        let body = (try? JSONSerialization.data(withJSONObject: sanitized, options: [])) ?? Data("{}".utf8)
        sendBinary(status: status, contentType: "application/json; charset=utf-8", body: body, on: connection)
    }

    private func sanitizeForJSON(_ dict: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in dict {
            if case Optional<Any>.none = v {
                out[k] = NSNull()
            } else {
                out[k] = v
            }
        }
        return out
    }

    private func sendBinary(status: Int, contentType: String, body: Data, on connection: NWConnection) {
        let reason = status == 200 ? "OK" : (status == 404 ? "Not Found" : "Error")
        let header = "HTTP/1.1 \(status) \(reason)\r\n" +
            "Content-Type: \(contentType)\r\n" +
            "Content-Length: \(body.count)\r\n" +
            "Connection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    static func fetchWiFiIPv4() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let interface = current.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        0,
                        NI_NUMERICHOST
                    )
                    address = String(cString: hostname)
                    break
                }
            }
            ptr = interface.ifa_next
        }
        return address
    }
}
