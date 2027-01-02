-- tests/wow_mock.lua
-- Headless WoW 12.1.7 (Interface 120107) chat API simulator for ChatTabPresets.
--
-- Design goals
--   * Fidelity to the live FrameXML shipped in the 12.1.7 client for the chat
--     window APIs the addon uses (see addon-research/wow-ui-source):
--       - ChatFrameMixin (Shared/ChatFrame.lua)
--       - FCF_* / FloatingChatFrame (Mainline/FloatingChatFrame.lua)
--       - FCF_IsChatWindowIndexActive / FCF_GetNextOpenChatWindowIndex
--         (Shared/FloatingChatFrame.lua)
--       - ChatTypeGroup / ChatTypeInfo (generated from live
--         ChatTypeInfoConstants.lua + Mainline override)
--   * Fully offline and deterministic: no WoW, no network, no wall clock needed.
--   * Per-world Lua environment (env table) so each test gets pristine globals.
--
-- Usage from tests:
--   local WoWChatMock = require("wow_mock")
--   local world = WoWChatMock.new({ reservedWindows = 2, character = "Tester" })
--   local frame = world.env.ChatFrame1
--   world:FireEvent("UPDATE_CHAT_WINDOWS")
--   world:AdvanceTime(2)
--   local snap = world:Snapshot()
--
-- Test-facing control methods are documented in tests/README.md.
--
-- Known deliberate simplifications (documented, not accidental):
--   * messageTypeList/channelList are kept as compact ordered sets; live Lua
--     may leave duplicate entries (AddMessageGroup does a plain tinsert) or nil
--     holes (RemoveMessageGroup). Presets care about the ordered set, so the
--     mock normalises duplicates/holes.
--   * AddChatWindowChannel canonicalises the channel name (from the joined
--     channel record); live stores the passed string in frame.channelList.
--   * GetChannelName / GetChannelList are reconstructed from the mock's joined
--     channel list; C-side channel IDs are mocked sequentially.

local Widget = require("wow_widget")

local M = {}
M.VERSION = "1.0.0"

-- Capture the stock Lua environment once, before the runner adds globals.
local HOST_GLOBALS = {}
for k, v in pairs(_G) do HOST_GLOBALS[k] = v end

