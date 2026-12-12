#!/usr/bin/env python3
"""Offline checks for WritCrate.

1. Compiles every addon .lua file, so a syntax error never reaches the game.
2. Runs tests/logic_test.lua against a stubbed client through `lupa`.

Usage:  python tests/run_tests.py
"""
import os
import sys

from lupa import LuaRuntime

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON_DIR = os.path.dirname(HERE)


def compile_all():
    """Every file must at least parse."""
    lua = LuaRuntime(unpack_returned_tuples=True)
    check_paths = lua.eval("""
        function(paths)
            local problems = {}
            for i = 1, #paths do
                local chunk, err = loadfile(paths[i])
                if not chunk then
                    problems[#problems + 1] = paths[i] .. '  ->  ' .. tostring(err)
                end
            end
            return problems
        end
    """)

    paths = [os.path.join(ADDON_DIR, name)
             for name in sorted(os.listdir(ADDON_DIR)) if name.endswith(".lua")]
    paths += [os.path.join(HERE, name)
              for name in sorted(os.listdir(HERE)) if name.endswith(".lua")]

    problems = check_paths(lua.table_from(paths))
    for index in range(1, len(problems) + 1):
        print("FAIL  " + str(problems[index]))
    print("%d/%d files compiled" % (len(paths) - len(problems), len(paths)))
    return len(problems) == 0


def run_script(name):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().AddonDir = ADDON_DIR.replace("\\", "/")
    path = os.path.join(HERE, name).replace("\\", "/")
    try:
        lua.execute('dofile("%s")' % path)
    except Exception as error:  # noqa: BLE001 - report the Lua error verbatim
        print("FAIL  %s  ->  %s" % (name, str(error).splitlines()[0]))
        return False
    return True


def main():
    print("== compile ==")
    compiled = compile_all()
    failed = 0

    for name in ("logic_test.lua", "ui_test.lua"):
        print("")
        print("== %s ==" % name)
        if not run_script(name):
            failed += 1

    print("")
    if compiled and failed == 0:
        print("OK: everything passed")
        return 0
    print("FAILED")
    return 1


if __name__ == "__main__":
    sys.exit(main())
