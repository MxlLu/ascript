import SwiftUI

struct ContentView: View {
    @StateObject private var server = LocalAgentServer(port: 8765)
    @StateObject private var keepAlive = BackgroundKeepAlive()

    @State private var ddiMounted: Bool = false
    @State private var ddiRoot: String = "未挂载"
    @State private var automationActive: Bool = false
    @State private var statusMessage: String = "请先在 Windows 运行 activate.py 挂载 DDI"

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusCard
                    actionCard
                    logCard
                }
                .padding()
            }
            .navigationTitle("iOS Agent Host")
            .onAppear {
                refreshStatus()
                server.start()
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("运行状态").font(.headline)

            HStack {
                Text("DeveloperDiskImage:")
                Spacer()
                Text(ddiMounted ? "已挂载 (\(ddiRoot))" : "未挂载")
                    .foregroundColor(ddiMounted ? .green : .orange)
                    .bold()
            }

            HStack {
                Text("Automation Running:")
                Spacer()
                Text(automationActive ? "已激活（可拔线）" : "未激活")
                    .foregroundColor(automationActive ? .green : .red)
                    .bold()
            }

            HStack {
                Text("局域网控制地址:")
                Spacer()
                Text("http://\(server.localAddress):\(server.port)")
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundColor(.blue)
            }

            Text(statusMessage)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(12)
    }

    private var actionCard: some View {
        VStack(spacing: 12) {
            Button(action: triggerActivate) {
                Text(automationActive ? "重新校验 Agent 会话" : "激活 Agent 模式 (Automation Running)")
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(10)
            }

            HStack(spacing: 12) {
                Button(action: refreshStatus) {
                    Text("刷新 DDI 状态")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color(UIColor.tertiarySystemFill))
                        .cornerRadius(8)
                }

                Button(action: toggleKeepAlive) {
                    Text(keepAlive.isRunning ? "停止后台保活" : "开启后台保活")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(keepAlive.isRunning ? Color.green.opacity(0.2) : Color(UIColor.tertiarySystemFill))
                        .cornerRadius(8)
                }
            }
        }
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("实时日志").font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(server.logs.suffix(20), id: \.self) { line in
                    Text(line)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .background(Color(UIColor.secondarySystemBackground))
            .cornerRadius(8)
        }
    }

    private func refreshStatus() {
        let info = AutomationEngine.shared().probeStatus()
        ddiMounted = (info["ddi_mounted"] as? Bool) ?? false
        ddiRoot = (info["ddi_root"] as? String) ?? "未挂载"
        automationActive = (info["automation_active"] as? Bool) ?? false
        if let err = info["last_error"] as? String, !err.isEmpty {
            statusMessage = err
        } else if automationActive {
            statusMessage = "Agent 已就绪，拔掉 USB 后仍可通过局域网地址控制"
        } else if ddiMounted {
            statusMessage = "DDI 已就绪，点击上方按钮触发 XCTest 锁屏密码授权"
        } else {
            statusMessage = "未检测到 DDI，请连接 Windows 运行 activate.py"
        }
    }

    private func triggerActivate() {
        server.appendLog("开始加载 DDI 框架并请求 Automation Running...")
        AutomationEngine.shared().activateAutomationMode { success, message in
            statusMessage = message
            server.appendLog("激活返回: \(success ? "成功" : "失败") - \(message)")
            refreshStatus()
        }
    }

    private func toggleKeepAlive() {
        if keepAlive.isRunning {
            keepAlive.stop()
            server.appendLog("已关闭后台保活")
        } else {
            keepAlive.start()
            server.appendLog("已开启后台静音保活（切换至目标 App 时保持控制服务在线）")
        }
    }
}
