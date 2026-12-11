"""仿 AScript node.Selector 模块：毫秒级链式控件检索与点击。"""

from __future__ import annotations

import time
from dataclasses import dataclass
from typing import Any, Optional

from . import action
from .client import get_client


@dataclass
class Node:
    label: str
    name: str
    value: str
    type: str
    visible: bool
    frame: dict[str, float]
    center: dict[str, float]

    def click(self, random_offset: float = 3.0) -> dict[str, Any]:
        return action.click(
            self.center["x"],
            self.center["y"],
            random_offset=random_offset,
            normalized=False,
        )

    @classmethod
    def from_dict(cls, raw: dict[str, Any]) -> "Node":
        return cls(
            label=str(raw.get("label", "")),
            name=str(raw.get("name", "")),
            value=str(raw.get("value", "")),
            type=str(raw.get("type", "")),
            visible=bool(raw.get("visible", False)),
            frame=dict(raw.get("frame", {"x": 0, "y": 0, "width": 0, "height": 0})),
            center=dict(raw.get("center", {"x": 0, "y": 0})),
        )


class Selector:
    def __init__(self) -> None:
        self._query: dict[str, Any] = {}
        self._auto_click: bool = False

    def label(self, text: str) -> "Selector":
        self._query["label"] = text
        return self

    def label_contains(self, substring: str) -> "Selector":
        self._query["label_contains"] = substring
        return self

    def name(self, identifier: str) -> "Selector":
        self._query["name"] = identifier
        return self

    def type(self, element_type: str) -> "Selector":
        self._query["type"] = element_type
        return self

    def visible(self, is_visible: bool = True) -> "Selector":
        self._query["visible"] = is_visible
        return self

    def click(self) -> "Selector":
        """支持仿 AScript 风格链式：Selector().label('确认').click().find(timeout=3000)"""
        self._auto_click = True
        return self

    def find_all(self, timeout: int = 3000, interval_ms: int = 200) -> list[Node]:
        deadline = time.monotonic() + max(timeout, 0) / 1000.0
        while True:
            payload = get_client().post_json("/nodes/find", self._query)
            nodes = [Node.from_dict(item) for item in payload.get("nodes", [])]
            if nodes:
                return nodes
            if time.monotonic() >= deadline:
                return []
            time.sleep(interval_ms / 1000.0)

    def find(self, timeout: int = 3000, interval_ms: int = 200) -> Optional[Node]:
        nodes = self.find_all(timeout=timeout, interval_ms=interval_ms)
        if not nodes:
            return None
        target = nodes[0]
        if self._auto_click:
            target.click()
        return target
