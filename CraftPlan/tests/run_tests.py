#!/usr/bin/env python3
"""Offline test runner for CraftPlan.

Every test file in tests/ is a standalone Lua 5.1 script that loads the module
it exercises with a stub namespace.  This runs them all through `lupa`, so the
suite needs no separate Lua install.

Requires `lupa` (pip install lupa).

Usage:  python tests/run_tests.py
"""

import os
import sys

from lupa import LuaRuntime

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON_DIR = os.path.dirname(HERE)


def main():
    os.chdir(ADDON_DIR)
    names = sorted(name for name in os.listdir(HERE) if name.endswith(".lua"))
    failed = 0

    for name in names:
        lua = LuaRuntime(unpack_returned_tuples=True)
        try:
            # lupa ships Lua 5.4; the add-on and its tests target 5.1, where
            # unpack was a global.
            lua.execute("unpack = unpack or table.unpack")
            lua.execute('dofile("tests/%s")' % name)
            print("PASS  %s" % name)
        except Exception as error:  # noqa: BLE001 - report the Lua error verbatim
            failed += 1
            first = str(error).splitlines()[0]
            print("FAIL  %s  ->  %s" % (name, first))

    print("")
    print("%d/%d test files passed" % (len(names) - failed, len(names)))
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
