#!/usr/bin/env python3
"""
ios-agent-active — iOS 免越狱 (15+) Agent 模式图形化一键激活工具

采用 Windows 原生 Edge WebView2 (pywebview) 渲染无黑框桌面界面：
  - 实时列出 USB 连接的 iOS 设备（设备名、UDID、产品类型、iOS 版本、DDI/开发者模式状态）
  - 一键单台 / 全部激活（自动挂载 DeveloperDiskImage，兼容 iOS 15 ~ iOS 27+）
  - 一键唤醒手机“开发者模式”开关入口
  - 一键单台 / 批量安装已签名 .ipa 文件（通过 InstallationProxyService）
  - 内置设置面板（代理地址、自动刷新开关）与折叠式实时日志栏
"""

from __future__ import annotations

import asyncio
import json
import os
import sys
import threading
import time
from pathlib import Path
from typing import Any, Optional

# pythonw.exe / PyInstaller --windowed 下 sys.stdout 和 sys.stderr 为 None，
# 必须先兜底，否则 pymobiledevice3 / logging / pywebview 写流时会静默闪退。
if sys.stdout is None:
    sys.stdout = open(os.devnull, "w", encoding="utf-8")
if sys.stderr is None:
    sys.stderr = open(os.devnull, "w", encoding="utf-8")

import webview

# 确保可导入同目录 activate.py 中的辅助函数
CURRENT_DIR = Path(__file__).resolve().parent
if str(CURRENT_DIR) not in sys.path:
    sys.path.insert(0, str(CURRENT_DIR))

from activate import _get_developer_mode, _get_device_meta, _maybe_await, list_usb_devices  # noqa: E402


async def _check_ddi_mounted(lockdown: Any, major_version: int) -> bool:
    from pymobiledevice3.services.mobile_image_mounter import MobileImageMounterService

    try:
        mounter = MobileImageMounterService(lockdown)
        if hasattr(mounter, "connect"):
            await _maybe_await(mounter.connect())
        try:
            image_types = ["Personalized", "Developer"] if major_version >= 17 else ["Developer", "Personalized"]
            for img_type in image_types:
                try:
                    if await _maybe_await(mounter.is_image_mounted(img_type)):
                        return True
                except Exception:
                    continue
            return False
        finally:
            if hasattr(mounter, "close"):
                try:
                    await _maybe_await(mounter.close())
                except Exception:
                    pass
    except Exception:
        return False


async def _scan_devices_async() -> dict[str, Any]:
    from pymobiledevice3.lockdown import create_using_usbmux

    try:
        mux_devices = await list_usb_devices()
    except Exception as exc:
        return {
            "ok": False,
            "error": f"无法连接 usbmuxd 服务（请确认已安装 iTunes / Apple 驱动）: {exc}",
            "devices": [],
        }

    results: list[dict[str, Any]] = []
    for dev in mux_devices:
        udid = getattr(dev, "serial", "")
        conn_type = getattr(dev, "connection_type", "USB")
        item: dict[str, Any] = {
            "udid": udid,
            "name": "未信任设备",
            "product_type": "-",
            "ios_version": "-",
            "build_version": "-",
            "dev_mode": False,
            "ddi_mounted": False,
            "status_text": "等待信任",
            "status_type": "warn",
            "connection_type": str(conn_type),
        }

        lockdown = None
        try:
            lockdown = await _maybe_await(create_using_usbmux(serial=udid, autopair=False))
            name, product_type, ios_version, build_version = await _get_device_meta(lockdown)
            major = int(ios_version.split(".")[0]) if ios_version and ios_version[0].isdigit() else 0
            dev_mode = await _get_developer_mode(lockdown)
            ddi_mounted = await _check_ddi_mounted(lockdown, major)

            if major >= 16 and not dev_mode:
                status_text, status_type = "未开开发者模式", "danger"
            elif ddi_mounted:
                status_text, status_type = "DDI 已挂载", "success"
            else:
                status_text, status_type = "未激活", "warn"

            item.update(
                {
                    "name": name,
                    "product_type": product_type,
                    "ios_version": ios_version,
                    "build_version": build_version,
                    "dev_mode": dev_mode,
                    "ddi_mounted": ddi_mounted,
                    "status_text": status_text,
                    "status_type": status_type,
                }
            )
        except Exception as exc:
            item["status_text"] = "请信任此电脑" if "pair" in str(exc).lower() else "连接受限"
            item["status_type"] = "danger"
        finally:
            if lockdown is not None and hasattr(lockdown, "close"):
                try:
                    await _maybe_await(lockdown.close())
                except Exception:
                    pass

        results.append(item)

    return {"ok": True, "devices": results}


