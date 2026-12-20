-- tests/support/testkit.lua
-- Tiny zero-dependency test registry + assertions for the ChatTabPresets test suite.

local T = {}

local suites = {}
T.suites = suites
local currentSuite = nil

function T.describe(name, fn)
    local previous = currentSuite
    local suite = { name = name, tests = {} }
    suites[#suites + 1] = suite
    currentSuite = suite
    local ok, err = pcall(fn)
    currentSuite = previous
    if not ok then
        -- Register the describe-level failure as a test so it is reported.
        suite.tests[#suite.tests + 1] = {
            name = "(suite definition failed)",
            fn = function() error(err, 0) end,
        }
    end
end

function T.it(name, fn)
    if not currentSuite then
        error("Test.it called outside Test.describe: " .. tostring(name))
    end
    currentSuite.tests[#currentSuite.tests + 1] = { name = name, fn = fn }
end

T.suite = T.describe
T.test = T.it

--------------------------------------------------------------------------------
-- Pretty printing for assertion messages
--------------------------------------------------------------------------------
local function isArray(t)
    local count, maxIdx = 0, 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then return false end
        count = count + 1
        if k > maxIdx then maxIdx = k end
    end
    return count == maxIdx
end

local function serialize(value, indent, seen)
    indent = indent or ""
    local tv = type(value)
    if tv == "string" then
        return string.format("%q", value)
    elseif tv == "number" or tv == "boolean" or tv == "nil" then
        return tostring(value)
    elseif tv ~= "table" then
        return "<" .. tv .. ">"
    end
    seen = seen or {}
    if seen[value] then return "<cycle>" end
    seen[value] = true
    local inner = indent .. "  "
    local parts = {}
    local array = isArray(value)
    if array then
        for i = 1, #value do parts[#parts + 1] = inner .. serialize(value[i], inner, seen) end
        if #parts == 0 then return "{}" end
        return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
    end
    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
        parts[#parts + 1] = inner .. "[" .. serialize(k, inner, seen) .. "] = " .. serialize(value[k], inner, seen)
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
end
T.serialize = serialize

local function valueAtPath(value, path)
    if path == nil or path == "" then return value end
    local cur = value
    for part in tostring(path):gmatch("[^%.]+") do
        if type(cur) ~= "table" then return nil, false end
        cur = cur[part]
        if cur == nil then return nil, false end
    end
    return cur, true
end

local function label(prefix, message, path)
    local parts = { prefix }
    if message and message ~= "" then parts[#parts + 1] = message end
    if path and path ~= "" then parts[#parts + 1] = "at " .. tostring(path) end
    return table.concat(parts, " - ")
end

local function deepEqual(a, b, seen)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then
        if a == b then return true end
        if type(a) == "number" and type(b) == "number" and a ~= a and b ~= b then return true end
        return false
    end
    seen = seen or {}
    local key = tostring(a) .. "|" .. tostring(b)
    if seen[key] then return true end
    seen[key] = true
    for k, v in pairs(a) do
        if not deepEqual(v, b[k], seen) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end
T.deepEqual = deepEqual

local function fail(message)
    error(message, 0)
end
T.fail = fail

function T.assertTrue(condition, message)
    if condition ~= true then
        fail(label("expected value to be true", message) .. "\n  actual: " .. tostring(condition))
    end
    return condition
end

function T.assertFalse(condition, message)
    if condition ~= false then
        fail(label("expected value to be false", message) .. "\n  actual: " .. tostring(condition))
    end
    return condition
end

function T.assertNil(value, message, path)
    if value ~= nil then
        fail(label("expected nil", message, path) .. "\n  actual: " .. serialize(value))
    end
end

function T.assertNotNil(value, message, path)
    if value == nil then
        fail(label("expected a non-nil value", message, path))
    end
    return value
end

function T.assertEqual(actual, expected, message, path)
    if actual ~= expected then
        fail(label("values differ", message, path)
            .. "\n  expected: " .. serialize(expected)
            .. "\n  actual:   " .. serialize(actual))
    end
    return actual
end

function T.assertNotEqual(actual, unexpected, message, path)
    if actual == unexpected then
        fail(label("values should differ", message, path)
            .. "\n  both: " .. serialize(actual))
    end
end

function T.assertDeepEqual(actual, expected, message, path)
    if not deepEqual(actual, expected) then
        fail(label("tables differ", message, path)
            .. "\n  expected: " .. serialize(expected)
            .. "\n  actual:   " .. serialize(actual))
    end
    return actual
end

function T.assertNotDeepEqual(actual, unexpected, message, path)
    if deepEqual(actual, unexpected) then
        fail(label("tables should differ", message, path) .. "\n  both: " .. serialize(actual))
    end
end

-- Ordered list comparison (deep, order matters).
function T.assertListEqual(actual, expected, message, path)
    if type(actual) ~= "table" then
        fail(label("expected a list", message, path) .. "\n  expected: " .. serialize(expected)
            .. "\n  actual:   " .. serialize(actual))
    end
    if #actual ~= #expected then
        fail(label("list length differs", message, path)
            .. "\n  expected (" .. #expected .. "): " .. serialize(expected)
            .. "\n  actual   (" .. #actual .. "): " .. serialize(actual))
    end
    for i = 1, #expected do
        if not deepEqual(actual[i], expected[i]) then
            fail(label("list item " .. i .. " differs", message, path)
                .. "\n  expected (" .. #expected .. "): " .. serialize(expected)
                .. "\n  actual   (" .. #actual .. "): " .. serialize(actual))
        end
    end
    return actual
end

-- Unordered list comparison (deep, order does not matter).
function T.assertSameSet(actual, expected, message, path)
    if type(actual) ~= "table" then
        fail(label("expected a list", message, path) .. "\n  actual: " .. serialize(actual))
    end
    local used = {}
    for _, e in ipairs(expected) do
        local found = false
        for i, a in ipairs(actual) do
            if not used[i] and deepEqual(a, e) then used[i] = true; found = true; break end
        end
        if not found then
            fail(label("set differs: missing expected item", message, path)
                .. "\n  expected set: " .. serialize(expected)
                .. "\n  actual set:   " .. serialize(actual))
        end
    end
    if #actual ~= #expected then
        fail(label("set sizes differ", message, path)
            .. "\n  expected set: " .. serialize(expected)
            .. "\n  actual set:   " .. serialize(actual))
    end
    return actual
end

function T.assertContains(list, value, message, path)
    if type(list) ~= "table" then
        fail(label("expected a list containing the value", message, path) .. "\n  actual: " .. serialize(list))
    end
    for _, item in ipairs(list) do
        if deepEqual(item, value) then return item end
    end
    fail(label("expected list to contain " .. serialize(value), message, path) .. "\n  actual: " .. serialize(list))
end

function T.assertNotContains(list, value, message, path)
    if type(list) == "table" then
        for _, item in ipairs(list) do
            if deepEqual(item, value) then
                fail(label("expected list NOT to contain " .. serialize(value), message, path) .. "\n  actual: " .. serialize(list))
            end
        end
    end
end

function T.assertMatches(text, pattern, message, path)
    if type(text) ~= "string" or not text:find(pattern) then
        fail(label("expected string to match pattern " .. serialize(pattern), message, path)
            .. "\n  actual: " .. serialize(text))
    end
    return text
end

-- Literal substring assertion (no Lua pattern magic; safe for messages that
-- contain "-", "(", "%", etc.).
function T.assertTextContains(text, needle, message, path)
    if type(text) ~= "string" or not text:find(needle, 1, true) then
        fail(label("expected string to contain " .. serialize(needle) .. " (plain text)", message, path)
            .. "\n  actual: " .. serialize(text))
    end
    return text
end

function T.assertNotMatches(text, pattern, message, path)
    if type(text) == "string" and text:find(pattern) then
        fail(label("expected string NOT to match pattern " .. serialize(pattern), message, path)
            .. "\n  actual: " .. serialize(text))
    end
end

-- Calls fn with pcall; returns ok, errorMessage.
function T.assertRaises(fn, message)
    local ok, err = pcall(fn)
    if ok then
        fail(label("expected function to raise an error", message))
    end
    return tostring(err)
end

-- Path-aware assertion on a snapshot: eqPath(snap, "frames.1.messages", {...})
function T.eqPath(root, path, expected, message)
    local actual = valueAtPath(root, path)
    T.assertDeepEqual(actual, expected, message, path)
    return actual
end

T._valueAtPath = valueAtPath

return T
