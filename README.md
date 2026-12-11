# iOS 免越狱 (15+) Agent 模式完整工程（路线 B：Windows 一键激活 + 免 Mac 云编宿主 App）

本项目仿照 AScript iOS `wda-mode` 架构，实现**无本地 Mac、免越狱（iOS 15+）**的 iOS 端侧 Agent 自动化方案：

1. **云端免 Mac 编译 iOS 宿主 App（IPA）**：通过 GitHub Actions `macos-15` Runner 自动构建 `IOSAgentHost-unsigned.ipa`。
2. **Windows 一键激活器**：通过 `activator/activate.py`（可打包成 `ios-agent-active.exe`）自动挂载 `DeveloperDiskImage`（iOS 15/16 旧版 DDI；iOS 17+ Personalized DDI），完全等价于 Mac 上“打开 Xcode 停在欢迎页 30 秒”。
3. **端侧 `Automation Running` 拔线运行**：手机点开 `IOSAgentHost` 加载 DDI 框架并完成 `XCTest` 锁屏密码授权后，即可拔掉 USB 线，通过局域网 HTTP 控制服务 + 仿 AScript 风格 Python SDK 操控设备。

---

## 目录结构

```text
d:\as\
├── agent.md                         # AI Coding Agent 执行规范
├── build.as                         # 仿 AScript 工程配置（指定手机局域网 host_url）
├── main.py                          # Python 自动化脚本示例入口
├── requirements.txt                 # 控制端 Python 依赖
├── activator/                       # Windows 一键 DDI 激活器（仿 ascript-ios-active）
│   ├── activate.py
│   ├── requirements.txt
│   └── build_exe.ps1                # PyInstaller 打包独立 exe
├── drivers/                         # 仿 AScript 统一 Python SDK
│   ├── client.py                    # HTTP 客户端与 NeedReactivationError 检测
│   ├── node.py                      # Selector 链式控件查找
│   ├── action.py                    # click / swipe / home（比例坐标与防抖）
│   ├── screen.py                    # 截屏 / OpenCV 多尺度找图 / RapidOCR（自动 px->pt）
│   └── system.py                    # device_info / activate / app_start
├── ios-host/                        # iOS 宿主 App（XcodeGen + SwiftUI + ObjC 运行时桥接）
│   ├── project.yml
│   └── Sources/
│       ├── IOSAgentHostApp.swift
│       ├── ContentView.swift
│       ├── LocalAgentServer.swift   # 零依赖 Network.framework HTTP 服务 (:8765)
│       ├── BackgroundKeepAlive.swift
│       ├── AutomationEngine.h
│       └── AutomationEngine.m       # 动态 dlopen DDI 框架 + Automation Mode 握手
└── .github/workflows/build-ipa.yml  # GitHub Actions 云端自动编 IPA + Windows EXE
```

---

## 完整使用步骤（零 Mac）

### 第 1 步：云端编译并安装 iOS 宿主 App
1. 将本仓库推送到你的 GitHub 仓库（公开或私有均可）。
2. 打开 GitHub 仓库 -> **Actions** -> 运行 `Build iOS Host IPA & Windows Activator`。
3. 构建完成后下载 Artifact：`IOSAgentHost-unsigned.ipa`。
4. 使用任意免 Mac 签名安装方式装到 iPhone 上：
   - **自签（免费，7 天重签）**：Sideloadly / AltStore / SideStore / 爱思助手签名
   - **TrollStore（iOS 15.0 ~ 16.6.1，永久免签）**：直接导入安装
   - **个人开发者账号 / 企业证书**：重签后安装并在 `设置 -> 通用 -> VPN 与设备管理` 中信任

### 第 2 步：在 Windows 一键挂载 DDI（替代 Mac + Xcode）
确保 Windows 已安装 iTunes / Apple Devices，iPhone 已开启 `设置 -> 隐私与安全性 -> 开发者模式` 并信任本电脑：

```powershell
# 安装激活器依赖
pip install -r activator/requirements.txt

# USB 连接 iPhone 后执行一键激活
python activator/activate.py
```

如需打包为单文件 `.exe` 发给其他 Windows 电脑双击使用：
```powershell
.\activator\build_exe.ps1
# 产物位置: activator\dist\ios-agent-active.exe
```

### 第 3 步：手机端激活 `Automation Running` 并拔掉数据线
1. 打开手机桌面上的 **IOSAgentHost** App，确认界面显示 `DeveloperDiskImage: 已挂载`。
2. 点击 **「激活 Agent 模式 (Automation Running)」**（首次因 `testmanagerd` 冷启动/XPC 握手可能闪退 1~2 次，重新点击打开即可）。
3. 弹出系统 `XCTest` 授权提示时输入锁屏密码，看到屏幕出现 **`Automation Running`** 即成功。
4. 点击界面上的 **「开启后台保活」**，记下界面显示的局域网地址（例如 `http://192.168.1.100:8765`），此时即可**拔掉 USB 数据线**。

### 第 4 步：在 Windows 运行仿 AScript Python 脚本
```powershell
pip install -r requirements.txt

# 方式 1：通过环境变量指定手机局域网地址
$env:IOS_AGENT_URL = "http://192.168.1.100:8765"
python main.py

# 方式 2：直接修改 build.as 中的 driver.host_url 后执行
python main.py
```

> **提示**：手机关机重启后，iOS 会自动卸载内存态的 DeveloperDiskImage，导致 `Automation Running` 失效；重启后重新插线跑一次 `python activator/activate.py` 即可恢复。