async def _activate_one_async(udid: str) -> dict[str, Any]:
    from pymobiledevice3.exceptions import (
        AlreadyMountedError,
        DeveloperModeIsNotEnabledError,
        UserDeniedPairingError,
    )
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.amfi import AmfiService
    from pymobiledevice3.services.mobile_image_mounter import auto_mount

    lockdown = None
    try:
        lockdown = await _maybe_await(create_using_usbmux(serial=udid, autopair=True))
        name, _, ios_version, _ = await _get_device_meta(lockdown)
        major = int(ios_version.split(".")[0]) if ios_version and ios_version[0].isdigit() else 0
        dev_mode = await _get_developer_mode(lockdown)

        if major >= 16 and not dev_mode:
            try:
                amfi = AmfiService(lockdown)
                await _maybe_await(amfi.reveal_developer_mode_option_in_ui())
            except Exception:
                pass
            return {
                "ok": False,
                "udid": udid,
                "message": f"[{name}] 未开启开发者模式，请在 设置->隐私与安全性->开发者模式 中开启并重启手机",
            }

        try:
            await _maybe_await(auto_mount(lockdown))
            return {
                "ok": True,
                "udid": udid,
                "message": f"[{name}] DDI 挂载成功！请打开手机上的 IOSAgentHost 触发 Automation Running（可拔线）",
            }
        except AlreadyMountedError:
            return {
                "ok": True,
                "udid": udid,
                "message": f"[{name}] DDI 已处于挂载状态，可直接打开手机上的 IOSAgentHost",
            }
        except DeveloperModeIsNotEnabledError:
            return {
                "ok": False,
                "udid": udid,
                "message": f"[{name}] 请先开启手机开发者模式并重启",
            }
    except UserDeniedPairingError:
        return {"ok": False, "udid": udid, "message": f"[{udid[:8]}...] 手机端拒绝了信任此电脑"}
    except Exception as exc:
        return {"ok": False, "udid": udid, "message": f"[{udid[:8]}...] 激活失败: {exc}"}
    finally:
        if lockdown is not None and hasattr(lockdown, "close"):
            try:
                await _maybe_await(lockdown.close())
            except Exception:
                pass


async def _reveal_dev_mode_async(udid: str) -> dict[str, Any]:
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.amfi import AmfiService

    lockdown = None
    try:
        lockdown = await _maybe_await(create_using_usbmux(serial=udid, autopair=True))
        amfi = AmfiService(lockdown)
        await _maybe_await(amfi.reveal_developer_mode_option_in_ui())
        return {"ok": True, "udid": udid, "message": "已推送显示开发者模式入口，请在手机 设置->隐私与安全性 底部开启"}
    except Exception as exc:
        return {"ok": False, "udid": udid, "message": f"触发失败: {exc}"}
    finally:
        if lockdown is not None and hasattr(lockdown, "close"):
            try:
                await _maybe_await(lockdown.close())
            except Exception:
                pass


async def _install_ipa_one_async(udid: str, ipa_path: str) -> dict[str, Any]:
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.installation_proxy import InstallationProxyService

    lockdown = None
    try:
        lockdown = await _maybe_await(create_using_usbmux(serial=udid, autopair=True))
        name, _, _, _ = await _get_device_meta(lockdown)
        installer = InstallationProxyService(lockdown)
        if hasattr(installer, "connect"):
            await _maybe_await(installer.connect())
        try:
            await _maybe_await(installer.install_from_local(ipa_path))
        finally:
            if hasattr(installer, "close"):
                try:
                    await _maybe_await(installer.close())
                except Exception:
                    pass
        return {"ok": True, "udid": udid, "message": f"[{name}] IPA 安装成功: {Path(ipa_path).name}"}
    except Exception as exc:
        return {"ok": False, "udid": udid, "message": f"[{udid[:8]}...] 安装失败（未签名 IPA 请先用爱思/Sideloadly 签名）: {exc}"}
    finally:
        if lockdown is not None and hasattr(lockdown, "close"):
            try:
                await _maybe_await(lockdown.close())
            except Exception:
                pass


