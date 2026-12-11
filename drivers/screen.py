"""仿 AScript screen 模块：截屏、多尺度模板找图、离线 OCR（RapidOCR / 端侧 Apple Vision）、条码与多点找色。"""

from __future__ import annotations

import io
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

import cv2
import numpy as np
from PIL import Image

from . import action
from .client import AgentError, get_client


@dataclass
class VisualMatch:
    x_px: float
    y_px: float
    x_pt: float
    y_pt: float
    confidence: float
    text: str = ""

    def click(self, random_offset: float = 3.0) -> dict:
        return action.click(self.x_pt, self.y_pt, random_offset=random_offset, normalized=False)


class Screen:
    @staticmethod
    def capture(save_path: Optional[str] = None) -> Image.Image:
        png_bytes = get_client().screenshot_bytes()
        img = Image.open(io.BytesIO(png_bytes)).convert("RGB")
        if save_path:
            out = Path(save_path)
            out.parent.mkdir(parents=True, exist_ok=True)
            img.save(out)
        return img


def _px_to_pt(x_px: float, y_px: float, img_w: int, img_h: int) -> tuple[float, float]:
    """严格遵循 agent.md 红线：优先通过设备逻辑尺寸/scale 将像素坐标换算为逻辑点 pt。"""
    info = get_client().health(refresh=False)
    scale = float(info.get("scale") or 0)
    if scale > 0:
        return x_px / scale, y_px / scale
    w_pt = float(info.get("width_pt") or img_w)
    h_pt = float(info.get("height_pt") or img_h)
    return (x_px / max(img_w, 1)) * w_pt, (y_px / max(img_h, 1)) * h_pt


class FindImages:
    @staticmethod
    def find_template(
        template_path: str,
        confidence: float = 0.82,
        multi_scale: bool = True,
    ) -> Optional[VisualMatch]:
        tpl_path = Path(template_path)
        if not tpl_path.exists():
            raise FileNotFoundError(f"模板图片不存在: {tpl_path}")

        pil_img = Screen.capture()
        screen_bgr = cv2.cvtColor(np.array(pil_img), cv2.COLOR_RGB2BGR)
        tpl = cv2.imread(str(tpl_path), cv2.IMREAD_COLOR)
        if tpl is None:
            raise AgentError(f"无法读取模板图片: {tpl_path}")

        sh, sw = screen_bgr.shape[:2]
        scales = [0.75, 0.85, 0.92, 1.0, 1.08, 1.15, 1.25] if multi_scale else [1.0]

        best_val = -1.0
        best_center_px: Optional[tuple[float, float]] = None

        for factor in scales:
            tw = max(4, int(tpl.shape[1] * factor))
            th = max(4, int(tpl.shape[0] * factor))
            if tw >= sw or th >= sh:
                continue
            resized = tpl if factor == 1.0 else cv2.resize(tpl, (tw, th), interpolation=cv2.INTER_AREA)
            res = cv2.matchTemplate(screen_bgr, resized, cv2.TM_CCOEFF_NORMED)
            _, max_val, _, max_loc = cv2.minMaxLoc(res)
            if max_val > best_val:
                best_val = float(max_val)
                best_center_px = (max_loc[0] + tw / 2.0, max_loc[1] + th / 2.0)

        if best_center_px is None or best_val < confidence:
            return None

        x_pt, y_pt = _px_to_pt(best_center_px[0], best_center_px[1], sw, sh)
        return VisualMatch(
            x_px=best_center_px[0],
            y_px=best_center_px[1],
            x_pt=x_pt,
            y_pt=y_pt,
            confidence=best_val,
        )


