#!/usr/bin/env python3
"""Run the ChatTabPresets headless test suite (Lua 5.1 via vendored lupa).

Examples
--------
    python tests/run_tests.py                  # everything
    python tests/run_tests.py -v               # list every passing test
    python tests/run_tests.py -k "Apply"       # substring filter (case-insensitive)
    python tests/run_tests.py --area mock      # mock self-checks only
    python tests/run_tests.py --area addon     # addon tests only
    python tests/run_tests.py --list           # list test names, run nothing

The Lua 5.1 interpreter is the lupa extension module bundled under
tools/pylibs (from tools/vendor/lupa-2.9-cp314-cp314-win_amd64.whl). Nothing
is downloaded or installed at test time, and no WoW client is required.

Exit code: 0 = all selected tests passed, 1 = test failures, 2 = runner error.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TESTS = ROOT / "tests"
PYLIBS = ROOT / "tools" / "pylibs"


def _load_lupa():
    """Import lupa.lua51 from the vendored copy; return (lupa51, lupa_version)."""
    if str(PYLIBS) not in sys.path:
        sys.path.insert(0, str(PYLIBS))
    try:
        from lupa import lua51  # type: ignore
    except Exception as exc:  # pragma: no cover - environment diagnostics
        print(
            "ERROR: could not import lupa.lua51.\n"
            f"  sys.version: {sys.version.split()[0]}\n"
            f"  looked in:   {PYLIBS}\n"
            f"  import error: {exc}\n"
            "The vendored wheel is built for CPython 3.14 on win_amd64 (see tests/README.md).\n"
            "Re-extract tools/vendor/lupa-2.9-cp314-cp314-win_amd64.whl into tools/pylibs if needed.",
            file=sys.stderr,
        )
        raise SystemExit(2)
    try:
        import lupa  # type: ignore
        lupa_version = getattr(lupa, "__version__", "unknown")
    except Exception:
        lupa_version = "unknown"
    return lua51, lupa_version


def main(argv: list[str] | None = None) -> int:
    # Test names / assertion values contain Chinese (locale strings, tab names).
    # Make output encoding deterministic instead of dying on a GBK console.
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")  # type: ignore[attr-defined]
        except Exception:
            pass

    parser = argparse.ArgumentParser(description="Run ChatTabPresets headless tests (Lua 5.1 / lupa).")
    parser.add_argument("-k", "--filter", default=None, help="only run tests whose 'suite :: name' contains this text")
    parser.add_argument("-v", "--verbose", action="store_true", help="print every passing test")
    parser.add_argument("--list", action="store_true", help="list selected tests without running them")
    parser.add_argument(
        "--area",
        choices=("all", "mock", "addon"),
        default="all",
        help="mock = simulator self-checks; addon = plugin behaviour tests",
    )
    args = parser.parse_args(argv)

    case_dir = TESTS / "cases"
    case_files = sorted(case_dir.glob("*_spec.lua"))
    if args.area == "mock":
        case_files = [p for p in case_files if "addon" not in p.name]
    elif args.area == "addon":
        case_files = [p for p in case_files if "addon" in p.name]
    if not case_files:
        print(f"ERROR: no *_spec.lua case files found in {case_dir} (area={args.area})", file=sys.stderr)
        return 2

    lua51, lupa_version = _load_lupa()
    runtime = lua51.LuaRuntime(unpack_returned_tuples=True)

    def emit(value):
        if isinstance(value, bytes):
            value = value.decode("utf-8", "replace")
        print(value, flush=True)

    g = runtime.globals()
    g.__ROOT = ROOT.as_posix()
    g.__PYTHON_VERSION = sys.version.split()[0]
    g.__LUPA_VERSION = lupa_version
    g.__emit = emit
    g.__ARGS = runtime.table(
        filter=args.filter,
        verbose=bool(args.verbose),
        list=bool(args.list),
        cases=runtime.table(*[p.as_posix() for p in case_files]),
    )

    runner_path = TESTS / "run_tests.lua"
    code = runner_path.read_text(encoding="utf-8")

    try:
        result = runtime.execute(code)
    except Exception as exc:  # pragma: no cover - diagnostics path
        print(f"FATAL: Lua runner raised: {exc}", file=sys.stderr)
        return 2

    if isinstance(result, bytes):
        result = result.decode("utf-8", "replace")
    try:
        failed = int(result)
    except (TypeError, ValueError):
        print(f"FATAL: unexpected runner result: {result!r}", file=sys.stderr)
        return 2
    if args.list:
        return 0
    return 1 if failed > 0 else 0


if __name__ == "__main__":
    raise SystemExit(main())
