import Foundation

/// 手机本地沙盒脚本持久化管理（Documents/scripts/*.js）。
final class ScriptStorage {
    static let shared = ScriptStorage()

    private let dirURL: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.dirURL = docs.appendingPathComponent("scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        seedDemoIfNeeded()
    }

    private func sanitizeName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = trimmed.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_").replacingOccurrences(of: "..", with: "")
        let base = allowed.isEmpty ? "script" : allowed
        return base.hasSuffix(".js") ? base : "\(base).js"
    }

    private func seedDemoIfNeeded() {
        let demoURL = dirURL.appendingPathComponent("demo.js")
        guard !FileManager.default.fileExists(atPath: demoURL.path) else { return }
        let sample = """
        // iOS 端侧自动化脚本（脱机本机运行，关闭电脑/浏览器也能继续跑）
        // API 风格与 AScript 对齐：Selector / Ocr / FindColors / Barcode / action / system

        const info = system.deviceInfo();
        log("设备:", info.device_name, "iOS", info.ios_version, "屏幕(pt):", info.width_pt + "x" + info.height_pt);

        // 1. 一行启动 App（内置 60+ 常用 App）
        // system.appStart("微信");
        // sleep(1500);

        // 2. 控件检索并点击（毫秒级 AX 通道）
        const btn = Selector().label("确认").visible(true).find(1500);
        if (btn) {
          log("命中控件:", btn.label, "坐标:", btn.center.x, btn.center.y);
          btn.click();
        } else {
          log("当前页面未找到 label='确认' 的按钮");
        }

        // 3. 端侧 Apple Vision 离线 OCR 找字（零联网、免费）
        const hit = Ocr.find("设置", 0.5);
        if (hit) {
          log("OCR 命中:", hit.text, "置信度:", hit.confidence.toFixed(2));
        } else {
          log("OCR 未命中关键字，尝试打印屏幕前 5 条识别文本...");
          const allText = Ocr.all();
          allText.slice(0, 5).forEach(t => log("  [OCR]", t.text, "@", Math.round(t.center.x), Math.round(t.center.y)));
        }

        // 4. 剪贴板与通知示例
        system.setClipboard("Hello from IOSAgentHost");
        log("剪贴板内容:", system.getClipboard());
        log("脚本执行完毕！");
        """
        try? sample.write(to: demoURL, atomically: true, encoding: .utf8)
    }

    func listScripts() -> [[String: Any]] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files
            .filter { $0.pathExtension == "js" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let code = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                return [
                    "name": url.lastPathComponent,
                    "code": code,
                    "size": code.utf8.count
                ]
            }
    }

    func saveScript(name: String, code: String) throws -> String {
        let safe = sanitizeName(name)
        let target = dirURL.appendingPathComponent(safe)
        try code.write(to: target, atomically: true, encoding: .utf8)
        return safe
    }

    func deleteScript(name: String) -> Bool {
        let safe = sanitizeName(name)
        let target = dirURL.appendingPathComponent(safe)
        guard FileManager.default.fileExists(atPath: target.path) else { return false }
        return (try? FileManager.default.removeItem(at: target)) != nil
    }
}