class Ocr:
    _engine = None

    @classmethod
    def _get_engine(cls):
        if cls._engine is None:
            try:
                from rapidocr_onnxruntime import RapidOCR
            except ImportError as exc:
                raise AgentError("未安装电脑端 RapidOCR，请安装 rapidocr-onnxruntime 或直接改用 Ocr.vision() 调用手机端 Apple Vision") from exc
            cls._engine = RapidOCR()
        return cls._engine

    @classmethod
    def vision(
        cls,
        keyword: str = "",
        region: Optional[tuple[float, float, float, float]] = None,
        confidence: float = 0.4,
    ) -> list[VisualMatch]:
        """调用 iPhone 端侧原生 Apple Vision 离线 OCR（无需电脑装任何 OCR 库）。"""
        body: dict = {"keyword": keyword, "confidence": float(confidence)}
        if region is not None:
            body["region"] = [float(v) for v in region]
        res = get_client().post_json("/vision/ocr", body)
        out: list[VisualMatch] = []
        for it in res.get("items", []):
            c_px = it.get("center_px", {"x": 0, "y": 0})
            c_pt = it.get("center", {"x": 0, "y": 0})
            out.append(
                VisualMatch(
                    x_px=float(c_px["x"]),
                    y_px=float(c_px["y"]),
                    x_pt=float(c_pt["x"]),
                    y_pt=float(c_pt["y"]),
                    confidence=float(it.get("confidence", 0.0)),
                    text=str(it.get("text", "")),
                )
            )
        return out

    @classmethod
    def find(
        cls,
        keyword: str,
        region: Optional[tuple[float, float, float, float]] = None,
        confidence: float = 0.5,
    ) -> Optional[VisualMatch]:
        """优先调用手机端侧 Apple Vision 离线 OCR；若失败则回退电脑端 RapidOCR。"""
        try:
            hits = cls.vision(keyword=keyword, region=region, confidence=confidence)
            if hits:
                return hits[0]
            return None
        except Exception:
            pass

        pil_img = Screen.capture()
        full_w, full_h = pil_img.size
        offset_x, offset_y = 0, 0
        crop_img = pil_img
        if region is not None:
            rx1, ry1, rx2, ry2 = region
            x1, y1 = int(rx1 * full_w), int(ry1 * full_h)
            x2, y2 = int(rx2 * full_w), int(ry2 * full_h)
            crop_img = pil_img.crop((x1, y1, x2, y2))
            offset_x, offset_y = x1, y1

        engine = cls._get_engine()
        results, _ = engine(np.array(crop_img))
        if not results:
            return None

        for box, text, score in results:
            score_f = float(score)
            if keyword in str(text) and score_f >= confidence:
                cx = sum(pt[0] for pt in box) / 4.0 + offset_x
                cy = sum(pt[1] for pt in box) / 4.0 + offset_y
                x_pt, y_pt = _px_to_pt(cx, cy, full_w, full_h)
                return VisualMatch(
                    x_px=cx,
                    y_px=cy,
                    x_pt=x_pt,
                    y_pt=y_pt,
                    confidence=score_f,
                    text=str(text),
                )
        return None


class Barcode:
    @staticmethod
    def scan() -> list[dict]:
        """调用 iPhone 端侧原生 Vision 二维码/条码识别。"""
        return list(get_client().post_json("/vision/barcode", {}).get("items", []))


class FindColors:
    @staticmethod
    def find(pattern: str, tolerance: int = 18) -> Optional[VisualMatch]:
        """调用 iPhone 端侧多点比色/找色（支持 '243,842,#040404|...' 或 '#FF3B30|10,0,#FFFFFF'）。"""
        res = get_client().post_json("/vision/find_colors", {"pattern": pattern, "tolerance": int(tolerance)})
        hit = res.get("match")
        if not hit:
            return None
        return VisualMatch(
            x_px=float(hit["x_px"]),
            y_px=float(hit["y_px"]),
            x_pt=float(hit["x_pt"]),
            y_pt=float(hit["y_pt"]),
            confidence=1.0,
        )

    @staticmethod
    def pick(x_px: int, y_px: int) -> dict:
        return get_client().post_json("/vision/color", {"x_px": int(x_px), "y_px": int(y_px)}).get("color", {})
