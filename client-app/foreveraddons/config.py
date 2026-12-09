"""Per-role settings, stored as JSON under %APPDATA%\\ForeverAddons."""

from __future__ import annotations

from pathlib import Path
from typing import Any

from . import paths
from .project import MANIFEST_URL
from .util import atomic_write_text, canonical_json, read_json

ROLE_DEFAULTS: dict[str, dict[str, Any]] = {
    "publisher": {
        "repoPath": "",
        "sourceDir": "",
        "autoBumpOnSync": True,
        "autoBumpOnPublish": False,
        "commitTemplate": "{addons}",
        "openFolderAfterPublish": False,
    },
    "client": {
        "addonsDir": "",
        "manifestUrl": MANIFEST_URL,
        "autoCheck": True,
        "checkIntervalMinutes": 15,
        "keepBackups": 10,
    },
}


class Config:
    def __init__(self, role: str, data: dict[str, Any] | None = None):
        self.role = role
        self.data: dict[str, Any] = dict(ROLE_DEFAULTS.get(role, {}))
        if data:
            self.data.update({k: v for k, v in data.items() if v is not None})
        self.path = paths.config_file(role)

    @classmethod
    def load(cls, role: str) -> "Config":
        data = read_json(paths.config_file(role), {})
        if not isinstance(data, dict):
            data = {}
        return cls(role, data)

    def save(self) -> None:
        atomic_write_text(self.path, canonical_json(self.data))

    def get(self, key: str, default: Any = None) -> Any:
        value = self.data.get(key, default)
        return default if value is None else value

    def update(self, values: dict[str, Any]) -> None:
        self.data.update(values)
        self.save()

    # ---------------------------------------------------------------- helpers

    @property
    def repo_path(self) -> Path | None:
        raw = str(self.data.get("repoPath") or "").strip()
        return Path(raw) if raw else None

    @property
    def addons_dir(self) -> Path | None:
        raw = str(self.data.get("addonsDir") or "").strip()
        return Path(raw) if raw else None

    @property
    def manifest_url(self) -> str:
        return str(self.data.get("manifestUrl") or MANIFEST_URL).strip() or MANIFEST_URL
