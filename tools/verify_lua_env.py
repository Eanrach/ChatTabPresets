#!/usr/bin/env python3
"""Verify the vendored offline Lua 5.1 runtime used by tests/run_tests.py.

Usage:
    python tools/verify_lua_env.py

Checks:
  * tools/pylibs is importable and provides lupa.lua51
  * the runtime really is Lua 5.1 (not lupa's default Lua 5.5)
  * bytecode/vararg/table semantics the suite relies on work
Exit code 0 = OK, 2 = environment problem.
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PYLIBS = ROOT / "tools" / "pylibs"
WHEEL = ROOT / "tools" / "vendor" / "lupa-2.9-cp314-cp314-win_amd64.whl"


def main() -> int:
    print(f"project root : {ROOT}")
    print(f"python       : {sys.version.split()[0]} ({sys.executable})")
    if str(PYLIBS) not in sys.path:
        sys.path.insert(0, str(PYLIBS))
    try:
        import lupa  # type: ignore
        from lupa import lua51  # type: ignore
    except Exception as exc:
        print("FAIL: cannot import lupa.lua51")
        print(f"  looked in : {PYLIBS}")
        print(f"  error     : {exc}")
        print("Bootstrap (offline):")
        print(
            "  python -c \"import zipfile; "
            f"zipfile.ZipFile(r'{WHEEL}').extractall(r'{PYLIBS}')\""
        )
        return 2

    print(f"lupa         : {getattr(lupa, '__version__', 'unknown')}")
    print(f"lua51 module : {lua51.__file__}")

    rt = lua51.LuaRuntime(unpack_returned_tuples=True)
    version = rt.eval("_VERSION")
    if isinstance(version, bytes):
        version = version.decode("utf-8", "replace")
    print(f"lua          : {version}")
    if version != "Lua 5.1":
        print("FAIL: expected Lua 5.1; lupa.LuaRuntime() (default) is NOT a substitute for lupa.lua51.LuaRuntime()")
        return 2

    checks = rt.execute(
        """
        local out = {}
        out[#out + 1] = ("unpack=" .. tostring(type(unpack)))
        out[#out + 1] = ("setfenv=" .. tostring(type(setfenv)))
        out[#out + 1] = ("vararg=" .. tostring((function(...) return select("#", ...) end)(1, 2, 3)))
        local t = setmetatable({}, { __index = function(_, k) return "meta:" .. tostring(k) end })
        out[#out + 1] = ("metatable=" .. t.anything)
        local ok, err = pcall(function() error("sentinel") end)
        out[#out + 1] = ("pcall=" .. tostring(ok) .. ":" .. tostring(err))
        return table.concat(out, " | ")
        """
    )
    if isinstance(checks, bytes):
        checks = checks.decode("utf-8", "replace")
    print(f"checks       : {checks}")
    if "unpack=function" not in checks or "setfenv=function" not in checks or "vararg=3" not in checks:
        print("FAIL: Lua 5.1 semantics check failed")
        return 2

    print("OK: vendored lupa.lua51 (Lua 5.1) is ready for tests/run_tests.py")
    print("Next: python tests/run_tests.py")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