class ActivatorBridge:
    """暴露给前端页面的 Python JS API（注意：所有非接口属性必须以单下划线开头，避免 pywebview 递归反射）。"""

    def __init__(self) -> None:
        self._window: Optional[webview.Window] = None
        self._settings: dict[str, Any] = {
            "proxy": os.environ.get("https_proxy") or os.environ.get("http_proxy") or "",
            "auto_refresh": True,
            "agent_port": 8765,
        }
        self._lock = threading.Lock()

    def _run(self, coro: Any) -> Any:
        with self._lock:
            return asyncio.run(coro)

    def get_settings(self) -> dict[str, Any]:
        return dict(self._settings)

    def save_settings(self, cfg: dict[str, Any]) -> dict[str, Any]:
        proxy = str(cfg.get("proxy", "")).strip()
        self._settings["proxy"] = proxy
        self._settings["auto_refresh"] = bool(cfg.get("auto_refresh", True))
        self._settings["agent_port"] = int(cfg.get("agent_port", 8765))
        if proxy:
            os.environ["http_proxy"] = proxy
            os.environ["https_proxy"] = proxy
        else:
            os.environ.pop("http_proxy", None)
            os.environ.pop("https_proxy", None)
        return {"ok": True, "settings": dict(self._settings)}

    def list_devices(self) -> dict[str, Any]:
        return self._run(_scan_devices_async())

    def activate_devices(self, udids: list[str]) -> dict[str, Any]:
        results = [self._run(_activate_one_async(u)) for u in udids]
        ok_count = sum(1 for r in results if r.get("ok"))
        return {"ok": ok_count == len(results) and len(results) > 0, "results": results}

    def reveal_dev_mode(self, udids: list[str]) -> dict[str, Any]:
        results = [self._run(_reveal_dev_mode_async(u)) for u in udids]
        return {"ok": any(r.get("ok") for r in results), "results": results}

    def pick_and_install_ipa(self, udids: list[str]) -> dict[str, Any]:
        if not self._window:
            return {"ok": False, "message": "窗口未就绪", "results": []}
        if not udids:
            return {"ok": False, "message": "请先连接并选择至少一台 iOS 设备", "results": []}

        file_types = ("iOS 应用包 (*.ipa)",)
        dialog_type = webview.FileDialog.OPEN if hasattr(webview, "FileDialog") else webview.OPEN_DIALOG
        chosen = self._window.create_file_dialog(dialog_type, allow_multiple=False, file_types=file_types)
        if not chosen:
            return {"ok": False, "cancelled": True, "message": "已取消选择文件", "results": []}

        ipa_path = chosen[0] if isinstance(chosen, (list, tuple)) else str(chosen)
        results = [self._run(_install_ipa_one_async(u, ipa_path)) for u in udids]
        ok_count = sum(1 for r in results if r.get("ok"))
        return {
            "ok": ok_count == len(results),
            "ipa": Path(ipa_path).name,
            "results": results,
        }


