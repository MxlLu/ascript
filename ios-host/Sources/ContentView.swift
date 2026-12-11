import SwiftUI

struct ContentView: View {
    @StateObject private var server = LocalAgentServer(port: 8765)
    @StateObject private var keepAlive = BackgroundKeepAlive()
    @ObservedObject private var webWindow = WebWindowManager.shared

    @State private var ddiMounted: Bool = false
    @State private var ddiRoot: String = "未挂载"
    @State private var automationActive: Bool = false
    @State private var statusTip: String = "正在检测环境..."
    @State private var showProjectsSheet: Bool = false
    @State private var showLogsSheet: Bool = false
    @State private var copiedHint: Bool = false
    @State private var projects: [[String: Any]] = []

    var body: some View {
        NavigationView {
            List {
                // 顶部快捷激活状态条
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(automationActive ? Color.green : Color.orange)
                                .frame(width: 30, height: 30)
                            Image(systemName: automationActive ? "bolt.fill" : "bolt.slash.fill")
                                .foregroundColor(.white)
                                .font(.system(size: 14, weight: .bold))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(automationActive ? "Agent 已激活 (Automation Running)" : "点击激活 Agent 模式")
                                .font(.subheadline).bold()
                            Text(statusTip)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(automationActive ? "重检" : "激活") {
                            triggerActivate()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(automationActive ? .green : .blue)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }

                // 组 1：核心连接与模式（仿 AScript 手机设置页）
                Section {
                    Button(action: copyDevAddress) {
                        HStack {
                            iconBox("globe", color: .blue)
                            Text("开发者地址").foregroundColor(.primary)
                            Spacer()
                            Text(copiedHint ? "已复制" : "\(server.localAddress):\(server.port)")
                                .font(.system(.subheadline, design: .monospaced))
                                .foregroundColor(copiedHint ? .green : .secondary)
                        }
                    }

                    HStack {
                        iconBox("cpu", color: .purple)
                        Text("运行模式")
                        Spacer()
                        Text("单机 Python 3.12").foregroundColor(.secondary)
                    }

                    HStack {
                        iconBox("record.circle", color: .red)
                        Text("媒体源 / DDI")
                        Spacer()
                        Text(ddiMounted ? "系统图源 (\(ddiRoot))" : "DDI 未挂载")
                            .foregroundColor(ddiMounted ? .green : .orange)
                    }

                    Toggle(isOn: Binding(
                        get: { keepAlive.isRunning },
                        set: { on in
                            if on { keepAlive.start() } else { keepAlive.stop() }
                            server.appendLog(on ? "已开启后台静音保活" : "已关闭后台保活")
                        }
                    )) {
                        HStack {
                            iconBox("rectangle.on.rectangle", color: .green)
                            Text("后台保活（切后台不断线）")
                        }
                    }
                }

                // 组 2：工程与资源
                Section {
                    Button(action: {
                        projects = ProjectStorage.shared.listProjects()
                        showProjectsSheet = true
                    }) {
                        HStack {
                            iconBox("square.grid.2x2.fill", color: .orange)
                            Text("工程列表").foregroundColor(.primary)
                            Spacer()
                            Text("\(projects.count) 个工程").foregroundColor(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                    }

                    HStack {
                        iconBox("folder.fill", color: .indigo)
                        Text("资源目录")
                        Spacer()
                        Text("Documents/projects").font(.caption).foregroundColor(.secondary)
                    }
                }

                // 组 3：日志与版本
                Section {
                    Button(action: { showLogsSheet = true }) {
                        HStack {
                            iconBox("ladybug.fill", color: .purple)
                            Text("运行日志").foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                    }

                    HStack {
                        iconBox("info.circle.fill", color: .gray)
                        Text("软件版本")
                        Spacer()
                        Text("2.0.0 · CPython 3.12").foregroundColor(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("AScript Agent")
            .navigationBarTitleDisplayMode(.inline)
            .preferredColorScheme(.dark)
            .onAppear {
                server.start()
                projects = ProjectStorage.shared.listProjects()
                refreshStatus()
                // 预初始化 Python 运行时
                DispatchQueue.global(qos: .utility).async {
                    try? PythonEngine.shared().ensureInitialized()
                }
            }
            .sheet(isPresented: $showProjectsSheet) {
                ProjectsSheetView(projects: $projects)
            }
            .sheet(isPresented: $showLogsSheet) {
                LogsSheetView(server: server)
            }
            .sheet(isPresented: $webWindow.isPresented) {
                NavigationView {
                    WebWindowRepresentable(htmlPath: webWindow.currentHTMLPath)
                        .navigationTitle(webWindow.currentTitle)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Button("关闭") { webWindow.isPresented = false }
                            }
                        }
                }
            }
        }
    }

    private func iconBox(_ systemName: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(color)
                .frame(width: 28, height: 28)
            Image(systemName: systemName)
                .foregroundColor(.white)
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private func copyDevAddress() {
        UIPasteboard.general.string = "http://\(server.localAddress):\(server.port)"
        copiedHint = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copiedHint = false
        }
    }

    private func refreshStatus() {
        let info = AutomationEngine.shared().probeStatus()
        ddiMounted = (info["ddi_mounted"] as? Bool) ?? false
        ddiRoot = (info["ddi_root"] as? String) ?? "未挂载"
        automationActive = (info["automation_active"] as? Bool) ?? false
        if automationActive {
            statusTip = "浏览器打开 http://\(server.localAddress):\(server.port) 即可写 Python 脚本"
        } else if ddiMounted {
            statusTip = "DDI 已挂载，点击右侧「激活」触发 XCTest 授权"
        } else {
            statusTip = "请先在 Windows 激活工具中点击「全部激活」挂载 DDI"
        }
    }

    private func triggerActivate() {
        server.appendLog("正在触发 Agent 激活...")
        AutomationEngine.shared().activateAutomationMode { success, message in
            statusTip = message
            server.appendLog("激活结果: \(success ? "成功" : "失败") - \(message)")
            refreshStatus()
        }
    }
}

private struct ProjectsSheetView: View {
    @Binding var projects: [[String: Any]]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                ForEach(projects.indices, id: \.self) { idx in
                    let p = projects[idx]
                    let name = (p["name"] as? String) ?? "demo"
                    let sizeText = (p["size_text"] as? String) ?? ""
                    HStack {
                        VStack(alignment: .leading) {
                            Text(name).font(.headline)
                            Text(sizeText).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("运行") {
                            let dir = ProjectStorage.shared.projectURL(named: name).path
                            _ = PythonEngine.shared().runProject(atPath: dir, entryFile: "__init__.py", projectName: name)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .navigationTitle("本地 Python 工程")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct LogsSheetView: View {
    @ObservedObject var server: LocalAgentServer
    @Environment(\.dismiss) private var dismiss
    @State private var pyLogs: [String] = []

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Python 运行日志").font(.headline).padding(.bottom, 4)
                    ForEach(pyLogs.suffix(80), id: \.self) { line in
                        Text(line).font(.system(.caption, design: .monospaced))
                    }
                    Divider().padding(.vertical, 8)
                    Text("服务日志").font(.headline).padding(.bottom, 4)
                    ForEach(server.logs.suffix(40), id: \.self) { line in
                        Text(line).font(.system(.caption, design: .monospaced)).foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("实时日志")
            .onAppear { reloadLogs() }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("停止脚本") { PythonEngine.shared().stop() }.foregroundColor(.red)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("刷新") { reloadLogs() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func reloadLogs() {
        let snap = PythonEngine.shared().statusSnapshot()
        pyLogs = (snap["logs"] as? [String]) ?? []
    }
}
