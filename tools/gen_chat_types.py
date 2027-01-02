#!/usr/bin/env python3
"""Regenerate tests/generated/live_chat_types.lua from the WoW 12.1.7 UI source.

The generated file is committed to the repository so that the test suite is
fully offline: running the tests never needs the UI source clone or network.

Usage (only needed when refreshing against a new live build):

    python tools/gen_chat_types.py
    python tools/gen_chat_types.py --source D:/DSH_workspaces/魔兽世界/addon-research/wow-ui-source

The two live files executed are the same ones the client loads for chat types:

  Interface/AddOns/Blizzard_ChatFrameBase/Shared/ChatTypeInfoConstants.lua
  Interface/AddOns/Blizzard_ChatFrameBase/Mainline/ChatTypeInfoConstantsOverride.lua

We only need the resulting ChatTypeGroup / ChatTypeInfo tables; they are
serialized deterministically into Lua source.
"""

from __future__ import annotations

import argparse
import datetime as _dt
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools" / "pylibs"))

DEFAULT_SOURCE = ROOT.parent / "addon-research" / "wow-ui-source"
OUT = ROOT / "tests" / "generated" / "live_chat_types.lua"

LUA_PRELUDE = """
function CopyTable(src)
    if type(src) ~= "table" then return src end
    local dst = {}
    for k, v in pairs(src) do
        dst[k] = CopyTable(v)
    end
    return dst
end
"""

LUA_DUMP = r"""
function __dump_chat_types()
    local out = { "return {" }
    local function q(s)
        return string.format("%q", s)
    end
    -- ChatTypeGroup: array values keep live order; group keys sorted.
    local groupNames = {}
    for name in pairs(ChatTypeGroup) do groupNames[#groupNames + 1] = name end
    table.sort(groupNames)
    out[#out + 1] = "  ChatTypeGroup = {"
    for _, name in ipairs(groupNames) do
        local events = {}
        for i, ev in ipairs(ChatTypeGroup[name]) do events[i] = q(ev) end
        out[#out + 1] = "    [" .. q(name) .. "] = { " .. table.concat(events, ", ") .. " },"
    end
    out[#out + 1] = "  },"
    -- ChatTypeInfo: plain data only, keys sorted.
    local infoNames = {}
    for name in pairs(ChatTypeInfo) do infoNames[#infoNames + 1] = name end
    table.sort(infoNames)
    out[#out + 1] = "  ChatTypeInfo = {"
    for _, name in ipairs(infoNames) do
        local info = ChatTypeInfo[name]
        local fields = {}
        for k, v in pairs(info) do
            local tv = type(v)
            if tv == "number" or tv == "boolean" or tv == "string" then
                fields[#fields + 1] = { k, v }
            end
        end
        table.sort(fields, function(a, b) return a[1] < b[1] end)
        local parts = {}
        for i, kv in ipairs(fields) do
            local k, v = kv[1], kv[2]
            local vs
            if type(v) == "string" then vs = q(v) elseif type(v) == "boolean" then vs = tostring(v) else vs = tostring(v) end
            parts[i] = k .. " = " .. vs
        end
        out[#out + 1] = "    [" .. q(name) .. "] = { " .. table.concat(parts, ", ") .. " },"
    end
    out[#out + 1] = "  },"
    out[#out + 1] = "}"
    return table.concat(out, "\n")
end
"""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--source", default=str(DEFAULT_SOURCE), help="path to wow-ui-source checkout")
    ap.add_argument("--output", default=str(OUT), help="output Lua file")
    args = ap.parse_args()

    source = Path(args.source)
    shared = source / "Interface/AddOns/Blizzard_ChatFrameBase/Shared/ChatTypeInfoConstants.lua"
    override = source / "Interface/AddOns/Blizzard_ChatFrameBase/Mainline/ChatTypeInfoConstantsOverride.lua"
    for path in (shared, override):
        if not path.is_file():
            print(f"error: live source file missing: {path}", file=sys.stderr)
            return 2

    from lupa import lua51  # type: ignore

    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(LUA_PRELUDE)
    for path in (shared, override):
        chunk = path.read_text(encoding="utf-8-sig")
        try:
            lua.execute(chunk)
        except Exception as exc:  # pragma: no cover - diagnostic path
            print(f"error: could not execute {path}: {exc}", file=sys.stderr)
            return 2
    lua.execute(LUA_DUMP)
    body = lua.globals().__dump_chat_types()

    version_file = source / "version.txt"
    version = version_file.read_text(encoding="utf-8").strip() if version_file.is_file() else "unknown"
    header = "\n".join(
        [
            "-- GENERATED FILE - do not edit by hand.",
            "-- Source: %s (build %s)" % (shared.relative_to(source).as_posix(), version),
            "--         %s" % override.relative_to(source).as_posix(),
            "-- Generator: tools/gen_chat_types.py",
            "-- Generated (UTC): %s" % _dt.datetime.now(_dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "-- Mirrors the ChatTypeGroup / ChatTypeInfo tables loaded by the live 12.1.7 client.",
            "",
        ]
    )
    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(header + body + "\n", encoding="utf-8", newline="\n")
    print(f"wrote {out_path} ({len(body)} bytes of table data)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
