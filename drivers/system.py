"""仿 AScript system 模块：应用启动映射、设备状态查询与端侧激活触发。"""

from __future__ import annotations

from typing import Any

from .client import get_client

# 内置常用 iOS App URL Scheme 映射表（可持续扩充）
APP_SCHEME_MAP: dict[str, str] = {
    "微信": "weixin://",
    "wechat": "weixin://",
    "支付宝": "alipays://",
    "alipay": "alipays://",
    "淘宝": "taobao://",
    "抖音": "snssdk1128://",
    "小红书": "xhsdiscover://",
    "qq": "mqq://",
    "QQ": "mqq://",
    "哔哩哔哩": "bilibili://",
    "b站": "bilibili://",
    "美团": "imeituan://",
    "京东": "openApp.jdMobile://",
    "设置": "App-Prefs://",
}


def device_info(refresh: bool = True) -> dict[str, Any]:
    return get_client().health(refresh=refresh)


def activate() -> dict[str, Any]:
    return get_client().activate()


def app_start(app_name_or_scheme: str) -> dict[str, Any]:
    """支持直接传入中文名（如 '微信'）或完整 URL Scheme（端侧内置 60+ 常用 App）。"""
    return get_client().post_json("/system/app_start", {"name": app_name_or_scheme})


def set_clipboard(text: str) -> dict[str, Any]:
    return get_client().post_json("/system/clipboard", {"text": text})


def get_clipboard() -> str:
    return str(get_client().get_json("/system/clipboard").get("text", ""))


def notify(title: str, body: str = "") -> dict[str, Any]:
    return get_client().post_json("/system/notify", {"title": title, "body": body})
