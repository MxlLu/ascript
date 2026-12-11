import Foundation

/// 内置浏览器 Web IDE（GET / 直接访问），零外网 CDN 依赖，局域网离线即开即用。
enum WebIDEPage {
    static let html: String = #"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>iOS Agent Web IDE</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  :root {
    --bg: #0f172a; --panel: #1e293b; --panel2: #162033; --border: #334155;
    --text: #e2e8f0; --muted: #94a3b8; --blue: #3b82f6; --green: #22c55e;
    --amber: #f59e0b; --red: #ef4444;
  }
  body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "Microsoft YaHei", sans-serif;
    background: var(--bg); color: var(--text); height: 100vh; display: flex; flex-direction: column; overflow: hidden;
  }
  .topbar {
    height: 50px; background: var(--panel); border-bottom: 1px solid var(--border);
    padding: 0 14px; display: flex; align-items: center; gap: 10px; flex-shrink: 0;
  }
  .brand { font-weight: 700; font-size: 15px; color: #fff; margin-right: 6px; }
  .pill { font-size: 12px; padding: 3px 10px; border-radius: 999px; background: #0f172a; border: 1px solid var(--border); color: var(--muted); }
  .pill.ok { color: #86efac; border-color: #166534; background: #052e16; }
  .pill.warn { color: #fde68a; border-color: #854d0e; background: #422006; }
  .pill.err { color: #fca5a5; border-color: #991b1b; background: #450a0a; }
  .spacer { flex: 1; }
  .btn {
    border: 1px solid var(--border); background: #273449; color: var(--text);
    padding: 6px 12px; border-radius: 7px; font-size: 12px; font-weight: 600; cursor: pointer;
  }
  .btn:hover { filter: brightness(1.12); }
  .btn.primary { background: var(--blue); border-color: var(--blue); color: #fff; }
  .btn.green { background: var(--green); border-color: var(--green); color: #052e16; }
  .btn.red { background: var(--red); border-color: var(--red); color: #fff; }
  .btn.amber { background: var(--amber); border-color: var(--amber); color: #1c1917; }
  .btn.sm { padding: 4px 8px; font-size: 11px; }

  .workspace { flex: 1; display: flex; min-height: 0; }

  /* 左侧：脚本列表 + 快捷代码片段 */
  .sidebar {
    width: 220px; background: var(--panel2); border-right: 1px solid var(--border);
    display: flex; flex-direction: column; flex-shrink: 0;
  }
  .sec-head {
    padding: 10px 12px; font-size: 12px; font-weight: 600; color: var(--muted);
    border-bottom: 1px solid var(--border); display: flex; justify-content: space-between; align-items: center;
  }
  .file-list { overflow-y: auto; max-height: 45%; padding: 6px; }
  .file-item {
    padding: 7px 10px; border-radius: 6px; font-size: 13px; cursor: pointer;
    display: flex; justify-content: space-between; align-items: center; margin-bottom: 2px;
  }
  .file-item:hover { background: #243249; }
  .file-item.active { background: #1d4ed8; color: #fff; }
  .snippets { flex: 1; overflow-y: auto; padding: 8px; display: flex; flex-direction: column; gap: 6px; }
  .snip {
    text-align: left; background: #1e293b; border: 1px solid var(--border); color: #cbd5e1;
    border-radius: 6px; padding: 6px 8px; font-size: 12px; cursor: pointer;
  }
  .snip:hover { border-color: var(--blue); color: #fff; }

  /* 中间：代码编辑器 + 实时控制台 */
  .editor-col { flex: 1; display: flex; flex-direction: column; min-width: 0; border-right: 1px solid var(--border); }
  .editor-bar {
    background: var(--panel2); border-bottom: 1px solid var(--border);
    padding: 6px 12px; display: flex; align-items: center; gap: 8px; font-size: 12px; color: var(--muted);
  }
  #codeEditor {
    flex: 1; width: 100%; resize: none; border: none; outline: none; padding: 14px;
    background: #0b1220; color: #e2e8f0;
    font-family: Consolas, "JetBrains Mono", Menlo, monospace; font-size: 13px; line-height: 1.6;
    tab-size: 2;
  }
  .console-wrap { height: 210px; background: #090e1a; border-top: 1px solid var(--border); display: flex; flex-direction: column; }
  .console-out {
    flex: 1; overflow-y: auto; padding: 10px 12px;
    font-family: Consolas, monospace; font-size: 12px; line-height: 1.5; color: #cbd5e1; white-space: pre-wrap;
  }

  /* 右侧：屏幕图色 / 控件树 / Apple Vision OCR */
  .inspector { width: 360px; background: var(--panel2); display: flex; flex-direction: column; flex-shrink: 0; }
  .tabs { display: flex; border-bottom: 1px solid var(--border); background: var(--panel); }
  .tab {
    flex: 1; text-align: center; padding: 10px 4px; font-size: 12px; font-weight: 600;
    color: var(--muted); cursor: pointer; border-bottom: 2px solid transparent;
  }
  .tab.active { color: #fff; border-bottom-color: var(--blue); }
  .tab-pane { display: none; flex: 1; flex-direction: column; min-height: 0; padding: 10px; overflow-y: auto; gap: 10px; }
  .tab-pane.active { display: flex; }

  .screen-box {
    background: #090e1a; border: 1px solid var(--border); border-radius: 8px;
    min-height: 260px; display: flex; align-items: center; justify-content: center; overflow: hidden; position: relative;
  }
  #screenCanvas { max-width: 100%; max-height: 420px; cursor: crosshair; display: block; }
  .kv-card {
    background: var(--panel); border: 1px solid var(--border); border-radius: 8px;
    padding: 8px 10px; font-size: 12px; line-height: 1.6; font-family: Consolas, monospace;
  }
  .color-dot { display: inline-block; width: 12px; height: 12px; border-radius: 3px; vertical-align: middle; margin-right: 4px; border: 1px solid #fff; }
  .list-box { display: flex; flex-direction: column; gap: 6px; }
  .item-card {
    background: var(--panel); border: 1px solid var(--border); border-radius: 6px;
    padding: 7px 9px; font-size: 12px; cursor: pointer;
  }
  .item-card:hover { border-color: var(--blue); }
  .item-sub { color: var(--muted); font-size: 11px; margin-top: 3px; font-family: Consolas, monospace; }
  input.search {
    width: 100%; padding: 6px 8px; border-radius: 6px; border: 1px solid var(--border);
    background: #0b1220; color: #fff; font-size: 12px; outline: none;
  }

  .modal-mask { display: none; position: fixed; inset: 0; background: rgba(0,0,0,0.6); align-items: center; justify-content: center; z-index: 50; }
  .modal-mask.show { display: flex; }
  .modal { background: var(--panel); border: 1px solid var(--border); border-radius: 10px; width: 560px; max-height: 80vh; display: flex; flex-direction: column; }
  .modal pre { padding: 12px; overflow: auto; font-family: Consolas, monospace; font-size: 12px; color: #cbd5e1; }
</style>
</head>
<body>
  <div class="topbar">
    <span class="brand">⚡ iOS Agent Web IDE</span>
    <span class="pill" id="pillDevice">检测设备中...</span>
    <span class="pill" id="pillDdi">DDI: -</span>
    <span class="pill" id="pillAuto">Agent: -</span>
    <div class="spacer"></div>
    <button class="btn amber" onclick="triggerActivate()">激活 Agent</button>
    <button class="btn green" id="btnRun" onclick="runCurrent()">▶ 运行脚本</button>
    <button class="btn red" id="btnStop" onclick="stopRuntime()">■ 停止</button>
    <button class="btn" onclick="openDiag()">诊断</button>
  </div>

  <div class="workspace">
    <div class="sidebar">
      <div class="sec-head">
        <span>脚本工程</span>
        <button class="btn sm primary" onclick="newScript()">+ 新建</button>
      </div>
      <div class="file-list" id="fileList"></div>
      <div class="sec-head"><span>快捷代码片段</span></div>
      <div class="snippets">
        <button class="snip" onclick="insertCode('Selector().label(\"确认\").visible(true).click().find(3000);\n')">🧩 控件查找点击</button>
        <button class="snip" onclick="insertCode('const hit = Ocr.find(\"优惠券\", 0.5);\nif (hit) hit.click();\n')">👁️ Apple Vision OCR</button>
        <button class="snip" onclick="insertCode('const c = FindColors.find(\"#FF3B30|10,0,#FFFFFF\", 18);\nif (c) c.click();\n')">🎨 多点找色点击</button>
        <button class="snip" onclick="insertCode('log(Barcode.scan());\n')">📷 识别二维码/条码</button>
        <button class="snip" onclick="insertCode('system.appStart(\"微信\");\nsleep(1500);\n')">🚀 一行启动 App</button>
        <button class="snip" onclick="insertCode('action.swipe(0.5, 0.78, 0.5, 0.22, 350);\n')">👆 拟人化上滑</button>
        <button class="snip" onclick="insertCode('action.longPress(0.5, 0.5, 800);\n')">⏱️ 长按操作</button>
        <button class="snip" onclick="insertCode('system.setClipboard(\"测试文本\");\nsystem.notify(\"任务完成\", \"脚本已执行\");\n')">📋 剪贴板 & 通知</button>
      </div>
    </div>

    <div class="editor-col">
      <div class="editor-bar">
        <span>当前文件: <b id="curFileName" style="color:#fff">demo.js</b></span>
        <div class="spacer"></div>
        <button class="btn sm" onclick="saveCurrent()">保存 (Ctrl+S)</button>
        <button class="btn sm" onclick="deleteCurrent()">删除</button>
      </div>
      <textarea id="codeEditor" spellcheck="false"></textarea>
      <div class="console-wrap">
        <div class="sec-head">
          <span>实时运行日志（端侧脱机引擎 · JavaScriptCore）</span>
          <div>
            <span id="runStateLabel" style="margin-right:8px;color:#94a3b8;">空闲</span>
            <button class="btn sm" onclick="clearConsole()">清空</button>
          </div>
        </div>
        <div class="console-out" id="consoleOut">等待运行脚本...</div>
      </div>
    </div>

    <div class="inspector">
      <div class="tabs">
        <div class="tab active" onclick="switchTab('screen', this)">截屏 / 取色</div>
        <div class="tab" onclick="switchTab('nodes', this)">控件树</div>
        <div class="tab" onclick="switchTab('ocr', this)">OCR / 条码</div>
      </div>

      <div class="tab-pane active" id="pane-screen">
        <div style="display:flex;gap:6px;">
          <button class="btn primary" style="flex:1" onclick="captureScreen()">刷新截屏</button>
          <button class="btn" onclick="hitTestLast()">点探测控件</button>
        </div>
        <div class="screen-box">
          <canvas id="screenCanvas"></canvas>
          <span id="screenHint" style="color:#64748b;font-size:12px;">点击「刷新截屏」预览手机画面</span>
        </div>
        <div class="kv-card" id="pickInfo">点击画面任意位置获取坐标（pt / px / 比例）与 HEX 颜色</div>
        <div style="display:flex;gap:6px;">
          <button class="btn sm" style="flex:1" onclick="insertPickedClick()">插入点击代码</button>
          <button class="btn sm" style="flex:1" onclick="insertPickedColor()">插入比色代码</button>
        </div>
      </div>

      <div class="tab-pane" id="pane-nodes">
        <div style="display:flex;gap:6px;">
          <input class="search" id="nodeFilter" placeholder="按 label / name / type 过滤..." oninput="renderNodes()" />
          <button class="btn primary" onclick="fetchNodes()">拉取</button>
        </div>
        <div class="list-box" id="nodeList"><div style="color:#64748b;font-size:12px;">点击「拉取」获取当前页面 AX 控件树</div></div>
      </div>

      <div class="tab-pane" id="pane-ocr">
        <div style="display:flex;gap:6px;">
          <button class="btn primary" style="flex:1" onclick="runVisionOcr()">Apple Vision 离线 OCR</button>
          <button class="btn" onclick="runBarcode()">扫二维码</button>
        </div>
        <div class="list-box" id="ocrList"><div style="color:#64748b;font-size:12px;">全离线运行在 iPhone 端侧，免网络免 API Key</div></div>
      </div>
    </div>
  </div>

  <div class="modal-mask" id="diagModal" onclick="if(event.target===this)this.classList.remove('show')">
    <div class="modal">
      <div class="sec-head">
        <span>设备与 DDI 框架诊断 (/health)</span>
        <button class="btn sm" onclick="document.getElementById('diagModal').classList.remove('show')">关闭</button>
      </div>
      <pre id="diagJson">加载中...</pre>
    </div>
  </div>

<script>
  let scripts = [];
  let currentFile = "demo.js";
  let lastHealth = {};
  let cachedNodes = [];
  let lastPick = null;

  async function api(path, opts = {}) {
    const res = await fetch(path, opts);
    const ct = res.headers.get("content-type") || "";
    if (ct.includes("application/json")) return await res.json();
    return res;
  }

  async function refreshHealth() {
    try {
      const res = await api("/health");
      const d = res.data || {};
      lastHealth = d;
      document.getElementById("pillDevice").textContent = `${d.device_name || "iPhone"} · iOS ${d.ios_version || "?"} (${d.width_pt}x${d.height_pt} @${d.scale}x)`;
      const pDdi = document.getElementById("pillDdi");
      pDdi.textContent = d.ddi_mounted ? `DDI: 已挂载 (${d.ddi_root})` : "DDI: 未挂载";
      pDdi.className = "pill " + (d.ddi_mounted ? "ok" : "warn");
      const pAuto = document.getElementById("pillAuto");
      pAuto.textContent = d.automation_active ? "Automation Running" : "Agent: 未激活";
      pAuto.className = "pill " + (d.automation_active ? "ok" : "err");
    } catch (e) {}
  }

  async function triggerActivate() {
    appendLocalLog("正在触发端侧 Agent 激活，请在手机上输入锁屏密码...");
    const res = await api("/activate", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    appendLocalLog("激活返回: " + (res.message || JSON.stringify(res)));
    await refreshHealth();
  }

  async function openDiag() {
    await refreshHealth();
    document.getElementById("diagJson").textContent = JSON.stringify(lastHealth, null, 2);
    document.getElementById("diagModal").classList.add("show");
  }

  // 脚本管理
  async function loadScripts() {
    const res = await api("/scripts");
    scripts = res.scripts || [];
    if (scripts.length && !scripts.find(s => s.name === currentFile)) {
      currentFile = scripts[0].name;
    }
    renderFileList();
    const cur = scripts.find(s => s.name === currentFile);
    if (cur) {
      document.getElementById("curFileName").textContent = cur.name;
      document.getElementById("codeEditor").value = cur.code;
    }
  }

  function renderFileList() {
    const el = document.getElementById("fileList");
    el.innerHTML = scripts.map(s =>
      `<div class="file-item ${s.name === currentFile ? "active" : ""}" onclick="selectScript('${s.name}')">
        <span>📄 ${s.name}</span>
      </div>`
    ).join("");
  }

  function selectScript(name) {
    currentFile = name;
    const cur = scripts.find(s => s.name === name);
    document.getElementById("curFileName").textContent = name;
    document.getElementById("codeEditor").value = cur ? cur.code : "";
    renderFileList();
  }

  async function newScript() {
    const name = prompt("输入新脚本名称（例如 task1.js）：", "task1.js");
    if (!name) return;
    const res = await api("/scripts/save", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ name, code: "// 新建 iOS 自动化脚本\nlog('hello iOS Agent');\n" })
    });
    if (res.ok) {
      currentFile = res.name;
      await loadScripts();
    }
  }

  async function saveCurrent() {
    const code = document.getElementById("codeEditor").value;
    const res = await api("/scripts/save", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ name: currentFile, code })
    });
    if (res.ok) {
      appendLocalLog("已保存脚本: " + res.name);
      await loadScripts();
    }
  }

  async function deleteCurrent() {
    if (!confirm("确定删除脚本 " + currentFile + " 吗？")) return;
    await api("/scripts/delete", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ name: currentFile })
    });
    await loadScripts();
  }

  function insertCode(snippet) {
    const ta = document.getElementById("codeEditor");
    const start = ta.selectionStart, end = ta.selectionEnd;
    ta.value = ta.value.slice(0, start) + snippet + ta.value.slice(end);
    ta.selectionStart = ta.selectionEnd = start + snippet.length;
    ta.focus();
  }

  // 脚本执行与实时日志
  async function runCurrent() {
    await saveCurrent();
    const code = document.getElementById("codeEditor").value;
    const res = await api("/runtime/run", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ name: currentFile, code })
    });
    if (!res.ok) appendLocalLog("启动失败: " + (res.message || res.error));
    pollRuntime();
  }

  async function stopRuntime() {
    await api("/runtime/stop", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    pollRuntime();
  }

  async function pollRuntime() {
    try {
      const res = await api("/runtime/status");
      const st = res.data || {};
      document.getElementById("runStateLabel").textContent = st.running ? `运行中: ${st.script}` : "空闲";
      document.getElementById("runStateLabel").style.color = st.running ? "#4ade80" : "#94a3b8";
      if (Array.isArray(st.logs) && st.logs.length) {
        const out = document.getElementById("consoleOut");
        out.textContent = st.logs.join("\n");
        out.scrollTop = out.scrollHeight;
      }
    } catch (e) {}
  }

  function appendLocalLog(line) {
    const out = document.getElementById("consoleOut");
    const now = new Date().toTimeString().slice(0, 8);
    out.textContent = (out.textContent === "等待运行脚本..." ? "" : out.textContent + "\n") + `[${now}] ${line}`;
    out.scrollTop = out.scrollHeight;
  }

  function clearConsole() {
    document.getElementById("consoleOut").textContent = "";
  }

  // 右侧检查器
  function switchTab(name, el) {
    document.querySelectorAll(".tab").forEach(t => t.classList.remove("active"));
    document.querySelectorAll(".tab-pane").forEach(p => p.classList.remove("active"));
    el.classList.add("active");
    document.getElementById("pane-" + name).classList.add("active");
  }

  async function captureScreen() {
    const hint = document.getElementById("screenHint");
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
        const canvas = document.getElementById("screenCanvas");
        canvas.width = img.width;
        canvas.height = img.height;
        canvas.getContext("2d").drawImage(img, 0, 0);
        hint.style.display = "none";
      };
      img.src = URL.createObjectURL(blob);
    } catch (e) {
      hint.textContent = "截屏请求异常: " + e;
    }
  }

  document.getElementById("screenCanvas").addEventListener("click", (e) => {
    const canvas = e.target;
    if (!canvas.width || !canvas.height) return;
    const rect = canvas.getBoundingClientRect();
    const xPx = Math.round((e.clientX - rect.left) * (canvas.width / rect.width));
    const yPx = Math.round((e.clientY - rect.top) * (canvas.height / rect.height));
    const pixel = canvas.getContext("2d").getImageData(xPx, yPx, 1, 1).data;
    const hex = "#" + [pixel[0], pixel[1], pixel[2]].map(v => v.toString(16).padStart(2, "0")).join("").toUpperCase();
    const scale = lastHealth.scale || 3;
    const xPt = +(xPx / scale).toFixed(1);
    const yPt = +(yPx / scale).toFixed(1);
    const nx = +(xPx / canvas.width).toFixed(4);
    const ny = +(yPx / canvas.height).toFixed(4);
    lastPick = { xPx, yPx, xPt, yPt, nx, ny, hex };
    document.getElementById("pickInfo").innerHTML =
      `逻辑点(pt): (${xPt}, ${yPt})<br>物理像素(px): (${xPx}, ${yPx})<br>比例坐标: (${nx}, ${ny})<br>颜色: <span class="color-dot" style="background:${hex}"></span>${hex}`;
  });

  function insertPickedClick() {
    if (!lastPick) return alert("请先截屏并点击画面中的目标点");
    insertCode(`action.click(${lastPick.nx}, ${lastPick.ny}); // pt:(${lastPick.xPt},${lastPick.yPt})\n`);
  }

  function insertPickedColor() {
    if (!lastPick) return alert("请先截屏并点击画面中的目标点");
    insertCode(`const hit = FindColors.find("${lastPick.xPx},${lastPick.yPx},${lastPick.hex}", 18);\n`);
  }

  async function hitTestLast() {
    if (!lastPick) return alert("请先截屏并点击画面中的目标点");
    const res = await api("/nodes/hit_test", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ x: lastPick.xPt, y: lastPick.yPt })
    });
    if (res.ok && res.node) {
      appendLocalLog("点探测命中: " + JSON.stringify(res.node));
      if (res.node.label) insertCode(`Selector().label(${JSON.stringify(res.node.label)}).click().find(3000);\n`);
    } else {
      appendLocalLog("点探测未命中: " + (res.error || "无可见控件"));
    }
  }

  async function fetchNodes() {
    const box = document.getElementById("nodeList");
    box.innerHTML = '<div style="color:#94a3b8;font-size:12px;">拉取控件树中...</div>';
    const res = await api("/nodes/find", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ visible: true })
    });
    if (!res.ok) {
      box.innerHTML = `<div style="color:#fca5a5;font-size:12px;">拉取失败: ${res.error || "Agent 未激活"}</div>`;
      return;
    }
    cachedNodes = res.nodes || [];
    renderNodes();
  }

  function renderNodes() {
    const kw = (document.getElementById("nodeFilter").value || "").toLowerCase();
    const filtered = cachedNodes.filter(n =>
      !kw || (n.label || "").toLowerCase().includes(kw) || (n.name || "").toLowerCase().includes(kw) || (n.type || "").toLowerCase().includes(kw)
    );
    const box = document.getElementById("nodeList");
    if (!filtered.length) {
      box.innerHTML = '<div style="color:#64748b;font-size:12px;">无匹配控件</div>';
      return;
    }
    box.innerHTML = filtered.slice(0, 120).map((n, idx) => `
      <div class="item-card" onclick="pickNode(${idx})">
        <div><b>${esc(n.label || n.name || "(无文本)")}</b></div>
        <div class="item-sub">type=${esc(n.type)} · pt=(${Math.round(n.center.x)}, ${Math.round(n.center.y)})</div>
      </div>
    `).join("");
    window._filteredNodes = filtered;
  }

  function pickNode(idx) {
    const n = (window._filteredNodes || [])[idx];
    if (!n) return;
    if (n.label) insertCode(`Selector().label(${JSON.stringify(n.label)}).visible(true).click().find(3000);\n`);
    else if (n.name) insertCode(`Selector().name(${JSON.stringify(n.name)}).visible(true).click().find(3000);\n`);
    else insertCode(`action.click(${Math.round(n.center.x)}, ${Math.round(n.center.y)}, false);\n`);
  }

  async function runVisionOcr() {
    const box = document.getElementById("ocrList");
    box.innerHTML = '<div style="color:#94a3b8;font-size:12px;">正在运行 Apple Vision 离线识别...</div>';
    const res = await api("/vision/ocr", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    if (!res.ok) {
      box.innerHTML = `<div style="color:#fca5a5;font-size:12px;">OCR 失败: ${res.error || "请先激活 Agent"}</div>`;
      return;
    }
    const items = res.items || [];
    if (!items.length) {
      box.innerHTML = '<div style="color:#64748b;font-size:12px;">未识别到文字</div>';
      return;
    }
    window._ocrItems = items;
    box.innerHTML = items.map((it, idx) => `
      <div class="item-card" onclick="pickOcr(${idx})">
        <div><b>${esc(it.text)}</b></div>
        <div class="item-sub">conf=${(it.confidence * 100).toFixed(0)}% · pt=(${Math.round(it.center.x)}, ${Math.round(it.center.y)})</div>
      </div>
    `).join("");
  }

  function pickOcr(idx) {
    const it = (window._ocrItems || [])[idx];
    if (!it) return;
    insertCode(`const hit = Ocr.find(${JSON.stringify(it.text)}, 0.5);\nif (hit) hit.click();\n`);
  }

  async function runBarcode() {
    const box = document.getElementById("ocrList");
    box.innerHTML = '<div style="color:#94a3b8;font-size:12px;">正在扫描二维码/条码...</div>';
    const res = await api("/vision/barcode", { method: "POST", headers: {"Content-Type":"application/json"}, body: "{}" });
    if (!res.ok) {
      box.innerHTML = `<div style="color:#fca5a5;font-size:12px;">扫描失败: ${res.error || "请先激活 Agent"}</div>`;
      return;
    }
    const items = res.items || [];
    box.innerHTML = items.length ? items.map(it =>
      `<div class="item-card"><div><b>${esc(it.payload)}</b></div><div class="item-sub">${esc(it.symbology)}</div></div>`
    ).join("") : '<div style="color:#64748b;font-size:12px;">当前画面未检测到二维码或条码</div>';
  }

  function esc(s) {
    return String(s || "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  }

  document.getElementById("codeEditor").addEventListener("keydown", (e) => {
    if (e.key === "Tab") {
      e.preventDefault();
      insertCode("  ");
    } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "s") {
      e.preventDefault();
      saveCurrent();
    } else if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
      e.preventDefault();
      runCurrent();
    }
  });

  refreshHealth();
  loadScripts();
  setInterval(pollRuntime, 1000);
  setInterval(refreshHealth, 6000);
</script>
</body>
</html>
"""#
}
