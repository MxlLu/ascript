import Foundation

/// 仿 AScript 多工程目录管理（Documents/projects/<工程名>/）。
/// 每个工程默认包含：__init__.py、build.as、res/img/、res/ui/dashboard.html。
final class ProjectStorage {
    static let shared = ProjectStorage()

    let rootURL: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.rootURL = docs.appendingPathComponent("projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        seedDefaultProjectIfNeeded()
    }

    private func sanitizeSegment(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "..", with: "")
        return cleaned.isEmpty ? "demo" : cleaned
    }

    func projectURL(named name: String) -> URL {
        rootURL.appendingPathComponent(sanitizeSegment(name), isDirectory: true)
    }

    private func seedDefaultProjectIfNeeded() {
        let existing = listProjects()
        guard existing.isEmpty else { return }
        _ = try? createProject(name: "演示工程")
    }

    func createProject(name: String) throws -> String {
        let safeName = sanitizeSegment(name)
        let dir = rootURL.appendingPathComponent(safeName, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("res/img", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("res/ui", isDirectory: true), withIntermediateDirectories: true)

        let initPy = """
        \"\"\"iOS 自动化示例工程（原生 CPython 3.12 脱机运行，兼容 AScript Python API）\"\"\"
        import time
        from ascript.ios import action, system, screen
        from ascript.ios.node import Selector
        from ascript.ios.system import R, device
        from ascript.ios.ui import WebWindow

        info = device.info()
        w, h = device.get_screen_size()
        print(f"设备: {info.get('device_name')} | iOS {info.get('ios_version')} | 屏幕(pt): {w}x{h}")

        # 1. 控件查找示例（Agent 模式）
        btn = Selector().label("确认").visible(True).find(timeout=1500)
        if btn:
            print("命中控件:", btn.label, btn.center)
            btn.click()
        else:
            print("当前页面未找到 label='确认' 的按钮")

        # 2. Apple Vision 端侧离线 OCR 示例
        texts = screen.Ocr.all(confidence=0.4)
        print(f"Apple Vision OCR 共识别到 {len(texts)} 条文本:")
        for item in texts[:6]:
            print(f"  - {item.text} ({item.confidence:.2f}) @ ({item.x:.0f}, {item.y:.0f})")

        # 3. 剪贴板与系统通知示例
        system.set_clipboard("Hello from iOS Python Agent")
        print("剪贴板:", system.get_clipboard())
        print("脚本运行完成！")
        """

        let dashboardHtml = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="UTF-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1.0" />
        <title>脚本控制面板</title>
        <style>
          body { font-family: -apple-system, sans-serif; background: #111827; color: #f3f4f6; padding: 18px; }
          .card { background: #1f2937; border-radius: 12px; padding: 16px; margin-bottom: 12px; }
          button { width: 100%; padding: 12px; border: none; border-radius: 8px; background: #2563eb; color: #fff; font-size: 15px; font-weight: 600; margin-top: 8px; }
          button.stop { background: #dc2626; }
        </style>
        </head>
        <body>
          <div class="card">
            <h3>WebWindow 双向通信面板</h3>
            <p id="status">就绪</p>
            <button onclick="window.airscript.call('action', 'start')">开始任务</button>
            <button class="stop" onclick="window.airscript.call('action', 'stop')">停止任务</button>
          </div>
          <script>
            function updateStatus(msg) { document.getElementById('status').textContent = msg; }
          </script>
        </body>
        </html>
        """

        let buildAs = """
        {
          "name": "\(safeName)",
          "version": "1.0.0",
          "platform": "ios",
          "entry": "__init__.py"
        }
        """

        let initURL = dir.appendingPathComponent("__init__.py")
        if !fm.fileExists(atPath: initURL.path) {
            try initPy.write(to: initURL, atomically: true, encoding: .utf8)
        }
        let uiURL = dir.appendingPathComponent("res/ui/dashboard.html")
        if !fm.fileExists(atPath: uiURL.path) {
            try dashboardHtml.write(to: uiURL, atomically: true, encoding: .utf8)
        }
        let buildURL = dir.appendingPathComponent("build.as")
        if !fm.fileExists(atPath: buildURL.path) {
            try buildAs.write(to: buildURL, atomically: true, encoding: .utf8)
        }
        return safeName
    }

    func deleteProject(name: String) -> Bool {
        let dir = projectURL(named: name)
        guard FileManager.default.fileExists(atPath: dir.path) else { return false }
        return (try? FileManager.default.removeItem(at: dir)) != nil
    }

    func listProjects() -> [[String: Any]] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey])) ?? []
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var out: [[String: Any]] = []
        for url in items {
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard vals?.isDirectory == true else { continue }
            let totalSize = directorySize(at: url)
            let updated = fmt.string(from: vals?.contentModificationDate ?? Date())
            out.append([
                "name": url.lastPathComponent,
                "updated_at": updated,
                "size_bytes": totalSize,
                "size_text": String(format: "%.2f KB", Double(totalSize) / 1024.0)
            ])
        }
        return out.sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
    }

    private func directorySize(at url: URL) -> Int {
        var total = 0
        if let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let fileURL as URL in en {
                if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    total += size
                }
            }
        }
        return total
    }

    func fileTree(projectName: String) -> [[String: Any]] {
        let base = projectURL(named: projectName)
        return buildTreeNodes(at: base, relativePrefix: "")
    }

    private func buildTreeNodes(at dir: URL, relativePrefix: String) -> [[String: Any]] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey])) ?? []
        let sorted = items.sorted { a, b in
            let aDir = (try? a.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let bDir = (try? b.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if aDir != bDir { return aDir }
            return a.lastPathComponent < b.lastPathComponent
        }

        var nodes: [[String: Any]] = []
        for url in sorted {
            if url.lastPathComponent.hasPrefix(".") || url.lastPathComponent == "__pycache__" { continue }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let rel = relativePrefix.isEmpty ? url.lastPathComponent : "\(relativePrefix)/\(url.lastPathComponent)"
            if isDir {
                nodes.append([
                    "name": url.lastPathComponent,
                    "path": rel,
                    "type": "dir",
                    "children": buildTreeNodes(at: url, relativePrefix: rel)
                ])
            } else {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                nodes.append([
                    "name": url.lastPathComponent,
                    "path": rel,
                    "type": "file",
                    "size": size
                ])
            }
        }
        return nodes
    }

    private func safeFileURL(projectName: String, relPath: String) -> URL? {
        let base = projectURL(named: projectName).standardizedFileURL
        let cleanRel = relPath.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        let target = base.appendingPathComponent(cleanRel).standardizedFileURL
        guard target.path.hasPrefix(base.path) else { return nil }
        return target
    }

    func readFile(projectName: String, relPath: String) -> String? {
        guard let url = safeFileURL(projectName: projectName, relPath: relPath) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    func saveFile(projectName: String, relPath: String, content: String) throws {
        guard let url = safeFileURL(projectName: projectName, relPath: relPath) else {
            throw NSError(domain: "ProjectStorage", code: 400, userInfo: [NSLocalizedDescriptionKey: "非法文件路径"])
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    func deleteFile(projectName: String, relPath: String) -> Bool {
        guard let url = safeFileURL(projectName: projectName, relPath: relPath),
              FileManager.default.fileExists(atPath: url.path)
        else { return false }
        return (try? FileManager.default.removeItem(at: url)) != nil
    }
}
