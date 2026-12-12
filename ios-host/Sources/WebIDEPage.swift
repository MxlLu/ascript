import Foundation

/// 仿 AScript 浏览器全栈工作台（GET / 直接访问，零外网 CDN 依赖）：
///   1) 星空欢迎首页（开始构建 / 工程管理 / 工具集）
///   2) 工程管理卡片页（创建工程 / 打开工程 / 删除工程）
///   3) VS Code 风格 Python 工程 IDE（多目录文件树 + 代码编辑 + 一键运行 CPython 3.12 + 实时日志 + 右侧控件/图色/OCR检查器）
///   4) 开发工具集导航页（控件检索 / 图色检索 / Apple Vision OCR / 运行时方法诊断）
enum WebIDEPage {
    static let html: String = #"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>AScript iOS Agent Studio</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  :root {
    --bg: #080b12; --bg2: #0f1420; --panel: #151b28; --panel2: #1c2436;
    --border: #253047; --text: #e5e7eb; --muted: #8b95a8;
    --blue: #0ea5e9; --blue2: #0284c7; --green: #10b981; --amber: #f59e0b; --red: #ef4444;
  }
  body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "Microsoft YaHei", sans-serif;
    background: var(--bg); color: var(--text); height: 100vh; overflow: hidden;
  }
  .view { display: none; width: 100%; height: 100vh; }
  .view.active { display: flex; flex-direction: column; }

  .btn {
    border: 1px solid var(--border); background: var(--panel2); color: var(--text);
    padding: 7px 14px; border-radius: 7px; font-size: 13px; font-weight: 500; cursor: pointer;
    display: inline-flex; align-items: center; gap: 6px;
  }
  .btn:hover { filter: brightness(1.12); }
  .btn.primary { background: var(--blue); border-color: var(--blue); color: #fff; }
  .btn.green { background: var(--green); border-color: var(--green); color: #052e16; font-weight: 600; }
  .btn.red { background: var(--red); border-color: var(--red); color: #fff; }
  .btn.amber { background: var(--amber); border-color: var(--amber); color: #1c1917; font-weight: 600; }
  .btn.sm { padding: 4px 9px; font-size: 12px; }

  /* ========== 1. 星空欢迎首页 ========== */
  #view-home {
    background: radial-gradient(circle at 75% 25%, #162447 0%, #090d16 45%, #05070c 100%);
    justify-content: center; align-items: center; padding: 40px;
  }
  .hero { width: 100%; max-width: 1080px; display: grid; grid-template-columns: 1fr 1.15fr; gap: 48px; align-items: center; }
  .logo-row { display: flex; align-items: center; gap: 14px; margin-bottom: 14px; }
  .logo-badge {
    width: 48px; height: 48px; border-radius: 13px;
    background: linear-gradient(135deg, #10b981, #06b6d4);
    display: flex; align-items: center; justify-content: center; font-size: 24px; font-weight: 800; color: #fff;
  }
  .hero h1 { font-size: 36px; font-weight: 800; color: #fff; }
  .hero-sub { color: var(--muted); font-size: 14px; margin-bottom: 24px; }
  .hero-title { color: var(--blue); font-size: 22px; font-weight: 700; margin-bottom: 12px; }
  .hero-desc { color: #9ca3af; font-size: 14px; line-height: 1.7; margin-bottom: 26px; }
  .hero-actions { display: flex; gap: 12px; flex-wrap: wrap; }
  .mac-card {
    background: #131823; border: 1px solid #253047; border-radius: 12px; overflow: hidden;
    box-shadow: 0 24px 60px rgba(0,0,0,0.55);
  }
  .mac-bar {
    height: 36px; background: #1a2130; border-bottom: 1px solid #253047;
    padding: 0 14px; display: flex; align-items: center; gap: 8px; font-size: 12px; color: var(--muted);
  }
  .dot { width: 11px; height: 11px; border-radius: 50%; }
  .mac-code {
    padding: 20px; font-family: Consolas, Menlo, monospace; font-size: 13px; line-height: 1.75; color: #cbd5e1;
  }
  .mac-out { border-top: 1px solid #253047; padding: 12px 20px; font-family: Consolas, monospace; font-size: 12px; color: #34d399; background: #0e131d; }
  .home-footer { position: fixed; bottom: 22px; display: flex; gap: 28px; color: var(--muted); font-size: 12px; }

  /* ========== 2. 工程管理卡片页 ========== */
  #view-projects { background: radial-gradient(circle at 50% 0%, #10192d 0%, #070a10 55%); padding: 48px 10%; }
  .proj-header { display: flex; align-items: center; justify-content: space-between; margin-bottom: 32px; }
  .proj-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 16px; overflow-y: auto; }
  .proj-card {
    background: rgba(21, 27, 40, 0.9); border: 1px solid var(--border); border-radius: 12px;
    padding: 18px; cursor: pointer; transition: border-color 0.16s, transform 0.16s;
    display: flex; align-items: center; gap: 14px;
  }
  .proj-card:hover { border-color: var(--blue); transform: translateY(-2px); }
  .proj-icon {
    width: 42px; height: 42px; border-radius: 10px;
    background: linear-gradient(135deg, #2563eb, #06b6d4);
    display: flex; align-items: center; justify-content: center; font-size: 18px; flex-shrink: 0;
  }

  /* ========== 3. VS Code 风格 IDE ========== */
  .ide-top {
    height: 46px; background: #141923; border-bottom: 1px solid var(--border);
    padding: 0 12px; display: flex; align-items: center; gap: 8px; flex-shrink: 0;
  }
  .pill { font-size: 11px; padding: 3px 9px; border-radius: 999px; border: 1px solid var(--border); color: var(--muted); background: #0d111a; }
  .pill.ok { color: #86efac; border-color: #166534; background: #052e16; }
  .pill.warn { color: #fde68a; border-color: #854d0e; background: #422006; }
  .pill.err { color: #fca5a5; border-color: #991b1b; background: #450a0a; }
  .spacer { flex: 1; }

  .ide-body { flex: 1; display: flex; min-height: 0; }
  .tree-col { width: 225px; background: #111621; border-right: 1px solid var(--border); display: flex; flex-direction: column; flex-shrink: 0; }
  .col-head {
    padding: 9px 11px; font-size: 12px; font-weight: 600; color: var(--muted);
    border-bottom: 1px solid var(--border); display: flex; justify-content: space-between; align-items: center;
  }
  .tree-list { flex: 1; overflow-y: auto; padding: 6px; font-size: 13px; }
  .tree-item { padding: 5px 8px; border-radius: 5px; cursor: pointer; display: flex; align-items: center; gap: 6px; }
  .tree-item:hover { background: #1f293d; }
  .tree-item.active { background: #1d4ed8; color: #fff; }

  .code-col { flex: 1; display: flex; flex-direction: column; min-width: 0; border-right: 1px solid var(--border); }
  .editor-tabbar {
    height: 34px; background: #141923; border-bottom: 1px solid var(--border);
    padding: 0 12px; display: flex; align-items: center; gap: 10px; font-size: 12px; color: var(--muted);
  }
  #codeEditor {
    flex: 1; width: 100%; border: none; outline: none; resize: none; padding: 14px;
    background: #0c1018; color: #e2e8f0;
    font-family: Consolas, "JetBrains Mono", Menlo, monospace; font-size: 13px; line-height: 1.65; tab-size: 4;
  }
  .output-wrap { height: 200px; background: #090c12; border-top: 1px solid var(--border); display: flex; flex-direction: column; }
  #consoleOut {
    flex: 1; overflow-y: auto; padding: 10px 12px;
    font-family: Consolas, monospace; font-size: 12px; line-height: 1.55; color: #d1d5db; white-space: pre-wrap;
  }

  .inspector-col { width: 355px; background: #111621; display: flex; flex-direction: column; flex-shrink: 0; }
  .tabs { display: flex; border-bottom: 1px solid var(--border); background: #141923; }
  .tab { flex: 1; text-align: center; padding: 9px 4px; font-size: 12px; font-weight: 600; color: var(--muted); cursor: pointer; border-bottom: 2px solid transparent; }
  .tab.active { color: #fff; border-bottom-color: var(--blue); }
  .pane { display: none; flex: 1; flex-direction: column; gap: 8px; padding: 10px; overflow-y: auto; }
  .pane.active { display: flex; }
  .screen-box {
    background: #070a0f; border: 1px solid var(--border); border-radius: 8px;
    min-height: 240px; display: flex; align-items: center; justify-content: center; overflow: hidden;
  }
  #screenCanvas { max-width: 100%; max-height: 410px; cursor: crosshair; display: block; }
  .info-box { background: var(--panel); border: 1px solid var(--border); border-radius: 7px; padding: 8px; font-family: Consolas, monospace; font-size: 12px; line-height: 1.6; }
  .node-card { background: var(--panel); border: 1px solid var(--border); border-radius: 6px; padding: 7px 9px; font-size: 12px; cursor: pointer; }
  .node-card:hover { border-color: var(--blue); }
  .node-sub { font-size: 11px; color: var(--muted); font-family: Consolas, monospace; margin-top: 2px; }
  input.inp { width: 100%; padding: 6px 8px; border-radius: 6px; border: 1px solid var(--border); background: #0a0e16; color: #fff; font-size: 12px; outline: none; }

  /* ========== 4. 开发工具集页（仿图 5 清爽卡片风） ========== */
  #view-tools { background: #f8fafc; color: #1e293b; align-items: center; padding: 48px 20px; overflow-y: auto; }
  .tools-wrap { width: 100%; max-width: 900px; }
  .tools-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 16px; margin-top: 14px; margin-bottom: 28px; }
  .tool-card {
    background: #fff; border: 1px solid #e2e8f0; border-radius: 12px; padding: 18px;
    display: flex; align-items: center; gap: 14px; cursor: pointer; transition: box-shadow 0.15s;
  }
  .tool-card:hover { box-shadow: 0 8px 24px rgba(15,23,42,0.08); border-color: #38bdf8; }
  .tool-tag { display: inline-block; margin-top: 6px; font-size: 11px; background: #0ea5e9; color: #fff; padding: 2px 8px; border-radius: 4px; }

  .modal-mask { display: none; position: fixed; inset: 0; background: rgba(0,0,0,0.65); align-items: center; justify-content: center; z-index: 90; }
  .modal-mask.show { display: flex; }
  .modal { background: var(--panel); border: 1px solid var(--border); border-radius: 10px; width: 640px; max-height: 82vh; display: flex; flex-direction: column; color: var(--text); }
  .modal pre { padding: 12px; overflow: auto; font-family: Consolas, monospace; font-size: 12px; color: #cbd5e1; }
</style>
</head>
<body>
  <!-- 视图 1：星空欢迎首页 -->
  <div class="view active" id="view-home">
    <div class="hero">
      <div>
        <div class="logo-row">
          <div class="logo-badge">A</div>
          <h1>AScript Agent</h1>
        </div>
        <div class="hero-sub" id="homeDeviceLine">连接设备中...</div>
        <div class="hero-title">iOS Python 3.12 脚本工具</div>
        <div class="hero-desc">
          内置原生 CPython 3.12 运行时、Apple Vision 离线 OCR、控件检索、多点找色、模板找图与 WebWindow 面板。
          无需 Mac、激活后可拔线脱机运行你的 Python 脚本。
        </div>
        <div class="hero-actions">
          <button class="btn primary" onclick="goView('projects')">开始构建 →</button>
          <button class="btn" onclick="goView('tools')">开发工具集</button>
          <button class="btn amber" onclick="triggerActivate()">激活 Agent</button>
        </div>
      </div>
      <div class="mac-card">
        <div class="mac-bar">
          <span class="dot" style="background:#ef4444"></span>
          <span class="dot" style="background:#f59e0b"></span>
          <span class="dot" style="background:#22c55e"></span>
          <span style="margin:auto">__init__.py</span>
        </div>
        <pre class="mac-code"><span style="color:#c084fc">from</span> ascript.ios <span style="color:#c084fc">import</span> action, system, screen
<span style="color:#c084fc">from</span> ascript.ios.node <span style="color:#c084fc">import</span> Selector
<span style="color:#c084fc">from</span> ascript.ios.ui <span style="color:#c084fc">import</span> WebWindow

<span style="color:#6b7280"># 1. 毫秒级控件查找并点击</span>
Selector().label(<span style="color:#86efac">"确认"</span>).click().find(timeout=<span style="color:#fbbf24">3000</span>)

<span style="color:#6b7280"># 2. Apple Vision 端侧离线 OCR</span>
screen.Ocr.click(<span style="color:#86efac">"登录"</span>)

<span style="color:#6b7280"># 3. 一行启动 60+ 常用 App</span>
system.app_start(<span style="color:#86efac">"微信"</span>)
<span style="color:#38bdf8">print</span>(<span style="color:#86efac">"done"</span>)</pre>
        <div class="mac-out">OUTPUT &nbsp; done · Python 3.12 on-device ready</div>
      </div>
    </div>
    <div class="home-footer">
      <span>🐍 Python 3.12</span><span>📱 iOS 15+ 免越狱</span><span>👁️ Apple Vision OCR</span><span>🧩 AX 控件检索</span><span>🎨 图色找图</span>
    </div>
  </div>

  <!-- 视图 2：工程管理 -->
  <div class="view" id="view-projects">
    <div class="proj-header">
      <div style="display:flex;align-items:center;gap:12px;">
        <div class="logo-badge" style="width:36px;height:36px;font-size:18px;">A</div>
        <h2 style="font-size:22px;">工程管理</h2>
      </div>
      <div style="display:flex;gap:10px;">
        <button class="btn" onclick="goView('home')">返回首页</button>
        <button class="btn" onclick="goView('tools')">工具集</button>
        <button class="btn primary" onclick="createProject()">+ 创建工程</button>
      </div>
    </div>
    <div class="proj-grid" id="projectGrid"></div>
  </div>

  <!-- 视图 3：VS Code 风格 Python IDE -->
  <div class="view" id="view-ide">
    <div class="ide-top">
      <button class="btn sm" onclick="goView('projects')">← 工程管理</button>
      <b id="ideProjName" style="color:#fff;font-size:13px;">演示工程</b>
      <span class="pill" id="pillDevice">-</span>
      <span class="pill" id="pillDdi">DDI: -</span>
      <span class="pill" id="pillAuto">Agent: -</span>
      <div class="spacer"></div>
      <button class="btn sm amber" onclick="triggerActivate()">激活 Agent</button>
      <button class="btn sm green" onclick="runProject()">▶ 运行 Python</button>
      <button class="btn sm red" onclick="stopRuntime()">■ 停止</button>
      <button class="btn sm" onclick="goView('tools')">工具集</button>
      <button class="btn sm" onclick="openDiag(false)">诊断</button>
    </div>
    <div class="ide-body">
      <div class="tree-col">
        <div class="col-head">
          <span>工程文件</span>
          <button class="btn sm primary" onclick="newFileInProject()">+ 文件</button>
        </div>
        <div class="tree-list" id="fileTree"></div>
      </div>

      <div class="code-col">
        <div class="editor-tabbar">
          <span>📄 <b id="curFilePath" style="color:#fff">__init__.py</b></span>
          <div class="spacer"></div>
          <button class="btn sm" onclick="saveCurrentFile()">保存 (Ctrl+S)</button>
          <button class="btn sm" onclick="deleteCurrentFile()">删除</button>
        </div>
        <textarea id="codeEditor" spellcheck="false"></textarea>
        <div class="output-wrap">
          <div class="col-head">
            <span>输出（端侧 CPython 3.12 实时日志）</span>
            <div>
              <span id="runStateLabel" style="margin-right:8px;">空闲</span>
              <button class="btn sm" onclick="clearConsole()">清空</button>
            </div>
          </div>
          <div id="consoleOut">[系统] 连接成功</div>
        </div>
      </div>

      <div class="inspector-col">
        <div class="tabs">
          <div class="tab active" id="tab-screen" onclick="switchTab('screen')">截屏 / 取色</div>
          <div class="tab" id="tab-nodes" onclick="switchTab('nodes')">控件检索</div>
          <div class="tab" id="tab-ocr" onclick="switchTab('ocr')">OCR / 条码</div>
        </div>
        <div class="pane active" id="pane-screen">
          <div style="display:flex;gap:6px;">
            <button class="btn sm primary" style="flex:1" onclick="captureScreen()">刷新截屏</button>
            <button class="btn sm" onclick="hitTestLast()">点探测</button>
          </div>
          <div class="screen-box">
            <canvas id="screenCanvas"></canvas>
            <span id="screenHint" style="color:#64748b;font-size:12px;">点击「刷新截屏」查看手机画面</span>
          </div>
          <div class="info-box" id="pickInfo">点击画面任意位置读取坐标(pt/px/比例)与颜色</div>
          <div style="display:flex;gap:6px;">
            <button class="btn sm" style="flex:1" onclick="insertPickClick()">插入 action.click</button>
            <button class="btn sm" style="flex:1" onclick="insertPickColor()">插入 FindColors</button>
          </div>
        </div>
        <div class="pane" id="pane-nodes">
          <div style="display:flex;gap:6px;">
            <input class="inp" id="nodeFilter" placeholder="过滤 label / name / type..." oninput="renderNodes()" />
            <button class="btn sm primary" onclick="fetchNodes()">拉取</button>
          </div>
          <div id="nodeList" style="display:flex;flex-direction:column;gap:6px;">
            <div style="color:#64748b;font-size:12px;">点击「拉取」获取当前页面 AX 控件树</div>
          </div>
        </div>
        <div class="pane" id="pane-ocr">
          <div style="display:flex;gap:6px;">
            <button class="btn sm primary" style="flex:1" onclick="runOcr()">Apple Vision OCR</button>
            <button class="btn sm" onclick="runBarcode()">扫二维码</button>
          </div>
          <div id="ocrList" style="display:flex;flex-direction:column;gap:6px;">
            <div style="color:#64748b;font-size:12px;">端侧离线识别中英文，点击结果插入 Python 代码</div>
          </div>
        </div>
      </div>
    </div>
  </div>

  <!-- 视图 4：开发工具集 -->
  <div class="view" id="view-tools">
    <div class="tools-wrap">
      <div style="text-align:center;margin-bottom:28px;">
        <div class="logo-badge" style="margin:0 auto 12px;">A</div>
        <h2 style="font-size:24px;color:#0f172a;">AScript 开发工具集</h2>
        <p style="font-size:13px;color:#64748b;margin-top:6px;">好用的 iOS 自动化工具，局域网免 Mac 即开即用</p>
      </div>
      <div style="font-size:13px;color:#64748b;font-weight:600;">编程相关</div>
      <div class="tools-grid">
        <div class="tool-card" onclick="openToolInIDE('nodes')">
          <div style="font-size:26px;">🧩</div>
          <div><b>控件检索</b><br><span class="tool-tag">AX 控件树生成器</span></div>
        </div>
        <div class="tool-card" onclick="openToolInIDE('screen')">
          <div style="font-size:26px;">🎨</div>
          <div><b>图色检索</b><br><span class="tool-tag">截屏取色 / 坐标</span></div>
        </div>
        <div class="tool-card" onclick="openToolInIDE('ocr')">
          <div style="font-size:26px;">👁️</div>
          <div><b>离线 OCR & 条码</b><br><span class="tool-tag">Apple Vision 端侧</span></div>
        </div>
      </div>
      <div style="font-size:13px;color:#64748b;font-weight:600;">工程与系统</div>
      <div class="tools-grid">
        <div class="tool-card" onclick="goView('projects')">
          <div style="font-size:26px;">📁</div>
          <div><b>工程管理</b><br><span class="tool-tag">Python 多工程</span></div>
        </div>
        <div class="tool-card" onclick="openDiag(false)">
          <div style="font-size:26px;">🩺</div>
          <div><b>环境诊断</b><br><span class="tool-tag">/health 状态</span></div>
        </div>
        <div class="tool-card" onclick="openDiag(true)">
          <div style="font-size:26px;">🔬</div>
          <div><b>私有方法自检</b><br><span class="tool-tag">/debug/methods</span></div>
        </div>
      </div>
      <div style="text-align:center;margin-top:12px;">
        <button class="btn" style="background:#fff;color:#334155;border-color:#cbd5e1;" onclick="goView('home')">返回首页</button>
      </div>
    </div>
  </div>

  <!-- 诊断弹窗 -->
  <div class="modal-mask" id="diagModal" onclick="if(event.target===this)this.classList.remove('show')">
    <div class="modal">
      <div class="col-head">
        <span id="diagTitle">设备诊断</span>
        <button class="btn sm" onclick="document.getElementById('diagModal').classList.remove('show')">关闭</button>
      </div>
      <pre id="diagJson">加载中...</pre>
    </div>
  </div>

<script>
  let currentProject = "演示工程";
  let currentFile = "__init__.py";
  let lastHealth = {};
  let cachedNodes = [];
  let lastPick = null;

  async function api(path, opts = {}) {
    const res = await fetch(path, opts);
    const ct = res.headers.get("content-type") || "";
    return ct.includes("application/json") ? await res.json() : res;
  }

  function goView(name) {
    document.querySelectorAll(".view").forEach(v => v.classList.remove("active"));
    document.getElementById("view-" + name).classList.add("active");
    if (name === "projects") loadProjects();
    if (name === "ide") openProject(currentProject);
  }

  function openToolInIDE(tab) {
    goView("ide");
    switchTab(tab);
  }

  async function refreshHealth() {
    try {
      const res = await api("/health");
      const d = res.data || {};
      lastHealth = d;
      const summary = `${d.device_name || "iPhone"} · iOS ${d.ios_version || "?"} · ${d.width_pt}x${d.height_pt} @${d.scale}x`;
      document.getElementById("homeDeviceLine").textContent = summary + (d.automation_active ? " · Automation Running ✓" : " · 等待激活");
      document.getElementById("pillDevice").textContent = summary;
      const pDdi = document.getElementById("pillDdi");
      pDdi.textContent = d.ddi_mounted ? `DDI: ${d.ddi_root}` : "DDI: 未挂载";
      pDdi.className = "pill " + (d.ddi_mounted ? "ok" : "warn");
      const pAuto = document.getElementById("pillAuto");
      pAuto.textContent = d.automation_active ? "Automation Running" : "Agent: 未激活";
      pAuto.className = "pill " + (d.automation_active ? "ok" : "err");
    } catch (e) {}
  }

  async function triggerActivate() {
    appendLog("正在请求端侧 Agent 激活，请在手机上输入锁屏密码...");
    const res = await api("/activate", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    appendLog("激活返回: " + (res.message || JSON.stringify(res)));
    await refreshHealth();
  }

  async function openDiag(showMethods) {
    document.getElementById("diagTitle").textContent = showMethods ? "ObjC 运行时私有方法自检 (/debug/methods)" : "设备与 DDI 诊断 (/health)";
    document.getElementById("diagJson").textContent = "加载中...";
    document.getElementById("diagModal").classList.add("show");
    const res = await api(showMethods ? "/debug/methods" : "/health");
    document.getElementById("diagJson").textContent = JSON.stringify(res, null, 2);
  }

  // ========== 工程管理 ==========
  async function loadProjects() {
    const res = await api("/projects");
    const list = res.projects || [];
    if (list.length && !list.find(p => p.name === currentProject)) currentProject = list[0].name;
    const grid = document.getElementById("projectGrid");
    grid.innerHTML = list.map(p => `
      <div class="proj-card" onclick="openProject('${esc(p.name)}')">
        <div class="proj-icon">🐍</div>
        <div style="flex:1;min-width:0;">
          <div style="font-weight:700;font-size:15px;color:#fff;">${esc(p.name)}</div>
          <div style="font-size:11px;color:#8b95a8;margin-top:4px;">${esc(p.updated_at)} · ${esc(p.size_text)}</div>
        </div>
        <button class="btn sm" onclick="event.stopPropagation();deleteProject('${esc(p.name)}')">删</button>
      </div>
    `).join("") || '<div style="color:#8b95a8">暂无工程，点击右上角「+ 创建工程」</div>';
  }

  async function createProject() {
    const name = prompt("请输入新工程名称：", "新脚本工程");
    if (!name) return;
    const res = await api("/projects/create", {
      method: "POST", headers: {"Content-Type":"application/json"}, body: JSON.stringify({ name })
    });
    if (res.ok) {
      currentProject = res.name;
      openProject(res.name);
    }
  }

  async function deleteProject(name) {
    if (!confirm("确定删除整个工程 " + name + " 吗？")) return;
    await api("/projects/delete", {
      method: "POST", headers: {"Content-Type":"application/json"}, body: JSON.stringify({ name })
    });
    loadProjects();
  }

  async function openProject(name) {
    currentProject = name;
    document.getElementById("ideProjName").textContent = name;
    document.querySelectorAll(".view").forEach(v => v.classList.remove("active"));
    document.getElementById("view-ide").classList.add("active");
    await loadTree();
    await loadFile("__init__.py");
  }

  async function loadTree() {
    const res = await api("/projects/tree?project=" + encodeURIComponent(currentProject));
    const el = document.getElementById("fileTree");
    el.innerHTML = renderTreeHTML(res.tree || [], 0);
  }

  function renderTreeHTML(nodes, depth) {
    return nodes.map(n => {
      const pad = 8 + depth * 14;
      if (n.type === "dir") {
        return `<div class="tree-item" style="padding-left:${pad}px;color:#94a3b8;cursor:default;">📁 ${esc(n.name)}</div>` +
          renderTreeHTML(n.children || [], depth + 1);
      }
      const act = n.path === currentFile ? "active" : "";
      const icon = n.name.endsWith(".py") ? "🐍" : (n.name.endsWith(".html") ? "🌐" : "📄");
      return `<div class="tree-item ${act}" style="padding-left:${pad}px;" onclick="loadFile('${esc(n.path)}')">${icon} ${esc(n.name)}</div>`;
    }).join("");
  }

  async function loadFile(relPath) {
    currentFile = relPath;
    document.getElementById("curFilePath").textContent = relPath;
    const res = await api("/projects/file/read", {
      method: "POST", headers: {"Content-Type":"application/json"},
      body: JSON.stringify({ project: currentProject, path: relPath })
    });
    document.getElementById("codeEditor").value = res.ok ? (res.content || "") : "";
    loadTree();
  }

  async function saveCurrentFile() {
    const content = document.getElementById("codeEditor").value;
    const res = await api("/projects/file/save", {
      method: "POST", headers: {"Content-Type":"application/json"},
      body: JSON.stringify({ project: currentProject, path: currentFile, content })
    });
    if (res.ok) appendLog("已保存: " + currentProject + "/" + currentFile);
  }

  async function newFileInProject() {
    const rel = prompt("输入相对路径（如 task.py 或 res/ui/panel.html）：", "helper.py");
    if (!rel) return;
    await api("/projects/file/save", {
      method: "POST", headers: {"Content-Type":"application/json"},
      body: JSON.stringify({ project: currentProject, path: rel, content: "" })
    });
    await loadTree();
    await loadFile(rel);
  }

  async function deleteCurrentFile() {
    if (!confirm("确定删除文件 " + currentFile + " 吗？")) return;
    await api("/projects/file/delete", {
      method: "POST", headers: {"Content-Type":"application/json"},
      body: JSON.stringify({ project: currentProject, path: currentFile })
    });
    await loadTree();
    await loadFile("__init__.py");
  }

  // ========== 运行 CPython ==========
  async function runProject() {
    await saveCurrentFile();
    let targetPath = currentFile;
    let code = document.getElementById("codeEditor").value;
    // 若当前打开的是 HTML/JSON 等非脚本文件，自动改为运行工程入口 __init__.py（与 AScript 一致）
    if (!targetPath.endsWith(".py") && !targetPath.endsWith(".js")) {
      targetPath = "__init__.py";
      const f = await api("/projects/file/read", {
        method: "POST", headers: {"Content-Type":"application/json"},
        body: JSON.stringify({ project: currentProject, path: targetPath })
      });
      code = f.ok ? (f.content || "") : "";
    }
    const res = await api("/runtime/run", {
      method: "POST", headers: {"Content-Type":"application/json"},
      body: JSON.stringify({ project: currentProject, path: targetPath, code })
    });
    if (!res.ok) appendLog("启动失败: " + (res.message || res.error));
    pollRuntime();
  }

  async function stopRuntime() {
    await api("/runtime/stop", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    pollRuntime();
  }

  async function clearConsole() {
    await api("/runtime/clear_logs", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    document.getElementById("consoleOut").textContent = "";
  }

  async function pollRuntime() {
    try {
      const res = await api("/runtime/status");
      const st = res.data || {};
      document.getElementById("runStateLabel").textContent = st.running ? `运行中: ${st.script}` : "空闲";
      document.getElementById("runStateLabel").style.color = st.running ? "#4ade80" : "#8b95a8";
      if (Array.isArray(st.logs) && st.logs.length) {
        const out = document.getElementById("consoleOut");
        out.textContent = st.logs.join("\n");
        out.scrollTop = out.scrollHeight;
      }
    } catch (e) {}
  }

  function appendLog(msg) {
    const out = document.getElementById("consoleOut");
    const t = new Date().toTimeString().slice(0, 8);
    out.textContent += (out.textContent ? "\n" : "") + `[${t}] ${msg}`;
    out.scrollTop = out.scrollHeight;
  }

  function insertCode(snip) {
    const ta = document.getElementById("codeEditor");
    const s = ta.selectionStart, e = ta.selectionEnd;
    ta.value = ta.value.slice(0, s) + snip + ta.value.slice(e);
    ta.selectionStart = ta.selectionEnd = s + snip.length;
    ta.focus();
  }

  // ========== 右侧工具面板 ==========
  function switchTab(name) {
    document.querySelectorAll(".tab").forEach(t => t.classList.remove("active"));
    document.querySelectorAll(".pane").forEach(p => p.classList.remove("active"));
    document.getElementById("tab-" + name).classList.add("active");
    document.getElementById("pane-" + name).classList.add("active");
  }

  async function captureScreen() {
    const hint = document.getElementById("screenHint");
    hint.style.display = "block";
    hint.textContent = "截屏中...";
    try {
      const resp = await fetch("/screenshot?t=" + Date.now());
      if (!resp.ok) {
        const err = await resp.json().catch(() => ({}));
        hint.textContent = "截屏失败: " + (err.error || resp.status);
        return;
      }
      const blob = await resp.blob();
      const img = new Image();
      img.onload = () => {
        const c = document.getElementById("screenCanvas");
        c.width = img.width; c.height = img.height;
        c.getContext("2d").drawImage(img, 0, 0);
        hint.style.display = "none";
      };
      img.src = URL.createObjectURL(blob);
    } catch (e) { hint.textContent = "异常: " + e; }
  }

  document.getElementById("screenCanvas").addEventListener("click", (e) => {
    const c = e.target;
    if (!c.width || !c.height) return;
    const r = c.getBoundingClientRect();
    const xPx = Math.round((e.clientX - r.left) * (c.width / r.width));
    const yPx = Math.round((e.clientY - r.top) * (c.height / r.height));
    const p = c.getContext("2d").getImageData(xPx, yPx, 1, 1).data;
    const hex = "#" + [p[0], p[1], p[2]].map(v => v.toString(16).padStart(2, "0")).join("").toUpperCase();
    const scale = lastHealth.scale || 3;
    const xPt = +(xPx / scale).toFixed(1), yPt = +(yPx / scale).toFixed(1);
    const nx = +(xPx / c.width).toFixed(4), ny = +(yPx / c.height).toFixed(4);
    lastPick = { xPx, yPx, xPt, yPt, nx, ny, hex };
    document.getElementById("pickInfo").innerHTML =
      `pt: (${xPt}, ${yPt}) | px: (${xPx}, ${yPx})<br>比例: (${nx}, ${ny}) | 颜色: <b style="color:${hex}">${hex}</b>`;
  });

  function insertPickClick() {
    if (!lastPick) return alert("请先截屏并点击画面");
    insertCode(`action.click(${lastPick.xPt}, ${lastPick.yPt})\n`);
  }

  function insertPickColor() {
    if (!lastPick) return alert("请先截屏并点击画面");
    insertCode(`hit = screen.FindColors.find("${lastPick.xPx},${lastPick.yPx},${lastPick.hex}")\n`);
  }

  async function hitTestLast() {
    if (!lastPick) return alert("请先截屏并点击画面");
    const res = await api("/nodes/hit_test", {
      method: "POST", headers: {"Content-Type":"application/json"},
      body: JSON.stringify({ x: lastPick.xPt, y: lastPick.yPt })
    });
    if (res.ok && res.node) {
      appendLog("点探测命中: " + JSON.stringify(res.node));
      if (res.node.label) insertCode(`Selector().label(${JSON.stringify(res.node.label)}).click().find(timeout=3000)\n`);
    } else appendLog("点探测未命中: " + (res.error || "空"));
  }

  async function fetchNodes() {
    const box = document.getElementById("nodeList");
    box.innerHTML = '<div style="color:#94a3b8;font-size:12px;">拉取 AX 控件树中...</div>';
    const res = await api("/nodes/find", {
      method: "POST", headers: {"Content-Type":"application/json"}, body: JSON.stringify({ visible: true })
    });
    if (!res.ok) {
      box.innerHTML = `<div style="color:#fca5a5;font-size:12px;">拉取失败: ${esc(res.error)}</div>`;
      return;
    }
    cachedNodes = res.nodes || [];
    renderNodes();
  }

  function renderNodes() {
    const kw = (document.getElementById("nodeFilter").value || "").toLowerCase();
    const list = cachedNodes.filter(n =>
      !kw || (n.label||"").toLowerCase().includes(kw) || (n.name||"").toLowerCase().includes(kw) || (n.type||"").toLowerCase().includes(kw)
    );
    window._filteredNodes = list;
    const box = document.getElementById("nodeList");
    box.innerHTML = list.slice(0, 120).map((n, i) => `
      <div class="node-card" onclick="pickNode(${i})">
        <div><b>${esc(n.label || n.name || "(无文本)")}</b></div>
        <div class="node-sub">type=${esc(n.type)} · pt=(${Math.round(n.center.x)}, ${Math.round(n.center.y)})</div>
      </div>
    `).join("") || '<div style="color:#64748b;font-size:12px;">当前页面返回 0 个控件（可点「诊断 -> 私有方法自检」查看详情）</div>';
  }

  function pickNode(i) {
    const n = (window._filteredNodes || [])[i];
    if (!n) return;
    if (n.label) insertCode(`Selector().label(${JSON.stringify(n.label)}).visible(True).click().find(timeout=3000)\n`);
    else if (n.name) insertCode(`Selector().name(${JSON.stringify(n.name)}).visible(True).click().find(timeout=3000)\n`);
    else insertCode(`action.click(${Math.round(n.center.x)}, ${Math.round(n.center.y)})\n`);
  }

  async function runOcr() {
    const box = document.getElementById("ocrList");
    box.innerHTML = '<div style="color:#94a3b8;font-size:12px;">Apple Vision 识别中...</div>';
    const res = await api("/vision/ocr", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    if (!res.ok) { box.innerHTML = `<div style="color:#fca5a5;font-size:12px;">${esc(res.error)}</div>`; return; }
    window._ocrItems = res.items || [];
    box.innerHTML = window._ocrItems.map((it, i) => `
      <div class="node-card" onclick="pickOcr(${i})">
        <div><b>${esc(it.text)}</b></div>
        <div class="node-sub">conf=${(it.confidence*100).toFixed(0)}% · pt=(${Math.round(it.center.x)}, ${Math.round(it.center.y)})</div>
      </div>
    `).join("") || '<div style="color:#64748b;font-size:12px;">未识别到文字</div>';
  }

  function pickOcr(i) {
    const it = (window._ocrItems || [])[i];
    if (!it) return;
    insertCode(`screen.Ocr.click(${JSON.stringify(it.text)})\n`);
  }

  async function runBarcode() {
    const box = document.getElementById("ocrList");
    const res = await api("/vision/barcode", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    const items = res.items || [];
    box.innerHTML = items.map(it => `<div class="node-card"><b>${esc(it.payload)}</b><div class="node-sub">${esc(it.symbology)}</div></div>`).join("")
      || '<div style="color:#64748b;font-size:12px;">未识别到二维码或条码</div>';
  }

  function esc(s) {
    return String(s || "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  }

  document.getElementById("codeEditor").addEventListener("keydown", (e) => {
    if (e.key === "Tab") { e.preventDefault(); insertCode("    "); }
    else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "s") { e.preventDefault(); saveCurrentFile(); }
    else if ((e.ctrlKey || e.metaKey) && e.key === "Enter") { e.preventDefault(); runProject(); }
  });

  refreshHealth();
  setInterval(pollRuntime, 1000);
  setInterval(refreshHealth, 6000);
</script>
</body>
</html>
"""#
}
