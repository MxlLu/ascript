# iOS 免开发环境自动化脚本 Agent 规范（仿 AScript iOS 架构）

> 本文件用于指导 AI Coding Agent（Cursor / Claude Code / Antigravity / Codex 等）在 **无 Mac、无 Xcode、免越狱** 的 Windows / 跨平台环境下，设计、编写、调试与运维 iOS Python 自动化脚本及底层驱动工程。

---

## 1. 核心目标与架构原则

本工程遵循 **“开发态与运行态解耦、激活面与执行面分层”** 的架构设计，不需要在本地拥有 macOS / Xcode / Swift 开发环境即可完成 iOS 自动化：

1. **统一 Python 业务层**：所有业务脚本均使用标准 Python 编写，业务代码禁止耦合 Xcode / Swift / Objective-C。
2. **核心激活原理（复刻“免越狱 15+ Agent 模式一键激活”）**：
   - **为什么 Mac 上“只开 Xcode 停在欢迎页 30 秒”就能激活？** 因为 Xcode 唯一执行的隐式动作就是：**Lockdown 配对 + 自动挂载 DeveloperDiskImage（iOS 15/16 为旧版 DDI，iOS 17+ 为 Apple TSS 在线签发的 Personalized DDI / Cryptex）**，挂载后系统才会解锁 `/Developer`（或 `/System/Developer`）下的 `testmanagerd` 与 `XCTAutomationSupport` 等开发者服务。
   - **Windows 侧一键激活器（等价于 `ascript-ios-active.exe`）**：通过 iTunes / `usbmuxd` + `pymobiledevice3 mounter auto-mount` 在 Windows 上直接完成配对与 DDI 挂载，完全替代 Mac + Xcode。
3. **三档执行通道可热切换（上层 Python API 保持完全一致）**：
   - **模式 A：端侧宿主 App + `Automation Running` 模式（100% 复刻 AScript，支持拔线离线跑，iOS 15+）**
     - 前提：手机预先安装成品宿主 IPA（若无本地 Mac，可通过 GitHub Actions macOS Runner 云编译；支持企业签 / 自签 / TrollStore）。
     - 激活链路：Windows 一键挂 DDI -> 手动点开手机宿主 App（首次因 `testmanagerd` 冷启动/XPC 握手可能闪退 1~2 次，重开即可）-> 宿主进程内 `dlopen` 挂载后的系统测试框架并与 `testmanagerd` 握手调用 `enableAutomationModeWithError:` -> 弹出系统 `XCTest` 页输入锁屏密码 -> 屏幕出现 **`Automation Running`** 后即可拔掉 USB 线独立跑脚本（**手机重启后 DDI 卸载，需重新插线激活一次**）。
   - **模式 B：纯 Windows 零 App 免签直连模式（零 IPA、零证书、永不掉签，iOS 15+）**
     - Windows 一键挂 DDI + 启动 iOS 17+ `RemoteXPC / CoreDevice` 隧道 -> Python 脚本直接运行在 PC 侧，调用 `CoreDevice HID`（无 WDA 触控）+ `DVT screenshot`（截屏）+ `Accessibility`（控件检索）+ 本地 OCR/OpenCV。
     - 局限：需保持 USB 或局域网 Wi-Fi 隧道连接，不能脱离 PC 离线运行。
   - **模式 C：ESP32 BLE HID 物理外设模式（防风控/游戏兜底，iOS 13+）**
     - 蓝牙外设从物理层发送点击/滑动/键盘事件 + 屏幕采集（ReplayKit / DVT）+ 本地离线视觉（OCR / 多尺度找图 / YOLO）。
4. **端云/主从协作**：脚本在 Windows IDE 中编写，通过本地调试协议或 MCP 工具同步至运行端，实现“截图 -> 查树 -> 写代码 -> 跑脚本 -> 读日志”闭环。

---

## 2. 标准工程目录约定

新建或维护脚本工程时，必须严格遵守以下目录结构：

