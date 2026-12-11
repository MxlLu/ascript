"""iOS Host App HTTP 客户端封装（兼容局域网拔线控制与本机环回控制）。"""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any, Optional

import requests


class AgentError(RuntimeError):
    """通用自动化执行错误。"""


class NeedReactivationError(AgentError):
    """DDI 卸载或 Automation Running 会话断开（常见于设备重启后），需重新激活。"""


def _load_default_host_url() -> str:
    env_url = os.environ.get("IOS_AGENT_URL", "").strip()
    if env_url:
        return env_url.rstrip("/")

    build_file = Path(__file__).resolve().parent.parent / "build.as"
    if build_file.exists():
        try:
            data = json.loads(build_file.read_text(encoding="utf-8"))
            url = data.get("driver", {}).get("host_url", "")
            if url:
                return str(url).rstrip("/")
        except Exception:
            pass
    return "http://127.0.0.1:8765"


class AgentClient:
    def __init__(self, base_url: Optional[str] = None, timeout: float = 10.0) -> None:
        self.base_url = (base_url or _load_default_host_url()).rstrip("/")
        self.timeout = timeout
        self._cached_info: Optional[dict[str, Any]] = None
        # 局域网直连手机，禁用系统 HTTP 代理，避免 Clash/v2ray 等拦截 192.168.x.x 返回 400
        self._session = requests.Session()
        self._session.trust_env = False

    def _check_response(self, resp: requests.Response) -> dict[str, Any]:
        try:
            payload = resp.json()
        except Exception as exc:
            raise AgentError(f"非 JSON 响应 (HTTP {resp.status_code}): {resp.text[:200]}") from exc

        if resp.status_code == 503:
            err = payload.get("error") or payload.get("message") or "Agent 未激活"
            if any(k in str(err) for k in ("激活", "DDI", "Automation", "AX", "不可用")):
                raise NeedReactivationError(str(err))
            raise AgentError(str(err))

        if resp.status_code >= 400 or not payload.get("ok", False):
            raise AgentError(str(payload.get("error") or payload.get("message") or payload))
        return payload

    def health(self, refresh: bool = True) -> dict[str, Any]:
        if not refresh and self._cached_info is not None:
            return self._cached_info
        resp = self._session.get(f"{self.base_url}/health", timeout=self.timeout)
        payload = self._check_response(resp)
        info = payload.get("data", {})
        self._cached_info = info
        return info

    def activate(self) -> dict[str, Any]:
        resp = self._session.post(f"{self.base_url}/activate", json={}, timeout=max(self.timeout, 30.0))
        return self._check_response(resp)

    def screenshot_bytes(self) -> bytes:
        resp = self._session.get(f"{self.base_url}/screenshot", timeout=self.timeout)
        if resp.status_code == 503:
            raise NeedReactivationError("截屏失败：Agent 未处于 Automation Running 状态")
        if resp.status_code != 200:
            raise AgentError(f"截屏失败 (HTTP {resp.status_code}): {resp.text[:200]}")
        return resp.content

    def get_json(self, path: str) -> dict[str, Any]:
        resp = self._session.get(f"{self.base_url}{path}", timeout=self.timeout)
        return self._check_response(resp)

    def post_json(self, path: str, body: dict[str, Any]) -> dict[str, Any]:
        resp = self._session.post(f"{self.base_url}{path}", json=body, timeout=self.timeout)
        return self._check_response(resp)


_default_client: Optional[AgentClient] = None


def configure(host_url: str, timeout: float = 10.0) -> AgentClient:
    global _default_client
    _default_client = AgentClient(base_url=host_url, timeout=timeout)
    return _default_client


def get_client() -> AgentClient:
    global _default_client
    if _default_client is None:
        _default_client = AgentClient()
    return _default_client
