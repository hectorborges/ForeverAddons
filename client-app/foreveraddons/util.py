"""Small, dependency free helpers shared by every module."""

from __future__ import annotations

import hashlib
import json
import os
import re
import threading
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable

_VERSION_RE = re.compile(r"(\d+(?:\.\d+)*)")
_HEX64_RE = re.compile(r"^[0-9a-f]{64}$")


# --------------------------------------------------------------------------- time


def now_iso() -> str:
    return (
        datetime.now(timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z")
    )


def human_size(num: float) -> str:
    if num is None:
        return "?"
    num = float(num)
    for unit in ("B", "KB", "MB", "GB"):
        if abs(num) < 1024.0 or unit == "GB":
            return f"{int(num)} {unit}" if unit == "B" else f"{num:.1f} {unit}"
        num /= 1024.0
    return f"{num:.1f} GB"


# --------------------------------------------------------------------------- hashing


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path, chunk_size: int = 1 << 20) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        while True:
            chunk = fh.read(chunk_size)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def is_sha256(value: Any) -> bool:
    return isinstance(value, str) and bool(_HEX64_RE.match(value))


def aggregate_hash(entries: Iterable[dict]) -> str:
    """Stable hash of a file list: sha256 over sorted ``path\\0sha256\\n`` lines."""
    h = hashlib.sha256()
    for entry in sorted(entries, key=lambda e: e["path"]):
        h.update(entry["path"].encode("utf-8"))
        h.update(b"\0")
        h.update(str(entry["sha256"]).encode("utf-8"))
        h.update(b"\n")
    return h.hexdigest()


# --------------------------------------------------------------------------- files


def canonical_json(obj: Any) -> str:
    return json.dumps(obj, indent=2, sort_keys=True, ensure_ascii=False) + "\n"


def read_json(path: Path, default: Any = None) -> Any:
    try:
        with open(path, "r", encoding="utf-8-sig") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return default


def atomic_write_bytes(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp-write")
    with open(tmp, "wb") as fh:
        fh.write(data)
    os.replace(tmp, path)


def atomic_write_text(path: Path, text: str) -> None:
    atomic_write_bytes(path, text.encode("utf-8"))


def read_text_auto(path: Path) -> tuple[str, str, bool]:
    """Read text, returning ``(text, newline, had_bom)``.

    WoW ``.toc`` files are usually UTF-8 but older ones are Windows-1252, and
    line endings vary between editors. We preserve both on save.
    """
    data = path.read_bytes()
    bom = data.startswith(b"\xef\xbb\xbf")
    try:
        text = data.decode("utf-8-sig")
    except UnicodeDecodeError:
        text = data.decode("cp1252", errors="replace")
    crlf = text.count("\r\n")
    lf = text.count("\n") - crlf
    newline = "\r\n" if crlf > lf else "\n"
    return text, newline, bom


def safe_rel_path(value: Any) -> str:
    """Normalise a manifest file path and reject anything that could escape."""
    if not isinstance(value, str) or not value.strip():
        raise ValueError("empty file path")
    text = value.replace("\\", "/").strip()
    if text.startswith("/") or re.match(r"^[a-zA-Z]:", text):
        raise ValueError(f"absolute path not allowed: {value!r}")
    parts = [p for p in text.split("/") if p not in ("", ".")]
    if any(p == ".." for p in parts):
        raise ValueError(f"parent traversal not allowed: {value!r}")
    if not parts:
        raise ValueError("empty file path")
    return "/".join(parts)


def is_relative_to(child: Path, parent: Path) -> bool:
    try:
        child.resolve().relative_to(parent.resolve())
        return True
    except (ValueError, OSError):
        return False


def rmtree_force(path: Path) -> None:
    """``shutil.rmtree`` that also clears read-only files (common on Windows)."""
    import shutil
    import stat

    def on_error(func, target, _exc_info):
        try:
            os.chmod(target, stat.S_IWRITE)
            func(target)
        except OSError:
            pass

    shutil.rmtree(path, onerror=on_error)


# --------------------------------------------------------------------------- versions


def parse_version(text: Any) -> tuple[int, ...]:
    if not isinstance(text, str):
        return ()
    match = _VERSION_RE.search(text)
    if not match:
        return ()
    return tuple(int(part) for part in match.group(1).split("."))


def compare_versions(a: Any, b: Any) -> int:
    """``-1``/``0``/``1`` like ``cmp``. Unparseable versions sort lowest."""
    va, vb = parse_version(a), parse_version(b)
    if not va and not vb:
        return 0
    if not va:
        return -1
    if not vb:
        return 1
    width = max(len(va), len(vb))
    va = va + (0,) * (width - len(va))
    vb = vb + (0,) * (width - len(vb))
    return (va > vb) - (va < vb)


def bump_version(text: Any, level: str = "patch") -> str:
    """``1.0.1`` + patch -> ``1.0.2``. Result always has three components."""
    parts = list(parse_version(text))
    while len(parts) < 3:
        parts.append(0)
    parts = parts[:3]
    level = (level or "patch").lower()
    if level == "major":
        parts = [parts[0] + 1, 0, 0]
    elif level == "minor":
        parts = [parts[0], parts[1] + 1, 0]
    else:
        parts = [parts[0], parts[1], parts[2] + 1]
    return ".".join(str(p) for p in parts)


def coerce_int(value: Any, default: int = 0) -> int:
    try:
        return int(str(value).strip())
    except (TypeError, ValueError):
        return default


# --------------------------------------------------------------------------- misc


class LogBuffer:
    """Tiny bounded log used by jobs and the UI activity panes."""

    def __init__(self, limit: int = 500):
        self._lines: list[str] = []
        self._limit = limit
        self._lock = threading.Lock()

    def add(self, message: str) -> None:
        with self._lock:
            self._lines.append(f"{datetime.now().strftime('%H:%M:%S')}  {message}")
            if len(self._lines) > self._limit:
                del self._lines[: len(self._lines) - self._limit]

    def text(self) -> str:
        with self._lock:
            return "\n".join(self._lines)

    def lines(self) -> list[str]:
        with self._lock:
            return list(self._lines)
