"""仿 AScript action 模块：点击、滑动、Home 键（支持比例坐标与拟人化抖动）。"""

from __future__ import annotations

import random
from typing import Optional

from .client import get_client


def _is_normalized(*values: float) -> bool:
    return all(0.0 <= float(v) <= 1.0 for v in values)


def click(
    x: float,
    y: float,
    random_offset: float = 3.0,
    normalized: Optional[bool] = None,
) -> dict:
    """
    点击屏幕坐标。
    - 当 normalized=True（或未指定且 x,y 都在 0.0~1.0 之间）时按归一化比例坐标处理。
    - 否则按 iOS 逻辑点（pt）处理，默认叠加 ±random_offset pt 的拟人微抖动。
    """
    use_norm = _is_normalized(x, y) if normalized is None else normalized
    tx, ty = float(x), float(y)
    if not use_norm and random_offset > 0:
        tx += random.uniform(-random_offset, random_offset)
        ty += random.uniform(-random_offset, random_offset)

    return get_client().post_json(
        "/action/tap",
        {"x": round(tx, 2), "y": round(ty, 2), "normalized": use_norm},
    )


def swipe(
    x1: float,
    y1: float,
    x2: float,
    y2: float,
    duration: int = 350,
    normalized: Optional[bool] = None,
) -> dict:
    """滑动手势（duration 单位毫秒；自动兼容 0.0~1.0 比例坐标与 pt 坐标）。"""
    use_norm = _is_normalized(x1, y1, x2, y2) if normalized is None else normalized
    return get_client().post_json(
        "/action/swipe",
        {
            "x1": float(x1),
            "y1": float(y1),
            "x2": float(x2),
            "y2": float(y2),
            "duration_ms": int(duration),
            "normalized": use_norm,
        },
    )


def long_press(
    x: float,
    y: float,
    duration: int = 800,
    normalized: Optional[bool] = None,
) -> dict:
    """长按屏幕坐标（duration 单位毫秒）。"""
    use_norm = _is_normalized(x, y) if normalized is None else normalized
    return get_client().post_json(
        "/action/long_press",
        {"x": float(x), "y": float(y), "duration_ms": int(duration), "normalized": use_norm},
    )


def home() -> dict:
    """按下系统 Home 键回到主屏幕。"""
    return get_client().post_json("/action/home", {})
