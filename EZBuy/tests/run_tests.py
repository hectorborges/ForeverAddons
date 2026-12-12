"""Run the EZBuy headless test suite.

    python tests/run_tests.py
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON_FILE = os.path.join(os.path.dirname(HERE), "EZBuy.lua")
MOCK_FILE = os.path.join(HERE, "mock_wow.lua")
TEST_FILE = os.path.join(HERE, "test_suite.lua")

try:
    from lupa import LuaRuntime
except ImportError:
    sys.exit("lupa is required:  python -m pip install lupa")


def read(path):
    with open(path, "r", encoding="utf-8") as handle:
        return handle.read()


def main() -> int:
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().EZBUY_ADDON_PATH = ADDON_FILE.replace("\\", "/")

    for path in (MOCK_FILE, TEST_FILE):
        chunk = lua.eval("function(src, name) return load(src, name) end")(
            read(path), "@" + os.path.basename(path)
        )
        if chunk is None:
            sys.exit("could not compile " + path)
        try:
            chunk()
        except Exception as exc:  # noqa: BLE001 - the report is the point
            print("")
            print("TEST RUN FAILED")
            print(exc)
            return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
