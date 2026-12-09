"""Logging to ``%APPDATA%\\ForeverAddons\\logs`` so friends can send you a file."""

from __future__ import annotations

import logging
import sys
from pathlib import Path

from . import paths

_LOGGER_NAME = "foreveraddons"
_configured: set[str] = set()


def setup(role: str) -> logging.Logger:
    logger = logging.getLogger(f"{_LOGGER_NAME}.{role}")
    if role in _configured:
        return logger
    logger.setLevel(logging.DEBUG)
    logger.propagate = False

    try:
        log_path = paths.logs_dir() / f"{role}.log"
        if log_path.exists() and log_path.stat().st_size > 2 * 1024 * 1024:
            backup = log_path.with_suffix(".log.old")
            try:
                backup.unlink(missing_ok=True)
                log_path.replace(backup)
            except OSError:
                pass
        handler = logging.FileHandler(log_path, encoding="utf-8")
        handler.setFormatter(
            logging.Formatter("%(asctime)s %(levelname)-7s %(message)s")
        )
        handler.setLevel(logging.DEBUG)
        logger.addHandler(handler)
    except OSError:
        pass

    if not getattr(sys, "frozen", False):
        stream = logging.StreamHandler()
        stream.setFormatter(logging.Formatter("%(levelname)-7s %(message)s"))
        stream.setLevel(logging.INFO)
        logger.addHandler(stream)

    _configured.add(role)
    return logger


def log(role: str, message: str, level: str = "info") -> None:
    setup(role)
    getattr(logging.getLogger(f"{_LOGGER_NAME}.{role}"), level, logging.getLogger(_LOGGER_NAME).info)(
        message
    )