HTML_TEMPLATE = r"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>ios-agent-active v1.0</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    font-family: "Microsoft YaHei", "PingFang SC", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
    background: #eef1f5;
    color: #303133;
    height: 100vh;
    display: flex;
    flex-direction: column;
    overflow: hidden;
    user-select: none;
  }

  /* 顶部白底圆角按钮工具栏 */
  .toolbar {
    background: #f5f7fa;
    padding: 14px 18px;
    display: flex;
    align-items: center;
    gap: 10px;
    border-bottom: 1px solid #e6e9ef;
    flex-shrink: 0;
  }
  .toolbar-spacer { flex: 1; }

  .pill-btn {
    border: 1px solid transparent;
    border-radius: 999px;
    padding: 6px 16px;
    font-size: 13px;
    font-weight: 500;
    cursor: pointer;
    transition: all 0.16s ease;
    display: inline-flex;
    align-items: center;
    gap: 5px;
    outline: none;
    white-space: nowrap;
  }
  .pill-btn:active { transform: scale(0.97); }
  .pill-btn:disabled { opacity: 0.55; cursor: not-allowed; }

  .btn-white { background: #ffffff; color: #303133; border-color: #dcdfe6; }
  .btn-white:hover:not(:disabled) { border-color: #409eff; color: #409eff; }

  .btn-amber { background: #e8c37c; color: #ffffff; }
  .btn-amber:hover:not(:disabled) { background: #ddb15d; }

  .btn-sky { background: #89c4ff; color: #ffffff; }
  .btn-sky:hover:not(:disabled) { background: #66b1ff; }

  .btn-pink { background: #fdecec; color: #e79c9c; border-color: #fad7d7; }
  .btn-pink:hover:not(:disabled) { background: #fbdada; color: #f56c6c; }

  .btn-green { background: #52c41a; color: #ffffff; }
  .btn-green:hover:not(:disabled) { background: #46ad14; }

  .btn-soft-blue { background: #e8f3ff; color: #79bbff; border-color: #d1e7ff; }
  .btn-soft-blue.active { background: #409eff; color: #ffffff; border-color: #409eff; }
  .btn-soft-blue:hover:not(:disabled) { border-color: #409eff; color: #409eff; }
  .btn-soft-blue.active:hover:not(:disabled) { color: #ffffff; background: #337ecc; }

  .link-btn {
    background: transparent;
    border: none;
    color: #606266;
    font-size: 13px;
    cursor: pointer;
    padding: 4px 6px;
  }
  .link-btn:hover { color: #409eff; }

  /* 表格主体区 */
  .table-panel {
    background: #ffffff;
    border-bottom: 1px solid #ebeef5;
    flex-shrink: 0;
    max-height: calc(100vh - 120px);
    overflow-y: auto;
  }
  table {
    width: 100%;
    border-collapse: collapse;
    font-size: 13px;
  }
  thead th {
    text-align: left;
    font-weight: 600;
    color: #909399;
    padding: 13px 14px;
    border-bottom: 1px solid #ebeef5;
    background: #ffffff;
    position: sticky;
    top: 0;
    z-index: 2;
  }
  tbody td {
    padding: 12px 14px;
    border-bottom: 1px solid #f2f4f8;
    color: #303133;
    vertical-align: middle;
  }
  tbody tr:hover { background: #f8fafd; }

  .udid-cell {
    font-family: Consolas, "Courier New", monospace;
    font-size: 12px;
    color: #606266;
    cursor: pointer;
  }
  .udid-cell:hover { color: #409eff; text-decoration: underline; }

  .empty-state {
    text-align: center;
    padding: 36px 0;
    color: #909399;
    font-size: 14px;
    background: #ffffff;
  }

  .badge {
    display: inline-block;
    padding: 3px 10px;
    border-radius: 999px;
    font-size: 12px;
    font-weight: 500;
  }
  .badge-success { background: #f0f9eb; color: #52c41a; border: 1px solid #c2e7b0; }
  .badge-warn { background: #fdf6ec; color: #e6a23c; border: 1px solid #f5dab1; }
  .badge-danger { background: #fef0f0; color: #f56c6c; border: 1px solid #fbc4c4; }
  .badge-info { background: #ecf5ff; color: #409eff; border: 1px solid #b3d8ff; }

  .row-actions { display: flex; gap: 6px; }
  .mini-btn {
    border: 1px solid #dcdfe6;
    background: #ffffff;
    color: #606266;
    border-radius: 6px;
    padding: 4px 10px;
    font-size: 12px;
    cursor: pointer;
    transition: all 0.15s;
  }
  .mini-btn:hover { border-color: #409eff; color: #409eff; }
  .mini-btn.primary { background: #409eff; border-color: #409eff; color: #ffffff; }
  .mini-btn.primary:hover { background: #337ecc; }

  /* 底部灰白留白与可折叠状态栏 */
  .canvas-fill {
    flex: 1;
    background: #eef1f5;
    display: flex;
    flex-direction: column;
    justify-content: flex-end;
    min-height: 0;
  }
  .log-drawer {
    background: #ffffff;
    border-top: 1px solid #e4e7ed;
    display: flex;
    flex-direction: column;
  }
  .status-bar {
    height: 36px;
    padding: 0 16px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 12px;
    color: #606266;
    cursor: pointer;
  }
  .status-bar:hover { background: #fafbfc; }
  .status-dot {
    display: inline-block;
    width: 8px;
    height: 8px;
    border-radius: 50%;
    background: #52c41a;
    margin-right: 8px;
  }
  .status-dot.busy { background: #e6a23c; }
  .status-dot.err { background: #f56c6c; }
  .log-body {
    display: none;
    height: 150px;
    overflow-y: auto;
    padding: 10px 16px;
    background: #fafbfd;
    border-top: 1px solid #ebeef5;
    font-family: Consolas, "Courier New", monospace;
    font-size: 12px;
    color: #4b5563;
    user-select: text;
  }
  .log-body.open { display: block; }
  .log-line { margin-bottom: 4px; line-height: 1.45; }

  /* 弹窗 Modal */
  .modal-mask {
    display: none;
    position: fixed;
    inset: 0;
    background: rgba(0, 0, 0, 0.35);
    z-index: 99;
    align-items: center;
    justify-content: center;
  }
  .modal-mask.show { display: flex; }
  .modal-card {
    background: #ffffff;
    width: 440px;
    border-radius: 12px;
    padding: 20px 22px;
    box-shadow: 0 12px 36px rgba(0, 0, 0, 0.16);
  }
  .modal-title { font-size: 15px; font-weight: 600; margin-bottom: 14px; }
  .form-item { margin-bottom: 12px; }
  .form-item label { display: block; font-size: 12px; color: #606266; margin-bottom: 6px; }
  .form-item input[type="text"], .form-item input[type="number"] {
    width: 100%;
    padding: 8px 10px;
    border: 1px solid #dcdfe6;
    border-radius: 6px;
    font-size: 13px;
    outline: none;
  }
  .form-item input:focus { border-color: #409eff; }
  .modal-footer { display: flex; justify-content: flex-end; gap: 8px; margin-top: 16px; }
  .guide-list { padding-left: 18px; font-size: 13px; line-height: 1.8; color: #4b5563; }

  .toast {
    position: fixed;
    top: 16px;
    left: 50%;
    transform: translateX(-50%);
    background: #303133;
    color: #ffffff;
    padding: 8px 18px;
    border-radius: 999px;
    font-size: 13px;
    opacity: 0;
    pointer-events: none;
    transition: opacity 0.2s;
    z-index: 200;
  }
  .toast.show { opacity: 0.94; }
</style>
</head>
<body>
  <div class="toolbar">
    <button class="pill-btn btn-white" id="btnRefresh" onclick="refreshDevices(true)">刷新列表</button>
    <button class="pill-btn btn-amber" id="btnActivateAll" onclick="activateSelected()">全部激活</button>
    <button class="pill-btn btn-sky" id="btnDevMode" onclick="revealDevMode()">唤醒开发者模式</button>
    <button class="pill-btn btn-pink" id="btnClearLog" onclick="clearLogs()">清空日志</button>
    <button class="pill-btn btn-white" onclick="openSettings()">设置</button>
    <button class="pill-btn btn-green" id="btnInstallSingle" onclick="installIpa(false)">安装 IPA</button>
    <button class="pill-btn btn-soft-blue" id="btnBatchInstall" onclick="installIpa(true)">批量安装 (0)</button>
    <div class="toolbar-spacer"></div>
    <button class="link-btn" onclick="openGuide()">使用说明</button>
  </div>

  <div class="table-panel">
    <table>
      <thead>
        <tr>
          <th style="width: 42px;"><input type="checkbox" id="checkAll" onchange="toggleSelectAll(this.checked)" /></th>
          <th>设备名称</th>
          <th>序列号（UDID）</th>
          <th>产品类型</th>
          <th>系统版本</th>
          <th>Agent / DDI</th>
          <th style="width: 170px;">操作</th>
        </tr>
      </thead>
      <tbody id="deviceTbody">
        <tr><td colspan="7" class="empty-state">No Data</td></tr>
      </tbody>
    </table>
  </div>

  <div class="canvas-fill">
    <div class="log-drawer">
      <div class="status-bar" onclick="toggleLogDrawer()">
        <div>
          <span class="status-dot" id="statusDot"></span>
          <span id="statusText">就绪 — 请用 USB 数据线连接 iPhone 并点击「刷新列表」</span>
        </div>
        <span id="logToggleLabel">展开日志 ▲</span>
      </div>
      <div class="log-body" id="logBody"></div>
    </div>
  </div>

  <!-- 设置弹窗 -->
  <div class="modal-mask" id="settingsModal" onclick="closeModalOnMask(event, 'settingsModal')">
    <div class="modal-card">
      <div class="modal-title">激活器设置</div>
      <div class="form-item">
        <label>网络代理（可选，iOS 17+ 下载 Personalized DDI 如超时可填写，例如 http://127.0.0.1:7890）</label>
        <input type="text" id="inputProxy" placeholder="留空表示直连或跟随系统环境变量" />
      </div>
      <div class="form-item">
        <label>端侧 Agent 局域网默认端口</label>
        <input type="number" id="inputPort" value="8765" />
      </div>
      <div class="form-item">
        <label style="display:flex;align-items:center;gap:6px;cursor:pointer;">
          <input type="checkbox" id="inputAutoRefresh" checked />
          每 4 秒自动检测 USB 设备插拔
        </label>
      </div>
      <div class="modal-footer">
        <button class="pill-btn btn-white" onclick="closeModal('settingsModal')">取消</button>
        <button class="pill-btn btn-green" onclick="saveSettings()">保存</button>
      </div>
    </div>
  </div>

  <!-- 使用说明弹窗 -->
  <div class="modal-mask" id="guideModal" onclick="closeModalOnMask(event, 'guideModal')">
    <div class="modal-card">
      <div class="modal-title">iOS 免越狱 (15+) Agent 模式激活步骤</div>
      <ol class="guide-list">
        <li>USB 连接 iPhone，解锁手机并在弹窗中点击 <b>信任此电脑</b>。</li>
        <li>若未开启开发者模式，点击上方 <b>唤醒开发者模式</b>，在手机 <b>设置 → 隐私与安全性 → 开发者模式</b> 中开启并重启。</li>
        <li>点击 <b>全部激活</b>（或单行 <b>激活</b>），等待状态变为 <b>DDI 已挂载</b>。</li>
        <li>打开手机上的 <b>IOSAgentHost</b> 点击激活（首次闪退再点一次），输入锁屏密码看到 <b>Automation Running</b> 后即可<b>拔掉 USB 线</b>！</li>
      </ol>
      <div class="modal-footer">
        <button class="pill-btn btn-sky" onclick="closeModal('guideModal')">知道了</button>
      </div>
    </div>
  </div>

  <div class="toast" id="toast"></div>

<script>
  let devices = [];
  let selectedUdids = new Set();
  let busy = false;
  let autoRefreshTimer = null;
  let autoRefreshEnabled = true;

  function showToast(msg) {
    const el = document.getElementById("toast");
    el.textContent = msg;
    el.classList.add("show");
    setTimeout(() => el.classList.remove("show"), 2200);
  }

  function appendLog(msg, level = "info") {
    const body = document.getElementById("logBody");
    const now = new Date().toTimeString().slice(0, 8);
    const div = document.createElement("div");
    div.className = "log-line";
    div.textContent = `[${now}] ${msg}`;
    body.appendChild(div);
    body.scrollTop = body.scrollHeight;

    document.getElementById("statusText").textContent = msg;
    const dot = document.getElementById("statusDot");
    dot.className = "status-dot" + (level === "busy" ? " busy" : (level === "err" ? " err" : ""));
  }

  function clearLogs() {
    document.getElementById("logBody").innerHTML = "";
    appendLog("日志已清空");
  }

  function toggleLogDrawer() {
    const body = document.getElementById("logBody");
    const open = body.classList.toggle("open");
    document.getElementById("logToggleLabel").textContent = open ? "收起日志 ▼" : "展开日志 ▲";
  }

  function setBusy(state, text) {
    busy = state;
    ["btnRefresh", "btnActivateAll", "btnDevMode", "btnInstallSingle", "btnBatchInstall"].forEach(id => {
      document.getElementById(id).disabled = state;
    });
    if (text) appendLog(text, state ? "busy" : "info");
  }

  function updateBatchBadge() {
    const btn = document.getElementById("btnBatchInstall");
    btn.textContent = `批量安装 (${selectedUdids.size})`;
    btn.classList.toggle("active", selectedUdids.size > 0);
    const checkAll = document.getElementById("checkAll");
    checkAll.checked = devices.length > 0 && selectedUdids.size === devices.length;
  }

  function toggleSelectAll(checked) {
    selectedUdids.clear();
    if (checked) devices.forEach(d => selectedUdids.add(d.udid));
    renderTable();
  }

  function toggleRow(udid, checked) {
    if (checked) selectedUdids.add(udid);
    else selectedUdids.delete(udid);
    updateBatchBadge();
  }

  function copyUdid(udid) {
    if (navigator.clipboard) navigator.clipboard.writeText(udid);
    showToast("已复制 UDID");
  }

  function renderTable() {
    const tbody = document.getElementById("deviceTbody");
    if (!devices.length) {
      tbody.innerHTML = '<tr><td colspan="7" class="empty-state">No Data</td></tr>';
      selectedUdids.clear();
      updateBatchBadge();
      return;
    }

    // 移除已拔出的选中项
    const liveSet = new Set(devices.map(d => d.udid));
    for (const u of Array.from(selectedUdids)) {
      if (!liveSet.has(u)) selectedUdids.delete(u);
    }

    tbody.innerHTML = devices.map(d => {
      const checked = selectedUdids.has(d.udid) ? "checked" : "";
      const badgeCls = d.status_type === "success" ? "badge-success" : (d.status_type === "danger" ? "badge-danger" : "badge-warn");
      return `
        <tr>
          <td><input type="checkbox" ${checked} onchange="toggleRow('${d.udid}', this.checked)" /></td>
          <td><b>${escapeHtml(d.name)}</b></td>
          <td class="udid-cell" title="点击复制 UDID" onclick="copyUdid('${d.udid}')">${escapeHtml(d.udid)}</td>
          <td>${escapeHtml(d.product_type)}</td>
          <td>${escapeHtml(d.ios_version)}</td>
          <td><span class="badge ${badgeCls}">${escapeHtml(d.status_text)}</span></td>
          <td>
            <div class="row-actions">
              <button class="mini-btn primary" onclick="activateOne('${d.udid}')">激活</button>
              <button class="mini-btn" onclick="installOne('${d.udid}')">安装 IPA</button>
            </div>
          </td>
        </tr>
      `;
    }).join("");
    updateBatchBadge();
  }

  function escapeHtml(s) {
    return String(s || "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  }

  function targetUdids(preferSelected) {
    if (preferSelected && selectedUdids.size > 0) return Array.from(selectedUdids);
    if (selectedUdids.size > 0) return Array.from(selectedUdids);
    return devices.map(d => d.udid);
  }

  async function refreshDevices(manual = false) {
    if (busy || !window.pywebview) return;
    if (manual) appendLog("正在扫描已连接的 iOS 设备...", "busy");
    try {
      const res = await window.pywebview.api.list_devices();
      if (!res.ok) {
        devices = [];
        renderTable();
        if (manual) appendLog(res.error || "扫描失败", "err");
        return;
      }
      devices = res.devices || [];
      renderTable();
      if (manual) {
        appendLog(devices.length ? `已发现 ${devices.length} 台 iOS 设备` : "未检测到 USB 设备，请插线并信任此电脑");
      }
    } catch (e) {
      if (manual) appendLog("刷新异常: " + e, "err");
    }
  }

  async function activateOne(udid) {
    if (busy) return;
    setBusy(true, `正在为设备 ${udid.slice(0, 8)}... 挂载 DeveloperDiskImage...`);
    try {
      const res = await window.pywebview.api.activate_devices([udid]);
      (res.results || []).forEach(r => appendLog(r.message, r.ok ? "info" : "err"));
      showToast(res.ok ? "激活成功！" : "激活未完成，请查看底部日志");
    } finally {
      setBusy(false);
      await refreshDevices(false);
    }
  }

  async function activateSelected() {
    const list = targetUdids(true);
    if (!list.length) {
      showToast("当前没有已连接的设备");
      return;
    }
    setBusy(true, `正在为 ${list.length} 台设备执行一键激活（挂载 DDI）...`);
    try {
      const res = await window.pywebview.api.activate_devices(list);
      (res.results || []).forEach(r => appendLog(r.message, r.ok ? "info" : "err"));
      showToast(res.ok ? "全部激活成功！" : "部分设备失败，请展开日志查看");
    } finally {
      setBusy(false);
      await refreshDevices(false);
    }
  }

  async function revealDevMode() {
    const list = targetUdids(true);
    if (!list.length) {
      showToast("请先连接至少一台 iPhone");
      return;
    }
    setBusy(true, "正在向设备推送显示「开发者模式」开关...");
    try {
      const res = await window.pywebview.api.reveal_dev_mode(list);
      (res.results || []).forEach(r => appendLog(r.message, r.ok ? "info" : "err"));
      showToast("指令已发送，请在手机 设置→隐私与安全性 查看");
    } finally {
      setBusy(false);
    }
  }

  async function installOne(udid) {
    if (busy) return;
    setBusy(true, "请选择已签名的 .ipa 文件...");
    try {
      const res = await window.pywebview.api.pick_and_install_ipa([udid]);
      if (res.cancelled) {
        appendLog("已取消安装 IPA");
      } else {
        (res.results || []).forEach(r => appendLog(r.message, r.ok ? "info" : "err"));
        showToast(res.ok ? "IPA 安装成功！" : "安装失败，请查看日志");
      }
    } finally {
      setBusy(false);
    }
  }

  async function installIpa(batchMode) {
    const list = batchMode ? Array.from(selectedUdids) : targetUdids(false);
    if (!list.length) {
      showToast(batchMode ? "请先勾选至少一台设备" : "请先连接至少一台 iOS 设备");
      return;
    }
    setBusy(true, `请选择要安装到 ${list.length} 台设备的 .ipa 文件...`);
    try {
      const res = await window.pywebview.api.pick_and_install_ipa(list);
      if (res.cancelled) {
        appendLog("已取消安装 IPA");
      } else {
        (res.results || []).forEach(r => appendLog(r.message, r.ok ? "info" : "err"));
        showToast(res.ok ? "IPA 安装完成！" : "安装未全部成功，请展开日志查看");
      }
    } finally {
      setBusy(false);
    }
  }

  async function openSettings() {
    const cfg = await window.pywebview.api.get_settings();
    document.getElementById("inputProxy").value = cfg.proxy || "";
    document.getElementById("inputPort").value = cfg.agent_port || 8765;
    document.getElementById("inputAutoRefresh").checked = !!cfg.auto_refresh;
    document.getElementById("settingsModal").classList.add("show");
  }

  async function saveSettings() {
    const cfg = {
      proxy: document.getElementById("inputProxy").value.trim(),
      agent_port: parseInt(document.getElementById("inputPort").value, 10) || 8765,
      auto_refresh: document.getElementById("inputAutoRefresh").checked
    };
    await window.pywebview.api.save_settings(cfg);
    autoRefreshEnabled = cfg.auto_refresh;
    restartAutoRefresh();
    closeModal("settingsModal");
    showToast("设置已保存");
    appendLog("已更新设置" + (cfg.proxy ? `（代理: ${cfg.proxy}）` : "（直连）"));
  }

  function openGuide() { document.getElementById("guideModal").classList.add("show"); }
  function closeModal(id) { document.getElementById(id).classList.remove("show"); }
  function closeModalOnMask(e, id) { if (e.target.id === id) closeModal(id); }

  function restartAutoRefresh() {
    if (autoRefreshTimer) clearInterval(autoRefreshTimer);
    if (autoRefreshEnabled) {
      autoRefreshTimer = setInterval(() => refreshDevices(false), 4000);
    }
  }

  window.addEventListener("pywebviewready", async () => {
    await refreshDevices(true);
    restartAutoRefresh();
  });
</script>
</body>
</html>
"""


def _show_error_dialog(msg: str) -> None:
    try:
        import ctypes

        ctypes.windll.user32.MessageBoxW(0, msg, "ios-agent-active 启动异常", 0x10)
    except Exception:
        print(msg, file=sys.stderr)


def main() -> None:
    try:
        bridge = ActivatorBridge()
        window = webview.create_window(
            title="ios-agent-active v1.0",
            html=HTML_TEMPLATE,
            js_api=bridge,
            width=1020,
            height=660,
            min_size=(860, 520),
            background_color="#eef1f5",
        )
        bridge._window = window
        webview.start(debug=False)
    except Exception as exc:
        import traceback

        _show_error_dialog(f"程序启动失败:\n{exc}\n\n{traceback.format_exc()}")
        raise


if __name__ == "__main__":
    main()
