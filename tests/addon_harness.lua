-- tests/addon_harness.lua
-- Loads the real ChatTabPresets addon (TOC order, `local addonName, ns = ...`)
-- inside a fresh WoWChatMock world, then drives login events / the fake UI.
--
-- Usage:
--   local Harness = require("addon_harness")
--   local h = Harness.new({ character = "Tester", advance = 3 })   -- load + login + advance timers
--   h:ClickDialog(1)
--   local snap = h:Snapshot()
--
-- Key options (see tests/README.md):
--   world = {...}            options forwarded to WoWChatMock.new
--   db = {...}               seed ChatTabPresetsDB (deep copied)
--   savedVariables = {...}   seed any TOC SavedVariables by name
--   character = "Name"|{name,realm,guid}
--   login = true|false       fire the login event sequence (default true)
--   advance = number         advance C_Timer queue after login (default 0)
--   fakeUI = true|false      replace ns.UI with support/fake_ui (default true)
--   loadAddon = true|false   actually execute the TOC files (default true)

local WoWChatMock = require("wow_mock")
local FakeUI = require("support.fake_ui")

local Harness = {}
Harness.__index = Harness

local function moduleRoot()
    if type(CHATTAB_TEST_ROOT) == "string" and CHATTAB_TEST_ROOT ~= "" then return CHATTAB_TEST_ROOT end
    local info = debug.getinfo(1, "S")
    local source = info and info.source or ""
    source = source:gsub("^@", "")
    local root = source:match("^(.*)[/\\]tests[/\\][^/\\]+$")
    return root or "."
end
Harness.ROOT = moduleRoot()

local function deepCopy(v, seen)
    if type(v) ~= "table" then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, val in pairs(v) do out[deepCopy(k, seen)] = deepCopy(val, seen) end
    return out
end

