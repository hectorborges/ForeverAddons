"""Shared app lifecycle: single instance, local server, app-mode window."""

from __future__ import annotations

import os
import threading
import time
from pathlib import Path

from . import __version__, paths
from .browser import open_window
from .httpclient import fetch_json, ping
from .log import setup
from .server import AppServer, Router
from .util import atomic_write_text, read_json


class Application:
    """Base class both apps extend."""

    role = "app"
    title = "Forever Addons"
    window_size: tuple[int, int] = (1420, 940)

    def __init__(self) -> None:
        self.router = Router()
        self.stop_event = threading.Event()
        self.logger = setup(self.role)

    # ------------------------------------------------------------------ hooks

    def register(self) -> None:
        """Subclasses add their API routes here."""

    def shutdown(self) -> None:
        """Subclasses persist anything they need to here."""

    # ------------------------------------------------------------------ helpers

    def log(self, message: str, level: str = "info") -> None:
        getattr(self.logger, level, self.logger.info)(message)

    def _install_core_routes(self) -> None:
        self.router.get(
            "/api/ping",
            lambda _q, _b: {
                "ok": True,
                "role": self.role,
                "title": self.title,
                "version": __version__,
            },
        )

        def quit_app(_q, _b):
            threading.Timer(0.3, self.stop_event.set).start()
            return {"ok": True}

        self.router.post("/api/app/quit", quit_app)
        self.router.get("/api/app/version", lambda _q, _b: {"version": __version__})

    # ------------------------------------------------------------------ lifecycle

    def run(self) -> None:
        self.register()
        self._install_core_routes()

        existing = _probe(self.role)
        if existing:
            self.log(f"Found a running instance at {existing}; opening it.")
            open_window(existing, role=self.role, size=self.window_size)
            return

        server = AppServer(self.router, paths.ui_dir(), self.role)
        server.start()
        _write_port(self.role, server.port)
        self.log(f"{self.title} {__version__} listening on {server.url}")

        if os.environ.get("FOREVERADDONS_NO_WINDOW"):
            # Headless mode (tests / automation): serve until killed.
            try:
                while not self.stop_event.is_set():
                    self.stop_event.wait(0.5)
            except KeyboardInterrupt:
                pass
            finally:
                server.stop()
                _clear_port(self.role)
            return

        process = open_window(server.url, role=self.role, size=self.window_size)
        try:
            if process is not None:
                while process.poll() is None and not self.stop_event.is_set():
                    self.stop_event.wait(0.4)
                if self.stop_event.is_set():
                    _terminate(process)
            else:
                # No Chromium browser: the page opened in the default browser and
                # we can only stop when the user presses Quit.
                while not self.stop_event.is_set():
                    self.stop_event.wait(0.5)
        except KeyboardInterrupt:
            pass
        finally:
            server.stop()
            _clear_port(self.role)
            try:
                self.shutdown()
            except Exception:  # noqa: BLE001
                self.log("Shutdown hook failed", "warning")
            self.log(f"{self.title} stopped.")


def _write_port(role: str, port: int) -> None:
    atomic_write_text(paths.port_file(role), str(port))


def _read_port(role: str) -> int | None:
    try:
        port = int(paths.port_file(role).read_text(encoding="utf-8").strip())
    except (OSError, ValueError):
        return None
    return port if 0 < port < 65536 else None


def _clear_port(role: str) -> None:
    try:
        paths.port_file(role).unlink(missing_ok=True)
    except OSError:
        pass


def _probe(role: str) -> str | None:
    port = _read_port(role)
    if not port:
        return None
    url = f"http://127.0.0.1:{port}/api/ping"
    if not ping(url, timeout=1.5):
        return None
    try:
        data = fetch_json(url, timeout=2.0, retries=1)
    except Exception:  # noqa: BLE001
        return None
    if isinstance(data, dict) and data.get("role") == role:
        return f"http://127.0.0.1:{port}/"
    return None


def _terminate(process) -> None:
    try:
        process.terminate()
    except Exception:  # noqa: BLE001
        pass
    deadline = time.time() + 4
    while process.poll() is None and time.time() < deadline:
        time.sleep(0.1)
    if process.poll() is None:
        try:
            process.kill()
        except Exception:  # noqa: BLE001
            pass