```text
project_root/
├── agent.md                 # 本规范文件
├── build.as                 # 工程配置（JSON：名称、版本、目标平台、驱动模式、依赖）
├── main.py                  # 唯一主入口（初始化驱动、注册全局异常处理与主状态机）
├── config.py                # 业务参数、超时阈值、分辨率基准与设备配置（严禁放明文密码）
├── drivers/                 # 底层驱动适配层（对外屏蔽 Agent / HID / pymobiledevice3 差异）
│   ├── __init__.py
│   ├── base.py              # 统一接口协议（Selector / Action / Screen / System）
│   ├── agent_driver.py      # no-WDA / DVT / AX / CoreDevice 通道实现
│   ├── hid_driver.py        # ESP32 BLE HID 物理通道实现
│   └── vision.py            # 离线 OCR（PaddleOCR/RapidOCR）、多尺度模板匹配、找色
├── pages/                   # 页面对象层（按 App 页面拆分定位器与原子动作）
├── tasks/                   # 业务流程层（有限状态机、任务编排、重试与恢复）
├── res/                     # 静态视觉资源
│   ├── images/              # 模板 PNG（命名：<页面>_<元素>_<基准宽>x<基准高>.png）
│   └── models/              # 端侧视觉模型（可选：ONNX / NCNN YOLO）
└── logs/                    # 运行日志与失败现场截图（自动按日期归档，不入 Git）
```

### `build.as` 标准格式示例

```json
{
  "name": "ios_demo_task",
  "version": "1.0.0",
  "platform": "ios",
  "entry": "main.py",
  "driver": {
    "mode": "agent",
    "fallback_mode": "hid",
    "ios_min_version": "15.0"
  },
  "vision": {
    "ocr_engine": "paddle",
    "base_resolution": [1170, 2532],
    "multi_scale": true
  },
  "deps": [
    "pymobiledevice3",
    "opencv-python",
    "pillow"
  ]
}
```

---

## 3. 统一 Python SDK 契约（仿 AScript iOS 风格）

Agent 生成的所有业务脚本必须通过统一封装接口调用，禁止在 `tasks/` 或 `pages/` 中直接写裸协议字节或平台硬编码命令。

### 3.1 控件检索（`node.Selector`）

```python
from drivers.node import Selector

# 链式检索 + 显式超时（毫秒）+ 执行点击
node = Selector().label("确认").visible(True).find(timeout=3000)
if node:
    node.click()

# 支持组合条件：label / name / value / type / xpath / parent / child / index
items = Selector().type("XCUIElementTypeButton").label_contains("领取").find_all(timeout=2000)
```

### 3.2 视觉与 OCR（`screen`）

```python
from drivers.screen import Screen, Ocr, FindImages, FindColors

# 1. 截屏（返回 RGB/BGR 图像对象，自动记录逻辑尺寸与像素缩放比 scale）
img = Screen.capture()

# 2. 离线 OCR 找字（返回带坐标与置信度的匹配对象）
hit = Ocr.find("立即签到", region=(0.0, 0.5, 1.0, 1.0), confidence=0.85)
if hit:
    hit.click()

# 3. 多尺度模板找图（支持 PNG 透明通道与跨机型分辨率缩放）
pos = FindImages.find_template("res/images/home_close_btn_1170x2532.png", confidence=0.82, multi_scale=True)
if pos:
    pos.click()

# 4. 多点找色
color_pt = FindColors.find("FF3B30|10,0,FFFFFF|-5,12,000000", diff=0.92)
```

### 3.3 动作执行（`action`）

```python
from drivers import action

action.click(x, y, random_offset=3)                  # 默认带轻微人类抖动偏移
action.swipe(0.5, 0.8, 0.5, 0.2, duration=350)       # 优先使用 0.0~1.0 归一化比例坐标
action.long_press(x, y, duration=800)
action.input_text("hello", clear_first=True)
action.home()                                        # 返回桌面
```

### 3.4 系统管理（`system`）

```python
from drivers import system

system.app_start("com.tencent.xin")                  # 支持 Bundle ID 或内置名称映射（如 "微信"）
system.app_stop("com.tencent.xin")
info = system.device_info()                          # 返回 ios_version / width_pt / height_pt / scale / mode
```

---

## 4. Agent 标准执行工作流（必须严格按序执行）

