import Foundation
import JavaScriptCore
import UIKit

/// 基于 iOS 系统原生 JavaScriptCore 的端侧脱机脚本执行引擎。
/// 在后台串行队列执行，支持随时停止、可中断 sleep、实时日志缓冲，与 Web IDE / 手机端完全闭环。
final class ScriptRuntime {
    static let shared = ScriptRuntime()

    private let execQueue = DispatchQueue(label: "com.iosagent.host.script.runtime", qos: .userInitiated)
    private let stateLock = NSLock()

    private var _isRunning: Bool = false
    private var _shouldStop: Bool = false
    private var _currentScript: String = ""
    private var _logs: [String] = []

    private init() {}

    var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRunning
    }

    func statusSnapshot() -> [String: Any] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return [
            "running": _isRunning,
            "script": _currentScript,
            "logs": _logs
        ]
    }

    func clearLogs() {
        stateLock.lock()
        _logs.removeAll()
        stateLock.unlock()
    }

    func appendLog(_ text: String) {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        let line = "[\(fmt.string(from: Date()))] \(text)"
        stateLock.lock()
        _logs.append(line)
        if _logs.count > 400 {
            _logs.removeFirst(_logs.count - 400)
        }
        stateLock.unlock()
    }

    func stop() {
        stateLock.lock()
        let wasRunning = _isRunning
        _shouldStop = true
        stateLock.unlock()
        if wasRunning {
            appendLog("收到停止信号，正在中断脚本...")
        }
    }

    private func shouldStopNow() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _shouldStop
    }

    func run(name: String, code: String) -> (started: Bool, message: String) {
        stateLock.lock()
        if _isRunning {
            stateLock.unlock()
            return (false, "已有脚本正在运行，请先点击停止")
        }
        _isRunning = true
        _shouldStop = false
        _currentScript = name
        _logs.removeAll()
        stateLock.unlock()

        appendLog("▶ 开始运行脚本: \(name)")

        execQueue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.stateLock.lock()
                self._isRunning = false
                self._shouldStop = false
                self.stateLock.unlock()
            }

            guard let ctx = JSContext() else {
                self.appendLog("[ERROR] 无法初始化 JSContext")
                return
            }

            ctx.exceptionHandler = { [weak self] _, exception in
                if let msg = exception?.toString(), !msg.contains("__AGENT_STOPPED__") {
                    self?.appendLog("[JS ERROR] \(msg)")
                }
            }

            self.bindNativeAPIs(to: ctx)
            _ = ctx.evaluateScript(Self.jsSDKPrelude)
            _ = ctx.evaluateScript(code)

            if self.shouldStopNow() {
                self.appendLog("■ 脚本已手动停止")
            } else {
                self.appendLog("✓ 脚本运行结束")
            }
        }

        return (true, "脚本已启动")
    }

    // MARK: - Native Bridges

    private func bindNativeAPIs(to ctx: JSContext) {
        let logBlock: @convention(block) (String) -> Void = { [weak self] msg in
            self?.appendLog(msg)
        }
        ctx.setObject(logBlock, forKeyedSubscript: "_nativeLog" as NSString)

        let checkStopBlock: @convention(block) () -> Bool = { [weak self] in
            self?.shouldStopNow() ?? true
        }
        ctx.setObject(checkStopBlock, forKeyedSubscript: "_nativeShouldStop" as NSString)

        let sleepBlock: @convention(block) (Double) -> Bool = { [weak self] ms in
            let total = max(0, ms) / 1000.0
            let deadline = Date().addingTimeInterval(total)
            while Date() < deadline {
                if self?.shouldStopNow() == true { return false }
                Thread.sleep(forTimeInterval: min(0.05, max(0.0, deadline.timeIntervalSinceNow)))
            }
            return !(self?.shouldStopNow() ?? true)
        }
        ctx.setObject(sleepBlock, forKeyedSubscript: "_nativeSleep" as NSString)

        let tapBlock: @convention(block) (Double, Double, Bool) -> Bool = { x, y, normalized in
            let pt = Self.resolvePoint(x: x, y: y, normalized: normalized)
            let sem = DispatchSemaphore(value: 0)
            var ok = false
            AutomationEngine.shared().tap(at: pt) { success, _ in
                ok = success
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 5.0)
            return ok
        }
        ctx.setObject(tapBlock, forKeyedSubscript: "_nativeTap" as NSString)

        let longPressBlock: @convention(block) (Double, Double, Double, Bool) -> Bool = { x, y, ms, normalized in
            let pt = Self.resolvePoint(x: x, y: y, normalized: normalized)
            let sem = DispatchSemaphore(value: 0)
            var ok = false
            AutomationEngine.shared().longPress(at: pt, duration: ms / 1000.0) { success, _ in
                ok = success
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + max(5.0, ms / 1000.0 + 3.0))
            return ok
        }
        ctx.setObject(longPressBlock, forKeyedSubscript: "_nativeLongPress" as NSString)

        let swipeBlock: @convention(block) (Double, Double, Double, Double, Double, Bool) -> Bool = { x1, y1, x2, y2, ms, normalized in
            let p1 = Self.resolvePoint(x: x1, y: y1, normalized: normalized)
            let p2 = Self.resolvePoint(x: x2, y: y2, normalized: normalized)
            let sem = DispatchSemaphore(value: 0)
            var ok = false
            AutomationEngine.shared().swipe(from: p1, to: p2, duration: ms / 1000.0) { success, _ in
                ok = success
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + max(5.0, ms / 1000.0 + 3.0))
            return ok
        }
        ctx.setObject(swipeBlock, forKeyedSubscript: "_nativeSwipe" as NSString)

        let homeBlock: @convention(block) () -> Bool = {
            let sem = DispatchSemaphore(value: 0)
            var ok = false
            AutomationEngine.shared().pressHome { success, _ in
                ok = success
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 3.0)
            return ok
        }
        ctx.setObject(homeBlock, forKeyedSubscript: "_nativeHome" as NSString)

        let findNodesBlock: @convention(block) (String) -> String = { queryJSON in
            guard let data = queryJSON.data(using: .utf8),
                  let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let nodes = try? AutomationEngine.shared().findNodes(withQuery: dict)
            else { return "[]" }
            return Self.toJSONString(nodes)
        }
        ctx.setObject(findNodesBlock, forKeyedSubscript: "_nativeFindNodes" as NSString)

        let hitTestBlock: @convention(block) (Double, Double) -> String = { x, y in
            guard let node = try? AutomationEngine.shared().hitTest(at: CGPoint(x: x, y: y)), !node.isEmpty else {
                return "null"
            }
            return Self.toJSONString(node)
        }
        ctx.setObject(hitTestBlock, forKeyedSubscript: "_nativeHitTest" as NSString)

        let ocrBlock: @convention(block) (String, Double) -> String = { keyword, minConf in
            guard let png = try? AutomationEngine.shared().captureScreenPNGData() else { return "[]" }
            let kw = keyword.isEmpty ? nil : keyword
            let items = VisionEngine.recognizeText(pngData: png, keyword: kw, minConfidence: Float(minConf))
            return Self.toJSONString(items)
        }
        ctx.setObject(ocrBlock, forKeyedSubscript: "_nativeOcr" as NSString)

        let barcodeBlock: @convention(block) () -> String = {
            guard let png = try? AutomationEngine.shared().captureScreenPNGData() else { return "[]" }
            return Self.toJSONString(VisionEngine.detectBarcodes(pngData: png))
        }
        ctx.setObject(barcodeBlock, forKeyedSubscript: "_nativeBarcode" as NSString)

        let findColorsBlock: @convention(block) (String, Int) -> String = { pattern, tol in
            guard let png = try? AutomationEngine.shared().captureScreenPNGData(),
                  let hit = VisionEngine.findColors(pngData: png, pattern: pattern, tolerance: tol)
            else { return "null" }
            return Self.toJSONString(hit)
        }
        ctx.setObject(findColorsBlock, forKeyedSubscript: "_nativeFindColors" as NSString)

        let pickColorBlock: @convention(block) (Int, Int) -> String = { xPx, yPx in
            guard let png = try? AutomationEngine.shared().captureScreenPNGData(),
                  let hit = VisionEngine.pickColor(pngData: png, xPx: xPx, yPx: yPx)
            else { return "null" }
            return Self.toJSONString(hit)
        }
        ctx.setObject(pickColorBlock, forKeyedSubscript: "_nativePickColor" as NSString)

        let appStartBlock: @convention(block) (String) -> Bool = { name in
            let sem = DispatchSemaphore(value: 0)
            var ok = false
            AppLauncher.openApp(name) { opened, _ in
                ok = opened
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 3.0)
            return ok
        }
        ctx.setObject(appStartBlock, forKeyedSubscript: "_nativeAppStart" as NSString)

        let setClipBlock: @convention(block) (String) -> Void = { text in AppLauncher.setClipboard(text) }
        ctx.setObject(setClipBlock, forKeyedSubscript: "_nativeSetClipboard" as NSString)

        let getClipBlock: @convention(block) () -> String = { AppLauncher.getClipboard() }
        ctx.setObject(getClipBlock, forKeyedSubscript: "_nativeGetClipboard" as NSString)

        let notifyBlock: @convention(block) (String, String) -> Void = { title, body in
            AppLauncher.sendNotification(title: title, body: body)
        }
        ctx.setObject(notifyBlock, forKeyedSubscript: "_nativeNotify" as NSString)

        let infoBlock: @convention(block) () -> String = {
            var info = AutomationEngine.shared().probeStatus()
            info["orientation"] = AppLauncher.orientationName()
            return Self.toJSONString(info)
        }
        ctx.setObject(infoBlock, forKeyedSubscript: "_nativeDeviceInfo" as NSString)
    }

    private static func resolvePoint(x: Double, y: Double, normalized: Bool) -> CGPoint {
        if normalized {
            let bounds = UIScreen.main.bounds
            return CGPoint(x: x * bounds.width, y: y * bounds.height)
        }
        return CGPoint(x: x, y: y)
    }

    private static func toJSONString(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj),
              let str = String(data: data, encoding: .utf8)
        else { return "null" }
        return str
    }

    // 注入给脚本的 AScript 风格标准库
    private static let jsSDKPrelude = """
    function log() {
      var parts = [];
      for (var i = 0; i < arguments.length; i++) {
        var v = arguments[i];
        if (typeof v === "object" && v !== null) {
          try { parts.push(JSON.stringify(v)); } catch (e) { parts.push(String(v)); }
        } else {
          parts.push(String(v));
        }
      }
      _nativeLog(parts.join(" "));
    }
    var console = { log: log, info: log, warn: log, error: log };

    function _guardStop() {
      if (_nativeShouldStop()) { throw new Error("__AGENT_STOPPED__"); }
    }

    function sleep(ms) {
      if (!_nativeSleep(ms || 0)) { throw new Error("__AGENT_STOPPED__"); }
    }

    function _isNorm(arr) {
      for (var i = 0; i < arr.length; i++) {
        if (arr[i] < 0 || arr[i] > 1) return false;
      }
      return true;
    }

    var action = {
      click: function(x, y, normalized) {
        _guardStop();
        var norm = (typeof normalized === "boolean") ? normalized : _isNorm([x, y]);
        return _nativeTap(x, y, norm);
      },
      longPress: function(x, y, durationMs, normalized) {
        _guardStop();
        var norm = (typeof normalized === "boolean") ? normalized : _isNorm([x, y]);
        return _nativeLongPress(x, y, durationMs || 800, norm);
      },
      swipe: function(x1, y1, x2, y2, durationMs, normalized) {
        _guardStop();
        var norm = (typeof normalized === "boolean") ? normalized : _isNorm([x1, y1, x2, y2]);
        return _nativeSwipe(x1, y1, x2, y2, durationMs || 350, norm);
      },
      home: function() {
        _guardStop();
        return _nativeHome();
      }
    };

    function _wrapNode(n) {
      if (!n) return null;
      n.click = function() { return action.click(n.center.x, n.center.y, false); };
      n.longPress = function(ms) { return action.longPress(n.center.x, n.center.y, ms || 800, false); };
      return n;
    }

    function Selector() {
      var q = {};
      var autoClick = false;
      var api = {
        label: function(v) { q.label = String(v); return api; },
        labelContains: function(v) { q.label_contains = String(v); return api; },
        name: function(v) { q.name = String(v); return api; },
        type: function(v) { q.type = String(v); return api; },
        visible: function(v) { q.visible = (v !== false); return api; },
        click: function() { autoClick = true; return api; },
        findAll: function(timeoutMs) {
          var deadline = Date.now() + (timeoutMs || 0);
          while (true) {
            _guardStop();
            var list = JSON.parse(_nativeFindNodes(JSON.stringify(q)) || "[]");
            if (list.length > 0) return list.map(_wrapNode);
            if (Date.now() >= deadline) return [];
            sleep(180);
          }
        },
        find: function(timeoutMs) {
          var list = api.findAll(timeoutMs || 0);
          if (!list.length) return null;
          var first = list[0];
          if (autoClick) first.click();
          return first;
        }
      };
      return api;
    }

    var Ocr = {
      all: function(minConf) {
        _guardStop();
        var items = JSON.parse(_nativeOcr("", minConf || 0.4) || "[]");
        return items.map(function(it) {
          it.click = function() { return action.click(it.center.x, it.center.y, false); };
          return it;
        });
      },
      find: function(keyword, minConf) {
        _guardStop();
        var items = JSON.parse(_nativeOcr(String(keyword || ""), minConf || 0.4) || "[]");
        if (!items.length) return null;
        var it = items[0];
        it.click = function() { return action.click(it.center.x, it.center.y, false); };
        return it;
      }
    };

    var Barcode = {
      scan: function() {
        _guardStop();
        return JSON.parse(_nativeBarcode() || "[]");
      }
    };

    var FindColors = {
      find: function(pattern, tolerance) {
        _guardStop();
        var hit = JSON.parse(_nativeFindColors(String(pattern || ""), tolerance || 18) || "null");
        if (hit) hit.click = function() { return action.click(hit.x_pt, hit.y_pt, false); };
        return hit;
      },
      pick: function(xPx, yPx) {
        _guardStop();
        return JSON.parse(_nativePickColor(xPx, yPx) || "null");
      }
    };

    var system = {
      appStart: function(name) { _guardStop(); return _nativeAppStart(String(name)); },
      setClipboard: function(text) { _guardStop(); _nativeSetClipboard(String(text)); },
      getClipboard: function() { _guardStop(); return _nativeGetClipboard(); },
      notify: function(title, body) { _guardStop(); _nativeNotify(String(title), String(body || "")); },
      deviceInfo: function() { _guardStop(); return JSON.parse(_nativeDeviceInfo() || "{}"); },
      hitTest: function(x, y) { _guardStop(); return _wrapNode(JSON.parse(_nativeHitTest(x, y) || "null")); }
    };
    """
}
