"""Thin wrapper over the ``git`` CLI for the publisher app."""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path
from typing import Any

_CREATE_NO_WINDOW = 0x08000000 if os.name == "nt" else 0


class GitError(Exception):
    """Git could not be run, or ran and failed."""


def git_executable() -> str | None:
    return shutil.which("git")


def _run(repo: Path, args: list[str], *, timeout: int = 180) -> tuple[int, str, str]:
    if not git_executable():
        raise GitError(
            "Git is not installed (or not on PATH). Install Git for Windows to publish."
        )
    try:
        proc = subprocess.run(
            ["git", "-C", str(repo), *args],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
            creationflags=_CREATE_NO_WINDOW,
        )
    except subprocess.TimeoutExpired:
        raise GitError(f"git {' '.join(args)} timed out.") from None
    except OSError as exc:
        raise GitError(f"Could not run git: {exc}") from None
    return proc.returncode, proc.stdout or "", proc.stderr or ""


def _run_ok(repo: Path, args: list[str], *, timeout: int = 180) -> str:
    code, out, err = _run(repo, args, timeout=timeout)
    if code != 0:
        detail = _error_detail(out, err)
        raise GitError(detail or f"git {' '.join(args)} failed")
    return out.strip()


def _error_detail(out: str, err: str, limit: int = 4) -> str:
    """Pick the useful lines out of git output instead of just the last one."""
    interesting: list[str] = []
    for line in (err or "").splitlines() + (out or "").splitlines():
        text = line.strip()
        if not text:
            continue
        lowered = text.lower()
        if lowered.startswith(("error:", "fatal:", "! [", "hint:", "remote:")):
            interesting.append(text)
    if interesting:
        return " / ".join(interesting[-limit:])
    lines = [line.strip() for line in (err or out or "").splitlines() if line.strip()]
    return " / ".join(lines[-limit:])


def is_repo(path: Path | None) -> bool:
    if not path:
        return False
    if not path.is_dir():
        return False
    if (path / ".git").exists():
        return True
    try:
        top = _run_ok(path, ["rev-parse", "--show-toplevel"])
    except GitError:
        return False
    try:
        return Path(top).resolve() == path.resolve()
    except OSError:
        return False


def remote_url(repo: Path) -> str:
    try:
        return _run_ok(repo, ["remote", "get-url", "origin"])
    except GitError:
        return ""


def current_branch(repo: Path) -> str:
    try:
        return _run_ok(repo, ["rev-parse", "--abbrev-ref", "HEAD"])
    except GitError:
        return ""


def head_hash(repo: Path) -> str:
    try:
        return _run_ok(repo, ["rev-parse", "--short", "HEAD"])
    except GitError:
        return ""


def status(repo: Path) -> dict[str, Any]:
    """Porcelain status plus ahead/behind, shaped for the UI."""
    if not is_repo(repo):
        return {
            "valid": False,
            "branch": "",
            "remote": "",
            "clean": True,
            "changes": [],
            "ahead": 0,
            "behind": 0,
        }
    try:
        raw = _run_ok(repo, ["status", "--porcelain=v1", "-b"])
    except GitError as exc:
        return {"valid": False, "error": str(exc), "changes": [], "clean": True}

    lines = raw.splitlines()
    branch = ""
    ahead = behind = 0
    changes: list[dict[str, str]] = []
    for index, line in enumerate(lines):
        if line.startswith("## "):
            header = line[3:]
            branch = header.split("...")[0].strip()
            if "ahead " in header:
                try:
                    ahead = int(header.split("ahead ")[1].split("]")[0].split(",")[0])
                except (IndexError, ValueError):
                    ahead = 0
            if "behind " in header:
                try:
                    behind = int(header.split("behind ")[1].split("]")[0].split(",")[0])
                except (IndexError, ValueError):
                    behind = 0
            continue
        if not line.strip():
            continue
        code = line[:2]
        path = line[3:].strip()
        if " -> " in path:
            path = path.split(" -> ", 1)[1]
        changes.append({"code": code.strip() or "??", "path": path})

    return {
        "valid": True,
        "branch": branch,
        "remote": remote_url(repo),
        "clean": not changes,
        "changes": changes,
        "ahead": ahead,
        "behind": behind,
    }


def log(repo: Path, limit: int = 12) -> list[dict[str, str]]:
    if not is_repo(repo):
        return []
    try:
        raw = _run_ok(
            repo,
            ["log", f"-{limit}", "--pretty=format:%h%x09%ad%x09%s", "--date=short"],
        )
    except GitError:
        return []
    entries = []
    for line in raw.splitlines():
        parts = line.split("\t")
        if len(parts) >= 3:
            entries.append({"hash": parts[0], "date": parts[1], "subject": "\t".join(parts[2:])})
    return entries


def add_all(repo: Path) -> None:
    _run_ok(repo, ["add", "-A"])


def has_staged(repo: Path) -> bool:
    code, _, _ = _run(repo, ["diff", "--cached", "--quiet"])
    return code == 1


def commit(repo: Path, message: str) -> str:
    _run_ok(repo, ["commit", "-m", message])
    return _run_ok(repo, ["rev-parse", "--short", "HEAD"])


def push(repo: Path) -> str:
    return _run_ok(repo, ["push", "origin", "HEAD"], timeout=300)


def pull_rebase(repo: Path) -> str:
    branch = current_branch(repo) or "main"
    return _run_ok(repo, ["pull", "--rebase", "--autostash", "origin", branch], timeout=300)


def fetch(repo: Path) -> str:
    return _run_ok(repo, ["fetch", "--prune", "origin"], timeout=300)


def clone(url: str, target: Path) -> str:
    if not git_executable():
        raise GitError(
            "Git is not installed (or not on PATH). Install Git for Windows first."
        )
    try:
        proc = subprocess.run(
            ["git", "clone", url, str(target)],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=600,
            creationflags=_CREATE_NO_WINDOW,
        )
    except (subprocess.TimeoutExpired, OSError) as exc:
        raise GitError(f"Could not clone repository: {exc}") from None
    if proc.returncode != 0:
        raise GitError((proc.stderr or proc.stdout or "git clone failed").strip())
    return str(target)
