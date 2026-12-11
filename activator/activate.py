#!/usr/bin/env python3
"""
iOS 免越狱 (15+) Agent 模式 Windows 一键激活器（仿 ascript-ios-active）

原理：
  在 Windows 上通过 Apple Mobile Device Service (usbmuxd) + pymobiledevice3
  完成 Lockdown 配对与 DeveloperDiskImage 挂载（iOS 15/16 旧版 DDI；iOS 17+ 通过 Apple TSS
  在线签发 Personalized DDI / Cryptex），与 Mac 上“打开 Xcode 停在欢迎页 30 秒”完全等价。

前置条件：
  1. Windows 已安装 iTunes 或 Apple Devices（确保 Apple Mobile Device Service 运行中）
  2. iPhone 已通过 USB 连接电脑并点击“信任此电脑”
  3. iPhone 已开启：设置 -> 隐私与安全性 -> 开发者模式（iOS 16+）
"""

from __future__ import annotations

import argparse
import asyncio
import inspect
import sys
import traceback
from typing import Any, Optional


def _print_banner() -> None:
    print("=" * 64)
    print("  iOS 免越狱 (15+) Agent 模式一键激活器  (DDI Auto-Mounter)")
    print("  支持 iOS 15 ~ iOS 18+ | 免 Mac / 免 Xcode | 激活后可拔线")
    print("=" * 64)


def _ensure_dependencies() -> None:
    try:
        import pymobiledevice3  # noqa: F401
    except ImportError:
        print("[ERROR] 未安装 pymobiledevice3，请先执行：")
        print("        python -m pip install -r activator/requirements.txt")
        sys.exit(1)


async def _maybe_await(val: Any) -> Any:
    """兼容 pymobiledevice3 v4~v10 同步接口与 v11+ async 协程接口。"""
    if inspect.isawaitable(val):
        return await val
    return val


async def list_usb_devices() -> list[Any]:
    from pymobiledevice3.usbmux import list_devices

    devices = await _maybe_await(list_devices())
    usb_devices = [d for d in devices if getattr(d, "is_usb", True)]
    return usb_devices or list(devices)


async def _get_device_meta(lockdown: Any) -> tuple[str, str, str, str]:
    all_vals = getattr(lockdown, "all_values", None) or {}
    device_name = (
        getattr(lockdown, "display_name", None)
        or all_vals.get("DeviceName")
        or "Unknown"
    )
    product_type = all_vals.get("ProductType") or getattr(lockdown, "hardware_model", None)
    if not product_type and hasattr(lockdown, "get_value"):
        try:
            product_type = await _maybe_await(lockdown.get_value(key="ProductType"))
        except Exception:
            product_type = "Unknown"
    ios_version = str(getattr(lockdown, "product_version", None) or all_vals.get("ProductVersion") or "Unknown")
    build_version = str(
        getattr(lockdown, "product_build_version", None)
        or all_vals.get("BuildVersion")
        or "Unknown"
    )
    return str(device_name), str(product_type or "Unknown"), ios_version, build_version


async def _get_developer_mode(lockdown: Any) -> bool:
    if hasattr(lockdown, "get_developer_mode_status"):
        try:
            return bool(await _maybe_await(lockdown.get_developer_mode_status()))
        except Exception:
            return True
    if hasattr(lockdown, "developer_mode_status"):
        try:
            return bool(getattr(lockdown, "developer_mode_status"))
        except Exception:
            return True
    return True


