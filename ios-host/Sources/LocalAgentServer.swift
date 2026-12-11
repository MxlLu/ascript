import Darwin
import Foundation
import Network
import UIKit

/// 零第三方依赖的本地 HTTP/1.1 控制与 Web Studio 服务（基于 Network.framework）。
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
                    self.appendLog("AScript Agent Studio 已启动: http://\(ip):\(self.port)")
                case .failed(let err):
                    DispatchQueue.main.async { self.isListening = false }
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
        DispatchQueue.main.async { self.isListening = false }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveFullRequest(connection: connection, buffer: Data())
    }

    private func receiveFullRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 131072) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if error != nil {
                connection.cancel()
                return
            }
            var acc = buffer
            if let chunk = data { acc.append(chunk) }
            if acc.count > 8 * 1024 * 1024 {
                self.sendJSON(status: 413, payload: ["ok": false, "error": "payload_too_large"], on: connection)
                return
            }
            if let sep = acc.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = acc.subdata(in: 0..<sep.lowerBound)
                let bodyStart = sep.upperBound
                let contentLength = self.parseContentLength(headerData)
                if acc.count - bodyStart >= contentLength || isComplete {
                    self.routeRawHTTP(headerData: headerData, bodyData: acc.subdata(in: bodyStart..<acc.count), connection: connection)
                    return
                }
            } else if isComplete {
                connection.cancel()
                return
            }
            self.receiveFullRequest(connection: connection, buffer: acc)
        }
    }

    private func parseContentLength(_ headerData: Data) -> Int {
        guard let text = String(data: headerData, encoding: .utf8) else { return 0 }
        for line in text.components(separatedBy: "\r\n") {
            if line.lowercased().hasPrefix("content-length:") {
                return Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
    }

    private func parseQueryParams(_ rawPath: String) -> [String: String] {
        guard let qIdx = rawPath.firstIndex(of: "?") else { return [:] }
        let query = String(rawPath[rawPath.index(after: qIdx)...])
        var out: [String: String] = [:]
        for pair in query.components(separatedBy: "&") {
            let kv = pair.components(separatedBy: "=")
            if kv.count == 2 {
                let k = kv[0].removingPercentEncoding ?? kv[0]
                let v = kv[1].removingPercentEncoding ?? kv[1]
                out[k] = v
            }
        }
        return out
    }

    private func routeRawHTTP(headerData: Data, bodyData: Data, connection: NWConnection) {
        guard let headerText = String(data: headerData, encoding: .utf8),
              let requestLine = headerText.components(separatedBy: "\r\n").first
        else {
            sendJSON(status: 400, payload: ["ok": false, "error": "bad_request"], on: connection)
            return
        }
        let tokens = requestLine.components(separatedBy: " ")
        guard tokens.count >= 2 else {
            sendJSON(status: 400, payload: ["ok": false, "error": "malformed_request_line"], on: connection)
            return
        }

        let method = tokens[0].uppercased()
        let rawPath = tokens[1]
        let path = rawPath.components(separatedBy: "?").first ?? "/"
        let query = parseQueryParams(rawPath)
        let jsonBody = parseJSONObject(bodyData)

        let engine = AutomationEngine.shared()

        switch (method, path) {
        // MARK: Web Studio 首页
        case ("GET", "/"), ("GET", "/index.html"):
            sendBinary(status: 200, contentType: "text/html; charset=utf-8", body: Data(WebIDEPage.html.utf8), on: connection)

        // MARK: 状态、诊断与激活
        case ("GET", "/health"), ("GET", "/status"):
            var status = engine.probeStatus()
            status["orientation"] = AppLauncher.orientationName()
            status["python_initialized"] = PythonEngine.shared().isInitialized
            status["python_version"] = PythonEngine.shared().pythonVersion
            status["runtime_running"] = PythonEngine.shared().isRunning || ScriptRuntime.shared.isRunning
            sendJSON(status: 200, payload: ["ok": true, "data": status], on: connection)

        case ("GET", "/debug/methods"):
            sendJSON(status: 200, payload: ["ok": true, "methods": engine.inspectRuntimeMethods()], on: connection)

        case ("POST", "/activate"):
            appendLog("收到 /activate 请求...")
            engine.activateAutomationMode { [weak self] success, message in
                self?.appendLog("激活结果: \(success ? "成功" : "失败") - \(message)")
                self?.sendJSON(status: success ? 200 : 503, payload: ["ok": success, "message": message, "status": engine.probeStatus()], on: connection)
            }

        // MARK: 截屏与端侧视觉
        case ("GET", "/screenshot"):
            do {
                let png = try engine.captureScreenPNGData()
                sendBinary(status: 200, contentType: "image/png", body: png, on: connection)
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/vision/ocr"):
            do {
                let png = try engine.captureScreenPNGData()
                let keyword = jsonBody["keyword"] as? String
                let minConf = Float((jsonBody["confidence"] as? Double) ?? 0.4)
                var region: CGRect? = nil
                if let r = jsonBody["region"] as? [Double], r.count == 4 {
                    region = CGRect(x: r[0], y: r[1], width: r[2] - r[0], height: r[3] - r[1])
                }
                let items = VisionEngine.recognizeText(pngData: png, keyword: keyword, region: region, minConfidence: minConf)
                sendJSON(status: 200, payload: ["ok": true, "items": items], on: connection)
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/vision/barcode"):
            do {
                let png = try engine.captureScreenPNGData()
                sendJSON(status: 200, payload: ["ok": true, "items": VisionEngine.detectBarcodes(pngData: png)], on: connection)
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/vision/color"):
            do {
                let png = try engine.captureScreenPNGData()
                let xPx = (jsonBody["x_px"] as? Int) ?? Int((jsonBody["x_px"] as? Double) ?? 0)
                let yPx = (jsonBody["y_px"] as? Int) ?? Int((jsonBody["y_px"] as? Double) ?? 0)
                if let hit = VisionEngine.pickColor(pngData: png, xPx: xPx, yPx: yPx) {
                    sendJSON(status: 200, payload: ["ok": true, "color": hit], on: connection)
                } else {
                    sendJSON(status: 400, payload: ["ok": false, "error": "out_of_bounds"], on: connection)
                }
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/vision/find_colors"):
            do {
                let png = try engine.captureScreenPNGData()
                let pattern = (jsonBody["pattern"] as? String) ?? ""
                let tolerance = (jsonBody["tolerance"] as? Int) ?? 18
                let hit = VisionEngine.findColors(pngData: png, pattern: pattern, tolerance: tolerance)
                sendJSON(status: 200, payload: ["ok": true, "match": hit ?? NSNull()], on: connection)
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/vision/find_image"):
            do {
                let png = try engine.captureScreenPNGData()
                let tplPath = (jsonBody["path"] as? String) ?? ""
                let conf = (jsonBody["confidence"] as? Double) ?? 0.8
                let hit = VisionEngine.findTemplate(pngData: png, templatePath: tplPath, confidence: conf)
                sendJSON(status: 200, payload: ["ok": true, "match": hit ?? NSNull()], on: connection)
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        // MARK: 控件树与点探测
        case ("POST", "/nodes/find"):
            do {
                let nodes = try engine.findNodes(withQuery: jsonBody)
                sendJSON(status: 200, payload: ["ok": true, "nodes": nodes], on: connection)
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/nodes/hit_test"):
            let pt = resolvePoint(x: jsonBody["x"], y: jsonBody["y"], normalized: (jsonBody["normalized"] as? Bool) ?? false)
            do {
                let node = try engine.hitTest(at: pt)
                sendJSON(status: 200, payload: ["ok": true, "node": node.isEmpty ? NSNull() : node], on: connection)
            } catch {
                sendJSON(status: 503, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        // MARK: 动作合成
        case ("POST", "/action/tap"):
            let pt = resolvePoint(x: jsonBody["x"], y: jsonBody["y"], normalized: (jsonBody["normalized"] as? Bool) ?? false)
            engine.tap(at: pt) { [weak self] success, errMsg in
                self?.sendJSON(status: success ? 200 : 503, payload: ["ok": success, "x": pt.x, "y": pt.y, "error": errMsg ?? NSNull()], on: connection)
            }

        case ("POST", "/action/long_press"):
            let pt = resolvePoint(x: jsonBody["x"], y: jsonBody["y"], normalized: (jsonBody["normalized"] as? Bool) ?? false)
            let durationMs = (jsonBody["duration_ms"] as? Double) ?? 800.0
            engine.longPress(at: pt, duration: durationMs / 1000.0) { [weak self] success, errMsg in
                self?.sendJSON(status: success ? 200 : 503, payload: ["ok": success, "x": pt.x, "y": pt.y, "error": errMsg ?? NSNull()], on: connection)
            }

        case ("POST", "/action/swipe"):
            let normalized = (jsonBody["normalized"] as? Bool) ?? false
            let start = resolvePoint(x: jsonBody["x1"], y: jsonBody["y1"], normalized: normalized)
            let end = resolvePoint(x: jsonBody["x2"], y: jsonBody["y2"], normalized: normalized)
            let durationMs = (jsonBody["duration_ms"] as? Double) ?? 350.0
            engine.swipe(from: start, to: end, duration: durationMs / 1000.0) { [weak self] success, errMsg in
                self?.sendJSON(status: success ? 200 : 503, payload: ["ok": success, "error": errMsg ?? NSNull()], on: connection)
            }

        case ("POST", "/action/type"):
            let text = (jsonBody["text"] as? String) ?? ""
            engine.typeText(text) { [weak self] success, errMsg in
                self?.sendJSON(status: success ? 200 : 503, payload: ["ok": success, "error": errMsg ?? NSNull()], on: connection)
            }

        case ("POST", "/action/home"):
            engine.pressHome { [weak self] success, errMsg in
                self?.sendJSON(status: success ? 200 : 503, payload: ["ok": success, "error": errMsg ?? NSNull()], on: connection)
            }

        // MARK: 系统能力
        case ("POST", "/system/app_start"):
            let target = (jsonBody["name"] as? String) ?? (jsonBody["url_scheme"] as? String) ?? ""
            guard !target.isEmpty else {
                sendJSON(status: 400, payload: ["ok": false, "error": "missing_app_name"], on: connection)
                return
            }
            AppLauncher.openApp(target) { [weak self] opened, scheme in
                self?.sendJSON(status: opened ? 200 : 400, payload: ["ok": opened, "url_scheme": scheme], on: connection)
            }

        case ("GET", "/system/apps"):
            sendJSON(status: 200, payload: ["ok": true, "apps": AppLauncher.schemeMap], on: connection)

        case ("GET", "/system/clipboard"):
            sendJSON(status: 200, payload: ["ok": true, "text": AppLauncher.getClipboard()], on: connection)

        case ("POST", "/system/clipboard"):
            AppLauncher.setClipboard((jsonBody["text"] as? String) ?? "")
            sendJSON(status: 200, payload: ["ok": true], on: connection)

        case ("POST", "/system/notify"):
            AppLauncher.sendNotification(title: (jsonBody["title"] as? String) ?? "AScript", body: (jsonBody["body"] as? String) ?? "")
            sendJSON(status: 200, payload: ["ok": true], on: connection)

        // MARK: 多工程与目录文件树 API
        case ("GET", "/projects"):
            sendJSON(status: 200, payload: ["ok": true, "projects": ProjectStorage.shared.listProjects()], on: connection)

        case ("POST", "/projects/create"):
            let name = (jsonBody["name"] as? String) ?? "新工程"
            do {
                let created = try ProjectStorage.shared.createProject(name: name)
                sendJSON(status: 200, payload: ["ok": true, "name": created], on: connection)
            } catch {
                sendJSON(status: 500, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/projects/delete"):
            let name = (jsonBody["name"] as? String) ?? ""
            sendJSON(status: 200, payload: ["ok": ProjectStorage.shared.deleteProject(name: name)], on: connection)

        case ("GET", "/projects/tree"):
            let proj = query["project"] ?? "演示工程"
            sendJSON(status: 200, payload: ["ok": true, "tree": ProjectStorage.shared.fileTree(projectName: proj)], on: connection)

        case ("POST", "/projects/file/read"):
            let proj = (jsonBody["project"] as? String) ?? "演示工程"
            let rel = (jsonBody["path"] as? String) ?? "__init__.py"
            if let content = ProjectStorage.shared.readFile(projectName: proj, relPath: rel) {
                sendJSON(status: 200, payload: ["ok": true, "content": content], on: connection)
            } else {
                sendJSON(status: 404, payload: ["ok": false, "error": "file_not_found"], on: connection)
            }

        case ("POST", "/projects/file/save"):
            let proj = (jsonBody["project"] as? String) ?? "演示工程"
            let rel = (jsonBody["path"] as? String) ?? "__init__.py"
            let content = (jsonBody["content"] as? String) ?? ""
            do {
                try ProjectStorage.shared.saveFile(projectName: proj, relPath: rel, content: content)
                sendJSON(status: 200, payload: ["ok": true], on: connection)
            } catch {
                sendJSON(status: 500, payload: ["ok": false, "error": error.localizedDescription], on: connection)
            }

        case ("POST", "/projects/file/delete"):
            let proj = (jsonBody["project"] as? String) ?? "演示工程"
            let rel = (jsonBody["path"] as? String) ?? ""
            sendJSON(status: 200, payload: ["ok": ProjectStorage.shared.deleteFile(projectName: proj, relPath: rel)], on: connection)

        // MARK: CPython 3.12 / JS 运行时调度
        case ("POST", "/runtime/run"):
            let proj = (jsonBody["project"] as? String) ?? "演示工程"
            let rel = (jsonBody["path"] as? String) ?? "__init__.py"
            let code = (jsonBody["code"] as? String) ?? ""
            if rel.hasSuffix(".js") {
                let (started, message) = ScriptRuntime.shared.run(name: "\(proj)/\(rel)", code: code)
                sendJSON(status: started ? 200 : 409, payload: ["ok": started, "message": message], on: connection)
            } else {
                let projDir = ProjectStorage.shared.projectURL(named: proj).path
                let res = PythonEngine.shared().runCode(code, projectDir: projDir, displayName: "\(proj)/\(rel)")
                let ok = (res["ok"] as? Bool) ?? false
                sendJSON(status: ok ? 200 : 409, payload: res, on: connection)
            }

        case ("POST", "/runtime/stop"):
            PythonEngine.shared().stop()
            ScriptRuntime.shared.stop()
            sendJSON(status: 200, payload: ["ok": true], on: connection)

        case ("POST", "/runtime/clear_logs"):
            PythonEngine.shared().clearLogs()
            ScriptRuntime.shared.clearLogs()
            sendJSON(status: 200, payload: ["ok": true], on: connection)

        case ("GET", "/runtime/status"):
            let snap = PythonEngine.shared().statusSnapshot()
            sendJSON(status: 200, payload: ["ok": true, "data": snap], on: connection)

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

    private func parseJSONObject(_ data: Data) -> [String: Any] {
        guard !data.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return obj
    }

    private func sendJSON(status: Int, payload: [String: Any], on connection: NWConnection) {
        let body = (try? JSONSerialization.data(withJSONObject: payload, options: [])) ?? Data("{}".utf8)
        sendBinary(status: status, contentType: "application/json; charset=utf-8", body: body, on: connection)
    }

    private func sendBinary(status: Int, contentType: String, body: Data, on connection: NWConnection) {
        let reason = status == 200 ? "OK" : (status == 404 ? "Not Found" : "Error")
        let header = "HTTP/1.1 \(status) \(reason)\r\n" +
            "Content-Type: \(contentType)\r\n" +
            "Content-Length: \(body.count)\r\n" +
            "Cache-Control: no-store\r\n" +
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
            if interface.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    address = String(cString: hostname)
                    break
                }
            }
            ptr = interface.ifa_next
        }
        return address
    }
}
