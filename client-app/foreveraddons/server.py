"""A very small routing HTTP server: JSON API + static UI, localhost only."""

from __future__ import annotations

import json
import mimetypes
import threading
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Callable
from urllib.parse import parse_qs, urlsplit

from .util import is_relative_to

MAX_BODY = 4 * 1024 * 1024

CONTENT_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".ico": "image/x-icon",
    ".woff2": "font/woff2",
}


class ApiError(Exception):
    """Turned into a JSON error response with the given HTTP status."""

    def __init__(self, message: str, status: int = 400, **extra: Any):
        super().__init__(message)
        self.message = message
        self.status = status
        self.extra = extra


class Result:
    """Wrap a payload when a non-200 status is needed."""

    def __init__(self, payload: Any, status: int = 200):
        self.payload = payload
        self.status = status


Handler = Callable[[dict[str, str], Any], Any]


class Router:
    def __init__(self) -> None:
        self._routes: dict[tuple[str, str], Handler] = {}

    def add(self, method: str, path: str, handler: Handler) -> None:
        self._routes[(method.upper(), path)] = handler

    def get(self, path: str, handler: Handler) -> None:
        self.add("GET", path, handler)

    def post(self, path: str, handler: Handler) -> None:
        self.add("POST", path, handler)

    def dispatch(self, method: str, path: str, query: dict[str, str], body: Any) -> tuple[int, Any]:
        handler = self._routes.get((method, path))
        if handler is None:
            raise ApiError(f"Unknown endpoint {method} {path}", status=404)
        result = handler(query, body)
        if isinstance(result, Result):
            return result.status, result.payload
        return 200, result


def _make_handler(router: Router, ui_dir: Path, role: str):
    class HandlerClass(BaseHTTPRequestHandler):
        server_version = "ForeverAddons"
        protocol_version = "HTTP/1.1"

        # ------------------------------------------------------------- plumbing

        def log_message(self, fmt: str, *args: Any) -> None:  # noqa: A003
            return  # keep the console clean

        def do_GET(self) -> None:  # noqa: N802
            self._handle("GET")

        def do_POST(self) -> None:  # noqa: N802
            self._handle("POST")

        def do_HEAD(self) -> None:  # noqa: N802
            self._handle("HEAD")

        def _handle(self, method: str) -> None:
            parsed = urlsplit(self.path)
            path = parsed.path
            try:
                if path.startswith("/api/"):
                    query = {k: v[0] for k, v in parse_qs(parsed.query).items()}
                    body = self._read_json() if method == "POST" else None
                    if method == "HEAD":
                        self._send(200, b"", "application/json")
                        return
                    status, payload = router.dispatch(method, path, query, body)
                    self._send_json(status, payload)
                else:
                    self._serve_static(path)
            except ApiError as exc:
                payload = {"error": exc.message, **exc.extra}
                self._send_json(exc.status, payload)
            except BrokenPipeError:
                return
            except Exception as exc:  # noqa: BLE001 - never kill the server
                traceback.print_exc()
                self._send_json(
                    500,
                    {
                        "error": f"{exc.__class__.__name__}: {exc}",
                        "detail": traceback.format_exc(limit=6),
                    },
                )

        def _read_json(self) -> Any:
            length = int(self.headers.get("Content-Length") or 0)
            if length <= 0:
                return {}
            if length > MAX_BODY:
                raise ApiError("Request body too large.", status=413)
            raw = self.rfile.read(length)
            if not raw:
                return {}
            try:
                return json.loads(raw.decode("utf-8"))
            except (ValueError, UnicodeDecodeError):
                raise ApiError("Request body was not valid JSON.") from None

        # ------------------------------------------------------------- replies

        def _send_json(self, status: int, payload: Any) -> None:
            data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self._send(status, data, "application/json; charset=utf-8")

        def _send(self, status: int, data: bytes, content_type: str) -> None:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store, max-age=0")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            if data:
                self.wfile.write(data)

        # ------------------------------------------------------------- static

        def _resolve(self, rel: str) -> Path:
            """``shared/x`` comes from the common folder, everything else from
            the current role's folder (``publisher`` or ``client``)."""
            if rel.startswith("shared/"):
                return ui_dir / rel
            return ui_dir / role / rel

        def _serve_static(self, path: str) -> None:
            rel = path.lstrip("/") or "index.html"
            if rel.startswith("api/"):
                raise ApiError("Unknown endpoint", status=404)
            candidate = self._resolve(rel).resolve()
            if not is_relative_to(candidate, ui_dir):
                raise ApiError("Not found", status=404)
            if candidate.is_dir():
                candidate = candidate / "index.html"
            if not candidate.is_file():
                candidate = (ui_dir / role / "index.html").resolve()
                if not candidate.is_file():
                    raise ApiError("UI files are missing from this build.", status=500)
            data = candidate.read_bytes()
            content_type = CONTENT_TYPES.get(
                candidate.suffix.lower(),
                mimetypes.guess_type(candidate.name)[0] or "application/octet-stream",
            )
            self._send(200, data, content_type)

    return HandlerClass


class AppServer:
    """Owns the listening socket and the serving thread."""

    def __init__(self, router: Router, ui_dir: Path, role: str, port: int = 0):
        self.router = router
        self.ui_dir = ui_dir
        self.role = role
        self.httpd = ThreadingHTTPServer(
            ("127.0.0.1", port), _make_handler(router, ui_dir, role)
        )
        self.httpd.daemon_threads = True
        self._thread: threading.Thread | None = None

    @property
    def port(self) -> int:
        return int(self.httpd.server_address[1])

    @property
    def url(self) -> str:
        return f"http://127.0.0.1:{self.port}/"

    def start(self) -> None:
        self._thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        try:
            self.httpd.shutdown()
        except Exception:
            pass
        try:
            self.httpd.server_close()
        except Exception:
            pass