async def activate_device_async(udid: Optional[str] = None, check_only: bool = False, verbose: bool = False) -> int:
    from pymobiledevice3.exceptions import (
        AlreadyMountedError,
        DeveloperModeIsNotEnabledError,
        NoDeviceConnectedError,
        PairingError,
        UserDeniedPairingError,
    )
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.mobile_image_mounter import auto_mount

    try:
        devices = await list_usb_devices()
    except Exception as exc:
        print(f"[ERROR] 无法访问 usbmuxd 服务: {exc}")
        print("        请确认 Windows 已安装 iTunes / Apple Devices 且 Apple Mobile Device Service 已启动。")
        if verbose:
            traceback.print_exc()
        return 2

    if not devices:
        print("[ERROR] 未检测到已连接的 iOS 设备。")
        print("        排查步骤：")
        print("        1. 更换支持数据传输的 USB 线重新插拔")
        print("        2. 解锁手机屏幕并在弹窗中点击“信任此电脑”")
        print("        3. 确认 Windows 已安装 Apple 驱动（iTunes / 爱思助手驱动修复）")
        return 3

    target_udid = udid or devices[0].serial
    print(f"[1/4] 检测到 {len(devices)} 台设备，正在连接 UDID: {target_udid}")

    lockdown = None
    try:
        lockdown = await _maybe_await(create_using_usbmux(serial=target_udid))
    except UserDeniedPairingError:
        print("[ERROR] 手机端拒绝了信任配对，请重新插拔 USB 并点击“信任此电脑”。")
        return 4
    except (PairingError, NoDeviceConnectedError) as exc:
        print(f"[ERROR] 设备配对/连接失败: {exc}")
        return 4
    except Exception as exc:
        print(f"[ERROR] 创建 Lockdown 会话失败: {exc}")
        if verbose:
            traceback.print_exc()
        return 4

    try:
        device_name, product_type, ios_version, build_version = await _get_device_meta(lockdown)
        print(f"[2/4] 设备信息: {device_name} ({product_type}) | iOS {ios_version} ({build_version})")

        major_version = int(ios_version.split(".")[0]) if ios_version and ios_version[0].isdigit() else 0
        dev_mode_enabled = await _get_developer_mode(lockdown)

        if major_version >= 16 and not dev_mode_enabled:
            print("[WARN] 检测到当前设备未开启“开发者模式”！")
            print("       请在 iPhone 上打开：设置 -> 隐私与安全性 -> 开发者模式 -> 开启并重启设备。")
            try:
                from pymobiledevice3.services.amfi import AmfiService

                print("       正在尝试向设备发送“显示开发者模式入口”指令...")
                amfi = AmfiService(lockdown)
                await _maybe_await(amfi.reveal_developer_mode_option_in_ui())
                print("       已触发显示，请在手机设置中开启并重启后重新运行本工具。")
            except Exception:
                pass
            return 5

        print(f"[3/4] 开发者模式状态: {'已开启' if dev_mode_enabled else '无需/未知'}")

        if check_only:
            print("[INFO] --check-only 模式：跳过镜像挂载，设备前置检查通过。")
            return 0

        print("[4/4] 正在自动挂载 DeveloperDiskImage（iOS 17+ 将联网获取 Apple TSS 个性化签名）...")
        try:
            await _maybe_await(auto_mount(lockdown))
            print("[OK] DeveloperDiskImage 挂载成功！")
        except AlreadyMountedError:
            print("[OK] DeveloperDiskImage 已处于挂载状态，无需重复挂载！")
        except DeveloperModeIsNotEnabledError:
            print("[ERROR] 手机未开启开发者模式，请在 设置 -> 隐私与安全性 -> 开发者模式 中开启并重启。")
            return 5
        except Exception as exc:
            print(f"[ERROR] DeveloperDiskImage 挂载失败: {exc}")
            print("        常见原因：")
            print("        1. iOS 17+ 需要本机可访问苹果服务器与 GitHub 以下载/签发 Personalized DDI")
            print("        2. 请升级 pymobiledevice3 到最新版本：python -m pip install -U pymobiledevice3")
            print("        3. 确认手机处于解锁状态且未锁屏")
            if verbose:
                traceback.print_exc()
            return 6
    finally:
        if lockdown is not None and hasattr(lockdown, "close"):
            try:
                await _maybe_await(lockdown.close())
            except Exception:
                pass

    print("\n" + "-" * 64)
    print("  激活准备已完成！请按以下 3 步在手机上完成端侧 Agent 启动：")
    print("  1. 点击手机桌面上的【IOSAgentHost】宿主 App")
    print("  2. 点击 App 内「激活 Agent 模式」；若首次发生闪退属正常现象，")
    print("     再次点击打开直到弹出系统 XCTest 授权页并输入锁屏密码")
    print("  3. 屏幕出现「Automation Running」即激活成功，此时可拔掉 USB 线！")
    print("  * 注意：手机关机重启后 DDI 会自动卸载，重启后重新运行本工具即可。")
    print("-" * 64)
    return 0


def main() -> None:
    _print_banner()
    _ensure_dependencies()

    parser = argparse.ArgumentParser(description="iOS 免越狱 (15+) Agent 模式 Windows 一键激活器")
    parser.add_argument("--udid", help="指定目标 iOS 设备 UDID（默认自动选择第一台 USB 设备）")
    parser.add_argument("--check-only", action="store_true", help="仅检查设备连接与开发者模式状态，不挂载 DDI")
    parser.add_argument("--verbose", action="store_true", help="输出详细异常栈")
    parser.add_argument("--no-pause", action="store_true", help="执行结束后不等待回车直接退出")
    args = parser.parse_args()

    code = asyncio.run(
        activate_device_async(udid=args.udid, check_only=args.check_only, verbose=args.verbose)
    )
    if not args.no_pause and getattr(sys, "frozen", False):
        input("\n按回车键退出...")
    sys.exit(code)


if __name__ == "__main__":
    main()
