-- ChatTabPresets - core utilities, database, capture and config validation
-- Kept free of frame creation so the logic can be exercised headlessly.

local addonName, ns = ...

_G.ChatTabPresets = ns

ns.ADDON_NAME = addonName or "ChatTabPresets"
ns.VERSION = "1.4.0"
ns.SCHEMA_VERSION = 1
ns.MAX_TAB_NAME_BYTES = 32
-- 12.1.7 mainline reserves General, Combat Log and the Voice/TTS window (3),
-- even though only the first two are usually visible. The runtime C API is
-- authoritative; these are fallbacks when it is unavailable.
ns.DEFAULT_RESERVED_WINDOWS = 3
ns.DEFAULT_MAX_CHAT_WINDOWS = 10
ns.STARTUP_DELAY = 2.0
ns.STARTUP_RETRY_DELAY = 0.5
ns.STARTUP_MAX_ATTEMPTS = 18
ns.STARTUP_TIMEOUT = 9
ns.STARTUP_SETTLE_DELAY = 2.0

-- Readiness signals maintained by Main.lua from ADDON_LOADED onwards.
-- They are intentionally false until the matching events arrive; direct API
-- users/tests that never call OnEnteringWorld skip the mutation gate.
ns.settingsLoaded = false
ns.settingsLoadedAt = nil
ns.chatWindowsUpdated = false
ns.startupSettled = false
ns.startupTimedOut = false
ns.enterWorldAt = nil

local L = ns.L

-- ---------------------------------------------------------------------------
-- Small Lua helpers (Lua 5.1 compatible)
-- ---------------------------------------------------------------------------

local function pack(...)
    return { n = select("#", ...), ... }
end

local function now()
    if type(time) == "function" then
        return time()
    end
    if type(os) == "table" and type(os.time) == "function" then
        return os.time()
    end
    return 0
end
ns.Now = now

-- Monotonic clock for timers/readiness. GetTime() is the game's timer clock
-- (and advances with C_Timer in tests); time() remains for saved timestamps.
function ns.MonoNow()
    if type(GetTime) == "function" then
        local ok, value = pcall(GetTime)
        if ok and type(value) == "number" then
            return value
        end
    end
    return now()
end

function ns.DeepCopy(value)
    if type(value) ~= "table" then
        return value
    end
    local copy = {}
    for k, v in pairs(value) do
        copy[k] = ns.DeepCopy(v)
    end
    return copy
end

function ns.Trim(text)
    if type(text) ~= "string" then
        return ""
    end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

function ns.Lower(text)
    if type(text) ~= "string" then
        return ""
    end
    if type(strlower) == "function" then
        return strlower(text)
    end
    return text:lower()
end

local function stripColorCodes(text)
    text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
    text = text:gsub("|r", "")
    text = text:gsub("|T.-|t", "")
    return text
end

function ns.SanitizeTabName(raw)
    if type(raw) ~= "string" then
        return ""
    end
    local text = stripColorCodes(raw)
    text = text:gsub("[%z\1-\31\127]", " ")
    -- A literal pipe would be interpreted as an escape sequence in the tab
    -- label and is rejected by validation; strip it when importing live names.
    text = text:gsub("|", "")
    return ns.Trim(text)
end

