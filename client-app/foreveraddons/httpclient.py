"""Minimal HTTP client: retries, timeouts, and SHA-256 verified downloads."""

from __future__ import annotations

import os
import shutil
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Callable

from . import __version__

USER_AGENT = (
    f"ForeverAddons/{__version__} "
    "(+https://github.com/hectorborges/ForeverAddons)"
)
DEFAULT_TIMEOUT = 25

ProgressFn = Callable[[float, str], None]


class FetchError(Exception):
    def __init__(self, message: str, *, status: int | None = None, url: str = ""):
        super().__init__(message)
        self.status = status
        self.url = url


def _open(url: str, timeout: float):
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "*/*",
            "Cache-Control": "no-cache",
            "Pragma": "no-cache",
        },
    )
    return urllib.request.urlopen(request, timeout=timeout)


def fetch_bytes(url: str, *, timeout: float = DEFAULT_TIMEOUT, retries: int = 3) -> bytes:
    last: Exception | None = None
    for attempt in range(retries):
        try:
            with _open(url, timeout) as response:
                return response.read()
        except urllib.error.HTTPError as exc:
            last = exc
            if exc.code in (404, 401, 403):
                raise FetchError(
                    f"Server returned {exc.code} for {_short(url)}", status=exc.code, url=url
                ) from None
            if exc.code == 429 or 500 <= exc.code < 600:
                time.sleep(1.5 * (attempt + 1))
                continue
            raise FetchError(
                f"Server returned {exc.code} for {_short(url)}", status=exc.code, url=url
            ) from None
        except (urllib.error.URLError, OSError) as exc:
            last = exc
            reason = getattr(exc, "reason", exc)
            if "timed out" in str(reason).lower():
                message = f"Timed out talking to {_short(url)}"
            else:
                message = f"Could not reach {_short(url)} ({reason})"
            if attempt + 1 >= retries:
                raise FetchError(message, url=url) from None
            time.sleep(1.5 * (attempt + 1))
    raise FetchError(f"Could not download {_short(url)}: {last}", url=url)


def fetch_json(url: str, *, timeout: float = DEFAULT_TIMEOUT, retries: int = 3):
    import json

    raw = fetch_bytes(url, timeout=timeout, retries=retries)
    try:
        return json.loads(raw.decode("utf-8-sig"))
    except (ValueError, UnicodeDecodeError) as exc:
        raise FetchError(f"{_short(url)} did not return valid JSON ({exc})", url=url) from None


def download_file(
    url: str,
    dest: Path,
    *,
    expected_sha256: str | None = None,
    timeout: float = DEFAULT_TIMEOUT,
    retries: int = 3,
    on_progress: ProgressFn | None = None,
) -> Path:
    """Download to ``dest``, verifying the SHA-256 before the file is in place."""
    import hashlib

    dest.parent.mkdir(parents=True, exist_ok=True)
    last: Exception | None = None
    for attempt in range(retries):
        tmp = dest.with_name(dest.name + f".part{attempt}")
        try:
            with _open(url, timeout) as response:
                total = int(response.headers.get("Content-Length") or 0)
                digest = hashlib.sha256()
                read = 0
                with open(tmp, "wb") as fh:
                    while True:
                        chunk = response.read(65536)
                        if not chunk:
                            break
                        fh.write(chunk)
                        digest.update(chunk)
                        read += len(chunk)
                        if on_progress and total:
                            on_progress(min(1.0, read / total), _short(url))
                if expected_sha256 and digest.hexdigest() != expected_sha256:
                    tmp.unlink(missing_ok=True)
                    raise FetchError(
                        f"Checksum mismatch for {_short(url)} "
                        f"(got {digest.hexdigest()[:12]}..., expected {expected_sha256[:12]}...)"
                    )
            os.replace(tmp, dest)
            return dest
        except FetchError as exc:
            last = exc
            if "Checksum mismatch" in str(exc):
                if attempt + 1 >= retries:
                    raise
                time.sleep(1.0)
                continue
            if attempt + 1 >= retries:
                raise
            time.sleep(1.5 * (attempt + 1))
        except (urllib.error.HTTPError, urllib.error.URLError, OSError) as exc:
            last = exc
            tmp.unlink(missing_ok=True)
            status = getattr(exc, "code", None)
            if status in (404, 403, 401):
                raise FetchError(
                    f"File missing from the server (HTTP {status}): {_short(url)}",
                    status=status,
                    url=url,
                ) from None
            if attempt + 1 >= retries:
                raise FetchError(
                    f"Could not download {_short(url)} ({exc})", url=url
                ) from None
            time.sleep(1.5 * (attempt + 1))
    raise FetchError(f"Could not download {_short(url)}: {last}", url=url)


def _short(url: str, limit: int = 90) -> str:
    text = url.split("?", 1)[0]
    return text if len(text) <= limit else "..." + text[-limit:]


def cache_busted(url: str) -> str:
    """Append a throwaway query param so CDNs hand back fresh content."""
    separator = "&" if "?" in url else "?"
    return f"{url}{separator}_={int(time.time())}"


def ping(url: str, timeout: float = 6.0) -> bool:
    try:
        with _open(url, timeout) as response:
            response.read(1)
        return True
    except Exception:
        return False


def copy_tree_atomic(src: Path, dest: Path) -> None:
    """Replace ``dest`` with a copy of ``src`` (used for local installs/tests)."""
    if dest.exists():
        shutil.rmtree(dest, ignore_errors=True)
    shutil.copytree(src, dest)
