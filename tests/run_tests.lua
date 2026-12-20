-- tests/run_tests.lua
-- Orchestrates the Lua-side test run. Invoked by tests/run_tests.py, which
-- provides the Lua 5.1 runtime (lupa.lua51) and the filesystem glob of cases.
--
-- Globals expected from Python:
--   __ROOT   absolute project root
--   __ARGS   { filter=..., verbose=..., list=..., cases={...} }
--   __emit   function(line) -> print a line to the Python side

local ROOT = __ROOT
assert(type(ROOT) == "string" and ROOT ~= "", "__ROOT must be set by run_tests.py")
local ARGS = __ARGS or {}
local emit = __emit or print

package.path = table.concat({
    ROOT .. "/tests/?.lua",
    ROOT .. "/tests/?/init.lua",
    ROOT .. "/tests/support/?.lua",
    package.path,
}, ";")

CHATTAB_TEST_ROOT = ROOT

local Test = require("support.testkit")
_G.Test = Test
-- Convenience globals for case files (host Lua environment only; the addon
-- runs in its own per-world env table and never sees these).
_G.assertEqual = Test.assertEqual
_G.assertNotEqual = Test.assertNotEqual
_G.assertTrue = Test.assertTrue
_G.assertFalse = Test.assertFalse
_G.assertNil = Test.assertNil
_G.assertNotNil = Test.assertNotNil
_G.assertDeepEqual = Test.assertDeepEqual
_G.assertNotDeepEqual = Test.assertNotDeepEqual
_G.assertListEqual = Test.assertListEqual
_G.assertSameSet = Test.assertSameSet
_G.assertContains = Test.assertContains
_G.assertNotContains = Test.assertNotContains
_G.assertMatches = Test.assertMatches
_G.assertTextContains = Test.assertTextContains
_G.assertNotMatches = Test.assertNotMatches
_G.assertRaises = Test.assertRaises
_G.eqPath = Test.eqPath
_G.fail = Test.fail

local WoWChatMock = require("wow_mock")
local Harness = require("addon_harness")

local ctx = {
    root = ROOT,
    runtime = {
        lua = _VERSION,
        python = (__PYTHON_VERSION or "unknown"),
        lupa = (__LUPA_VERSION or "unknown"),
    },
    NewWorld = function(opts) return WoWChatMock.new(opts) end,
    NewAddon = function(opts) return Harness.new(opts) end,
    Harness = Harness,
    Mock = WoWChatMock,
}

local function redact(text)
    return tostring(text)
end

local total, passed, failed, skipped = 0, 0, 0, 0
local failures = {}

local function run()
    local cases = ARGS.cases or {}
    local caseErrors = {}

    for _, path in ipairs(cases) do
        local chunk, err = loadfile(path)
        if not chunk then
            caseErrors[#caseErrors + 1] = { file = path, message = tostring(err) }
        else
            local ok, runErr = xpcall(chunk, function(e)
                return debug.traceback(tostring(e), 2)
            end)
            if not ok then
                caseErrors[#caseErrors + 1] = { file = path, message = tostring(runErr) }
            end
        end
    end

    local suites = Test.suites
    local filter = ARGS.filter and tostring(ARGS.filter):lower() or nil
    local listOnly = ARGS.list == true
    local verbose = ARGS.verbose == true

    if listOnly then
        for _, suite in ipairs(suites) do
            for _, test in ipairs(suite.tests) do
                emit(string.format("%s :: %s", suite.name, test.name))
            end
        end
        for _, ce in ipairs(caseErrors) do
            emit(string.format("LOAD ERROR %s: %s", ce.file, ce.message))
        end
        return 0
    end

    emit(string.format("ChatTabPresets test run | Lua %s | Python %s | lupa %s",
        ctx.runtime.lua, ctx.runtime.python, ctx.runtime.lupa))
    emit(string.format("Project root: %s", ROOT))
    emit("")

    for _, suite in ipairs(suites) do
        local suiteTotal, suitePassed, suiteFailed, suiteSkipped = 0, 0, 0, 0
        local suiteHasMatch = false
        for _, test in ipairs(suite.tests) do
            local fullName = suite.name .. " :: " .. test.name
            if not filter or fullName:lower():find(filter, 1, true) then
                suiteHasMatch = true
                total = total + 1
                suiteTotal = suiteTotal + 1
                local ok, err = xpcall(function()
                    test.fn(ctx)
                end, function(e)
                    return debug.traceback(tostring(e), 2)
                end)
                if ok then
                    passed = passed + 1
                    suitePassed = suitePassed + 1
                    if verbose then emit("  PASS  " .. test.name) end
                else
                    failed = failed + 1
                    suiteFailed = suiteFailed + 1
                    failures[#failures + 1] = { suite = suite.name, name = test.name, error = err }
                    emit(string.format("  FAIL  %s\n        %s", test.name, tostring(err):gsub("\n", "\n        ")))
                end
            end
        end
        if suiteHasMatch then
            emit(string.format("[%s] %d passed, %d failed%s",
                suite.name, suitePassed, suiteFailed,
                suiteFailed == 0 and "" or "  <-- FAILURES"))
        end
    end

    if #caseErrors > 0 then
        for _, ce in ipairs(caseErrors) do
            emit("")
            emit("CASE LOAD ERROR: " .. ce.file)
            emit(ce.message)
            failed = failed + 1
            total = total + 1
            failures[#failures + 1] = { suite = "(load)", name = ce.file, error = ce.message }
        end
    end

    emit("")
    if #failures > 0 then
        emit("FAILURES:")
        for i, f in ipairs(failures) do
            emit(string.format("  %d) %s :: %s", i, f.suite, f.name))
        end
        emit("")
    end
    emit(string.format("TOTAL %d | PASSED %d | FAILED %d | SKIPPED %d", total, passed, failed, skipped))
    return failed
end

local ok, result = xpcall(run, function(e)
    return debug.traceback(tostring(e), 2)
end)
if not ok then
    emit("FATAL: test runner crashed: " .. tostring(result))
    return 2
end
return result