-- Truncates a UTF-8 string without cutting a multi-byte sequence in half.
function ns.TruncateUTF8(text, maxBytes)
    if type(text) ~= "string" or #text <= maxBytes then
        return text or ""
    end
    local result = {}
    local used = 0
    for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if used + #char > maxBytes then
            break
        end
        result[#result + 1] = char
        used = used + #char
    end
    return table.concat(result)
end

function ns.ArrayContains(list, value)
    if type(list) ~= "table" then
        return false
    end
    for _, item in ipairs(list) do
        if item == value then
            return true
        end
    end
    return false
end

function ns.ArrayIndex(list, value)
    if type(list) ~= "table" then
        return nil
    end
    for i, item in ipairs(list) do
        if item == value then
            return i
        end
    end
    return nil
end

function ns.ToggleArray(list, value, wanted)
    if type(list) ~= "table" then
        return false
    end
    local index = ns.ArrayIndex(list, value)
    if wanted == nil then
        wanted = index == nil
    end
    if wanted and index == nil then
        list[#list + 1] = value
    elseif not wanted and index ~= nil then
        table.remove(list, index)
    end
    return wanted
end

-- ---------------------------------------------------------------------------
-- Chat tab policy
-- ---------------------------------------------------------------------------

-- Explicitly protected "record" style tabs. The built-in Combat Log and other
-- reserved chat windows are protected by index and are never touched at all.
local SUBSTRING_KEYWORDS = {
    "记录", "記錄", "历史", "歷史", "履历", "履歷", "日志", "日誌",
    "history", "record", "journal", "historial", "historique", "historico",
    "histórico", "protokoll", "verlauf", "истори", "журнал", "기록",
    "履歴", "ログ",
}
local LOG_KEYWORD = "log"

-- Returns true plus the keyword that matched, or false.
function ns.IsProtectedTabName(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    local lower = ns.Lower(name)
    for _, keyword in ipairs(SUBSTRING_KEYWORDS) do
        local needle = ns.Lower(keyword)
        if lower:find(needle, 1, true) then
            return true, keyword
        end
    end
    -- "log" must be a word of its own ("Combat Log", "Chat-Log"), not a
    -- substring such as "Catalogue".
    if lower:match("%f[%a]" .. LOG_KEYWORD .. "%f[%A]") then
        return true, LOG_KEYWORD
    end
    return false
end

function ns.GetWindowID(frameOrID)
    if type(frameOrID) == "number" then
        return frameOrID
    end
    if type(frameOrID) == "table" then
        local ok, id = pcall(function()
            return frameOrID:GetID()
        end)
        if ok and type(id) == "number" then
            return id
        end
    end
    return nil
end

-- True for built-in reserved windows (including the Voice/TTS window) and
-- temporary whisper windows. Such frames are never deleted or extracted.
function ns.IsBuiltinWindow(frame)
    if type(frame) ~= "table" then
        return false
    end
    if frame.isTemporary then
        return true
    end
    if type(IsBuiltinChatWindow) == "function" then
        local ok, builtin = pcall(IsBuiltinChatWindow, frame)
        if ok and builtin then
            return true
        end
    end
    return false
end

function ns.GetChatFrameByID(id)
    local frame = _G["ChatFrame" .. tostring(id)]
    if not frame and type(FCF_GetChatFrameByID) == "function" then
        local ok, value = pcall(FCF_GetChatFrameByID, id)
        if ok then
            frame = value
        end
    end
    return frame
end

function ns.GetChatTabByID(id)
    local tab = _G["ChatFrame" .. tostring(id) .. "Tab"]
    if not tab and type(FCFTab_GetChatTabByID) == "function" then
        local ok, value = pcall(FCFTab_GetChatTabByID, id)
        if ok then
            tab = value
        end
    end
    return tab
end

function ns.GetMaxChatWindows()
    local constants = _G.Constants
    if type(constants) == "table" and type(constants.ChatFrameConstants) == "table" then
        local value = constants.ChatFrameConstants.MaxChatWindows
        if type(value) == "number" and value > 0 then
            return value
        end
    end
    return ns.DEFAULT_MAX_CHAT_WINDOWS
end

function ns.GetReservedChatWindows()
    local reserved = 0
    if type(C_ChatInfo) == "table" and type(C_ChatInfo.GetNumReservedChatWindows) == "function" then
        local ok, value = pcall(C_ChatInfo.GetNumReservedChatWindows)
        if ok and type(value) == "number" and value >= 0 then
            reserved = value
        end
    end
    if reserved < 1 then
        reserved = ns.DEFAULT_RESERVED_WINDOWS
    end
    local maxWindows = ns.GetMaxChatWindows()
    if reserved > maxWindows then
        reserved = maxWindows
    end
    return reserved
end

function ns.GetMaxNewTabs()
    return math.max(0, ns.GetMaxChatWindows() - ns.GetReservedChatWindows())
end

-- Built-in windows above the reserved range (e.g. the Voice/TTS window on a
-- client that reports only two reserved slots while it is active) cannot be
-- deleted and occupy reusable slots; count them for capacity preflight.
function ns.CountBuiltinExtraSlots()
    local reserved = ns.GetReservedChatWindows()
    local maxWindows = ns.GetMaxChatWindows()
    local count = 0
    for id = reserved + 1, maxWindows do
        if ns.IsWindowActive(id) and ns.IsBuiltinWindow(ns.GetChatFrameByID(id)) then
            count = count + 1
        end
    end
    return count
end

function ns.InCombatLockdown()
    if type(InCombatLockdown) == "function" then
        local ok, value = pcall(InCombatLockdown)
        return ok and value == true
    end
    return false
end

function ns.IsChatReady()
    local general = _G.ChatFrame1
    local generalTab = _G.ChatFrame1Tab
    if not general or not generalTab then
        return false
    end
    if type(FCF_GetChatWindowInfo) == "function" then
        local ok, name = pcall(FCF_GetChatWindowInfo, 1)
        if not ok or type(name) ~= "string" or name == "" then
            return false
        end
    end
    return true
end

-- Stricter gate for reading or mutating chat windows. SETTINGS_LOADED and a
-- following UPDATE_CHAT_WINDOWS are the reliable signals; a bounded timeout
-- covers clients where an event is missed. Empty GetChatWindowMessages(1) is
-- deliberately NOT treated as "not ready": an empty General tab is legal.
function ns.IsChatReadyForMutation()
    if not ns.IsChatReady() then
        return false
    end
    if ns.enterWorldAt == nil then
        -- API used outside the login flow (e.g. headless tests).
        return true
    end
    return (ns.settingsLoaded and ns.chatWindowsUpdated)
        or ns.startupSettled == true
        or ns.startupTimedOut == true
end

function ns.GetGeneralName()
    if type(FCF_GetChatWindowInfo) == "function" then
        local ok, name = pcall(FCF_GetChatWindowInfo, 1)
        if ok and type(name) == "string" and name ~= "" then
            return ns.SanitizeTabName(name)
        end
    end
    local tab = _G.ChatFrame1Tab
    if tab and type(tab.GetText) == "function" then
        local ok, text = pcall(tab.GetText, tab)
        if ok and type(text) == "string" then
            return ns.SanitizeTabName(text)
        end
    end
    return ns.isChinese and "综合" or "General"
end

function ns.GetChatWindowName(id)
    local tab = ns.GetChatTabByID(id)
    if tab and type(tab.GetText) == "function" then
        local ok, text = pcall(tab.GetText, tab)
        if ok and type(text) == "string" and text ~= "" then
            return text
        end
    end
    if type(FCF_GetChatWindowInfo) == "function" then
        local ok, name = pcall(FCF_GetChatWindowInfo, id)
        if ok and type(name) == "string" then
            return name
        end
    end
    if type(GetChatWindowInfo) == "function" then
        local ok, name = pcall(GetChatWindowInfo, id)
        if ok and type(name) == "string" then
            return name
        end
    end
    return ""
end

-- FCF helpers mix booleans with legacy numeric flags (isDocked is set to 1).
-- Accept any non-zero number as true, but never treat numeric 0 as true.
local function isActiveFlag(value)
    if value == true then
        return true
    end
    if type(value) == "number" then
        return value ~= 0
    end
    return value ~= nil and value ~= false
end

function ns.IsWindowActive(id)
    if type(FCF_IsChatWindowIndexActive) == "function" then
        local ok, active = pcall(FCF_IsChatWindowIndexActive, id)
        if ok then
            -- Live 12.1.7 returns `chatFrame.isDocked` directly for a hidden
            -- docked tab. FCFDock_AddChatFrame sets that field to the NUMBER 1,
            -- not boolean true. Only the currently displayed tab takes the
            -- `return true` branch, so `active == true` silently ignored every
            -- other docked tab and made "read all" read just the selected one.
            return isActiveFlag(active)
        end
    end
    local frame = ns.GetChatFrameByID(id)
    if frame and frame.isDocked then
        return true
    end
    if type(FCF_GetChatWindowInfo) == "function" then
        local result = pack(pcall(FCF_GetChatWindowInfo, id))
        if result[1] and result.n >= 8 then
            -- Accept a boolean shown flag or its legacy 0/1 form.
            return isActiveFlag(result[8])
        end
    end
    local tab = ns.GetChatTabByID(id)
    if tab and type(tab.IsShown) == "function" then
        local ok, shown = pcall(tab.IsShown, tab)
        if ok then
            return shown == true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Reading the live chat configuration
-- ---------------------------------------------------------------------------

-- Returns raw message group names from the client. Falls back to the frame's
-- Lua list if the C API is unavailable (or mocked).
function ns.GetWindowMessages(id)
    local result = {}
    if type(GetChatWindowMessages) == "function" then
        local packed = pack(pcall(GetChatWindowMessages, id))
        if packed[1] then
            for i = 2, packed.n do
                local value = packed[i]
                if type(value) == "string" and value ~= "" then
                    result[#result + 1] = value
                end
            end
        end
    end
    if #result == 0 then
        local frame = ns.GetChatFrameByID(id)
        if frame and type(frame.messageTypeList) == "table" then
            for _, value in pairs(frame.messageTypeList) do
                if type(value) == "string" then
                    result[#result + 1] = value
                end
            end
        end
    end
    return result
end

-- GetChatWindowChannels returns channelName, zoneChannelID pairs. Only the
-- names are part of a preset; the zone ID is resolved by the client itself.
function ns.GetWindowChannels(id)
    -- Prefer the frame's Lua list: these are the base channel names that
    -- AddChannel/SetChannelEnabled accept. The C getter is only a fallback.
    local result = {}
    local frame = ns.GetChatFrameByID(id)
    if frame and type(frame.channelList) == "table" then
        -- The list is appended by AddChannel and may contain holes after a
        -- live RemoveChannel, so walk numeric indices in order instead of
        -- using pairs (which does not preserve the per-tab channel order).
        local maxIndex = 0
        for key in pairs(frame.channelList) do
            if type(key) == "number" and key > maxIndex then
                maxIndex = key
            end
        end
        for index = 1, maxIndex do
            local value = frame.channelList[index]
            if type(value) == "string" and value ~= "" then
                result[#result + 1] = value
            end
        end
    end
    if #result == 0 and type(GetChatWindowChannels) == "function" then
        local packed = pack(pcall(GetChatWindowChannels, id))
        if packed[1] then
            for i = 2, packed.n, 2 do
                local value = packed[i]
                if type(value) == "string" and value ~= "" then
                    result[#result + 1] = value
                end
            end
        end
    end
    return result
end

function ns.IsValidMessageGroup(group)
    return type(group) == "string" and type(ChatTypeGroup) == "table"
        and type(ChatTypeGroup[group]) == "table"
end

-- All message groups supported by this client, in a stable, human-friendly
-- order. Built from ChatTypeGroup so groups added in a future patch show up.
function ns.GetAvailableMessageGroups()
    local groups = {}
    local seen = {}
    if type(ChatTypeGroup) == "table" then
        for _, group in ipairs(ns.GROUP_ORDER) do
            if type(ChatTypeGroup[group]) == "table" and not seen[group] then
                seen[group] = true
                groups[#groups + 1] = group
            end
        end
        local extras = {}
        for group in pairs(ChatTypeGroup) do
            if type(group) == "string" and not seen[group] then
                extras[#extras + 1] = group
            end
        end
        table.sort(extras)
        for _, group in ipairs(extras) do
            groups[#groups + 1] = group
        end
    end
    return groups
end

function ns.GetChannelListEntries()
    local entries = {}
    local seen = {}
    if type(GetChannelList) == "function" then
        local packed = pack(pcall(GetChannelList))
        if packed[1] then
            for i = 2, packed.n, 3 do
                local id, name, disabled = packed[i], packed[i + 1], packed[i + 2]
                if type(name) == "string" and name ~= "" and not seen[name] then
                    seen[name] = true
                    entries[#entries + 1] = {
                        id = id,
                        name = name,
                        disabled = disabled == true,
                    }
                end
            end
        end
    end
    return entries
end

-- Same joined channels as GetChannelListEntries, ordered by their channel
-- index (the CHANNEL<n> slot used by ChatTypeInfo and the official channel
-- list). Entries without numeric ids keep GetChannelList's order.
function ns.GetOrderedChannelEntries()
    local entries = ns.GetChannelListEntries()
    local allNumeric = #entries > 0
    for _, entry in ipairs(entries) do
        if type(entry.id) ~= "number" then
            allNumeric = false
            break
        end
    end
    if allNumeric then
        table.sort(entries, function(a, b)
            return a.id < b.id
        end)
    end
    return entries
end

-- Names of the channels joined on this character, in the global channel-list
-- order the player sees in Chat Settings > Channels.
function ns.GetChannelOrder()
    local names = {}
    for _, entry in ipairs(ns.GetOrderedChannelEntries()) do
        names[#names + 1] = entry.name
    end
    return names
end

-- Returns the order the channel list would have after applying savedOrder to
-- currentOrder: listed channels first (in saved order), then any channels
-- joined on this character but absent from the preset, in their current order.
-- Matching is case-insensitive and returns the current canonical names.
function ns.ResolveChannelOrder(currentOrder, savedOrder)
    local current = type(currentOrder) == "table" and currentOrder or {}
    local saved = type(savedOrder) == "table" and savedOrder or {}
    local actualByLower = {}
    for _, name in ipairs(current) do
        local lower = ns.Lower(ns.Trim(name))
        if lower ~= "" then
            actualByLower[lower] = name
        end
    end
    local result, placed = {}, {}
    for _, name in ipairs(saved) do
        local lower = ns.Lower(ns.Trim(name))
        local actual = actualByLower[lower]
        if actual and not placed[lower] then
            placed[lower] = true
            result[#result + 1] = actual
        end
    end
    for _, name in ipairs(current) do
        local lower = ns.Lower(ns.Trim(name))
        if lower ~= "" and not placed[lower] then
            placed[lower] = true
            result[#result + 1] = name
        end
    end
    return result
end

-- Live 12.1.7 wraps ChatTypeInfo with a proxy table: ChatFrameSetup installs
-- a metatable whose __index is a plain table, then ImportAllListsToHash moves
-- every entry into that __index table and wipes the raw ChatTypeInfo table.
-- Indexing ChatTypeInfo[key] still works through __index, but pairs() on the
-- proxy returns nothing. Collect keys from the proxy, raw overrides (such as
-- our channel-slot swaps) and ChatTypeGroup event names so colour capture
-- works both in the real client and in unit tests.
local function collectChatTypeInfos()
    local found = {}
    if type(ChatTypeInfo) ~= "table" then
        return found
    end
    local function addKey(key)
        if type(key) ~= "string" or found[key] ~= nil then
            return
        end
        local info = ChatTypeInfo[key]
        if type(info) == "table" then
            found[key] = info
        end
    end
    local ok, meta = pcall(getmetatable, ChatTypeInfo)
    if ok and type(meta) == "table" and type(meta.__index) == "table" then
        for key in pairs(meta.__index) do
            addKey(key)
        end
    end
    for key in pairs(ChatTypeInfo) do
        addKey(key)
    end
    if type(ChatTypeGroup) == "table" then
        for _, events in pairs(ChatTypeGroup) do
            if type(events) == "table" then
                for _, eventName in ipairs(events) do
                    if type(eventName) == "string" and eventName:sub(1, 9) == "CHAT_MSG_" then
                        addKey(eventName:sub(10))
                    end
                end
            end
        end
    end
    return found
end

function ns.GetChatTypeInfos()
    return collectChatTypeInfos()
end

-- Copies and rounds a runtime color table ({r,g,b} numbers) to the preset's
-- 4-decimal representation. Returns nil when the value is missing or invalid.
local function copyRuntimeColor(info)
    if type(info) ~= "table" then
        return nil
    end
    local r, g, b = info.r, info.g, info.b
    if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
        return nil
    end
    if r ~= r or g ~= g or b ~= b then
        return nil
    end
    local function clamp(value)
        if value < 0 then return 0 end
        if value > 1 then return 1 end
        return math.floor(value * 10000 + 0.5) / 10000
    end
    return { r = clamp(r), g = clamp(g), b = clamp(b) }
end

-- Current CHANNEL<n> text colors keyed by channel name, for UI display when a
-- preset has no stored channelColors entry yet.
function ns.GetCurrentChannelColors()
    local result = {}
    local infos = collectChatTypeInfos()
    for _, entry in ipairs(ns.GetOrderedChannelEntries()) do
        if type(entry.id) == "number" then
            local color = copyRuntimeColor(infos["CHANNEL" .. tostring(entry.id)])
            if color then
                result[entry.name] = color
            end
        end
    end
    return result
end

-- Captures character-wide chat text settings that live outside a single tab:
-- the global channel order and the text colours of message types and channels.
-- Preset-specific fields are added by callers; this only reads current state.
function ns.CaptureChatSettings()
    local settings = {
        channelOrder = ns.GetChannelOrder(),
        colors = {},
        channelColors = {},
        additionalColors = {},
    }

    -- Channel colours are indexed by CHANNEL<n> but reorder together with the
    -- channel slots, so store them by channel name and resolve the slot on apply.
    local channelNameByIndex = {}
    for _, entry in ipairs(ns.GetOrderedChannelEntries()) do
        if type(entry.id) == "number" then
            channelNameByIndex[entry.id] = entry.name
        end
    end

    local chatTypeInfos = collectChatTypeInfos()
    for typeName, info in pairs(chatTypeInfos) do
        local color = copyRuntimeColor(info)
        if color then
            local channelIndex = tonumber(typeName:match("^CHANNEL(%d+)$"))
            if channelIndex then
                local channelName = channelNameByIndex[channelIndex]
                if channelName then
                    settings.channelColors[channelName] = color
                end
            else
                settings.colors[typeName] = color
            end
        end
    end

    if type(ChatAdditionalColors) == "table" then
        for typeName, info in pairs(ChatAdditionalColors) do
            if type(typeName) == "string" then
                local color = copyRuntimeColor(info)
                if color then
                    settings.additionalColors[typeName] = color
                end
            end
        end
    end

    return settings
end

function ns.ResolveChannelName(channelName)
    if type(ChatFrameUtil) == "table" and type(ChatFrameUtil.ResolveChannelName) == "function" then
        local ok, resolved = pcall(ChatFrameUtil.ResolveChannelName, channelName)
        if ok and type(resolved) == "string" and resolved ~= "" then
            return resolved
        end
    end
    return channelName
end

function ns.CaptureFrameSpec(frameOrID)
    local id = ns.GetWindowID(frameOrID)
    if not id then
        return { messages = {}, channels = {} }
    end
    local messages, msgSeen = {}, {}
    for _, group in ipairs(ns.GetWindowMessages(id)) do
        if ns.IsValidMessageGroup(group) and not msgSeen[group] then
            msgSeen[group] = true
            messages[#messages + 1] = group
        end
    end
    local channels, chanSeen = {}, {}
    for _, channel in ipairs(ns.GetWindowChannels(id)) do
        if type(channel) == "string" and channel ~= "" and not chanSeen[channel] then
            chanSeen[channel] = true
            channels[#channels + 1] = channel
        end
    end
    return { messages = messages, channels = channels }
end

-- Maps chat window IDs to their left-to-right position in the General dock.
-- Frame IDs are allocation slots and do not necessarily match tab order (a
-- user can drag tabs or delete/recreate earlier slots).
function ns.GetDockOrderMap()
    local order = {}
    local frames
    if type(FCFDock_GetChatFrames) == "function" then
        local ok, value = pcall(FCFDock_GetChatFrames, _G.GENERAL_CHAT_DOCK)
        if ok and type(value) == "table" then
            frames = value
        end
    end
    if not frames then
        local dock = _G.GENERAL_CHAT_DOCK
        if type(dock) == "table" and type(dock.DOCKED_CHAT_FRAMES) == "table" then
            frames = dock.DOCKED_CHAT_FRAMES
        end
    end
    if frames then
        for index, frame in ipairs(frames) do
            local id = ns.GetWindowID(frame)
            if id then
                order[id] = index
            end
        end
    end
    return order
end

-- Returns the chat frame currently selected in the game UI. The dock's
-- selected window is authoritative for docked tabs (the visible selected tab);
-- an undocked/floating selected frame wins when it is actually shown. Falls
-- back through the legacy selection globals for unusual layouts and tests.
function ns.GetSelectedChatFrame()
    local selected = _G.SELECTED_CHAT_FRAME
    local dock = _G.GENERAL_CHAT_DOCK
    local dockSelected
    if dock and type(FCFDock_GetSelectedWindow) == "function" then
        local ok, value = pcall(FCFDock_GetSelectedWindow, dock)
        if ok and type(value) == "table" then
            dockSelected = value
        end
    end
    if not dockSelected and type(dock) == "table" then
        dockSelected = dock.selected
    end

    if type(selected) == "table" then
        local shown = true
        if type(selected.IsShown) == "function" then
            local ok, value = pcall(selected.IsShown, selected)
            if ok then
                shown = value == true
            end
        end
        if not selected.isDocked and shown then
            return selected
        end
    end
    if type(dockSelected) == "table" then
        return dockSelected
    end
    if type(selected) == "table" then
        return selected
    end

    local id
    if type(FCF_GetCurrentChatFrameID) == "function" then
        local ok, value = pcall(FCF_GetCurrentChatFrameID)
        if ok and type(value) == "number" then
            id = value
        end
    end
    if type(id) ~= "number" and type(CURRENT_CHAT_FRAME_ID) == "number" then
        id = CURRENT_CHAT_FRAME_ID
    end
    if id then
        return ns.GetChatFrameByID(id)
    end
    return nil
end

local function sortByDockOrder(entries, order)
    table.sort(entries, function(a, b)
        local oa = order[a.id] or (100000 + a.id)
        local ob = order[b.id] or (100000 + b.id)
        if oa == ob then
            return a.id < b.id
        end
        return oa < ob
    end)
end

-- Classifies currently active user-created tabs (indices above the reserved
-- windows). Returns arrays of { id, name } in visible dock order for removable
-- and protected tabs.
function ns.GetCurrentUserTabs()
    local reserved = ns.GetReservedChatWindows()
    local maxWindows = ns.GetMaxChatWindows()
    local order = ns.GetDockOrderMap()
    local result = { deletable = {}, kept = {} }
    for id = reserved + 1, maxWindows do
        local frame = ns.GetChatFrameByID(id)
        if ns.IsWindowActive(id) and not ns.IsBuiltinWindow(frame) then
            local rawName = ns.GetChatWindowName(id)
            local name = ns.SanitizeTabName(rawName)
            local protected, keyword = ns.IsProtectedTabName(name)
            if protected then
                result.kept[#result.kept + 1] = { id = id, name = name, keyword = keyword }
            else
                result.deletable[#result.deletable + 1] = { id = id, name = name }
            end
        end
    end
    sortByDockOrder(result.deletable, order)
    sortByDockOrder(result.kept, order)
    return result
end

local DEFAULT_GENERAL_MESSAGES = {
    "SAY", "YELL", "EMOTE", "WHISPER", "BN_WHISPER", "PARTY", "PARTY_LEADER",
    "RAID", "RAID_LEADER", "RAID_WARNING", "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER",
    "GUILD", "OFFICER", "GUILD_ACHIEVEMENT", "ACHIEVEMENT", "LOOT", "MONEY",
    "CURRENCY", "SYSTEM", "ERRORS", "CHANNEL",
}

function ns.GetDefaultGeneralSpec()
    local messages = {}
    for _, group in ipairs(DEFAULT_GENERAL_MESSAGES) do
        if ns.IsValidMessageGroup(group) then
            messages[#messages + 1] = group
        end
    end
    return { messages = messages, channels = {} }
end

-- A draft for "set up manually". It starts from the character's live General
-- tab so the user does not have to rebuild what already works.
function ns.CreateInitialDraft()
    local general
    local ready = ns.IsChatReady()
    if ready then
        general = ns.CaptureFrameSpec(1)
    end
    if not general or (#general.messages == 0 and #general.channels == 0) then
        general = ns.GetDefaultGeneralSpec()
    end
    local draft = {
        revision = 0,
        updatedAt = 0,
        general = general,
        tabs = {},
    }
    if ns.IsChatReadyForMutation() then
        local settings = ns.CaptureChatSettings()
        draft.channelOrder = settings.channelOrder
        draft.colors = settings.colors
        draft.channelColors = settings.channelColors
        draft.additionalColors = settings.additionalColors
    end
    return draft
end

-- Reads the current layout into a draft. General becomes the preset General;
-- every removable custom tab becomes a preset tab. Protected record tabs are
-- deliberately skipped (they are kept untouched when applying).
function ns.ExtractCurrentLayout()
    if not ns.IsChatReadyForMutation() then
        return nil, nil, L.ERR_NOT_READY
    end
    local general = ns.CaptureFrameSpec(1)

    local current = ns.GetCurrentUserTabs()
    local tabs, skipped, usedNames = {}, {}, {}
    for _, entry in ipairs(current.deletable) do
        local name = entry.name
        if name == "" then
            name = string.format(L.TAB_FALLBACK_NAME_FMT, entry.id)
        end
        name = ns.TruncateUTF8(name, ns.MAX_TAB_NAME_BYTES)
        -- Preset names are unique (case-insensitive). If the live layout has
        -- duplicates, keep every tab and disambiguate the later ones.
        if usedNames[ns.Lower(name)] then
            name = ns.MakeUniqueTabName(name, usedNames)
        end
        usedNames[ns.Lower(name)] = true
        local spec = ns.CaptureFrameSpec(entry.id)
        tabs[#tabs + 1] = {
            name = name,
            messages = spec.messages,
            channels = spec.channels,
        }
    end
    for _, entry in ipairs(current.kept) do
        skipped[#skipped + 1] = { id = entry.id, name = entry.name, keyword = entry.keyword }
    end

    -- Refuse to snapshot an entirely empty layout: that is the signature of
    -- chat data that has not loaded yet, and saving it would later wipe tabs.
    if #general.messages == 0 and #general.channels == 0 and #tabs == 0 and #skipped == 0 then
        return nil, nil, L.ERR_EXTRACT_EMPTY
    end

    local draft = {
        revision = 0,
        updatedAt = 0,
        general = general,
        tabs = tabs,
    }
    local settings = ns.CaptureChatSettings()
    draft.channelOrder = settings.channelOrder
    draft.colors = settings.colors
    draft.channelColors = settings.channelColors
    draft.additionalColors = settings.additionalColors
    return draft, { skipped = skipped, protectedCount = #skipped }
end

-- ---------------------------------------------------------------------------
-- Merging the live chat layout into an existing draft (v1.1 read buttons)
-- ---------------------------------------------------------------------------

local function prepareDraftForMerge(draft)
    if type(draft) ~= "table" then
        return nil
    end
    if type(draft.general) ~= "table" then
        draft.general = { messages = {}, channels = {} }
    end
    if type(draft.general.messages) ~= "table" then
        draft.general.messages = {}
    end
    if type(draft.general.channels) ~= "table" then
        draft.general.channels = {}
    end
    if type(draft.tabs) ~= "table" then
        draft.tabs = {}
    end
    return draft
end

-- Finds a preset by trimmed, case-insensitive name.
function ns.FindPresetIndexByName(tabs, name)
    if type(tabs) ~= "table" or type(name) ~= "string" then
        return nil
    end
    local key = ns.Lower(ns.Trim(name))
    if key == "" then
        return nil
    end
    for index, tab in ipairs(tabs) do
        if type(tab) == "table" and type(tab.name) == "string"
            and ns.Lower(ns.Trim(tab.name)) == key then
            return index
        end
    end
    return nil
end

-- Counts active reserved windows besides General (Combat Log, Voice/TTS) and
-- active built-in frames above the reserved range. These are never imported
-- into presets, but make a layout non-empty for the empty-layout guard.
function ns.CountActiveBuiltinPages()
    local reserved = ns.GetReservedChatWindows()
    local maxWindows = ns.GetMaxChatWindows()
    local count = 0
    for id = 2, reserved do
        if ns.IsWindowActive(id) then
            count = count + 1
        end
    end
    for id = reserved + 1, maxWindows do
        if ns.IsWindowActive(id) and ns.IsBuiltinWindow(ns.GetChatFrameByID(id)) then
            count = count + 1
        end
    end
    return count
end

-- Reads every preset-eligible chat tab of the current character into the
-- existing draft, merging by tab name:
--   * the original General tab updates draft.general;
--   * a user tab whose name matches a preset overwrites that preset's
--     messages/channels in place (name and position stay);
--   * a user tab with a new name is appended as a new preset;
--   * presets that do not occur in the live layout are kept untouched;
--   * reserved/built-in/record-named tabs are skipped.
-- The draft is modified in place, not saved. Returns result, err.
function ns.MergeAllCurrentTabs(draft)
    if not prepareDraftForMerge(draft) then
        return nil, L.ERR_GENERAL_MISSING
    end
    if not ns.IsChatReadyForMutation() then
        return nil, L.ERR_NOT_READY
    end

    local general = ns.CaptureFrameSpec(1)
    local current = ns.GetCurrentUserTabs()
    local builtinCount = ns.CountActiveBuiltinPages()
    if #general.messages == 0 and #general.channels == 0
        and #current.deletable == 0 and #current.kept == 0 and builtinCount == 0 then
        return nil, L.ERR_EXTRACT_EMPTY
    end

    local result = {
        kind = "all",
        generalUpdated = true,
        updated = {},
        added = {},
        -- First preset that actually received live data, in dock order:
        -- updated presets win over newly appended ones (see below).
        targetKey = "general",
        -- Set of numeric preset indices that were updated or appended. The UI
        -- uses this to keep a selected preset that was refreshed and otherwise
        -- move to targetKey, so "read all" visibly shows fresh data instead of
        -- leaving the editor on an unrelated old row.
        affectedKeys = {},
        skippedProtected = {},
        skippedLimit = {},
        skippedBuiltinCount = builtinCount,
        changed = true,
    }

    draft.general = {
        messages = ns.DeepCopy(general.messages),
        channels = ns.DeepCopy(general.channels),
    }

    local maxNew = ns.GetMaxNewTabs()
    local updatedKeys = {}
    local firstUpdatedKey, firstAddedKey
    for _, entry in ipairs(current.deletable) do
        local name = entry.name
        if name == "" then
            name = string.format(L.TAB_FALLBACK_NAME_FMT, entry.id)
        end
        name = ns.TruncateUTF8(name, ns.MAX_TAB_NAME_BYTES)
        if name == "" then
            name = string.format(L.TAB_FALLBACK_NAME_FMT, entry.id)
        end
        local spec = ns.CaptureFrameSpec(entry.id)
        local index = ns.FindPresetIndexByName(draft.tabs, name)
        if index then
            local existing = draft.tabs[index]
            existing.messages = ns.DeepCopy(spec.messages)
            existing.channels = ns.DeepCopy(spec.channels)
            result.affectedKeys[index] = true
            if not firstUpdatedKey then
                firstUpdatedKey = index
            end
            if not updatedKeys[index] then
                updatedKeys[index] = true
                result.updated[#result.updated + 1] = existing.name or name
            end
        elseif #draft.tabs >= maxNew then
            result.skippedLimit[#result.skippedLimit + 1] = name
        else
            draft.tabs[#draft.tabs + 1] = {
                name = name,
                messages = ns.DeepCopy(spec.messages),
                channels = ns.DeepCopy(spec.channels),
            }
            local newIndex = #draft.tabs
            result.affectedKeys[newIndex] = true
            if not firstAddedKey then
                firstAddedKey = newIndex
            end
            result.added[#result.added + 1] = name
        end
    end
    for _, entry in ipairs(current.kept) do
        result.skippedProtected[#result.skippedProtected + 1] = entry.name
    end
    result.skippedProtectedCount = #result.skippedProtected + builtinCount
    result.targetKey = firstUpdatedKey or firstAddedKey or "general"
    -- Reading a tab also refreshes the character-wide chat text settings:
    -- global channel order and message/channel colours.
    local settings = ns.CaptureChatSettings()
    draft.channelOrder = settings.channelOrder
    draft.colors = settings.colors
    draft.channelColors = settings.channelColors
    draft.additionalColors = settings.additionalColors
    return result
end

-- Reads only the currently selected in-game chat tab into the draft, with the
-- same by-name merge rules as MergeAllCurrentTabs. General updates only
-- draft.general; built-in/reserved/temporary/record tabs cannot be imported.
-- Returns result, err. On error the draft is not modified.
function ns.MergeSelectedCurrentTab(draft)
    if not prepareDraftForMerge(draft) then
        return nil, L.ERR_GENERAL_MISSING
    end
    if not ns.IsChatReadyForMutation() then
        return nil, L.ERR_NOT_READY
    end

    local frame = ns.GetSelectedChatFrame()
    if type(frame) ~= "table" then
        return nil, L.ERR_NO_SELECTED_TAB
    end
    local id = ns.GetWindowID(frame)
    local maxWindows = ns.GetMaxChatWindows()
    if not id or id > maxWindows or frame.isTemporary then
        return nil, L.ERR_SELECTED_TEMP
    end

    local generalFrame = _G.DEFAULT_CHAT_FRAME or _G.ChatFrame1
    if id == 1 or frame == generalFrame then
        local spec = ns.CaptureFrameSpec(1)
        draft.general = {
            messages = ns.DeepCopy(spec.messages),
            channels = ns.DeepCopy(spec.channels),
        }
        local settings = ns.CaptureChatSettings()
        draft.channelOrder = settings.channelOrder
        draft.colors = settings.colors
        draft.channelColors = settings.channelColors
        draft.additionalColors = settings.additionalColors
        return {
            kind = "selected",
            targetKey = "general",
            generalUpdated = true,
            updated = {},
            added = {},
            skippedProtected = {},
            skippedLimit = {},
            skippedBuiltinCount = 0,
            selectedName = ns.GetGeneralName(),
            changed = true,
        }
    end

    if id <= ns.GetReservedChatWindows() or ns.IsBuiltinWindow(frame) then
        return nil, L.ERR_SELECTED_RESERVED
    end
    if not ns.IsWindowActive(id) then
        return nil, L.ERR_SELECTED_INACTIVE
    end

    local name = ns.SanitizeTabName(ns.GetChatWindowName(id))
    if name == "" then
        name = string.format(L.TAB_FALLBACK_NAME_FMT, id)
    end
    name = ns.TruncateUTF8(name, ns.MAX_TAB_NAME_BYTES)
    local protected, keyword = ns.IsProtectedTabName(name)
    if protected then
        return nil, string.format(L.ERR_SELECTED_RECORD_FMT, name, keyword)
    end

    local spec = ns.CaptureFrameSpec(id)
    local result = {
        kind = "selected",
        generalUpdated = false,
        updated = {},
        added = {},
        skippedProtected = {},
        skippedLimit = {},
        skippedBuiltinCount = 0,
        selectedName = name,
        changed = true,
    }

    local index = ns.FindPresetIndexByName(draft.tabs, name)
    if index then
        local existing = draft.tabs[index]
        existing.messages = ns.DeepCopy(spec.messages)
        existing.channels = ns.DeepCopy(spec.channels)
        result.targetKey = index
        result.selectedName = existing.name or name
        result.updated[#result.updated + 1] = existing.name or name
    else
        local maxNew = ns.GetMaxNewTabs()
        if #draft.tabs >= maxNew then
            return nil, string.format(L.ERR_READ_TAB_LIMIT_FMT, maxNew)
        end
        draft.tabs[#draft.tabs + 1] = {
            name = name,
            messages = ns.DeepCopy(spec.messages),
            channels = ns.DeepCopy(spec.channels),
        }
        result.targetKey = #draft.tabs
        result.added[#result.added + 1] = name
    end
    local settings = ns.CaptureChatSettings()
    draft.channelOrder = settings.channelOrder
    draft.colors = settings.colors
    draft.channelColors = settings.channelColors
    draft.additionalColors = settings.additionalColors
    return result
end

-- ---------------------------------------------------------------------------
-- Validation / normalisation
-- ---------------------------------------------------------------------------

local function normalizeMessages(list, warnings, label)
    local result, seen = {}, {}
    if type(list) ~= "table" then
        return result
    end
    for _, group in ipairs(list) do
        if type(group) == "string" and group ~= "" then
            if ns.IsValidMessageGroup(group) then
                if not seen[group] then
                    seen[group] = true
                    result[#result + 1] = group
                end
            elseif warnings then
                warnings[#warnings + 1] = string.format("%s: unsupported message group '%s' (ignored)", label, group)
            end
        end
    end
    return result
end

local function normalizeChannels(list)
    local result, seen = {}, {}
    if type(list) ~= "table" then
        return result
    end
    for _, channel in ipairs(list) do
        if type(channel) == "string" then
            local name = ns.Trim(channel)
            if name ~= "" and not seen[name] then
                seen[name] = true
                result[#result + 1] = name
            end
        end
    end
    return result
end

local function normalizeChannelOrder(list, warnings, label)
    local result, seen = {}, {}
    if type(list) ~= "table" then
        return result
    end
    for _, channel in ipairs(list) do
        if type(channel) == "string" then
            local name = ns.Trim(channel)
            local key = ns.Lower(name)
            if name ~= "" and not seen[key] then
                seen[key] = true
                result[#result + 1] = name
            end
        elseif warnings then
            warnings[#warnings + 1] = string.format("%s: invalid channel order entry (ignored)", label)
        end
    end
    return result
end

local function normalizeColor(value)
    if type(value) ~= "table" then
        return nil
    end
    local r, g, b = value.r, value.g, value.b
    local function component(x)
        return type(x) == "number" and x == x and x >= -0.000001 and x <= 1.000001
    end
    if not (component(r) and component(g) and component(b)) then
        return nil
    end
    local function clamp(x)
        if x < 0 then return 0 end
        if x > 1 then return 1 end
        return math.floor(x * 10000 + 0.5) / 10000
    end
    return { r = clamp(r), g = clamp(g), b = clamp(b) }
end

-- known: optional whitelist table (e.g. ChatTypeInfo). When present, keys not
-- in it are dropped. forbidChannelIndex is used for the plain message-type
-- map, because CHANNEL<n> colours are stored by channel name in channelColors.
local function normalizeColorTable(value, known, forbidChannelIndex, warnings, label)
    local result = {}
    if type(value) ~= "table" then
        return result
    end
    for rawKey, rawColor in pairs(value) do
        local keep = false
        if type(rawKey) == "string" then
            local key = ns.Trim(rawKey)
            local color = normalizeColor(rawColor)
            if key ~= "" and color and not (forbidChannelIndex and key:match("^CHANNEL%d+$")) then
                if type(known) ~= "table" or type(known[key]) == "table" then
                    keep = true
                    result[key] = color
                end
            end
        end
        if not keep and warnings then
            warnings[#warnings + 1] = string.format("%s: invalid colour entry '%s' (ignored)", label, tostring(rawKey))
        end
    end
    return result
end

local function normalizeOptionalChannelOrder(value, warnings, label)
    if value == nil then
        return nil
    end
    if type(value) ~= "table" then
        if warnings then
            warnings[#warnings + 1] = string.format("%s: invalid channel order (ignored)", label)
        end
        return nil
    end
    return normalizeChannelOrder(value, warnings, label)
end

local function normalizeOptionalColorTable(value, known, forbidChannelIndex, warnings, label)
    if value == nil then
        return nil
    end
    if type(value) ~= "table" then
        if warnings then
            warnings[#warnings + 1] = string.format("%s: invalid colour table (ignored)", label)
        end
        return nil
    end
    return normalizeColorTable(value, known, forbidChannelIndex, warnings, label)
end

function ns.NormalizeSpec(spec, warnings, label)
    local source = type(spec) == "table" and spec or {}
    return {
        messages = normalizeMessages(source.messages, warnings, label or "spec"),
        channels = normalizeChannels(source.channels),
    }
end

-- Returns ok, errors, normalizedConfig, warnings.
-- Fatal errors are the ones the user must fix in the editor. Unknown message
-- groups from an older preset are dropped with a warning instead of blocking
-- an otherwise valid preset after a game patch.
function ns.ValidateDraft(config)
    local errors, warnings = {}, {}
    if type(config) ~= "table" then
        return false, { L.ERR_GENERAL_MISSING }, nil, warnings
    end
    if type(config.general) ~= "table" then
        return false, { L.ERR_GENERAL_MISSING }, nil, warnings
    end

    local normalized = {
        revision = tonumber(config.revision) or 0,
        updatedAt = tonumber(config.updatedAt) or 0,
        general = ns.NormalizeSpec(config.general, warnings, "General"),
        tabs = {},
        channelOrder = normalizeOptionalChannelOrder(config.channelOrder, warnings, "channelOrder"),
        colors = normalizeOptionalColorTable(
            config.colors, type(ChatTypeInfo) == "table" and ChatTypeInfo or nil, true, warnings, "colors"
        ),
        channelColors = normalizeOptionalColorTable(config.channelColors, nil, false, warnings, "channelColors"),
        additionalColors = normalizeOptionalColorTable(
            config.additionalColors,
            type(ChatAdditionalColors) == "table" and ChatAdditionalColors or nil,
            false,
            warnings,
            "additionalColors"
        ),
    }

    local maxNew = ns.GetMaxNewTabs()
    local tabs = type(config.tabs) == "table" and config.tabs or {}
    local usedNames = {}
    if #tabs > maxNew then
        errors[#errors + 1] = string.format(L.ERR_TOO_MANY_TABS_FMT, #tabs, maxNew)
    end

    for index, tab in ipairs(tabs) do
        if type(tab) ~= "table" then
            errors[#errors + 1] = string.format(L.ERR_NAME_REQUIRED_FMT, index)
        else
            local rawName = tab.name
            if type(rawName) ~= "string" then
                rawName = ""
            end
            local name = ns.Trim(rawName)
            if name == "" then
                errors[#errors + 1] = string.format(L.ERR_NAME_REQUIRED_FMT, index)
            elseif #name > ns.MAX_TAB_NAME_BYTES then
                errors[#errors + 1] = string.format(L.ERR_NAME_TOO_LONG_FMT, name)
            elseif name:find("|", 1, true) or name:find("[%c]") then
                errors[#errors + 1] = string.format(L.ERR_NAME_INVALID_FMT, name)
            else
                local protected, keyword = ns.IsProtectedTabName(name)
                local nameKey = ns.Lower(name)
                if protected then
                    errors[#errors + 1] = string.format(L.ERR_NAME_PROTECTED_FMT, name, keyword)
                elseif usedNames[nameKey] then
                    errors[#errors + 1] = string.format(L.ERR_NAME_DUPLICATE_FMT, name)
                else
                    usedNames[nameKey] = true
                    normalized.tabs[#normalized.tabs + 1] = {
                        name = name,
                        messages = normalizeMessages(tab.messages, warnings, name),
                        channels = normalizeChannels(tab.channels),
                    }
                end
            end
        end
    end

    if #normalized.general.messages == 0 and #normalized.general.channels == 0
        and #normalized.tabs == 0 then
        errors[#errors + 1] = L.ERR_EMPTY_PRESET
    end

    return #errors == 0, errors, normalized, warnings
end

-- ---------------------------------------------------------------------------
-- Database
-- ---------------------------------------------------------------------------

function ns.InitDB(saved)
    local db = saved
    if db == nil then
        db = _G.ChatTabPresetsDB
    end
    if type(db) ~= "table" then
        db = {}
    end
    _G.ChatTabPresetsDB = db

    if tonumber(db.schemaVersion) == nil then
        db.schemaVersion = ns.SCHEMA_VERSION
    elseif tonumber(db.schemaVersion) < ns.SCHEMA_VERSION then
        -- Reserved for future migrations. Schema 1 is the first public layout.
        db.schemaVersion = ns.SCHEMA_VERSION
    end
    if type(db.characters) ~= "table" then
        db.characters = {}
    end
    if type(db.onboardingDismissed) ~= "boolean" then
        db.onboardingDismissed = false
    end
    ns.db = db
    return db
end

function ns.EnsureDB()
    if not ns.db then
        return ns.InitDB()
    end
    return ns.db
end

function ns.GetValidSavedConfig()
    local db = ns.EnsureDB()
    if type(db.config) ~= "table" then
        return nil, { L.ERR_NO_CONFIG }, nil
    end
    local ok, errors, normalized, warnings = ns.ValidateDraft(db.config)
    if not ok then
        return nil, errors, warnings
    end
    normalized.revision = tonumber(db.config.revision) or 1
    normalized.updatedAt = tonumber(db.config.updatedAt) or 0
    return normalized, nil, warnings
end

-- Validates, assigns the next revision and stores the preset account-wide.
-- Returns savedConfig, warnings on success, or nil, errors on failure.
function ns.SaveConfig(draft)
    local db = ns.EnsureDB()
    local ok, errors, normalized, warnings = ns.ValidateDraft(draft)
    if not ok then
        return nil, errors
    end
    local previousRevision = 0
    if type(db.config) == "table" then
        previousRevision = tonumber(db.config.revision) or 0
    end
    normalized.revision = previousRevision + 1
    normalized.updatedAt = now()
    db.config = ns.DeepCopy(normalized)
    db.onboardingDismissed = true
    db.lastSavedByVersion = ns.VERSION
    return ns.DeepCopy(db.config), warnings
end

local function arrayValuesEqual(a, b)
    if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then
        return false
    end
    for i = 1, #a do
        if a[i] ~= b[i] then
            return false
        end
    end
    return true
end

local function normalizedSpecsEqual(a, b)
    local na = ns.NormalizeSpec(a)
    local nb = ns.NormalizeSpec(b)
    return arrayValuesEqual(na.messages, nb.messages)
        and arrayValuesEqual(na.channels, nb.channels)
end

local function colorValuesEqual(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    for _, key in ipairs({ "r", "g", "b" }) do
        local left, right = a[key], b[key]
        if type(left) ~= "number" or type(right) ~= "number"
            or math.abs(left - right) > 0.000001 then
            return false
        end
    end
    return true
end

local function colorTablesEqual(a, b)
    if a == nil or b == nil then
        return a == nil and b == nil
    end
    local count = 0
    for key, value in pairs(a) do
        count = count + 1
        if not colorValuesEqual(value, b[key]) then
            return false
        end
    end
    for _ in pairs(b) do
        count = count - 1
    end
    return count == 0
end

local function colorTablesEqualCI(a, b)
    if a == nil or b == nil then
        return a == nil and b == nil
    end
    local function lowerKeys(t)
        local out = {}
        for key, value in pairs(t) do
            if type(key) == "string" then
                out[ns.Lower(key)] = value
            end
        end
        return out
    end
    return colorTablesEqual(lowerKeys(a), lowerKeys(b))
end

local function namesEqualCI(a, b)
    if a == nil or b == nil then
        return a == nil and b == nil
    end
    if #a ~= #b then
        return false
    end
    for i = 1, #a do
        if ns.Lower(a[i]) ~= ns.Lower(b[i]) then
            return false
        end
    end
    return true
end

-- Compares preset content only: revision/updatedAt are ignored, and both
-- sides are normalised first (trimmed names, deduplicated groups/channels,
-- unsupported groups removed). Returns false if either side is invalid.
function ns.ConfigsHaveSameContent(a, b)
    local oka, _, na = ns.ValidateDraft(a)
    local okb, _, nb = ns.ValidateDraft(b)
    if not oka or not okb then
        return false
    end
    if not normalizedSpecsEqual(na.general, nb.general) then
        return false
    end
    if not namesEqualCI(na.channelOrder, nb.channelOrder) then
        return false
    end
    if not colorTablesEqual(na.colors, nb.colors) then
        return false
    end
    if not colorTablesEqualCI(na.channelColors, nb.channelColors) then
        return false
    end
    if not colorTablesEqual(na.additionalColors, nb.additionalColors) then
        return false
    end
    if #na.tabs ~= #nb.tabs then
        return false
    end
    for i = 1, #na.tabs do
        local ta, tb = na.tabs[i], nb.tabs[i]
        if ta.name ~= tb.name or not normalizedSpecsEqual(ta, tb) then
            return false
        end
    end
    return true
end

-- ---------------------------------------------------------------------------
-- Login mismatch detection
-- ---------------------------------------------------------------------------

-- A saved preset may contain channels that this character has not joined (or
-- that are disabled). Applying the preset skips those channels. For mismatch
-- detection, ignore such channels on both sides; otherwise a successful apply
-- with "some channels unavailable" would look like a mismatch on every login.
function ns.IsChannelAvailableForPreset(channel)
    if type(channel) ~= "string" or channel == "" then
        return false
    end
    local lower = ns.Lower(ns.Trim(channel))
    local entries = ns.GetChannelListEntries()
    local listed = false
    for _, entry in ipairs(entries) do
        if ns.Lower(ns.Trim(entry.name)) == lower then
            listed = true
            if entry.disabled then
                return false
            end
        end
    end
    if type(GetChannelName) == "function" then
        local ok, id = pcall(GetChannelName, channel)
        if ok then
            if type(id) == "number" then
                return id > 0
            end
            return listed
        end
    end
    if #entries > 0 then
        return listed
    end
    -- No channel API data available at all: keep the channel rather than
    -- incorrectly declaring a match by dropping everything.
    return true
end

-- Returns a validated copy with channels unavailable on this character
-- removed from General and every preset tab. Messages/names/order are kept.
function ns.ProjectConfigToAvailableChannels(config)
    local ok, _, normalized = ns.ValidateDraft(config)
    if not ok then
        return nil
    end
    local function projectSpec(spec)
        local channels = {}
        for _, channel in ipairs(spec.channels or {}) do
            if ns.IsChannelAvailableForPreset(channel) then
                channels[#channels + 1] = channel
            end
        end
        return {
            name = spec.name,
            messages = ns.DeepCopy(spec.messages or {}),
            channels = channels,
        }
    end
    normalized.general = projectSpec(normalized.general)
    for i, tab in ipairs(normalized.tabs) do
        normalized.tabs[i] = projectSpec(tab)
    end
    -- Channel order and channel colours use list membership, not the
    -- enabled/disabled state: disabled channels still occupy a slot and can
    -- be reordered or coloured.
    local function isListed(name)
        local lower = ns.Lower(ns.Trim(name))
        if lower == "" then
            return false
        end
        local entries = ns.GetChannelListEntries()
        local foundAny = #entries > 0
        for _, entry in ipairs(entries) do
            if ns.Lower(ns.Trim(entry.name)) == lower then
                return true
            end
        end
        if type(GetChannelName) == "function" then
            local ok, id = pcall(GetChannelName, name)
            if ok and type(id) == "number" then
                return id > 0
            end
        end
        if not foundAny and type(GetChannelList) ~= "function" then
            -- No channel API data at all: keep the entry rather than dropping it.
            return true
        end
        return false
    end
    if normalized.channelOrder ~= nil then
        local filtered = {}
        for _, name in ipairs(normalized.channelOrder) do
            if isListed(name) then
                filtered[#filtered + 1] = name
            end
        end
        normalized.channelOrder = filtered
    end
    if normalized.channelColors ~= nil then
        local filtered = {}
        for name, color in pairs(normalized.channelColors) do
            if isListed(name) then
                filtered[name] = color
            end
        end
        normalized.channelColors = filtered
    end
    return normalized
end

-- Restricts each colour map on the current side to the keys present in the
-- saved preset. Applying a preset only changes the entries it stores, so
-- unlisted message types/channels must not count as a login mismatch.
local function filterColorMapByKeys(current, saved, caseInsensitive)
    if type(current) ~= "table" then
        return current
    end
    if type(saved) ~= "table" then
        return current
    end
    local wanted = {}
    for key in pairs(saved) do
        if type(key) == "string" then
            wanted[caseInsensitive and ns.Lower(key) or key] = true
        end
    end
    local out = {}
    for key, value in pairs(current) do
        if type(key) == "string" then
            local lookup = caseInsensitive and ns.Lower(key) or key
            if wanted[lookup] then
                out[key] = value
            end
        end
    end
    return out
end

-- Compares the character's current live layout with the saved preset, ignoring
-- channels that cannot be enabled on this character. Returns:
--   true, "same"
--   false, "different"   -- layout differs (including a valid empty live layout)
--   false, "unavailable" -- current chat data could not be read yet
--   false, "invalid_saved" -- saved config failed validation
function ns.CurrentLayoutMatchesSaved(config)
    local ok = ns.ValidateDraft(config)
    if not ok then
        return false, "invalid_saved"
    end
    local current, _, err = ns.ExtractCurrentLayout()
    if not current then
        if err == L.ERR_EXTRACT_EMPTY then
            -- A valid saved preset against a genuinely empty live layout counts
            -- as a mismatch, so the player can choose to apply it.
            return false, "different"
        end
        return false, "unavailable"
    end
    local savedProjected = ns.ProjectConfigToAvailableChannels(config)
    local currentProjected = ns.ProjectConfigToAvailableChannels(current)
    if not savedProjected or not currentProjected then
        return false, "unavailable"
    end
    -- Legacy presets without the newer global chat settings treat those
    -- settings as unmanaged. Newer presets compare the exact result applying
    -- would produce: saved order first, then extra live channels; only colour
    -- entries stored in the preset are compared.
    if savedProjected.channelOrder == nil then
        savedProjected.channelOrder = ns.DeepCopy(currentProjected.channelOrder)
    else
        savedProjected.channelOrder = ns.ResolveChannelOrder(
            currentProjected.channelOrder or {},
            savedProjected.channelOrder
        )
    end
    if savedProjected.colors == nil then
        savedProjected.colors = ns.DeepCopy(currentProjected.colors)
    else
        currentProjected.colors = filterColorMapByKeys(currentProjected.colors, savedProjected.colors, false)
    end
    if savedProjected.channelColors == nil then
        savedProjected.channelColors = ns.DeepCopy(currentProjected.channelColors)
    else
        currentProjected.channelColors = filterColorMapByKeys(
            currentProjected.channelColors,
            savedProjected.channelColors,
            true
        )
    end
    if savedProjected.additionalColors == nil then
        savedProjected.additionalColors = ns.DeepCopy(currentProjected.additionalColors)
    else
        currentProjected.additionalColors = filterColorMapByKeys(
            currentProjected.additionalColors,
            savedProjected.additionalColors,
            false
        )
    end
    if ns.ConfigsHaveSameContent(savedProjected, currentProjected) then
        return true, "same"
    end
    return false, "different"
end

-- Used by the four apply buttons: save a new revision only when the draft
-- content actually differs from the saved preset. Returns
--   savedConfig, warnings, changed
-- or nil, errors on validation failure. When unchanged, the existing saved
-- config is returned as a deep copy and no revision is bumped.
function ns.SaveConfigIfChanged(draft)
    local db = ns.EnsureDB()
    local ok, errors, normalized, warnings = ns.ValidateDraft(draft)
    if not ok then
        return nil, errors
    end
    if type(db.config) == "table" and ns.ConfigsHaveSameContent(db.config, normalized) then
        return ns.DeepCopy(db.config), warnings, false
    end
    normalized.revision = (type(db.config) == "table" and tonumber(db.config.revision) or 0) + 1
    normalized.updatedAt = now()
    db.config = ns.DeepCopy(normalized)
    db.onboardingDismissed = true
    db.lastSavedByVersion = ns.VERSION
    return ns.DeepCopy(db.config), warnings, true
end

-- ---------------------------------------------------------------------------
-- Character state (SavedVariables are account-wide; characters are keyed by
-- their stable GUID so renaming does not lose the "already asked" state).
-- ---------------------------------------------------------------------------

function ns.GetCharacterKey()
    if type(UnitGUID) == "function" then
        local ok, guid = pcall(UnitGUID, "player")
        if ok and type(guid) == "string" and guid ~= "" then
            return guid
        end
    end
    local name = ""
    local realm = ""
    if type(UnitName) == "function" then
        local ok, value = pcall(UnitName, "player")
        if ok and type(value) == "string" then
            name = value
        end
    end
    if type(GetRealmName) == "function" then
        local ok, value = pcall(GetRealmName)
        if ok and type(value) == "string" then
            realm = value
        end
    end
    if name ~= "" or realm ~= "" then
        return realm .. "-" .. name
    end
    return "Unknown"
end

function ns.GetCharacterState(create)
    local db = ns.EnsureDB()
    local key = ns.GetCharacterKey()
    local state = db.characters[key]
    if type(state) ~= "table" then
        if create == false then
            return nil, key
        end
        state = {}
        db.characters[key] = state
    end
    return state, key
end

function ns.MarkPrompted()
    local state = ns.GetCharacterState()
    state.prompted = true
    state.promptedAt = now()
    return state
end

ns.AUTO_APPLY_CHOICE_APPLY = "apply"
ns.AUTO_APPLY_CHOICE_DECLINE = "do_not_apply"

-- Persisted choice from the automatic login mismatch prompt.
-- "do_not_apply" is sticky for this character: automatic popups stop, but the
-- login chat hint still tells the player that /ctp is available.
function ns.RecordAutoApplyChoice(choice)
    local state = ns.GetCharacterState()
    local at = now()
    state.autoApplyChoice = choice
    state.autoApplyChoiceAt = at
    if choice == ns.AUTO_APPLY_CHOICE_DECLINE then
        state.autoApplyDeclined = true
    elseif choice == ns.AUTO_APPLY_CHOICE_APPLY then
        state.autoApplyDeclined = nil
    end
    if not state.prompted then
        state.prompted = true
        state.promptedAt = at
    end
    return state
end

function ns.RecordApplied(revision, result)
    local state = ns.GetCharacterState()
    state.prompted = true
    state.appliedRevision = tonumber(revision) or 0
    state.appliedAt = now()
    if result and result.unavailable and #result.unavailable > 0 then
        state.lastApplyHadWarnings = true
    else
        state.lastApplyHadWarnings = nil
    end
    return state
end

-- Generates a unique default tab name for the manual editor.
function ns.MakeUniqueTabName(base, used)
    used = used or {}
    local attempt = 1
    while true do
        local suffix = attempt == 1 and "" or (" " .. attempt)
        local room = ns.MAX_TAB_NAME_BYTES - #suffix
        local candidate = ns.TruncateUTF8(base, room) .. suffix
        if candidate == "" then
            candidate = ns.isChinese and "标签页" or "Tab"
            candidate = ns.TruncateUTF8(candidate, room) .. suffix
        end
        if not used[ns.Lower(candidate)] then
            return candidate
        end
        attempt = attempt + 1
    end
end