--------------------------------------------------------------------------------
-- Small local helpers
--------------------------------------------------------------------------------
local function deepCopy(v, seen)
    if type(v) ~= "table" then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local out = {}
    seen[v] = out
    for k, val in pairs(v) do out[deepCopy(k, seen)] = deepCopy(val, seen) end
    return out
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Returns non-nil numeric values in ascending index order (skips holes).
local function listValues(t)
    local out = {}
    if not t then return out end
    local maxIdx = 0
    for k in pairs(t) do
        if type(k) == "number" and k > maxIdx and k == math.floor(k) then maxIdx = k end
    end
    for i = 1, maxIdx do
        if t[i] ~= nil then out[#out + 1] = t[i] end
    end
    return out
end

local function copyList(t)
    local out = {}
    local vals = listValues(t)
    for i = 1, #vals do out[i] = vals[i] end
    return out
end

local function listIndexOf(t, value, caseInsensitive)
    for i = 1, #t do
        if caseInsensitive and type(t[i]) == "string" and type(value) == "string" then
            if t[i]:lower() == value:lower() then return i end
        elseif t[i] == value then
            return i
        end
    end
    return nil
end

local function listAddUnique(t, value)
    if listIndexOf(t, value) == nil then
        t[#t + 1] = value
        return true
    end
    return false
end

local function listRemoveWhere(t, pred)
    local removed = false
    for i = #t, 1, -1 do
        if pred(t[i], i) then
            table.remove(t, i)
            removed = true
        end
    end
    return removed
end

local function shallowArrayCopy(t)
    local out = {}
    for i = 1, #t do out[i] = t[i] end
    return out
end

--------------------------------------------------------------------------------
-- Defaults
--------------------------------------------------------------------------------
local MAX_WINDOWS = 10

-- Typical General tab filter set; every entry exists in the live ChatTypeGroup
-- table (asserted by the mock self-tests). Tests that need an exact baseline
-- pass opts.generalMessages / opts.windows explicitly.
local DEFAULT_GENERAL_MESSAGES = {
    "SAY", "EMOTE", "YELL", "WHISPER", "PARTY", "PARTY_LEADER", "RAID",
    "RAID_LEADER", "RAID_WARNING", "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER",
    "GUILD", "OFFICER", "GUILD_DISCORD", "SYSTEM", "PING", "ERRORS",
    "IGNORED", "CHANNEL", "TARGETICONS", "LOOT", "MONEY", "ACHIEVEMENT",
    "BN_WHISPER",
}

-- ChatTypeInfo colours (live gets these from the C client; here for UI code
-- that reads r/g/b from ChatTypeInfo).
local TYPE_COLORS = {
    SYSTEM = { 1.00, 1.00, 0.00 },
    SAY = { 1.00, 1.00, 1.00 },
    YELL = { 1.00, 0.25, 0.25 },
    WHISPER = { 1.00, 0.50, 1.00 },
    PARTY = { 0.67, 0.67, 1.00 },
    PARTY_LEADER = { 0.67, 0.67, 1.00 },
    RAID = { 1.00, 0.50, 0.00 },
    RAID_LEADER = { 1.00, 0.50, 0.00 },
    RAID_WARNING = { 1.00, 0.50, 0.00 },
    INSTANCE_CHAT = { 1.00, 0.50, 0.00 },
    INSTANCE_CHAT_LEADER = { 1.00, 0.50, 0.00 },
    GUILD = { 0.25, 1.00, 0.25 },
    OFFICER = { 0.25, 1.00, 0.25 },
    GUILD_DISCORD = { 0.25, 1.00, 0.25 },
    CHANNEL = { 1.00, 0.70, 0.70 },
    CHANNEL_JOIN = { 1.00, 0.70, 0.70 },
    CHANNEL_LEAVE = { 1.00, 0.70, 0.70 },
    CHANNEL_NOTICE = { 1.00, 0.70, 0.70 },
    CHANNEL_NOTICE_USER = { 1.00, 0.70, 0.70 },
    CHANNEL_LIST = { 1.00, 0.70, 0.70 },
    ERRORS = { 1.00, 0.25, 0.25 },
    IGNORED = { 1.00, 0.25, 0.25 },
    LOOT = { 0.25, 1.00, 0.25 },
    MONEY = { 0.25, 1.00, 0.25 },
    ACHIEVEMENT = { 1.00, 1.00, 0.00 },
    GUILD_ACHIEVEMENT = { 1.00, 1.00, 0.00 },
    BN_WHISPER = { 0.00, 1.00, 1.00 },
    PING = { 1.00, 0.60, 0.00 },
    TARGETICONS = { 1.00, 1.00, 0.00 },
    AFK = { 1.00, 1.00, 0.00 },
    DND = { 1.00, 1.00, 0.00 },
    EMOTE = { 1.00, 0.50, 0.25 },
}

local FONT_FILE = "Fonts\\FRIZQT__.TTF"

--------------------------------------------------------------------------------
-- World lifecycle
--------------------------------------------------------------------------------
function M.new(opts)
    opts = opts or {}
    local world = setmetatable({ opts = opts, state = {} }, { __index = M })
    local st = world.state

    st.now = 0
    st.timerSeq = 0
    st.timers = {}
    st.combat = false
    st.reservedWindows = opts.reservedWindows or 2
    st.maxWindows = opts.maxWindows or MAX_WINDOWS
    st.joined = {}
    st.windows = {}
    st.windowDefaults = {}
    st.frames = {}
    st.tabs = {}
    st.namedWidgets = {}
    st.eventFrames = {}       -- event -> ordered array of frames
    st.eventLog = {}          -- { event=..., n=... }
    st.eventObservers = {}    -- event -> array of functions
    st.popups = {}            -- history of every popup shown
    st.popupSeq = 0
    st.messages = {}          -- ordered { frame=id, text=..., kind="chat"|"print" }
    st.printLog = {}          -- bare strings
    st.unknownWidgetCalls = {}
    st.channelFailures = {}   -- { window=id, channel=name, reason="not_joined"|"disabled" }
    st.focusedEditBox = nil
    st.keyboardFrames = {}   -- widgets currently keyboard-enabled (EnableKeyboard(true))
    st.cvars = {
        chatStyle = "classic",
        whisperMode = "default",
        chatMouseScroll = "1",
        speechToText = "0",
        wholeChatWindowClickable = "0",
    }
    st.registryCallbacks = {}
    st.registryFrameCallbacks = {}
    st.lastResult = nil

    st.env = {}
    world.env = st.env
    local env = st.env
    for k, v in pairs(HOST_GLOBALS) do env[k] = v end
    env._G = env
    -- time() follows the mock clock so wall-clock based addon logic (startup
    -- settle/timeout) stays deterministic under AdvanceTime. It counts seconds
    -- from a fixed epoch, like live time() counts from 1970.
    env.time = function() return 1700000000 + math.floor(world.state.now) end
    env.date = function(fmt, t) return os.date(fmt, t or env.time()) end

    world:SetPlayer(opts.character or opts.player or {})
    world:SetupChannels(opts.channels or opts.joinedChannels)
    world:SetupWindows(opts)

    -- UI roots
    st.UIParent = Widget.New(world, "Frame", "UIParent", nil)
    env.UIParent = st.UIParent

    world:InstallStaticGlobals()
    world:CreateChatWindows()
    world:InstallAPI()
    world:InstallEventRegistry()

    world:SyncAllFromWindows({ initialized = true })

    return world
end

function M:SetupChannels(spec)
    local st = self.state
    if spec == nil then
        spec = {
            { name = "General" },
            { name = "Trade" },
            { name = "LocalDefense" },
            { name = "LookingForGroup" },
        }
    end
    st.joined = {}
    local used = {}
    local nextId = 1
    for _, item in ipairs(spec) do
        local s = type(item) == "string" and { name = item } or item
        local id = s.id
        if not id then
            while used[nextId] do nextId = nextId + 1 end
            id = nextId
        end
        used[id] = true
        st.joined[#st.joined + 1] = {
            id = id,
            name = s.name,
            shortcut = s.shortcut or s.name,
            disabled = s.disabled == true,
        }
    end
    -- default window-1 channel list = joined, enabled channels
    self._defaultGeneralChannels = {}
    for _, c in ipairs(st.joined) do
        if not c.disabled then self._defaultGeneralChannels[#self._defaultGeneralChannels + 1] = c.name end
    end
end

function M:SetupWindows(opts)
    local st = self.state
    local reserved = st.reservedWindows
    local voiceActive = opts.voiceTabActive
    if voiceActive == nil then voiceActive = reserved >= 3 end
    local generalMessages = opts.generalMessages or DEFAULT_GENERAL_MESSAGES

    for i = 1, st.maxWindows do
        st.windows[i] = {
            name = "Chat " .. i,
            size = 18,
            r = 0, g = 0, b = 0, a = 0.25,
            shown = false,
            locked = false,
            docked = nil,
            uninteractable = false,
            messages = {},
            channels = {},
        }
    end
    local w1 = st.windows[1]
    w1.name = "General"
    w1.shown = true
    w1.locked = true
    w1.docked = 1
    w1.messages = copyList(generalMessages)
    w1.channels = copyList(opts.generalChannels or self._defaultGeneralChannels or {})

    local w2 = st.windows[2]
    w2.name = "Combat Log"
    w2.shown = true
    w2.locked = true
    w2.docked = 2

    if reserved >= 3 and voiceActive and st.windows[3] then
        local w3 = st.windows[3]
        w3.name = "Voice"
        w3.shown = true
        w3.locked = true
        w3.docked = 3
    end

    -- Per-window overrides. A window spec replaces the whole field when given;
    -- docked=false means "not docked", docked=<number> sets the persisted dock
    -- order (FCF_SaveDock numbers them by position).
    for id, spec in pairs(opts.windows or {}) do
        local w = st.windows[id]
        if w then
            if spec.name ~= nil then w.name = spec.name end
            if spec.size ~= nil then w.size = spec.size end
            if spec.r ~= nil then w.r = spec.r end
            if spec.g ~= nil then w.g = spec.g end
            if spec.b ~= nil then w.b = spec.b end
            if spec.a ~= nil then w.a = spec.a end
            if spec.shown ~= nil then w.shown = spec.shown == true end
            if spec.locked ~= nil then w.locked = spec.locked == true end
            if spec.uninteractable ~= nil then w.uninteractable = spec.uninteractable == true end
            if spec.docked ~= nil then
                if spec.docked == false then w.docked = nil else w.docked = spec.docked end
            end
            if spec.messages ~= nil then w.messages = copyList(spec.messages) end
            if spec.channels ~= nil then w.channels = copyList(spec.channels) end
        end
    end
    st.windowDefaults = deepCopy(st.windows)
end

function M:ResetWindow(id)
    local st = self.state
    if not st.windows[id] then return end
    st.windows[id] = deepCopy(st.windowDefaults[id])
    self:SyncAllFromWindows()
end

function M:ResetWindows()
    local st = self.state
    st.windows = deepCopy(st.windowDefaults)
    self:SyncAllFromWindows()
end

--------------------------------------------------------------------------------
-- Player / channels
--------------------------------------------------------------------------------
local function guidFor(name, realm)
    local sum = 0
    local s = tostring(realm) .. "-" .. tostring(name)
    for i = 1, #s do sum = (sum * 31 + s:byte(i)) % 0x7FFFFFFF end
    return string.format("Player-0000-%08X", sum)
end

function M:SetPlayer(spec)
    if type(spec) == "string" then spec = { name = spec } end
    spec = spec or {}
    local name = spec.name or self.opts.characterName or "Tester"
    local realm = spec.realm or self.opts.realm or "TestRealm"
    self.state.player = {
        name = name,
        realm = realm,
        guid = spec.guid or guidFor(name, realm),
        level = spec.level or 80,
        class = spec.class or "MAGE",
        classLocalized = spec.classLocalized or "Mage",
        faction = spec.faction or "Alliance",
    }
end

function M:GetPlayer()
    return deepCopy(self.state.player)
end

function M:FindChannel(ref)
    local joined = self.state.joined
    if ref == nil then return nil end
    if type(ref) == "number" then
        for _, c in ipairs(joined) do
            if c.id == ref then return c end
        end
        return nil
    end
    if type(ref) ~= "string" then return nil end
    local trimmed = trim(ref)
    local stripped = trimmed:match("^%d+%.%s*(.+)$") or trimmed
    local needle = trimmed:lower()
    local needleStripped = stripped:lower()
    for _, c in ipairs(joined) do
        if c.name:lower() == needle or c.name:lower() == needleStripped
            or c.shortcut:lower() == needle or c.shortcut:lower() == needleStripped then
            return c
        end
    end
    return nil
end

function M:SetJoinedChannels(spec)
    self:SetupChannels(spec)
end

function M:JoinChannel(name, opts)
    opts = opts or {}
    local existing = self:FindChannel(name)
    if existing then return existing end
    local maxId = 0
    for _, c in ipairs(self.state.joined) do
        if c.id > maxId then maxId = c.id end
    end
    local c = {
        id = opts.id or (maxId + 1),
        name = name,
        shortcut = opts.shortcut or name,
        disabled = opts.disabled == true,
    }
    self.state.joined[#self.state.joined + 1] = c
    return c
end

function M:LeaveChannel(ref)
    local c = self:FindChannel(ref)
    if not c then return false end
    for i, item in ipairs(self.state.joined) do
        if item.id == c.id then
            table.remove(self.state.joined, i)
            return true
        end
    end
    return false
end

--------------------------------------------------------------------------------
-- Static globals: constants, colour/font objects, helpers (not API functions)
--------------------------------------------------------------------------------
function M:InstallStaticGlobals()
    local env = self.env
    local ChatTypes = require("generated.live_chat_types")

    env.ChatTypeGroup = deepCopy(ChatTypes.ChatTypeGroup)
    -- Mirror the live 12.1.7 proxy: ChatFrameSetup sets an __index table and
    -- ImportAllListsToHash moves every entry into it, then wipes the raw
    -- ChatTypeInfo table. Indexing works through __index; pairs() sees only
    -- raw overrides (such as channel-slot swaps made by the addon).
    local rawChatTypeInfo = deepCopy(ChatTypes.ChatTypeInfo)
    local proxyChatTypeInfo = {}
    local idCounter = 0
    for name, info in pairs(rawChatTypeInfo) do
        local c = TYPE_COLORS[name] or { 1, 1, 1 }
        info.r = c[1]; info.g = c[2]; info.b = c[3]
        info.id = idCounter
        idCounter = idCounter + 1
        proxyChatTypeInfo[name] = info
    end
    env.ChatTypeInfo = setmetatable({}, { __index = proxyChatTypeInfo })
    env.ChatAdditionalColors = {
        DISCORD_PLAYER_NAME = { r = 1, g = 1, b = 1, id = idCounter },
    }
    env.ChatTypeGroupInverted = {}
    for group, events in pairs(env.ChatTypeGroup) do
        for _, ev in ipairs(events) do env.ChatTypeGroupInverted[ev] = group end
    end

    env.Constants = {
        ChatFrameConstants = { MaxChatWindows = self.state.maxWindows },
        ChatChannelRuleset = {},
    }
    env.Enum = {
        ChatChannelRuleset = { None = 0, General = 1, Trade = 2, LocalDefense = 3, LookingForGroup = 4, Mentor = 5 },
        PlayerMentorshipStatus = { None = 0, Newcomer = 1, Mentor = 2 },
        ClubType = { Guild = 1, BattleNet = 2 },
        ClubStreamType = { General = 1, Officer = 2, Discord = 3 },
        GameRule = { FrontEndChat = 1 },
        ChatType = {},
    }

    env.CHAT_FRAMES = {}
    for i = 1, self.state.maxWindows do env.CHAT_FRAMES[i] = "ChatFrame" .. i end
    env.GENERAL = "General"
    env.COMBAT_LOG = "Combat Log"
    env.VOICE = "Voice"
    env.CHAT_NAME_TEMPLATE = "Chat %d"
    env.CHAT_FRAME_DEFAULT_FONT_SIZE = 18
    env.DEFAULT_CHATFRAME_ALPHA = 0.25
    env.DEFAULT_CHATFRAME_COLOR = { r = 0, g = 0, b = 0 }
    env.CHAT_FONT_HEIGHTS = { 12, 14, 16, 18, 20, 24, 27 }
    env.CHAT_FRAME_TEXTURES = {}
    env.CHAT_TAB_SHOW_DELAY = 0.2
    env.CHAT_FRAME_FADE_TIME = 0.15
    env.SlashCmdList = {}
    env.UISpecialFrames = {}
    env.StaticPopupDialogs = {}
    env.RAID_TARGET_1 = "1"
    env.ICON_TAG_LIST = {}
    env.GROUP_TAG_LIST = {}
    env.CHAT_CATEGORY_LIST = {}

    -- Lua helper aliases that WoW exposes as globals.
    env.strlower = string.lower
    env.strupper = string.upper
    env.strlen = string.len
    env.strsub = string.sub
    env.strfind = string.find
    env.strmatch = string.match
    env.strrep = string.rep
    env.strbyte = string.byte
    env.strchar = string.char
    env.gsub = string.gsub
    env.gfind = string.gfind or string.gmatch
    env.format = string.format
    env.tinsert = table.insert
    env.tremove = table.remove
    env.sort = table.sort
    env.concat = table.concat
    env.floor = math.floor
    env.ceil = math.ceil
    env.abs = math.abs
    env.max = math.max
    env.min = math.min
    env.sqrt = math.sqrt
    env.mod = math.mod or function(a, b) return a % b end
    env.fmod = math.fmod
    env.pow = function(a, b) return a ^ b end
    env.random = math.random
    env.randomseed = math.randomseed
    env.sin = math.sin
    env.cos = math.cos
    env.tan = math.tan
    env.atan2 = math.atan2
    env.exp = math.exp
    env.log = math.log
    env.log10 = math.log10
    env.huge = math.huge
    env.pi = math.pi
    env.CopyTable = deepCopy
    env.wipe = function(t)
        for k in pairs(t) do t[k] = nil end
        return t
    end
    env.tContains = function(t, value) return listIndexOf(t, value) ~= nil end
    env.tDeleteItem = function(t, value)
        local i = listIndexOf(t, value)
        if i then table.remove(t, i) end
    end
    env.Clamp = function(v, lo, hi)
        if v < lo then return lo end
        if v > hi then return hi end
        return v
    end
    env.Round = function(v) return math.floor(v + 0.5) end
    env.Lerp = function(a, b, t) return a + (b - a) * t end
    env.strtrim = function(s, chars)
        if type(s) ~= "string" then return "" end
        return trim(s)
    end
    env.strsplit = function(delim, str, pieces)
        str = tostring(str or "")
        delim = tostring(delim or "")
        local out = {}
        if delim == "" then
            for i = 1, #str do out[i] = str:sub(i, i) end
        else
            local start = 1
            while true do
                local s, e = str:find(delim, start, true)
                if not s then
                    out[#out + 1] = str:sub(start)
                    break
                end
                out[#out + 1] = str:sub(start, s - 1)
                start = e + 1
            end
        end
        if pieces and #out > pieces then
            out = { unpack(out, 1, pieces) }
        end
        return unpack(out)
    end
    env.strjoin = function(delim, ...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
        return table.concat(parts, tostring(delim))
    end
    env.Mixin = function(target, ...)
        for i = 1, select("#", ...) do
            local src = select(i, ...)
            for k, v in pairs(src) do
                if target[k] == nil then target[k] = v end
            end
        end
        return target
    end
    env.CreateFromMixins = function(...)
        local target = {}
        for i = 1, select("#", ...) do
            local src = select(i, ...)
            for k, v in pairs(src) do target[k] = v end
        end
        return target
    end
    env.hooksecurefunc = function(tblOrName, name, fn)
        local tbl
        if type(tblOrName) == "string" then tbl = env[tblOrName] else tbl = tblOrName end
        if type(tbl) ~= "table" or type(tbl[name]) ~= "function" then return end
        local orig = tbl[name]
        tbl[name] = function(...)
            local results = { orig(...) }
            fn(...)
            return unpack(results)
        end
    end

    -- Colours
    local function makeColor(r, g, b, a)
        local c = { r = r, g = g, b = b, a = a or 1 }
        function c:GetRGB() return self.r, self.g, self.b end
        function c:GetRGBA() return self.r, self.g, self.b, self.a end
        function c:WrapTextInColorCode(text)
            return string.format("|cff%02x%02x%02x%s|r", math.floor(self.r * 255 + 0.5), math.floor(self.g * 255 + 0.5), math.floor(self.b * 255 + 0.5), tostring(text))
        end
        return c
    end
    env.CreateColor = function(r, g, b, a) return makeColor(r or 0, g or 0, b or 0, a) end
    env.RED_FONT_COLOR = makeColor(1, 0.1, 0.1)
    env.GREEN_FONT_COLOR = makeColor(0.1, 1, 0.1)
    env.YELLOW_FONT_COLOR = makeColor(1, 1, 0.1)
    env.NORMAL_FONT_COLOR = makeColor(1, 0.82, 0)
    env.HIGHLIGHT_FONT_COLOR = makeColor(1, 1, 1)
    env.WHITE_FONT_COLOR = makeColor(1, 1, 1)
    env.GRAY_FONT_COLOR = makeColor(0.5, 0.5, 0.5)
    env.LIGHTBLUE_FONT_COLOR = makeColor(0.5, 0.75, 1)
    env.BLUE_FONT_COLOR = makeColor(0.25, 0.5, 1)
    env.GOLD_FONT_COLOR = makeColor(1, 0.82, 0)

    -- Font objects
    local function fontObject(size, flags)
        return {
            font = FONT_FILE, size = size or 14, flags = flags or "",
            GetFont = function(self) return self.font, self.size, self.flags end,
        }
    end
    env.GameFontNormal = fontObject(14)
    env.GameFontHighlight = fontObject(14)
    env.GameFontNormalSmall = fontObject(12)
    env.GameFontHighlightSmall = fontObject(12)
    env.GameFontNormalLarge = fontObject(18)
    env.GameFontNormalHuge = fontObject(22)
    env.GameFontDisable = fontObject(14)
    env.ChatFontNormal = fontObject(18)
    env.ChatFontSmall = fontObject(14)
    env.ChatFontLarge = fontObject(20)

    env.GameRulesUtil = {
        IsChatFrameControlledByEditMode = function() return false end,
        IsAnyChatControlledByEditMode = function() return false end,
    }
    env.EditModeManagerFrame = { IsEditModeActive = function() return false end }
    env.Kiosk = { IsEnabled = function() return false end }
    env.C_Glue = { IsOnGlueScreen = function() return false end }
    env.C_GameRules = { IsGameRuleActive = function() return false end }
    env.C_PlayerMentorship = {
        IsActivePlayerConsideredNewcomer = function() return false end,
        GetMentorshipStatus = function() return 0 end,
    }
    env.C_PlayerInfo = {
        IsPlayerNPERestricted = function() return false end,
    }
end

--------------------------------------------------------------------------------
-- Chat windows (frames, tabs, edit boxes, docks)
--------------------------------------------------------------------------------
function M:CreateChatWindows()
    local world = self
    local env = self.env
    local st = self.state

    st.dock = {
        DOCKED_CHAT_FRAMES = {},
        primary = nil,
        selected = nil,
        isDirty = false,
        overflowButton = { list = Widget.New(world, "Frame", nil, env.UIParent) },
    }
    env.GENERAL_CHAT_DOCK = st.dock
    env.DOCKED_CHAT_FRAMES = {}

    for i = 1, st.maxWindows do
        local f = Widget.New(world, "Frame", "ChatFrame" .. i, env.UIParent)
        f.__isChatFrame = true
        f.__strictWidget = true
        f.__chatIndex = i
        f.id = i
        f:SetID(i)
        f.messageTypeList = {}
        f.channelList = {}
        f.zoneChannelList = {}
        f.isDocked = nil
        f.dock = nil
        f.isInitialized = 0
        f.isTemporary = false
        f.isLocked = false
        f.isUninteractable = false
        f.minimized = false
        f.isRegistered = false
        f.name = ""
        f.privateMessageList = nil
        f.excludePrivateMessageList = nil
        f.chatType = nil
        f.chatTarget = nil
        f.__messages = {}
        f.__font = { FONT_FILE, 18, "" }

        local tab = Widget.New(world, "Button", "ChatFrame" .. i .. "Tab", env.UIParent)
        tab:SetID(i)
        tab:SetText("")
        tab.__ownerFrameID = i
        st.tabs[i] = tab

        local tabFlash = Widget.New(world, "Texture", "ChatFrame" .. i .. "TabFlash", env.UIParent)
        tabFlash:Hide()
        Widget.New(world, "Texture", "ChatFrame" .. i .. "Background", f)
        local editBox = Widget.New(world, "EditBox", "ChatFrame" .. i .. "EditBox", f)
        editBox:Hide()
        editBox.chatFrame = f
        f.editBox = editBox
        f.__plainEditBoxName = "ChatFrame" .. i .. "Editbox"
        env["ChatFrame" .. i .. "Editbox"] = editBox

        world:AttachChatFrameMethods(f)
        st.frames[i] = f
    end

    st.dock.primary = st.frames[1]
    st.dock.selected = st.frames[1]
    env.DEFAULT_CHAT_FRAME = st.frames[1]
    env.SELECTED_CHAT_FRAME = st.frames[1]
    env.SELECTED_DOCK_FRAME = st.frames[1]
    env.CURRENT_CHAT_FRAME_ID = nil
    env.CHAT_FRAME_DEFAULT_FONT_SIZE = 18
    env.LAST_ACTIVE_CHAT_EDIT_BOX = st.frames[1].editBox
    env.DEFAULT_CHAT_FRAME.chatframe = st.frames[1]
    env.ChatFrame1 = st.frames[1]
    env.ChatFrame2 = st.frames[2]
end

function M:AttachChatFrameMethods(f)
    local world = self
    local env = self.env
    local st = self.state

    function f:AddMessageGroup(group)
        if type(env.ChatTypeGroup[group]) ~= "table" then return end
        listAddUnique(self.messageTypeList, group)
        env.AddChatWindowMessages(self.id, group)
    end

    function f:RemoveMessageGroup(group)
        if type(env.ChatTypeGroup[group]) ~= "table" then return end
        local lower = tostring(group):lower()
        listRemoveWhere(self.messageTypeList, function(v)
            return type(v) == "string" and v:lower() == lower
        end)
        env.RemoveChatWindowMessages(self.id, group)
    end

    function f:ContainsMessageGroup(group)
        return listIndexOf(self.messageTypeList, group) ~= nil
    end

    function f:UnregisterAllMessageGroups()
        self.messageTypeList = {}
    end

    function f:RemoveAllMessageGroups()
        local current = listValues(self.messageTypeList)
        for _, group in ipairs(current) do
            env.RemoveChatWindowMessages(self.id, group)
        end
        self:UnregisterAllMessageGroups()
    end

    function f:AddSingleMessageType(messageType)
        local group = env.ChatTypeGroupInverted[messageType]
        if group and env.ChatTypeGroup[group] then
            listAddUnique(self.messageTypeList, group)
        end
    end

    function f:RegisterForMessages(...)
        for j = 1, select("#", ...) do
            local group = select(j, ...)
            if type(env.ChatTypeGroup[group]) == "table" then
                listAddUnique(self.messageTypeList, group)
            end
        end
    end

    function f:RegisterForChannels(...)
        local n = select("#", ...)
        local index = 1
        for j = 1, n, 2 do
            local name, zone = select(j, ...)
            if name ~= nil then
                self.channelList[index] = name
                self.zoneChannelList[index] = zone
                index = index + 1
            end
        end
    end

    function f:ContainsChannel(channel)
        return listIndexOf(self.channelList, channel) ~= nil
    end

    function f:AddChannel(channel)
        if type(env.AddChatWindowChannel) ~= "function" then return nil end
        local zoneChannel = env.AddChatWindowChannel(self.id, channel)
        if zoneChannel then
            if listIndexOf(self.channelList, channel) == nil then
                local canonical = channel
                local resolved = world:FindChannel(channel)
                if resolved then canonical = resolved.name end
                local idx = #self.channelList + 1
                self.channelList[idx] = canonical
                self.zoneChannelList[idx] = zoneChannel
            end
            return zoneChannel
        end
        return nil
    end

    function f:SetChannelEnabled(channel, enabled)
        if enabled then
            self:AddChannel(channel)
        else
            self:RemoveChannel(channel)
        end
    end

    function f:RemoveChannel(channel)
        local localId = env.GetChannelName(channel)
        local lower = type(channel) == "string" and channel:lower() or nil
        for i = #self.channelList, 1, -1 do
            local v = self.channelList[i]
            if (lower and type(v) == "string" and v:lower() == lower) or v == channel then
                table.remove(self.channelList, i)
                table.remove(self.zoneChannelList, i)
            end
        end
        env.RemoveChatWindowChannel(self.id, channel)
        return localId
    end

    function f:RemoveAllChannels()
        local current = listValues(self.channelList)
        for _, value in ipairs(current) do
            env.RemoveChatWindowChannel(self.id, value)
        end
        self.channelList = {}
        self.zoneChannelList = {}
    end

    function f:ReceiveAllPrivateMessages()
        self.privateMessageList = nil
        self.excludePrivateMessageList = nil
    end

    function f:Clear()
        self.__messages = {}
    end

    function f:AddMessage(text, r, g, b, chatTypeID)
        local entry = {
            frame = self.id,
            text = tostring(text),
            kind = "chat",
            r = r, g = g, b = b, id = chatTypeID,
        }
        self.__messages[#self.__messages + 1] = entry
        st.messages[#st.messages + 1] = entry
    end

    function f:GetFont()
        return unpack(self.__font)
    end

    function f:SetFont(font, size, flags)
        self.__font = { font or self.__font[1], size or self.__font[2], flags or self.__font[3] or "" }
    end

    f.OnEvent = function(self, event, ...)
        if event == "UPDATE_CHAT_WINDOWS" then
            if self.id == 1 then world:RebuildDockFromWindows() end
            world:SyncFrameFromWindows(self)
        end
    end

    -- Live FloatingChatFrameMixin:OnHide: hiding a non-minimized chat frame
    -- persists shown=false. A minimized frame is already hidden when FCF_Close
    -- runs, so its "shown" flag can stay true (the ghost tab the addon guards
    -- against with CloseChatWindow -> FCF_MaximizeFrame -> FCF_Close).
    f:SetScript("OnHide", function(self)
        if not self:IsShown() and not self.minimized then
            world:SetChatWindowShown(self.id, false)
        end
    end)
end

function M:SyncFrameFromWindows(f)
    local st = self.state
    local env = self.env
    local win = st.windows[f.id]
    if not win then return end
    f.name = win.name
    f.__font[1] = FONT_FILE
    f.__font[2] = win.size
    f.isLocked = win.locked == true
    f.isUninteractable = win.uninteractable == true
    f:SetShown(win.shown == true)
    local tab = st.tabs[f.id]
    if tab then tab:SetText(win.name) end
    f.messageTypeList = {}
    for _, group in ipairs(win.messages) do
        if type(env.ChatTypeGroup[group]) == "table" then
            listAddUnique(f.messageTypeList, group)
        end
    end
    f.channelList = {}
    f.zoneChannelList = {}
    for _, name in ipairs(win.channels) do
        local c = self:FindChannel(name)
        local idx = #f.channelList + 1
        f.channelList[idx] = name
        f.zoneChannelList[idx] = c and c.id or 0
    end
    f.isInitialized = 1
end

local function dockSort(windows, maxWindows)
    local entries = {}
    for i = 1, maxWindows do
        local w = windows[i]
        if w and w.docked then
            entries[#entries + 1] = { id = i, order = w.docked }
        end
    end
    table.sort(entries, function(a, b)
        if a.order == b.order then return a.id < b.id end
        return a.order < b.order
    end)
    return entries
end

function M:RebuildDockFromWindows()
    local st = self.state
    local dock = st.dock
    local entries = dockSort(st.windows, st.maxWindows)
    local frames = {}
    for idx, entry in ipairs(entries) do
        local f = st.frames[entry.id]
        frames[idx] = f
        if f then
            f.isDocked = 1
            f.dock = dock
        end
        st.windows[entry.id].docked = idx
    end
    for i = 1, st.maxWindows do
        local f = st.frames[i]
        if f and not st.windows[i].docked then
            f.isDocked = nil
            f.dock = nil
        end
    end
    dock.DOCKED_CHAT_FRAMES = frames
    local selected = dock.selected
    local found = false
    for _, f in ipairs(frames) do
        if f == selected then found = true; break end
    end
    if not found then
        selected = frames[1] or st.frames[1]
        dock.selected = selected
    end
    self.env.SELECTED_DOCK_FRAME = selected
    return frames
end

function M:SyncAllFromWindows(opts)
    opts = opts or {}
    local st = self.state
    if opts.redock ~= false then self:RebuildDockFromWindows() end
    for i = 1, st.maxWindows do
        self:SyncFrameFromWindows(st.frames[i])
    end
    local dock = st.dock
    if not dock.selected then dock.selected = st.frames[1] end
    self.env.SELECTED_DOCK_FRAME = dock.selected
    if self.env.SELECTED_CHAT_FRAME == nil then self.env.SELECTED_CHAT_FRAME = st.frames[1] end
    if opts.initialized then
        for i = 1, st.maxWindows do st.frames[i].isInitialized = 1 end
    end
end

-- Seeds a chat window as if the user had configured it in a previous session.
-- Spec fields: name, messages, channels, shown, locked, docked (number|false),
-- size, r,g,b,a, uninteractable.
function M:SeedWindow(id, spec)
    local st = self.state
    local w = st.windows[id]
    if not w then error("SeedWindow: invalid window index " .. tostring(id)) end
    spec = spec or {}
    if spec.name ~= nil then w.name = spec.name end
    if spec.size ~= nil then w.size = spec.size end
    if spec.r ~= nil then w.r = spec.r end
    if spec.g ~= nil then w.g = spec.g end
    if spec.b ~= nil then w.b = spec.b end
    if spec.a ~= nil then w.a = spec.a end
    if spec.shown ~= nil then w.shown = spec.shown == true end
    if spec.locked ~= nil then w.locked = spec.locked == true end
    if spec.uninteractable ~= nil then w.uninteractable = spec.uninteractable == true end
    if spec.docked ~= nil then
        if spec.docked == false then w.docked = nil else w.docked = spec.docked end
    end
    if spec.messages ~= nil then w.messages = copyList(spec.messages) end
    if spec.channels ~= nil then w.channels = copyList(spec.channels) end
    self:SyncAllFromWindows()
    return w
end

--------------------------------------------------------------------------------
-- Window configuration API (the C-side equivalents)
--------------------------------------------------------------------------------
function M:GetWindowRaw(id) return self.state.windows[id] end

-- Convenience wrapper for code that wants to create widgets through the world.
function M:NewWidget(objectType, name, parent, template)
    return Widget.New(self, objectType or "Frame", name, parent, template)
end

function M:FCF_GetChatWindowInfo(id)
    local w = self.state.windows[id]
    if not w then return "", 18, 0, 0, 0, 0, false, false, nil, false end
    return w.name, w.size, w.r, w.g, w.b, w.a, w.shown == true, w.locked == true, w.docked, w.uninteractable == true
end

function M:GetChatWindowInfo(id)
    local w = self.state.windows[id]
    if not w then return nil end
    return w.name, w.size, w.r, w.g, w.b, w.a, w.shown == true, w.locked == true, w.docked, w.uninteractable == true
end

function M:GetChatWindowMessages(id)
    local w = self.state.windows[id]
    if not w then return end
    return unpack(w.messages)
end

function M:GetChatWindowChannels(id)
    local w = self.state.windows[id]
    if not w then return end
    local out = {}
    for _, name in ipairs(w.channels) do
        local c = self:FindChannel(name)
        out[#out + 1] = name
        out[#out + 1] = c and c.id or 0
    end
    return unpack(out)
end

function M:AddChatWindowMessages(id, group)
    local w = self.state.windows[id]
    if not w then return false end
    if type(self.env.ChatTypeGroup[group]) ~= "table" then return false end
    listAddUnique(w.messages, group)
    return true
end

function M:RemoveChatWindowMessages(id, group)
    local w = self.state.windows[id]
    if not w then return false end
    local lower = type(group) == "string" and group:lower() or nil
    return listRemoveWhere(w.messages, function(v)
        return v == group or (lower ~= nil and type(v) == "string" and v:lower() == lower)
    end)
end

function M:AddChatWindowChannel(id, channel)
    local w = self.state.windows[id]
    if not w then return nil end
    local c = self:FindChannel(channel)
    if not c or c.disabled then
        self.state.channelFailures[#self.state.channelFailures + 1] = {
            window = id,
            channel = tostring(channel),
            reason = (c and c.disabled) and "disabled" or "not_joined",
        }
        return nil
    end
    listAddUnique(w.channels, c.name)
    return c.id
end

function M:RemoveChatWindowChannel(id, channel)
    local w = self.state.windows[id]
    if not w then return false end
    local resolved = self:FindChannel(channel)
    local target = resolved and resolved.name or channel
    local lower = type(target) == "string" and target:lower() or nil
    return listRemoveWhere(w.channels, function(v)
        return v == target or (lower ~= nil and type(v) == "string" and v:lower() == lower)
    end)
end

function M:SetChatWindowName(id, name)
    local w = self.state.windows[id]
    if not w then return false end
    w.name = tostring(name or "")
    return true
end

function M:GetChatWindowName(id)
    local w = self.state.windows[id]
    return w and w.name or nil
end

function M:SetChatWindowShown(id, shown)
    local w = self.state.windows[id]
    if not w then return false end
    w.shown = shown == true
    return true
end

function M:SetChatWindowLocked(id, locked)
    local w = self.state.windows[id]
    if not w then return false end
    w.locked = locked == true
    return true
end

function M:SetChatWindowDocked(id, docked)
    local w = self.state.windows[id]
    if not w then return false end
    if docked == true then
        -- Be forgiving if a caller passes a boolean instead of an index.
        local maxOrder = 0
        for _, other in pairs(self.state.windows) do
            if type(other.docked) == "number" and other.docked > maxOrder then maxOrder = other.docked end
        end
        w.docked = maxOrder + 1
    elseif docked then
        w.docked = docked
    else
        w.docked = nil
    end
    return true
end

function M:SetChatWindowSize(id, size)
    local w = self.state.windows[id]
    if not w then return false end
    w.size = tonumber(size) or w.size
    return true
end

function M:SetChatWindowColor(id, r, g, b)
    local w = self.state.windows[id]
    if not w then return false end
    w.r, w.g, w.b = r or 0, g or 0, b or 0
    return true
end

function M:SetChatWindowAlpha(id, a)
    local w = self.state.windows[id]
    if not w then return false end
    w.a = a or 0.25
    return true
end

function M:SetChatWindowUninteractable(id, v)
    local w = self.state.windows[id]
    if not w then return false end
    w.uninteractable = v == true
    return true
end

--------------------------------------------------------------------------------
-- FCF_* chat window management (mirrors Mainline/FloatingChatFrame.lua)
--------------------------------------------------------------------------------
function M:FCF_GetChatFrameByID(id)
    return self.state.frames[id]
end

function M:FCF_GetCurrentChatFrameID()
    return self.env.CURRENT_CHAT_FRAME_ID
end

function M:FCF_GetCurrentChatFrame()
    local id = self.env.CURRENT_CHAT_FRAME_ID
    if id then return self.state.frames[id] end
    return nil
end

function M:FCF_IsChatWindowIndexReserved(index)
    return index <= self.state.reservedWindows
end

function M:FCF_IsChatWindowIndexActive(index)
    local w = self.state.windows[index]
    local shown = w and w.shown == true
    if shown then return true end
    local f = self.state.frames[index]
    -- Exact live shape: FCFDock_AddChatFrame sets isDocked = 1 (a number), and
    -- the shared function returns that value as-is. A hidden, non-selected
    -- docked tab therefore reports 1, not boolean true.
    return f and f.isDocked
end

function M:FCF_IterateActiveChatWindows(callback)
    for i = 1, self.state.maxWindows do
        if self:FCF_IsChatWindowIndexActive(i) then
            local frame = self:FCF_GetChatFrameByID(i)
            if callback(frame, i) then break end
        end
    end
end

function M:FCF_GetNumActiveChatFrames()
    local count = 0
    self:FCF_IterateActiveChatWindows(function() count = count + 1 end)
    return count
end

function M:FCF_GetNextOpenChatWindowIndex()
    for i = self.state.reservedWindows + 1, self.state.maxWindows do
        if not self:FCF_IsChatWindowIndexActive(i) then return i end
    end
    return nil
end

function M:FCF_CanOpenNewWindow()
    return self:FCF_GetNextOpenChatWindowIndex() ~= nil
end

function M:FCF_SetWindowName(frame, name, doNotSave)
    if not frame then return nil end
    local id = frame.id or frame:GetID()
    local win = self.state.windows[id]
    if not name or name == "" then
        if id == 1 then name = "General"; doNotSave = nil
        elseif id == 2 then name = "Combat Log"; doNotSave = nil
        elseif id == 3 then name = "Voice"; doNotSave = nil
        else name = string.format("Chat %d", id) end
    end
    if win and not doNotSave then
        win.name = name
        frame.name = win.name
    else
        frame.name = name
    end
    local tab = self.state.tabs[id]
    if tab then tab:SetText(frame.name) end
    return frame.name
end

function M:FCF_SetWindowColor(frame, r, g, b, doNotSave)
    if not frame then return end
    local win = self.state.windows[frame.id]
    if win and not doNotSave then win.r, win.g, win.b = r, g, b end
end

function M:FCF_SetWindowAlpha(frame, alpha, doNotSave)
    if not frame then return end
    local win = self.state.windows[frame.id]
    if win and not doNotSave then win.a = alpha end
end

function M:FCF_SetLocked(chatFrame, isLocked)
    if not chatFrame then return end
    chatFrame.isLocked = isLocked == true
    local win = self.state.windows[chatFrame.id]
    if win then win.locked = isLocked == true end
end

function M:FCF_SetUninteractable(chatFrame, isUninteractable)
    if not chatFrame then return end
    chatFrame.isUninteractable = isUninteractable == true
    local win = self.state.windows[chatFrame.id]
    if win then win.uninteractable = isUninteractable == true end
end

function M:FCF_SetChatWindowFontSize(selfArg, chatFrame, fontSize)
    if not chatFrame then chatFrame = self:FCF_GetCurrentChatFrame() end
    if not fontSize and type(selfArg) == "table" then fontSize = selfArg.value end
    if not chatFrame then return end
    if not fontSize then return end
    local font, _, flags = chatFrame:GetFont()
    chatFrame:SetFont(font, fontSize, flags)
    local win = self.state.windows[chatFrame.id]
    if win then win.size = fontSize end
end

function M:FCF_CheckShowChatFrame(frame)
    if frame then frame:SetShown(true) end
end

function M:FCF_SelectDockFrame(frame)
    self.env.SELECTED_DOCK_FRAME = frame
    self.state.dock.selected = frame
    self:FCF_DockUpdate()
end

function M:FCF_DockUpdate()
    self.state.dock.isDirty = false
end

function M:FCFDock_GetChatFrames(dock)
    return dock.DOCKED_CHAT_FRAMES
end

function M:FCFDock_GetSelectedWindow(dock)
    return dock.selected
end

function M:FCFDock_SelectWindow(dock, chatFrame)
    dock.selected = chatFrame
    dock.isDirty = true
end

function M:FCFDock_SetDirty(dock)
    dock.isDirty = true
end

function M:FCFDock_HasDockedChatFrame(dock, chatFrame)
    return listIndexOf(dock.DOCKED_CHAT_FRAMES, chatFrame) ~= nil
end

function M:FCFDock_AddChatFrame(dock, chatFrame, position)
    if not dock.primary then error("Need a primary window before another can be added.") end
    if listIndexOf(dock.DOCKED_CHAT_FRAMES, chatFrame) then return end
    dock.isDirty = true
    chatFrame.isDocked = 1
    chatFrame.dock = dock
    local frames = dock.DOCKED_CHAT_FRAMES
    if position and position <= #frames + 1 then
        if position == 1 and chatFrame ~= dock.primary then
            error("FCFDock_AddChatFrame: only the primary window can be first")
        end
        table.insert(frames, position, chatFrame)
    else
        frames[#frames + 1] = chatFrame
    end
end

function M:FCFDock_RemoveChatFrame(dock, chatFrame)
    if chatFrame == dock.primary and #dock.DOCKED_CHAT_FRAMES ~= 1 then
        error("FCFDock_RemoveChatFrame: cannot remove primary while other frames are docked")
    end
    dock.isDirty = true
    listRemoveWhere(dock.DOCKED_CHAT_FRAMES, function(v) return v == chatFrame end)
    chatFrame.isDocked = nil
    chatFrame.dock = nil
    if dock.selected == chatFrame then
        dock.selected = dock.DOCKED_CHAT_FRAMES[1]
    end
end

function M:FCFDock_UpdateTabs(dock, forceUpdate)
    dock.isDirty = false
end

function M:FCF_SaveDock()
    local dock = self.state.dock
    for index, frame in ipairs(dock.DOCKED_CHAT_FRAMES) do
        local win = self.state.windows[frame.id]
        if win then win.docked = index end
    end
end

function M:FCF_DockFrame(frame, index, selected)
    if not frame or frame.isDocked then return end
    local dock = self.state.dock
    self:FCFDock_AddChatFrame(dock, frame, index)
    self:FCF_SaveDock()
    if selected then
        -- Live FCF_DockFrame only updates dock.selected (via FCFDock_SelectWindow);
        -- SELECTED_DOCK_FRAME is updated by FCF_SelectDockFrame / tab clicks.
        self:FCFDock_SelectWindow(dock, frame)
    end
    self:FCF_SetLocked(frame, true)
    self:FCF_DockUpdate()
end

function M:FCF_UnDockFrame(frame)
    if not frame or frame == self.state.frames[1] or not frame.isDocked then return end
    local dock = self.state.dock
    local win = self.state.windows[frame.id]
    if win then win.docked = nil end
    self:FCFDock_RemoveChatFrame(dock, frame)
    self:FCF_SaveDock()
end

-- Live FCF_RestoreChatsToFrame: merges message groups and channels into target.
-- Only FCF_PopInWindow calls this; FCF_Close never does.
function M:FCF_RestoreChatsToFrame(targetFrame, sourceFrame)
    for _, messageType in ipairs(listValues(sourceFrame.messageTypeList)) do
        targetFrame:AddMessageGroup(messageType)
    end
    for _, channel in ipairs(listValues(sourceFrame.channelList)) do
        targetFrame:AddChannel(channel)
    end
    if sourceFrame.privateMessageList then
        for name in pairs(sourceFrame.privateMessageList) do
            targetFrame:ExcludePrivateMessageTarget(name)
        end
    end
end

function M:FCF_Close(frame, fallback)
    if fallback then frame = fallback end
    if not frame then frame = self:FCF_GetCurrentChatFrame() end
    if not frame or frame == self.state.frames[1] then return end
    local id = frame.id
    local win = self.state.windows[id]
    self:FCF_UnDockFrame(frame)
    -- HideUIPanel(frame) -> frame:Hide() -> OnHide -> SetChatWindowShown(id, false).
    -- If the frame is already hidden (minimized), Hide() is a no-op and the
    -- shown flag can survive; CloseChatWindow maximizes first to avoid that.
    frame:Hide()
    local tab = self.state.tabs[id]
    if tab then tab:Hide() end
    if frame.minFrame and frame.minFrame:IsShown() then frame.minFrame:Hide() end
    frame:RemoveAllMessageGroups()
    frame:RemoveAllChannels()
    frame:ReceiveAllPrivateMessages()
end

function M:FCF_MinimizeFrame(chatFrame, side)
    if not chatFrame or chatFrame == self.state.frames[1] then return end
    local minFrame = chatFrame.minFrame
    if not minFrame then
        minFrame = Widget.New(self, "Button", chatFrame:GetName() .. "Minimized", self.env.UIParent)
        minFrame.maxFrame = chatFrame
        minFrame:SetText(chatFrame.name)
        chatFrame.minFrame = minFrame
    end
    chatFrame.minimized = true
    minFrame:Show()
    chatFrame.editBox:Hide()
    -- frame is still shown here -> OnHide fires, but minimized suppresses shown=false.
    chatFrame:Hide()
    local tab = self.state.tabs[chatFrame.id]
    if tab then tab:Hide() end
end

function M:FCF_MaximizeFrame(chatFrame)
    if not chatFrame then return end
    local minFrame = chatFrame.minFrame
    chatFrame.minimized = false
    if minFrame then
        if type(minFrame.UnlockHighlight) == "function" then minFrame:UnlockHighlight() end
        minFrame:Hide()
    end
    self:FCF_CheckShowChatFrame(chatFrame)
    local tab = self.state.tabs[chatFrame.id]
    if tab then self:FCF_CheckShowChatFrame(tab) end
    if self.env.GetCVar("chatStyle") == "im" then
        self.env.LAST_ACTIVE_CHAT_EDIT_BOX = chatFrame.editBox
    end
end

function M:FCF_PopInWindow(frame, fallback)
    if fallback then frame = fallback end
    if not frame then frame = self:FCF_GetCurrentChatFrame() end
    if not frame or frame == self.state.frames[1] then return end
    self:FCF_RestoreChatsToFrame(self.state.frames[1], frame)
    self:FCF_Close(frame)
end

function M:FCF_OpenNewWindow(name, noDefaultChannels)
    local index = self:FCF_GetNextOpenChatWindowIndex()
    if index == nil then return nil end
    local frame = self.state.frames[index]
    if not frame then return nil end
    local win = self.state.windows[index]
    if not name or name == "" then
        name = string.format("Chat %d", index)
    end
    self:FCF_SetWindowName(frame, name)
    self:FCF_SetWindowColor(frame, 0, 0, 0)
    self:FCF_SetWindowAlpha(frame, 0.25)
    -- SetChatWindowLocked(index, false); docking below re-locks it.
    win.locked = false
    frame.isLocked = false
    frame:Clear()
    frame:RemoveAllMessageGroups()
    frame:RemoveAllChannels()
    frame:ReceiveAllPrivateMessages()
    if not noDefaultChannels then
        -- Exact live default set from Mainline/FloatingChatFrame.lua:760-768.
        frame:AddMessageGroup("SAY")
        frame:AddMessageGroup("YELL")
        frame:AddMessageGroup("GUILD")
        frame:AddMessageGroup("WHISPER")
        frame:AddMessageGroup("BN_WHISPER")
        frame:AddMessageGroup("PARTY")
        frame:AddMessageGroup("PARTY_LEADER")
        frame:AddMessageGroup("CHANNEL")
    end
    frame.editBox:ClearHistory()
    self:FCF_CheckShowChatFrame(frame)
    self:FCF_CheckShowChatFrame(self.state.tabs[index])
    win.shown = true
    self:FCF_DockFrame(frame, #self.state.dock.DOCKED_CHAT_FRAMES + 1, true)
    self.env.LAST_ACTIVE_CHAT_EDIT_BOX = frame.editBox
    return frame, index
end

function M:FCF_NewChatWindow()
    self.env.StaticPopup_Show("NAME_CHAT")
end

function M:FCF_GetNumActiveChatFrames_()
    return self:FCF_GetNumActiveChatFrames()
end

function M:FCF_ResetChatWindows()
    -- Approximate the live "reset to defaults" entry point.
    self:ResetWindows()
    self.env.SELECTED_CHAT_FRAME = self.state.frames[1]
    self.env.SELECTED_DOCK_FRAME = self.state.frames[1]
    self.state.dock.selected = self.state.frames[1]
end

function M:IsBuiltinChatWindow(frame)
    if not frame then return false end
    if frame == self.state.frames[1] or frame == self.state.frames[2] then return true end
    -- ChatFrame3 is the built-in Voice/TTS window only when the client reserves
    -- three windows or explicitly has an active Voice tab. With reserved=2 and
    -- no voice, index 3 is an ordinary user slot (see the lead's option B).
    if frame == self.state.frames[3] then
        return self.state.reservedWindows >= 3 or self.opts.voiceTabActive == true
    end
    return false
end

function M:IsCombatLog(frame)
    return frame == self.state.frames[2]
end

function M:IsVoiceTranscription(frame)
    return frame == self.state.frames[3]
end

--------------------------------------------------------------------------------
-- Channels
--------------------------------------------------------------------------------
function M:GetChannelName(ref)
    local c = self:FindChannel(ref)
    if not c then return 0, nil end
    return c.id, c.name
end

function M:GetChannelList()
    local out = {}
    for _, c in ipairs(self.state.joined) do
        out[#out + 1] = c.id
        out[#out + 1] = c.name
        out[#out + 1] = c.disabled == true
    end
    return unpack(out)
end

-- Mirrors the official channel-slot swap used by Chat Settings > Channels:
-- the channel names (and disabled flags) change slots; the slot ids stay.
function M:SwapChatChannelsByChannelIndex(firstIndex, secondIndex)
    local first, second
    for _, channel in ipairs(self.state.joined) do
        if channel.id == firstIndex then first = channel end
        if channel.id == secondIndex then second = channel end
    end
    if not first or not second or first == second then
        return false
    end
    first.name, second.name = second.name, first.name
    first.shortcut, second.shortcut = second.shortcut, first.shortcut
    first.disabled, second.disabled = second.disabled, first.disabled
    return true
end

-- Mirrors ChangeChatColor + the UPDATE_CHAT_COLOR event handler: the colour
-- entry is updated in place, and REPLY follows WHISPER like the live client.
function M:ChangeChatColor(chatType, r, g, b)
    local key = string.upper(tostring(chatType))
    local info = self.env.ChatTypeInfo[key] or self.env.ChatAdditionalColors[key]
    if not info then
        return false
    end
    info.r, info.g, info.b = r, g, b
    if key == "WHISPER" then
        local reply = self.env.ChatTypeInfo.REPLY
        if reply then
            reply.r, reply.g, reply.b = r, g, b
        end
    end
    local calls = self.state.chatColorCalls
    if not calls then
        calls = {}
        self.state.chatColorCalls = calls
    end
    calls[#calls + 1] = { type = key, r = r, g = g, b = b }
    return true
end

function M:GetNumDisplayChannels()
    return #self.state.joined
end

function M:GetChannelDisplayInfo(index)
    local c = self.state.joined[index]
    if not c then return nil end
    return c.name, nil, nil, c.id, true, false, nil, c.disabled == true
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------
function M:RegisterEventFor(frame, event)
    local st = self.state
    local list = st.eventFrames[event]
    if not list then
        list = {}
        st.eventFrames[event] = list
    end
    if listIndexOf(list, frame) == nil then list[#list + 1] = frame end
    local set = rawget(frame, "__events")
    if not set then
        set = {}
        rawset(frame, "__events", set)
    end
    set[event] = true
end

function M:UnregisterEventFor(frame, event)
    local list = self.state.eventFrames[event]
    if list then
        listRemoveWhere(list, function(v) return v == frame end)
    end
    local set = rawget(frame, "__events")
    if set then set[event] = nil end
end

function M:InvokeScript(widget, scriptName, ...)
    local scripts = rawget(widget, "__scripts")
    local fn = scripts and scripts[scriptName]
    if fn then return fn(widget, ...) end
    local direct = rawget(widget, scriptName)
    if type(direct) == "function" then return direct(widget, ...) end
    return nil
end

function M:FireEvent(event, ...)
    local st = self.state
    st.eventLog[#st.eventLog + 1] = { event = event, n = select("#", ...) }
    if event == "UPDATE_CHAT_WINDOWS" then
        -- ChatFrame1..10 are registered before any addon frame (they exist from
        -- login), so they resync from client state before addon handlers run.
        self:RebuildDockFromWindows()
        for i = 1, st.maxWindows do self:SyncFrameFromWindows(st.frames[i]) end
    end
    local reg = st.eventFrames[event]
    local snapshot = reg and shallowArrayCopy(reg) or {}
    for _, f in ipairs(snapshot) do
        local set = rawget(f, "__events")
        if set and set[event] then
            local scripts = rawget(f, "__scripts")
            local handler = scripts and scripts.OnEvent
            if handler then
                handler(f, event, ...)
            else
                local direct = rawget(f, "OnEvent")
                if type(direct) == "function" then direct(f, event, ...) end
            end
        end
    end
    -- EventRegistry callbacks (custom + game events) run after frame handlers.
    self:DispatchRegistryCallbacks(event, ...)
    local observers = st.eventObservers[event]
    if observers then
        for _, fn in ipairs(shallowArrayCopy(observers)) do fn(event, ...) end
    end
end

function M:OnEvent(event, fn)
    local list = self.state.eventObservers[event]
    if not list then list = {}; self.state.eventObservers[event] = list end
    list[#list + 1] = fn
end

function M:InstallEventRegistry()
    local world = self
    local env = self.env
    local st = self.state
    local registry = {}

    function registry:RegisterCallback(event, callback, owner, priority)
        if type(callback) ~= "function" then return nil end
        local list = st.registryCallbacks[event]
        if not list then list = {}; st.registryCallbacks[event] = list end
        local entry = { event = event, callback = callback, owner = owner, priority = priority or 0 }
        list[#list + 1] = entry
        table.sort(list, function(a, b) return a.priority > b.priority end)
        return entry
    end

    function registry:UnregisterCallback(event, owner)
        local list = st.registryCallbacks[event]
        if not list then return end
        local removed = false
        for i = #list, 1, -1 do
            if list[i].owner == owner then table.remove(list, i); removed = true end
        end
        if removed and #list == 0 then st.registryCallbacks[event] = nil end
    end

    function registry:UnregisterAllCallbacks(owner)
        for event, list in pairs(st.registryCallbacks) do
            for i = #list, 1, -1 do
                if list[i].owner == owner then table.remove(list, i) end
            end
            if #list == 0 then st.registryCallbacks[event] = nil end
        end
    end

    function registry:IsCallbackRegistered(event, owner)
        local list = st.registryCallbacks[event]
        if not list then return false end
        for _, entry in ipairs(list) do
            if entry.owner == owner then return true end
        end
        return false
    end

    function registry:TriggerEvent(event, ...)
        local list = st.registryCallbacks[event]
        if list then
            for _, entry in ipairs(shallowArrayCopy(list)) do
                entry.callback(entry.owner, ...)
            end
        end
        local flist = st.registryFrameCallbacks[event]
        if flist then
            for _, entry in ipairs(shallowArrayCopy(flist)) do
                entry.callback(...)
            end
        end
    end

    function registry:RegisterFrameEventAndCallback(event, callback)
        if type(callback) ~= "function" then return nil end
        local list = st.registryFrameCallbacks[event]
        if not list then list = {}; st.registryFrameCallbacks[event] = list end
        local entry = { event = event, callback = callback }
        list[#list + 1] = entry
        return entry
    end

    function registry:UnregisterFrameEventAndCallback(event, callback)
        local list = st.registryFrameCallbacks[event]
        if not list then return end
        listRemoveWhere(list, function(e) return e.callback == callback end)
    end

    function registry:RegisterForOnUpdate() end
    function registry:UnregisterForOnUpdate() end

    env.EventRegistry = registry
    world.registry = registry

    function self:DispatchRegistryCallbacks(event, ...)
        local list = st.registryCallbacks[event]
        if list then
            for _, entry in ipairs(shallowArrayCopy(list)) do
                entry.callback(entry.owner, ...)
            end
        end
        local flist = st.registryFrameCallbacks[event]
        if flist then
            for _, entry in ipairs(shallowArrayCopy(flist)) do
                entry.callback(...)
            end
        end
    end
end

--------------------------------------------------------------------------------
-- C_Timer / time
--------------------------------------------------------------------------------
function M:AddTimer(delay, fn, opts)
    opts = opts or {}
    if type(fn) ~= "function" then error("C_Timer: callback must be a function") end
    local st = self.state
    st.timerSeq = st.timerSeq + 1
    local control = { cancelled = false }
    local handle = {}
    function handle:Cancel() control.cancelled = true end
    function handle:IsCancelled() return control.cancelled end
    local timer = {
        at = st.now + (tonumber(delay) or 0),
        fn = fn,
        seq = st.timerSeq,
        interval = opts.interval,
        remaining = opts.iterations,
        control = control,
        handle = handle,
        scheduledAt = st.now,
    }
    st.timers[#st.timers + 1] = timer
    return handle
end

function M:AdvanceTime(dt)
    dt = tonumber(dt) or 0
    if dt < 0 then error("AdvanceTime: dt must be >= 0") end
    local st = self.state
    local target = st.now + dt
    local guard = 0
    while true do
        local bestIndex, best
        for i, t in ipairs(st.timers) do
            if not t.control.cancelled and t.at <= target then
                if not best or t.at < best.at or (t.at == best.at and t.seq < best.seq) then
                    bestIndex, best = i, t
                end
            end
        end
        if not best then break end
        table.remove(st.timers, bestIndex)
        if best.at > st.now then st.now = best.at end
        if not best.control.cancelled then
            if best.interval then
                local remaining = best.remaining
                if remaining == nil or remaining > 1 then
                    st.timerSeq = st.timerSeq + 1
                    local nextTimer = {
                        at = best.at + best.interval,
                        fn = best.fn,
                        seq = st.timerSeq,
                        interval = best.interval,
                        remaining = remaining and (remaining - 1) or nil,
                        control = best.control,
                        handle = best.handle,
                        scheduledAt = best.at,
                    }
                    st.timers[#st.timers + 1] = nextTimer
                end
            end
            best.fn(best.handle)
        end
        guard = guard + 1
        if guard > 200000 then error("AdvanceTime: timer loop guard exceeded") end
    end
    st.now = target
end

-- Runs every queued timer in chronological order, including timers scheduled by
-- callbacks, up to maxTimers executions. (Infinite tickers count once per
-- reschedule and hit the cap.)
function M:FlushTimers(maxTimers)
    maxTimers = maxTimers or 500
    local st = self.state
    local count = 0
    while count < maxTimers do
        local earliest
        for _, t in ipairs(st.timers) do
            if not t.control.cancelled and (not earliest or t.at < earliest.at or (t.at == earliest.at and t.seq < earliest.seq)) then
                earliest = t
            end
        end
        if not earliest then break end
        local delta = earliest.at - st.now
        if delta < 0 then delta = 0 end
        if delta > 0 then
            self:AdvanceTime(delta)
        else
            self:AdvanceTime(0)
        end
        count = count + 1
    end
    return count
end

--------------------------------------------------------------------------------
-- Combat
--------------------------------------------------------------------------------
function M:SetCombat(flag)
    local st = self.state
    flag = flag == true
    if st.combat == flag then return false end
    st.combat = flag
    if flag then
        self:FireEvent("PLAYER_REGEN_DISABLED")
    else
        self:FireEvent("PLAYER_REGEN_ENABLED")
    end
    return true
end

--------------------------------------------------------------------------------
-- Simulated keyboard input
--------------------------------------------------------------------------------
-- This is a deliberately small model of the retail key route used by the
-- addon's custom UI, not a claim about every WoW input-frame priority rule:
--   * a focused EditBox gets Escape via OnEscapePressed and consumes it;
--   * otherwise the keyboard-enabled top-level frame's OnKeyDown runs. If it
--     leaves SetPropagateKeyboardInput(false) behind, Escape is consumed;
--   * otherwise built-in UISpecialFrames handling hides the last shown frame
--     in that list (the combat fallback used by the addon).
-- EnableKeyboard / SetPropagateKeyboardInput raise inside combat, matching the
-- protected-call guard in the addon.
function M:PressKey(key)
    key = key or "ESCAPE"
    local st = self.state
    -- Monotonic input clock: a new physical key press always has a later
    -- GetTime() than the previous one. Timers are not fired by this nudge.
    st.now = st.now + 0.001

    if key == "ESCAPE" and st.focusedEditBox then
        local edit = st.focusedEditBox
        local handler = edit:GetScript("OnEscapePressed")
        if handler then handler(edit) end
        return true
    end

    local owner
    for frame, enabled in pairs(st.keyboardFrames or {}) do
        if enabled and frame:IsShown() then
            owner = frame
            break
        end
    end
    if owner then
        local handler = owner:GetScript("OnKeyDown")
        if handler then handler(owner, key) end
        if rawget(owner, "__propagateKeyboardInput") == false then
            return true
        end
    end
    if key ~= "ESCAPE" then return false end

    -- Built-in Escape path: UISpecialFrames are hidden from the top down.
    local specials = self.env.UISpecialFrames or {}
    for i = #specials, 1, -1 do
        local candidate = self.env[specials[i]] or st.namedWidgets[specials[i]]
        if candidate and candidate:IsShown() then
            candidate:Hide()
            return true
        end
    end
    return false
end

function M:PressEscape()
    return self:PressKey("ESCAPE")
end

--------------------------------------------------------------------------------
-- StaticPopup emulation
--------------------------------------------------------------------------------
function M:ShowPopup(which, textArg, textArg2, data, ...)
    local env = self.env
    local st = self.state
    local dialog = env.StaticPopupDialogs[which]
    if type(dialog) ~= "table" then
        error("StaticPopup_Show: unknown dialog '" .. tostring(which) .. "'")
    end
    st.popupSeq = st.popupSeq + 1
    local popup = {
        which = which,
        dialog = dialog,
        data = data,
        textArg = textArg,
        textArg2 = textArg2,
        extra = { ... },
        shown = true,
        seq = st.popupSeq,
        text = dialog.text,
        button1 = dialog.button1,
        button2 = dialog.button2,
        button3 = dialog.button3,
    }
    function popup:GetName() return self.which end
    function popup:GetText() return self.text end
    st.popups[#st.popups + 1] = popup
    return popup
end

function M:GetActivePopup(which)
    local st = self.state
    for i = #st.popups, 1, -1 do
        local p = st.popups[i]
        if p.shown and (which == nil or p.which == which) then return p end
    end
    return nil
end

function M:GetPopupHistory(which)
    local out = {}
    for _, p in ipairs(self.state.popups) do
        if which == nil or p.which == which then out[#out + 1] = p end
    end
    return out
end

function M:AcceptPopup(which, ...)
    local p = self:GetActivePopup(which)
    if not p then return false end
    p.shown = false
    if type(p.dialog.OnAccept) == "function" then
        p.dialog.OnAccept(p, p.data, ...)
    end
    return true
end

function M:CancelPopup(which, ...)
    local p = self:GetActivePopup(which)
    if not p then return false end
    p.shown = false
    if type(p.dialog.OnCancel) == "function" then
        p.dialog.OnCancel(p, p.data, ...)
    end
    return true
end

--------------------------------------------------------------------------------
-- Snapshot
--------------------------------------------------------------------------------
function M:Snapshot()
    local st = self.state
    local env = self.env
    local snap = {
        reserved = st.reservedWindows,
        maxWindows = st.maxWindows,
        nextOpenIndex = self:FCF_GetNextOpenChatWindowIndex(),
        active = {},
        frames = {},
        windows = {},
        dock = {},
        selectedDock = st.dock.selected and st.dock.selected.id or nil,
        selectedDockGlobal = env.SELECTED_DOCK_FRAME and env.SELECTED_DOCK_FRAME.id or nil,
        selectedChat = env.SELECTED_CHAT_FRAME and env.SELECTED_CHAT_FRAME.id or nil,
        currentChatFrameId = env.CURRENT_CHAT_FRAME_ID,
        combat = st.combat,
        joinedChannels = {},
    }
    for i = 1, st.maxWindows do
        local f = st.frames[i]
        local w = st.windows[i]
        if self:FCF_IsChatWindowIndexActive(i) then snap.active[#snap.active + 1] = i end
        local dockPos
        for idx, df in ipairs(st.dock.DOCKED_CHAT_FRAMES) do
            if df == f then dockPos = idx; break end
        end
        snap.frames[i] = {
            id = i,
            name = f.name,
            tab = st.tabs[i] and st.tabs[i]:GetText() or nil,
            shown = f:IsShown(),
            docked = f.isDocked ~= nil,
            dockPosition = dockPos,
            isInitialized = f.isInitialized == 1,
            locked = f.isLocked == true,
            messages = listValues(f.messageTypeList),
            channels = listValues(f.channelList),
            zoneChannels = copyList(f.zoneChannelList),
            font = f.__font[2],
        }
        snap.windows[i] = {
            name = w.name,
            shown = w.shown == true,
            locked = w.locked == true,
            docked = w.docked ~= nil,
            dockIndex = w.docked,
            messages = copyList(w.messages),
            channels = copyList(w.channels),
            font = w.size,
        }
    end
    for _, f in ipairs(st.dock.DOCKED_CHAT_FRAMES) do snap.dock[#snap.dock + 1] = f.id end
    for _, c in ipairs(st.joined) do
        snap.joinedChannels[#snap.joinedChannels + 1] = c.name
    end
    return snap
end

function M:GetChatMessages(kind)
    local out = {}
    for _, m in ipairs(self.state.messages) do
        if kind == nil or m.kind == kind then
            out[#out + 1] = { frame = m.frame, text = m.text, kind = m.kind }
        end
    end
    return out
end

function M:GetAllMessageText()
    local parts = {}
    for _, m in ipairs(self.state.messages) do parts[#parts + 1] = m.text end
    return table.concat(parts, "\n")
end

function M:ResetMessages()
    self.state.messages = {}
    self.state.printLog = {}
    for i = 1, self.state.maxWindows do
        self.state.frames[i].__messages = {}
    end
end

function M:SetReservedWindows(n, opts)
    opts = opts or {}
    self.state.reservedWindows = n
    self.env.Constants.ChatFrameConstants.MaxChatWindows = self.state.maxWindows
    if opts.activateVoice and n >= 3 and self.state.windows[3] then
        local maxOrder = 0
        for _, w in pairs(self.state.windows) do
            if type(w.docked) == "number" and w.docked > maxOrder then maxOrder = w.docked end
        end
        self:SeedWindow(3, { name = "Voice", shown = true, locked = true, docked = maxOrder + 1, messages = {}, channels = {} })
    end
    return n
end

--------------------------------------------------------------------------------
-- API installation on the per-world environment
--------------------------------------------------------------------------------
function M:InstallAPI()
    local world = self
    local env = self.env
    local st = self.state

    -- Chat window configuration
    env.GetChatWindowInfo = function(id) return world:GetChatWindowInfo(id) end
    env.GetChatWindowMessages = function(id) return world:GetChatWindowMessages(id) end
    env.GetChatWindowChannels = function(id) return world:GetChatWindowChannels(id) end
    env.AddChatWindowMessages = function(id, group) return world:AddChatWindowMessages(id, group) end
    env.RemoveChatWindowMessages = function(id, group) return world:RemoveChatWindowMessages(id, group) end
    env.AddChatWindowChannel = function(id, channel) return world:AddChatWindowChannel(id, channel) end
    env.RemoveChatWindowChannel = function(id, channel) return world:RemoveChatWindowChannel(id, channel) end
    env.SetChatWindowName = function(id, name) return world:SetChatWindowName(id, name) end
    env.GetChatWindowName = function(id) return world:GetChatWindowName(id) end
    env.SetChatWindowShown = function(id, shown) return world:SetChatWindowShown(id, shown) end
    env.SetChatWindowLocked = function(id, locked) return world:SetChatWindowLocked(id, locked) end
    env.SetChatWindowDocked = function(id, docked) return world:SetChatWindowDocked(id, docked) end
    env.SetChatWindowSize = function(id, size) return world:SetChatWindowSize(id, size) end
    env.SetChatWindowColor = function(id, r, g, b) return world:SetChatWindowColor(id, r, g, b) end
    env.SetChatWindowAlpha = function(id, a) return world:SetChatWindowAlpha(id, a) end
    env.SetChatWindowUninteractable = function(id, v) return world:SetChatWindowUninteractable(id, v) end

    -- FCF window management
    env.FCF_GetChatFrameByID = function(id) return world:FCF_GetChatFrameByID(id) end
    env.FCF_GetCurrentChatFrameID = function() return world:FCF_GetCurrentChatFrameID() end
    env.FCF_GetCurrentChatFrame = function() return world:FCF_GetCurrentChatFrame() end
    env.FCF_IsChatWindowIndexReserved = function(index) return world:FCF_IsChatWindowIndexReserved(index) end
    env.FCF_IsChatWindowIndexActive = function(index) return world:FCF_IsChatWindowIndexActive(index) end
    env.FCF_IterateActiveChatWindows = function(cb) return world:FCF_IterateActiveChatWindows(cb) end
    env.FCF_GetNumActiveChatFrames = function() return world:FCF_GetNumActiveChatFrames() end
    env.FCF_GetNextOpenChatWindowIndex = function() return world:FCF_GetNextOpenChatWindowIndex() end
    env.FCF_CanOpenNewWindow = function() return world:FCF_CanOpenNewWindow() end
    env.FCF_GetChatWindowInfo = function(id) return world:FCF_GetChatWindowInfo(id) end
    env.FCF_SetWindowName = function(frame, name, doNotSave) return world:FCF_SetWindowName(frame, name, doNotSave) end
    env.FCF_SetWindowColor = function(frame, r, g, b, doNotSave) return world:FCF_SetWindowColor(frame, r, g, b, doNotSave) end
    env.FCF_SetWindowAlpha = function(frame, alpha, doNotSave) return world:FCF_SetWindowAlpha(frame, alpha, doNotSave) end
    env.FCF_SetLocked = function(frame, locked) return world:FCF_SetLocked(frame, locked) end
    env.FCF_SetUninteractable = function(frame, v) return world:FCF_SetUninteractable(frame, v) end
    env.FCF_SetChatWindowFontSize = function(selfArg, frame, size) return world:FCF_SetChatWindowFontSize(selfArg, frame, size) end
    env.FCF_CheckShowChatFrame = function(frame) return world:FCF_CheckShowChatFrame(frame) end
    env.FCF_SelectDockFrame = function(frame) return world:FCF_SelectDockFrame(frame) end
    env.FCF_DockUpdate = function() return world:FCF_DockUpdate() end
    env.FCF_DockFrame = function(frame, index, selected) return world:FCF_DockFrame(frame, index, selected) end
    env.FCF_UnDockFrame = function(frame) return world:FCF_UnDockFrame(frame) end
    env.FCF_SaveDock = function() return world:FCF_SaveDock() end
    env.FCF_RestoreChatsToFrame = function(target, source) return world:FCF_RestoreChatsToFrame(target, source) end
    env.FCF_Close = function(frame, fallback) return world:FCF_Close(frame, fallback) end
    env.FCF_PopInWindow = function(frame, fallback) return world:FCF_PopInWindow(frame, fallback) end
    env.FCF_MinimizeFrame = function(frame, side) return world:FCF_MinimizeFrame(frame, side) end
    env.FCF_MaximizeFrame = function(frame) return world:FCF_MaximizeFrame(frame) end
    env.FCF_FlagMinimizedPositionReset = function() end
    env.FCF_OpenNewWindow = function(name, noDefaultChannels) return world:FCF_OpenNewWindow(name, noDefaultChannels) end
    env.FCF_NewChatWindow = function() return world:FCF_NewChatWindow() end
    env.FCF_ResetChatWindows = function() return world:FCF_ResetChatWindows() end
    env.FCF_ResetAllWindows = function() env.StaticPopup_Show("RESET_CHAT") end
    env.FCF_RedockAllWindows = function() env.StaticPopup_Show("CONFIRM_REDOCK_CHAT") end
    env.FCF_GetNumActiveChatFrames = function() return world:FCF_GetNumActiveChatFrames() end
    env.FCF_IterateActiveChatWindows = function(cb) return world:FCF_IterateActiveChatWindows(cb) end
    env.FCF_Tab_SetupMenu = function() end
    env.FCFTab_GetChatTabByID = function(id) return world.state.tabs[id] end
    env.IsBuiltinChatWindow = function(frame) return world:IsBuiltinChatWindow(frame) end
    env.IsCombatLog = function(frame) return world:IsCombatLog(frame) end
    env.IsVoiceTranscription = function(frame) return world:IsVoiceTranscription(frame) end
    env.FCFDock_GetChatFrames = function(dock) return world:FCFDock_GetChatFrames(dock) end
    env.FCFDock_GetSelectedWindow = function(dock) return world:FCFDock_GetSelectedWindow(dock) end
    env.FCFDock_SelectWindow = function(dock, frame) return world:FCFDock_SelectWindow(dock, frame) end
    env.FCFDock_SetDirty = function(dock) return world:FCFDock_SetDirty(dock) end
    env.FCFDock_HasDockedChatFrame = function(dock, frame) return world:FCFDock_HasDockedChatFrame(dock, frame) end
    env.FCFDock_AddChatFrame = function(dock, frame, pos) return world:FCFDock_AddChatFrame(dock, frame, pos) end
    env.FCFDock_RemoveChatFrame = function(dock, frame) return world:FCFDock_RemoveChatFrame(dock, frame) end
    env.FCFDock_UpdateTabs = function(dock, force) return world:FCFDock_UpdateTabs(dock, force) end

    -- ChatFrameUtil subset used by the chat code and the addon
    env.ChatFrameUtil = {
        SetLastActiveWindow = function(editBox) env.LAST_ACTIVE_CHAT_EDIT_BOX = editBox end,
        GetLastActiveWindow = function() return env.LAST_ACTIVE_CHAT_EDIT_BOX end,
        GetActiveWindow = function() return env.LAST_ACTIVE_CHAT_EDIT_BOX end,
        GetChatFrame = function(index) return world.state.frames[index] end,
        ResolveChannelName = function(name) return name end,
        GetChannelShortcutName = function(x) return x end,
        AddSystemMessage = function(text)
            env.DEFAULT_CHAT_FRAME:AddMessage(text)
        end,
        UpdateChatFrames = function() end,
        IsChatFrameControlledByEditMode = function() return false end,
        RefreshMaskedChatFrame = function() end,
    }
    env.LAST_ACTIVE_CHAT_EDIT_BOX = st.frames[1].editBox

    -- Channel API
    env.GetChannelName = function(ref) return world:GetChannelName(ref) end
    env.GetChannelList = function() return world:GetChannelList() end
    env.GetNumDisplayChannels = function() return world:GetNumDisplayChannels() end
    env.GetChannelDisplayInfo = function(i) return world:GetChannelDisplayInfo(i) end
    env.GetChannelShortcut = function(ref) return world:GetChannelShortcut(ref) end
    env.ChangeChatColor = function(chatType, r, g, b) return world:ChangeChatColor(chatType, r, g, b) end

    -- Minimal ColorPickerFrame used by the add-on's channel color swatches.
    env.ColorPickerFrame = {
        shown = false,
        info = nil,
        _r = 1, _g = 1, _b = 1,
        SetupColorPickerAndShow = function(self, info)
            self.info = info
            self.shown = true
            if type(info) == "table" then
                self._r = info.r or self._r
                self._g = info.g or self._g
                self._b = info.b or self._b
            end
            return true
        end,
        GetColorRGB = function(self) return self._r, self._g, self._b end,
        SetColorRGB = function(self, r, g, b) self._r, self._g, self._b = r, g, b end,
        GetPreviousValues = function(self)
            local info = type(self.info) == "table" and self.info or {}
            return info.r or 1, info.g or 1, info.b or 1
        end,
    }

    -- C_ChatInfo
    env.C_ChatInfo = {
        GetNumReservedChatWindows = function() return world.state.reservedWindows end,
        GetChannelList = function() return world:GetChannelList() end,
        GetChannelShortcut = function(ref) return world:GetChannelShortcut(ref) end,
        GetChannelShortcutForChannelID = function(id) return world:GetChannelShortcut(id) end,
        SwapChatChannelsByChannelIndex = function(first, second)
            return world:SwapChatChannelsByChannelIndex(first, second)
        end,
        GetGeneralChannelID = function()
            local c = world:FindChannel("General")
            return c and c.id or 0
        end,
        GetGeneralChannelLocalID = function()
            local c = world:FindChannel("General")
            return c and c.id or 0
        end,
        IsChannelRegional = function() return false end,
        IsChannelRegionalForChannelID = function() return false end,
        IsRegionalServiceAvailable = function() return true end,
        GetChannelRuleset = function() return 0 end,
        GetChannelRulesetForChannelID = function() return 0 end,
        GetChannelInfoFromIdentifier = function() return nil end,
        GetClubStreamIDs = function() return {} end,
    }

    -- C_AddOns
    env.C_AddOns = {
        IsAddOnLoaded = function(name)
            return name == "ChatTabPresets" or name == "Blizzard_ChatFrameBase" or name == "Blizzard_CombatLog"
        end,
        GetAddOnMetadata = function(name, field) return world:GetAddOnMetadata(name, field) end,
        LoadAddOn = function() return true end,
        GetAddOnInfo = function(name) return name, name, "LOADED", true, nil, nil end,
    }
    env.GetAddOnMetadata = function(name, field) return world:GetAddOnMetadata(name, field) end

    -- Combat / player / misc
    env.InCombatLockdown = function() return world.state.combat == true end
    env.UnitAffectingCombat = function(unit) return (unit == nil or unit == "player") and world.state.combat == true or false end
    env.GetTime = function() return world.state.now end
    env.GetTimePreciseSec = function() return world.state.now end
    env.GetLocale = function() return world.opts.locale or "enUS" end
    env.GetBuildInfo = function() return "12.1.7", 120107, "Dec 18 2026", 120107 end
    env.GetCurrentRegion = function() return 1 end
    env.GetRealmName = function() return world.state.player.realm end
    env.GetNormalizedRealmName = function() return (world.state.player.realm:gsub("[%s%-']", "")) end
    env.UnitName = function(unit)
        if unit == nil or unit == "player" then return world.state.player.name end
        return nil
    end
    env.UnitFullName = function(unit)
        if unit == nil or unit == "player" then return world.state.player.name, world.state.player.realm end
        return nil, nil
    end
    env.UnitGUID = function(unit)
        if unit == nil or unit == "player" then return world.state.player.guid end
        return nil
    end
    env.UnitClass = function(unit)
        return world.state.player.classLocalized, world.state.player.class, 8
    end
    env.UnitLevel = function(unit) return world.state.player.level end
    env.UnitExists = function(unit) return unit == nil or unit == "player" or unit == "target" end
    env.UnitIsPlayer = function() return true end
    env.UnitIsUnit = function(a, b) return (a == "player" and b == "player") end
    env.UnitFactionGroup = function() return world.state.player.faction, world.state.player.faction end
    env.IsInRaid = function() return false end
    env.IsInGroup = function() return false end
    env.GetNumGroupMembers = function() return 0 end
    env.GetCVar = function(key) return world.state.cvars[key] or "" end
    env.GetCVarBool = function(key)
        local value = world.state.cvars[key]
        return value == "1" or value == "true"
    end
    env.SetCVar = function(key, value) world.state.cvars[key] = tostring(value) end

    -- CreateFrame and friends
    env.CreateFrame = function(objectType, name, parent, template)
        return Widget.New(world, objectType or "Frame", name, parent, template)
    end
    env.CreateFontString = function(parent, layer, template)
        return parent:CreateFontString(nil, layer, template)
    end
    env.CreateTexture = function(parent, layer, template)
        return parent:CreateTexture(nil, layer, template)
    end
    env.GetScreenWidth = function() return 1920 end
    env.GetScreenHeight = function() return 1080 end
    env.GetPhysicalScreenSize = function() return 1920, 1080 end
    env.GetMouseFocus = function() return nil end
    env.GetCursorPosition = function() return 0, 0 end
    env.PlaySound = function() end
    env.PlaySoundFile = function() end
    env.PlaySoundByID = function() end

    -- print: WoW prints into the chat frame; capture for assertions.
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
        local text = table.concat(parts, " ")
        st.printLog[#st.printLog + 1] = text
        local entry = { frame = 1, text = text, kind = "print" }
        st.messages[#st.messages + 1] = entry
        st.frames[1].__messages[#st.frames[1].__messages + 1] = entry
    end

    -- C_Timer (queued: tests decide when time advances)
    env.C_Timer = {
        After = function(delay, fn)
            world:AddTimer(delay, fn, {})
            return nil
        end,
        NewTimer = function(delay, fn)
            return world:AddTimer(delay, fn, {})
        end,
        NewTicker = function(interval, fn, iterations)
            return world:AddTimer(interval, fn, { interval = interval, iterations = iterations })
        end,
    }

    -- Global event trigger (C-side TriggerEvent in live)
    env.TriggerEvent = function(event, ...)
        world:FireEvent(event, ...)
        return true
    end

    -- StaticPopup
    env.StaticPopup_Show = function(which, textArg, textArg2, data, ...)
        return world:ShowPopup(which, textArg, textArg2, data, ...)
    end
    env.StaticPopup_Hide = function(which)
        local p = world:GetActivePopup(which)
        if p then
            p.shown = false
            if type(p.dialog.OnHide) == "function" then p.dialog.OnHide(p) end
        end
    end
    env.StaticPopup_Visible = function(which)
        return world:GetActivePopup(which)
    end
    env.StaticPopupDialogs["NAME_CHAT"] = { text = "Name", button1 = "OK", button2 = "Cancel", timeout = 0 }
    env.StaticPopupDialogs["RESET_CHAT"] = { text = "Reset", button1 = "OK", button2 = "Cancel", timeout = 0 }
    env.StaticPopupDialogs["CONFIRM_REDOCK_CHAT"] = { text = "Redock", button1 = "OK", button2 = "Cancel", timeout = 0 }

    -- Slash command storage exists (addon registers its own entries).
    env.SlashCmdList = env.SlashCmdList or {}
end

function M:GetChannelShortcut(ref)
    local c = self:FindChannel(ref)
    if not c then return nil end
    return c.shortcut
end

function M:GetAddOnMetadata(addonName, field)
    if addonName ~= "ChatTabPresets" then return nil end
    if field == "Version" then return "1.0.0" end
    if field == "Title" then return "ChatTabPresets" end
    if field == "Interface" then return "120107" end
    return self.opts.metadata and self.opts.metadata[field] or nil
end

return M