local function splitList(value)
    local out = {}
    if type(value) ~= "string" then return out end
    for part in value:gmatch("[^,]+") do
        local trimmed = part:match("^%s*(.-)%s*$")
        if trimmed ~= "" then out[#out + 1] = trimmed end
    end
    return out
end

-- Reads a WoW .toc file: returns metadata table and ordered file list.
function Harness.ReadTOC(path)
    local f, err = io.open(path, "r")
    if not f then error("Harness.ReadTOC: cannot open " .. tostring(path) .. ": " .. tostring(err)) end
    local meta, files = {}, {}
    local first = true
    for line in f:lines() do
        if first then
            line = line:gsub("^\239\187\191", "") -- UTF-8 BOM
            first = false
        end
        line = line:gsub("\r$", "")
        local key, value = line:match("^%s*##%s*([^:]-)%s*:%s*(.-)%s*$")
        if key then
            meta[key] = value
        elseif not line:match("^%s*#") and not line:match("^%s*$") then
            local file = line:match("^%s*(.-)%s*$")
            if file ~= "" then files[#files + 1] = file end
        end
    end
    f:close()
    return meta, files
end

function Harness.new(opts)
    opts = opts or {}
    local self = setmetatable({ opts = opts }, Harness)
    self.root = opts.root or Harness.ROOT
    self.addonName = opts.addonName or "ChatTabPresets"
    self.addonDir = opts.addonDir or (self.root .. "/addon/" .. self.addonName)
    self.tocPath = opts.toc or (self.addonDir .. "/" .. self.addonName .. ".toc")

    local meta, files = Harness.ReadTOC(self.tocPath)
    self.tocMeta = meta
    self.tocFiles = files
    self.savedVariableNames = splitList(meta.SavedVariables)
    for _, name in ipairs(splitList(meta.SavedVariablesPerCharacter)) do
        self.savedVariableNames[#self.savedVariableNames + 1] = name
    end

    -- World options: opts.world is the canonical bag; a few top-level keys are
    -- accepted as shorthands because they are used in almost every test.
    local worldOpts = deepCopy(opts.world or {})
    local passthrough = {
        "reservedWindows", "channels", "joinedChannels", "generalMessages", "generalChannels",
        "voiceTabActive", "locale", "characterName", "realm", "maxWindows",
    }
    for _, key in ipairs(passthrough) do
        if opts[key] ~= nil and worldOpts[key] == nil then worldOpts[key] = opts[key] end
    end
    if opts.character ~= nil and worldOpts.character == nil then worldOpts.character = opts.character end
    if opts.windows ~= nil and worldOpts.windows == nil then worldOpts.windows = deepCopy(opts.windows) end
    worldOpts.metadata = meta
    self.worldOpts = worldOpts

    local world = WoWChatMock.new(worldOpts)
    self.world = world
    self.env = world.env

    -- Seed SavedVariables before addon files run (mirrors login order).
    local saved = opts.savedVariables or {}
    for _, name in ipairs(self.savedVariableNames) do
        if saved[name] ~= nil then
            self.env[name] = deepCopy(saved[name])
        end
    end
    if opts.db ~= nil then
        self.env.ChatTabPresetsDB = deepCopy(opts.db)
    elseif opts.savedVariables and opts.savedVariables.ChatTabPresetsDB ~= nil then
        self.env.ChatTabPresetsDB = deepCopy(opts.savedVariables.ChatTabPresetsDB)
    end

    self.ns = nil
    self.ui = nil
    self.realUI = nil
    self.loadedFiles = {}

    if opts.loadAddon ~= false then
        self:LoadAddon(opts)
    end
    if opts.login ~= false and opts.loadAddon ~= false then
        self:Login(opts)
    end
    if opts.advance and opts.advance > 0 then
        self.world:AdvanceTime(opts.advance)
    end
    return self
end

-- Executes the TOC files in order inside this harness' environment.
function Harness:LoadAddon(opts)
    opts = opts or {}
    local ns = opts.namespace or {}
    self.ns = ns
    self.loadedFiles = {}
    for _, rel in ipairs(self.tocFiles) do
        local path = self.addonDir .. "/" .. rel:gsub("\\", "/")
        local chunk, err = loadfile(path)
        if not chunk then
            error("Harness: failed to load addon file " .. rel .. ": " .. tostring(err), 0)
        end
        setfenv(chunk, self.env)
        local ok, runErr = pcall(chunk, self.addonName, ns)
        if not ok then
            error("Harness: error executing addon file " .. rel .. ":\n" .. tostring(runErr), 0)
        end
        self.loadedFiles[#self.loadedFiles + 1] = rel
    end
    self.realUI = ns.UI
    if opts.fakeUI ~= false and self.opts.fakeUI ~= false then
        self.ui = FakeUI.new(self)
        ns.UI = self.ui
    else
        self.ui = nil
    end
    self.addonLoaded = true
    return self
end

-- Fires the login event sequence. Default order (matches the addon's readiness
-- design: UPDATE_CHAT_WINDOWS only counts when it arrives after SETTINGS_LOADED):
--   ADDON_LOADED -> PLAYER_LOGIN -> SETTINGS_LOADED -> UPDATE_CHAT_WINDOWS ->
--   PLAYER_ENTERING_WORLD(isInitialLogin, isReloadingUi)
-- Tests that need a different order can pass opts.loginEvents or fire
-- individual events with h:FireEvent().
function Harness:Login(opts)
    opts = opts or {}
    local events = opts.loginEvents or self.opts.loginEvents or {
        { "ADDON_LOADED", self.addonName, false },
        { "PLAYER_LOGIN" },
        { "SETTINGS_LOADED" },
        { "UPDATE_CHAT_WINDOWS" },
        { "PLAYER_ENTERING_WORLD", true, false },
    }
    for _, ev in ipairs(events) do
        local name = ev[1] or ev.event
        local args = ev.args or { unpack(ev, 2) }
        self.world:FireEvent(name, unpack(args))
    end
    self.loggedIn = true
    return self
end

function Harness:FireEvent(name, ...)
    self.world:FireEvent(name, ...)
end

function Harness:AdvanceTime(seconds)
    self.world:AdvanceTime(seconds)
end

-- Simulated Escape key press through the mock's small keyboard model
-- (focused EditBox -> keyboard-enabled frame -> UISpecialFrames fallback).
function Harness:PressEscape()
    return self.world:PressEscape()
end

function Harness:SetCombat(flag)
    return self.world:SetCombat(flag)
end

function Harness:Snapshot()
    return self.world:Snapshot()
end

function Harness:GetDB(raw)
    local db = self.env.ChatTabPresetsDB
    if raw then return db end
    return db and deepCopy(db) or nil
end

function Harness:GetSavedVariables()
    local out = {}
    for _, name in ipairs(self.savedVariableNames) do
        if self.env[name] ~= nil then out[name] = deepCopy(self.env[name]) end
    end
    return out
end

-- Exports the current client-side chat window configuration (account-wide in
-- WoW) so that a follow-up character can be seeded with the same tabs.
function Harness:ExportWindows()
    local out = {}
    local st = self.world.state
    for i = 1, st.maxWindows do
        local w = st.windows[i]
        out[i] = {
            name = w.name,
            size = w.size,
            r = w.r, g = w.g, b = w.b, a = w.a,
            shown = w.shown == true,
            locked = w.locked == true,
            docked = w.docked or false,
            uninteractable = w.uninteractable == true,
            messages = deepCopy(w.messages),
            channels = deepCopy(w.channels),
        }
    end
    return out
end

-- Creates a fresh harness for another character on the same account.
-- By default the chat window layout left by the previous character is copied
-- (WoW chat window config is account-wide) and the DB is passed along.
function Harness:NextCharacter(opts)
    opts = opts or {}
    local worldOpts = deepCopy(self.worldOpts)
    worldOpts.character = opts.character or { name = "Alt", realm = self.world.state.player.realm }
    worldOpts.metadata = self.tocMeta
    if opts.windows ~= nil then
        worldOpts.windows = deepCopy(opts.windows)
    elseif opts.copyWindows ~= false then
        worldOpts.windows = self:ExportWindows()
    end
    return Harness.new({
        root = self.root,
        addonDir = self.addonDir,
        toc = self.tocPath,
        world = worldOpts,
        db = opts.db ~= nil and opts.db or self:GetDB(),
        savedVariables = opts.savedVariables,
        login = opts.login,
        loginEvents = opts.loginEvents,
        advance = opts.advance,
        fakeUI = opts.fakeUI,
    })
end

-- Re-runs only the addon login sequence on the same world/database (useful to
-- probe "second login" behaviour without rebuilding the mock).
function Harness:Relogin(newDB)
    if newDB ~= nil then self.env.ChatTabPresetsDB = deepCopy(newDB) end
    -- clear auto-flow flags like a UI reload would (new Lua state resets them)
    if self.ns then
        self.ns.autoFlowDone = nil
        self.ns.startupScheduled = nil
        self.ns.pendingAutoFlow = nil
        self.ns.pendingApply = nil
        self.ns.loginHintPrinted = nil
        self.ns.InitDB(self.env.ChatTabPresetsDB)
    end
    self:Login()
    return self
end

--------------------------------------------------------------------------------
-- Fake UI driving helpers
--------------------------------------------------------------------------------
function Harness:Dialog()
    if not self.ui then return nil end
    return self.ui:GetOpenDialog()
end

function Harness:ClickDialog(index)
    if not self.ui then error("Harness: fake UI is disabled") end
    local ok = self.ui:ClickButton(index or 1)
    if not ok then
        local open = self.ui:GetOpenDialog()
        error(string.format("Harness:ClickDialog(%s): no such button; open dialog=%s, buttons=%s",
            tostring(index), open and tostring(open.title) or "<none>",
            open and tostring(#open.buttons) or "0"), 2)
    end
    return ok
end

function Harness:CloseDialog()
    if not self.ui then error("Harness: fake UI is disabled") end
    return self.ui:CloseActive()
end

function Harness:AckDialog()
    return self:ClickDialog(1)
end

-- Presses the open fake dialog's button whose label equals `text`.
function Harness:ClickDialogText(text)
    if not self.ui then error("Harness: fake UI is disabled") end
    local ok = self.ui:ClickButtonByText(text)
    if not ok then
        local open = self.ui:GetOpenDialog()
        error(string.format("Harness:ClickDialogText(%q): no such button; open dialog=%s",
            tostring(text), open and tostring(open.title) or "<none>"), 2)
    end
    return ok
end

-- Labels of the buttons on the currently open fake dialog.
function Harness:DialogButtonTexts()
    local d = self:Dialog()
    local out = {}
    if not d then return out end
    for _, b in ipairs(d.buttons) do out[#out + 1] = b.text end
    return out
end

function Harness:OpenDialogTitle()
    local d = self:Dialog()
    return d and d.title or nil
end

function Harness:DialogTitles()
    local out = {}
    if not self.ui then return out end
    for _, d in ipairs(self.ui.dialogs) do out[#out + 1] = d.title end
    return out
end

function Harness:LastMessage()
    if not self.ui then return nil end
    return self.ui:GetLastMessage()
end

function Harness:LastResult()
    return self.ns and self.ns.lastResult or nil
end

return Harness
