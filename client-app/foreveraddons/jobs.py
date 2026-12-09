"""Background jobs with progress + log lines that the UI polls."""

from __future__ import annotations

import threading
import traceback
import uuid
from typing import Any, Callable

from .util import now_iso


class Job:
    def __init__(self, kind: str, title: str):
        self.id = uuid.uuid4().hex[:12]
        self.kind = kind
        self.title = title
        self.status = "running"  # running | done | error
        self.progress = 0.0
        self.message = ""
        self.log: list[str] = []
        self.error = ""
        self.result: Any = None
        self.started = now_iso()
        self.finished: str | None = None
        self._lock = threading.Lock()

    # ------------------------------------------------------------------ updates

    def report(self, progress: float | None = None, message: str | None = None) -> None:
        with self._lock:
            if progress is not None:
                self.progress = max(0.0, min(1.0, float(progress)))
            if message is not None:
                self.message = message
                self.log.append(message)

    def note(self, message: str) -> None:
        with self._lock:
            self.message = message
            self.log.append(message)

    def finish(self, result: Any = None) -> None:
        with self._lock:
            self.status = "done"
            self.progress = 1.0
            self.result = result
            self.finished = now_iso()
            if not self.message:
                self.message = "Done"

    def fail(self, error: str) -> None:
        with self._lock:
            self.status = "error"
            self.error = error
            self.finished = now_iso()
            self.log.append(f"ERROR: {error}")

    # ------------------------------------------------------------------ output

    def snapshot(self) -> dict[str, Any]:
        with self._lock:
            return {
                "id": self.id,
                "kind": self.kind,
                "title": self.title,
                "status": self.status,
                "progress": round(self.progress, 4),
                "message": self.message,
                "log": list(self.log[-200:]),
                "error": self.error,
                "result": self.result,
                "started": self.started,
                "finished": self.finished,
            }


class JobManager:
    def __init__(self, keep: int = 40):
        self._jobs: dict[str, Job] = {}
        self._lock = threading.Lock()
        self._keep = keep

    def start(self, kind: str, title: str, fn: Callable[[Job], Any]) -> Job:
        job = Job(kind, title)
        with self._lock:
            self._jobs[job.id] = job
            self._trim()
        thread = threading.Thread(target=self._run, args=(job, fn), daemon=True)
        thread.start()
        return job

    def _run(self, job: Job, fn: Callable[[Job], Any]) -> None:
        try:
            result = fn(job)
            job.finish(result)
        except Exception as exc:  # noqa: BLE001 - reported to the UI
            job.log.append(traceback.format_exc(limit=4))
            job.fail(str(exc) or exc.__class__.__name__)

    def _trim(self) -> None:
        if len(self._jobs) <= self._keep:
            return
        finished = [j for j in self._jobs.values() if j.status != "running"]
        for job in sorted(finished, key=lambda j: j.started)[: len(self._jobs) - self._keep]:
            self._jobs.pop(job.id, None)

    def get(self, job_id: str) -> dict[str, Any] | None:
        with self._lock:
            job = self._jobs.get(job_id)
        return job.snapshot() if job else None

    def recent(self, limit: int = 10) -> list[dict[str, Any]]:
        with self._lock:
            jobs = sorted(self._jobs.values(), key=lambda j: j.started, reverse=True)
        return [job.snapshot() for job in jobs[:limit]]
