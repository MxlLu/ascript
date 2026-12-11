import Foundation
import SwiftUI
import WebKit

/// 原生 WebWindow 控制器：支持 Python `from ascript.ios.ui import WebWindow` 弹出 HTML/JS 交互界面，
/// 并通过 `window.airscript.call(k, v)` 与 Python 脚本双向通信。
final class WebWindowManager: NSObject, ObservableObject, WKScriptMessageHandler {
    static let shared = WebWindowManager()

    @Published var isPresented: Bool = false
    @Published var currentTitle: String = "WebWindow"
    @Published var currentHTMLPath: String = ""

    fileprivate weak var activeWebView: WKWebView?

    private override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onOpen(_:)), name: NSNotification.Name("IOSAgentWebWindowOpen"), object: nil)
        nc.addObserver(self, selector: #selector(onClose(_:)), name: NSNotification.Name("IOSAgentWebWindowClose"), object: nil)
        nc.addObserver(self, selector: #selector(onEvalJS(_:)), name: NSNotification.Name("IOSAgentWebWindowEvalJS"), object: nil)
    }

    @objc private func onOpen(_ note: Notification) {
        let path = (note.userInfo?["path"] as? String) ?? ""
        let title = (note.userInfo?["title"] as? String) ?? "WebWindow"
        DispatchQueue.main.async {
            self.currentTitle = title.isEmpty ? "WebWindow" : title
            self.currentHTMLPath = path
            self.isPresented = true
        }
    }

    @objc private func onClose(_ note: Notification) {
        DispatchQueue.main.async {
            self.isPresented = false
        }
    }

    @objc private func onEvalJS(_ note: Notification) {
        guard let js = note.userInfo?["js"] as? String, !js.isEmpty else { return }
        DispatchQueue.main.async {
            self.activeWebView?.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "airscriptTunnel",
              let body = message.body as? [String: Any]
        else { return }
        let k = "\(body["k"] ?? "")"
        let v = "\(body["v"] ?? "")"
        NotificationCenter.default.post(
            name: NSNotification.Name("IOSAgentWebWindowTunnelEvent"),
            object: nil,
            userInfo: ["k": k, "v": v]
        )
    }
}

struct WebWindowRepresentable: UIViewRepresentable {
    let htmlPath: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.add(WebWindowManager.shared, name: "airscriptTunnel")

        let bridgeScript = """
        window.airscript = {
          call: function(k, v) {
            window.webkit.messageHandlers.airscriptTunnel.postMessage({ k: String(k || ''), v: String(v == null ? '' : v) });
          }
        };
        window.ascript = window.airscript;
        """
        ucc.addUserScript(WKUserScript(source: bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        WebWindowManager.shared.activeWebView = webView
        loadContent(into: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        WebWindowManager.shared.activeWebView = uiView
    }

    private func loadContent(into webView: WKWebView) {
        if htmlPath.hasPrefix("http://") || htmlPath.hasPrefix("https://"), let url = URL(string: htmlPath) {
            webView.load(URLRequest(url: url))
        } else {
            let fileURL = URL(fileURLWithPath: htmlPath)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
            } else {
                webView.loadHTMLString("<h3 style='font-family:sans-serif;padding:20px'>未找到页面文件: \(htmlPath)</h3>", baseURL: nil)
            }
        }
    }
}