当用户提出新的 iOS 自动化脚本需求或排查故障时，Agent 必须按以下 5 步闭环推进，**严禁跳步盲写代码**：

### Step 1：环境与免 Mac 通道自检
1. 检查 USB 连接与驱动状态（Windows 需确认 Apple Mobile Device Service / `usbmuxd` 运行中）。
2. 检查手机是否开启：`设置 -> 隐私与安全性 -> 开发者模式`。
3. 校验通道就绪状态：
   - **iOS 15 ~ 16**：检查 DeveloperDiskImage 是否已挂载。
   - **iOS 17+**：检查 Personalized DDI 是否挂载，以及 `pymobiledevice3 remote tunneld`（或 `--userspace`）隧道是否活跃。
   - **端侧 Agent 模式**：确认目标设备已进入 `Automation Running` 会话状态（注意：设备重启后必失效，需先提示重激活）。
   - **HID 模式**：确认 ESP32 BLE 配对与串口/无线心跳正常。
4. 若环境未就绪，立即输出精确的修复命令并停止盲跑。

### Step 2：页面侦察（严禁臆测 UI）
在编写任何定位代码前，必须先获取真实设备状态：
1. 调用截屏能力保存当前画面至 `logs/inspect_latest.png`。
2. 调用控件树拉取（AX / UI Tree）检查页面是否暴露标准可访问性节点。
3. 若页面为游戏、Canvas、Flutter 自绘或屏蔽 AX 树的界面，立即切换至视觉侦察（OCR 扫描 + 局部切片截图）。

### Step 3：元素定位优先级策略
按以下优先级选择定位方式，**禁止在未验证控件树前直接写死绝对坐标**：
1. **第一优先级**：`Selector` 精准语义属性（`name` / `identifier` > `label` > `type + 相对层级`）。
2. **第二优先级**：`Ocr.find`（配合局部 `region` 缩小识别区域，提升速度并避免误匹配）。
3. **第三优先级**：`FindImages` 多尺度模板匹配（PNG 透明遮罩优先，避开动态背景）。
4. **最后兜底**：归一化相对坐标（`0.0 ~ 1.0`），并注明适用的屏幕宽高比。

### Step 4：健壮脚本编写规范
1. **状态机驱动**：复杂流程必须写成“识别当前页 -> 执行对应动作 -> 校验页面跃迁”的状态机循环，禁止使用脆弱的 `click -> sleep(5) -> click` 线性脚本。
2. **显式等待替代硬等待**：除必要动画缓冲（≤ 500ms）外，必须使用带 `timeout` 的轮询等待（`find(timeout=...)` / `wait_until(...)`）。
3. **全局弹窗守卫**：注册通用弹窗拦截器（如系统权限弹窗“允许/好”、App 更新提示、广告关闭按钮），在主循环每拍自动检测并消解。
4. **拟人化与防风控**：点击增加微小随机偏移（`±2~5 pt`），操作间隔加入高斯/均匀随机抖动；滑动轨迹优先使用贝塞尔或缓动曲线。
5. **异常留证与上限熔断**：任何循环必须设置 `max_retries` 与全局超时上限；捕获异常时自动保存 `logs/error_<timestamp>.png` 与当前控件树快照。

### Step 5：真机验证与日志闭环
1. 运行脚本并实时收集 stdout / stderr 日志。
2. 核对每个关键节点的预期状态（例如：页面跳转成功、文本出现、接口数据入库）。
3. 若失败：先读取失败现场截图与日志定位根因（坐标偏移 / DPI 换算错 / 弹窗遮挡 / DDI 掉线 / 控件属性变化），修复后再复测，最多连续自修复 3 轮；超过 3 轮则汇总证据请求人工介入。

---

## 5. iOS 专属避坑与硬性红线

### 5.1 逻辑点（pt）与物理像素（px）换算红线
- iOS 截屏返回的是 **物理像素（px）**，而 `XCUITest` / `AX` / `CoreDevice` 多数触控接口使用 **逻辑点（pt）** 或 **归一化坐标（0.0~1.0）**。
- 常见缩放比（`scale`）：非 Plus/Max 常规机型多为 `@2x` 或 `@3x`（如 iPhone 14/15/16 为 `390×844 pt` / `393×852 pt`，`@3x` 对应 `1170×2532 px` / `1179×2556 px`）。
- **硬性规则**：视觉模块（OCR / 找图）产出的像素坐标 `(px_x, px_y)` 在传入 `action.click` 前，**必须**统一除以 `device_info().scale` 或先归一化为 `(px_x / img_w, px_y / img_h)`，严禁混用两套坐标系！

