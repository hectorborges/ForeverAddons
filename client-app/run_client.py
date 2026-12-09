"""Entry point for the client app (the one your friends run)."""

from __future__ import annotations

import sys
from pathlib import Path

if not getattr(sys, "frozen", False):
    sys.path.insert(0, str(Path(__file__).resolve().parent))

from foreveraddons.client.api import ClientApp  # noqa: E402


def main() -> None:
    ClientApp().run()


if __name__ == "__main__":
    main()
