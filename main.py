"""仿 AScript iOS 端侧 Agent 模式最小可运行示例脚本。"""

from __future__ import annotations

import os
import sys

from drivers import NeedReactivationError, action, configure, system
from drivers.node import Selector
from drivers.screen import Screen


def run_demo() -> int:
    # 可通过环境变量 IOS_AGENT_URL 或修改 build.as 中的 host_url 指定手机局域网 IP
    host_url = os.environ.get("IOS_AGENT_URL")
    if host_url:
        configure(host_url)

    info = system.device_info()
    print(
        f"[INFO] 已连接 {info.get('device_name')} | iOS {info.get('ios_version')} | "
        f"逻辑尺寸 {info.get('width_pt')}x{info.get('height_pt')} (@{info.get('scale')}x) | "
        f"DDI={info.get('ddi_mounted')} | AutomationRunning={info.get('automation_active')}"
    )

    if not info.get("ddi_mounted"):
        print("[ERROR] 手机尚未挂载 DeveloperDiskImage，请先在 Windows 运行: python activator/activate.py")
        return 2

    if not info.get("automation_active"):
        print("[INFO] 检测到 Automation Running 未激活，正在请求手机端激活（请在手机端输入锁屏密码）...")
        system.activate()

    # 1. 截屏并保存到 logs/
    img = Screen.capture(save_path="logs/inspect_latest.png")
    print(f"[OK] 截屏成功: {img.size[0]}x{img.size[1]} px -> logs/inspect_latest.png")

    # 2. 示例：毫秒级控件查找并点击
    btn = Selector().label("确认").visible(True).find(timeout=2000)
    if btn:
        print(f"[OK] 命中控件: {btn.label} @ ({btn.center['x']}, {btn.center['y']})")
        btn.click()
    else:
        print("[INFO] 当前页面未找到 label='确认' 的按钮（仅作演示跳过）")

    # 3. 示例：比例坐标向上滑动
    action.swipe(0.5, 0.75, 0.5, 0.25, duration=350)
    print("[OK] 已执行示例滑动")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(run_demo())
    except NeedReactivationError as exc:
        print(f"[NEED_REACTIVATION] {exc}")
        print("请重新在 Windows 运行 python activator/activate.py 并在手机端确认 XCTest 授权。")
        sys.exit(10)