### 5.2 系统版本与重启失效红线
- **重启失效**：iOS 的 DDI 挂载与 `Automation Running` 会话驻留在易失状态，设备关机重启后会清空。检测到 `InvalidServiceError` / `DeveloperDiskImageNotMounted` / 会话断开时，禁止无限重试点击，应直接抛出 `NeedReactivationError`。
- **iOS 17+ 差异**：iOS 17 起传统 `lockdownd` 直连 DVT 已废弃，必须走 `RemoteXPC` / `CoreDevice` 隧道；不要给 iOS 17+ 设备生成旧版 `ideviceimagemounter` 命令。

### 5.3 安全与合规红线
- 严禁在代码中硬编码 Apple ID、锁屏密码、业务账号密码、Cookie 或 Token；统一从 `.env` 或环境变量读取。
- 严禁未经用户确认自动执行支付、转账、删除账号、发送真实消息给陌生人等高风险不可逆操作。
- 严禁破坏设备系统文件或修改宿主环境之外的文件。

---

## 6. Windows 免 Mac 常用调试与排障命令速查

```powershell
# 1. 检查已连接的 iOS 设备与系统版本
pymobiledevice3 usbmux list

# 2. 挂载 DeveloperDiskImage（自动区分 iOS 15/16 与 iOS 17+ Personalized DDI）
pymobiledevice3 mounter auto-mount

# 3. iOS 17+ 启动后台隧道服务（需管理员权限，或加 --userspace 参数免管理员）
pymobiledevice3 remote tunneld

# 4. 无 WDA 直接验证基础触控（归一化坐标 0.0~1.0）
pymobiledevice3 developer core-device hid tap 0.5 0.5 --userspace

# 5. 无 WDA 拉取当前页面 Accessibility 控件项
pymobiledevice3 developer accessibility list-items

# 6. 截屏验证通道连通性
pymobiledevice3 developer dvt screenshot logs/check.png
```

### 常见故障速查表

| 现象 / 报错 | 常见根因 | 标准恢复动作 |
| --- | --- | --- |
| `UsbmuxConnectionError` / 找不到设备 | 未装 iTunes 驱动、数据线仅充电、未点“信任此电脑” | 检查 `Apple Mobile Device Service` 服务并重新插拔信任 |
| `DeveloperModeIsNotEnabled` | 手机未开启开发者模式 | 引导开启 `设置 -> 隐私与安全性 -> 开发者模式` 并重启 |
| `DeveloperDiskImageNotMounted` | 手机重启后 DDI 卸载，或离线网络无法请求 TSS 签名 | 联网执行 `pymobiledevice3 mounter auto-mount` |
| 控件树为空 / 节点查不到 | 页面为游戏/自绘引擎，或目标 App 屏蔽 AX | 降级为 `Ocr.find` / `FindImages`，必要时切换 `hid` 通道 |
| 点击位置系统性偏移 2x / 3x | 像素坐标 `px` 未换算为逻辑点 `pt` | 核对 `device_info().scale`，统一改为归一化坐标传递 |
| 软件点击无效或触发风控 | App 检测模拟事件或系统安全键盘拦截 | 切换 `build.as` 中 `driver.mode = "hid"` 走 ESP32 物理蓝牙输入 |

---

## 7. 任务交付与汇报规范

每次完成脚本开发、修改或真机调试后，Agent 必须按以下精简格式汇报：
1. **运行模式与设备状态**：当前通道（`agent` / `hid`）、iOS 版本、逻辑/物理分辨率。
2. **改动清单**：新增或修改的文件路径及核心职责。
3. **验证结果**：真机实测结果、关键日志摘要、失败截图路径（如有）。
4. **待办 / 风险提示**：例如重启后需重新激活、待补充的视觉模板、或需人工介入的步骤。
