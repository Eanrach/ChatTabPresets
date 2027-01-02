-- ChatTabPresets - applying a preset (or a part of it) to the current character
--
-- Four modes are supported:
--   replace_all      update General, delete removable user tabs, recreate all preset tabs
--   add_all          add missing preset tabs only; never delete or modify existing tabs
--   replace_selected delete removable user tabs, recreate the selected preset tab(s)
--   add_selected     add the selected preset tab(s) only when the name is not present
--
-- Design notes (verified against the 12.1.7 chat frame source):
--   * Reserved chat windows (General, Combat Log, optional TTS window) are
--     never closed or recreated. Only windows above the reserved indices are
--     candidates for deletion/recreation.
--   * Old user tabs are closed with FCF_Close, never FCF_PopInWindow. The
--     latter merges the tab's chats back into General.
--   * Record-type tabs are detected by name and left completely untouched.
--   * New tabs use FCF_OpenNewWindow(name, true) so the client does not add
--     default message groups behind our back.
--   * Replace modes snapshot General + removable tabs for rollback. Add modes
--     never touch existing tabs, so their rollback only closes tabs created by
--     this apply; a failure can never remove a pre-existing tab.

local addonName, ns = ...

local L = ns.L

local MODE_REPLACE_ALL = "replace_all"
local MODE_ADD_ALL = "add_all"
local MODE_REPLACE_SELECTED = "replace_selected"
local MODE_ADD_SELECTED = "add_selected"

function ns.IsAddMode(mode)
    return mode == MODE_ADD_ALL or mode == MODE_ADD_SELECTED
end

function ns.IsSelectedMode(mode)
    return mode == MODE_REPLACE_SELECTED or mode == MODE_ADD_SELECTED
end

function ns.IsValidApplyMode(mode)
    return mode == MODE_REPLACE_ALL or mode == MODE_ADD_ALL
        or mode == MODE_REPLACE_SELECTED or mode == MODE_ADD_SELECTED
end

function ns.GetApplyModeLabel(mode)
    if mode == MODE_ADD_ALL then
        return L.MODE_ADD_ALL
    elseif mode == MODE_REPLACE_SELECTED then
        return L.MODE_REPLACE_SELECTED
    elseif mode == MODE_ADD_SELECTED then
        return L.MODE_ADD_SELECTED
    end
    return L.MODE_REPLACE_ALL
end

local function listNames(entries)
    local names = {}
    for _, entry in ipairs(entries or {}) do
        if type(entry) == "string" then
            names[#names + 1] = entry
        elseif type(entry) == "table" then
            local value = entry.name or entry.channel or ""
            if value ~= "" then
                names[#names + 1] = value
            end
        end
    end
    return names
end
ns.ListNames = listNames

local function hasRequiredAPI(general)
    if not general then
        return false
    end
    if type(FCF_OpenNewWindow) ~= "function" or type(FCF_Close) ~= "function" then
        return false
    end
    if type(general.RemoveAllMessageGroups) ~= "function"
        or type(general.RemoveAllChannels) ~= "function"
        or type(general.AddMessageGroup) ~= "function"
        or type(general.AddChannel) ~= "function" then
        return false
    end
    return true
end

-- Collects the names of every active chat window, including General, built-in
-- and record-type windows. Used by add-only modes to decide whether a preset
-- name already exists and must be skipped.
local function collectActiveWindowNames()
    local names = {}
    local maxWindows = ns.GetMaxChatWindows()
    for id = 1, maxWindows do
        if ns.IsWindowActive(id) then
            local name = ns.SanitizeTabName(ns.GetChatWindowName(id))
            if name ~= "" then
                names[ns.Lower(name)] = name
            end
        end
    end
    return names
end

local function normalizeSelectedIndices(opts, totalTabs)
    local raw = opts.selectedIndices
    if raw == nil and opts.selectedIndex ~= nil then
        raw = { opts.selectedIndex }
    end
    if type(raw) ~= "table" or #raw == 0 then
        return nil, { L.ERR_NO_PRESET_SELECTED }
    end
    local indices, seen = {}, {}
    for _, value in ipairs(raw) do
        if type(value) ~= "number" or value < 1 or value > totalTabs or value % 1 ~= 0 then
            return nil, { L.ERR_NO_PRESET_SELECTED }
        end
        if not seen[value] then
            seen[value] = true
            indices[#indices + 1] = value
        end
    end
    table.sort(indices)
    if #indices == 0 then
        return nil, { L.ERR_NO_PRESET_SELECTED }
    end
    return indices, nil
end

-- Builds a plan without mutating any chat frame. Used by apply and by the
-- confirmation dialogs. opts.mode defaults to replace_all for backwards
-- compatibility. opts.selectedIndices is required for *_selected modes.
function ns.GetApplyPlan(config, opts)
    opts = opts or {}
    local mode = opts.mode or MODE_REPLACE_ALL
    if not ns.IsValidApplyMode(mode) then
        return nil, { L.ERR_INVALID_APPLY_MODE }
    end
    if type(config) ~= "table" then
        return nil, { L.ERR_NO_CONFIG }
    end
    local ok, errors, normalized = ns.ValidateDraft(config)
    if not ok then
        return nil, errors
    end

    local general = _G.ChatFrame1
    if not hasRequiredAPI(general) then
        return nil, { L.ERR_API_MISSING }
    end

    local reserved = ns.GetReservedChatWindows()
    local maxWindows = ns.GetMaxChatWindows()
    local available = math.max(0, maxWindows - reserved - ns.CountBuiltinExtraSlots())
    local current = ns.GetCurrentUserTabs()
    local keptCount = #current.kept
    local currentUserCount = #current.deletable + keptCount

    local selectedIndices = {}
    local targetTabs = {}
    if ns.IsSelectedMode(mode) then
        local indexErr
        selectedIndices, indexErr = normalizeSelectedIndices(opts, #normalized.tabs)
        if not selectedIndices then
            return nil, indexErr
        end
        for _, index in ipairs(selectedIndices) do
            targetTabs[#targetTabs + 1] = ns.DeepCopy(normalized.tabs[index])
        end
    else
        targetTabs = ns.DeepCopy(normalized.tabs)
    end

    local isAdd = ns.IsAddMode(mode)
    local deleteRemovable = mode == MODE_REPLACE_ALL or mode == MODE_REPLACE_SELECTED
    local updateGeneral = mode == MODE_REPLACE_ALL

    local tabsToCreate, skippedExisting = {}, {}
    if isAdd then
        local existingNames = collectActiveWindowNames()
        for _, tab in ipairs(targetTabs) do
            local key = ns.Lower(ns.Trim(tab.name))
            if existingNames[key] then
                skippedExisting[#skippedExisting + 1] = ns.DeepCopy(tab)
            else
                tabsToCreate[#tabsToCreate + 1] = ns.DeepCopy(tab)
                existingNames[key] = tab.name
            end
        end
    else
        tabsToCreate = targetTabs
    end

    local remaining
    if deleteRemovable then
        remaining = available - keptCount
        if #tabsToCreate > remaining then
            return nil, { string.format(L.ERR_CAPACITY_FMT, keptCount, #tabsToCreate, math.max(0, remaining)) }
        end
    else
        remaining = available - currentUserCount
        if #tabsToCreate > remaining then
            return nil, {
                string.format(
                    L.ERR_CAPACITY_ADD_FMT,
                    currentUserCount,
                    keptCount,
                    #tabsToCreate,
                    math.max(0, remaining)
                ),
            }
        end
    end

    normalized.revision = tonumber(config.revision) or normalized.revision or 0
    normalized.updatedAt = tonumber(config.updatedAt) or normalized.updatedAt or 0
    local globalChanges = ns.GetChatSettingsChanges(normalized)

    return {
        mode = mode,
        config = normalized,
        general = ns.DeepCopy(normalized.general),
        tabs = tabsToCreate,
        allTabs = ns.DeepCopy(normalized.tabs),
        targetTabs = ns.DeepCopy(targetTabs),
        selectedTabs = ns.IsSelectedMode(mode) and ns.DeepCopy(targetTabs) or {},
        selectedIndices = selectedIndices,
        skippedExisting = skippedExisting,
        revision = normalized.revision,
        reserved = reserved,
        maxWindows = maxWindows,
        available = available,
        remaining = remaining,
        deletable = deleteRemovable and ns.DeepCopy(current.deletable) or {},
        currentDeletable = ns.DeepCopy(current.deletable),
        currentUserCount = currentUserCount,
        kept = ns.DeepCopy(current.kept),
        updateGeneral = updateGeneral,
        deleteRemovable = deleteRemovable,
        globalChanges = globalChanges,
    }, nil
end

-- ---------------------------------------------------------------------------
-- Character-wide chat text settings (channel order and text colours)
-- ---------------------------------------------------------------------------

local COLOR_TOLERANCE = 0.0001

local function colorDiffers(info, color)
    if type(info) ~= "table" or type(color) ~= "table" then
        return false
    end
    local function near(a, b)
        return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= COLOR_TOLERANCE
    end
    return not (near(info.r, color.r) and near(info.g, color.g) and near(info.b, color.b))
end

local function findColorByName(map, name)
    if type(map) ~= "table" or type(name) ~= "string" then
        return nil
    end
    local exact = map[name]
    if exact ~= nil then
        return exact
    end
    local lower = ns.Lower(name)
    for key, value in pairs(map) do
        if type(key) == "string" and ns.Lower(key) == lower then
            return value
        end
    end
    return nil
end

-- Read-only preview of what ApplyChatSettings would change. Used by the
-- confirmation dialog without mutating any chat state.
function ns.GetChatSettingsChanges(settings)
    local changes = {
        channelOrder = false,
        colors = 0,
        channelColors = 0,
        additionalColors = 0,
    }
    if type(settings) ~= "table" then
        changes.anyColors = false
        changes.any = false
        return changes
    end
    if type(settings.channelOrder) == "table" then
        local current = ns.GetChannelOrder()
        local target = ns.ResolveChannelOrder(current, settings.channelOrder)
        for index = 1, #current do
            if ns.Lower(current[index]) ~= ns.Lower(target[index] or "") then
                changes.channelOrder = true
                break
            end
        end
    end
    if type(settings.colors) == "table" and type(ChatTypeInfo) == "table" then
        for typeName, color in pairs(settings.colors) do
            if colorDiffers(ChatTypeInfo[typeName], color) then
                changes.colors = changes.colors + 1
            end
        end
    end
    if type(settings.channelColors) == "table" and type(ChatTypeInfo) == "table" then
        for _, entry in ipairs(ns.GetOrderedChannelEntries()) do
            local color = findColorByName(settings.channelColors, entry.name)
            if color and colorDiffers(ChatTypeInfo["CHANNEL" .. tostring(entry.id)], color) then
                changes.channelColors = changes.channelColors + 1
            end
        end
    end
    if type(settings.additionalColors) == "table" and type(ChatAdditionalColors) == "table" then
        for typeName, color in pairs(settings.additionalColors) do
            if colorDiffers(ChatAdditionalColors[typeName], color) then
                changes.additionalColors = changes.additionalColors + 1
            end
        end
    end
    changes.anyColors = (changes.colors + changes.channelColors + changes.additionalColors) > 0
    changes.any = changes.channelOrder or changes.anyColors
    return changes
end

-- Applies character-wide chat text settings from a preset. Fields absent from
-- the preset (legacy presets) are left untouched. Never raises for missing
-- optional APIs; problems are recorded in stats.warnings. Returns statistics.
function ns.ApplyChatSettings(settings)
    local stats = {
        channelOrderChanged = false,
        channelOrderSwaps = 0,
        colorsChanged = 0,
        channelColorsChanged = 0,
        additionalColorsChanged = 0,
        warnings = {},
    }
    local function warn(code)
        stats.warnings[#stats.warnings + 1] = code
    end
    if type(settings) ~= "table" then
        stats.anyColors = false
        stats.any = false
        return stats
    end

    local orderedEntries = ns.GetOrderedChannelEntries()
    local currentNames = {}
    for index, entry in ipairs(orderedEntries) do
        currentNames[index] = entry.name
    end

    -- 1) Global channel order. The official Chat Settings drag handler swaps
    -- both the channel slots and their ChatTypeInfo CHANNEL<n> entries, so do
    -- the same. Channels in the preset but not joined here are ignored; live
    -- channels absent from the preset keep their relative order at the end.
    if type(settings.channelOrder) == "table" then
        local target = ns.ResolveChannelOrder(currentNames, settings.channelOrder)
        local swapAPI = type(C_ChatInfo) == "table" and type(C_ChatInfo.SwapChatChannelsByChannelIndex) == "function"
        if not swapAPI then
            warn("channel_order_api_missing")
        else
            for position = 1, #target do
                if ns.Lower(currentNames[position]) ~= ns.Lower(target[position]) then
                    local swapWith
                    for candidate = position + 1, #currentNames do
                        if ns.Lower(currentNames[candidate]) == ns.Lower(target[position]) then
                            swapWith = candidate
                            break
                        end
                    end
                    if swapWith then
                        local first, second = orderedEntries[position], orderedEntries[swapWith]
                        local ok, result = pcall(
                            C_ChatInfo.SwapChatChannelsByChannelIndex,
                            first.id,
                            second.id
                        )
                        if not ok or result == false then
                            warn("channel_order_failed")
                            break
                        end
                        if type(ChatTypeInfo) == "table" then
                            local firstKey = "CHANNEL" .. tostring(first.id)
                            local secondKey = "CHANNEL" .. tostring(second.id)
                            ChatTypeInfo[firstKey], ChatTypeInfo[secondKey] =
                                ChatTypeInfo[secondKey], ChatTypeInfo[firstKey]
                        end
                        first.name, second.name = second.name, first.name
                        currentNames[position], currentNames[swapWith] =
                            currentNames[swapWith], currentNames[position]
                        stats.channelOrderSwaps = stats.channelOrderSwaps + 1
                    end
                end
            end
            -- Compare the resulting order with the intended order.
            for position = 1, #target do
                if ns.Lower(currentNames[position]) ~= ns.Lower(target[position]) then
                    stats.channelOrderChanged = true
                    break
                end
            end
            stats.channelOrderChanged = stats.channelOrderChanged or stats.channelOrderSwaps > 0
        end
    end

    -- 2) Channel text colours, keyed by channel name. Resolve the current
    -- CHANNEL<n> slot after any reordering above.
    if type(settings.channelColors) == "table" then
        if type(ChatTypeInfo) ~= "table" or type(ChangeChatColor) ~= "function" then
            warn("chat_color_api_missing")
        else
            for _, entry in ipairs(orderedEntries) do
                local color = findColorByName(settings.channelColors, entry.name)
                local key = "CHANNEL" .. tostring(entry.id)
                local info = ChatTypeInfo[key]
                if color and type(info) == "table" and colorDiffers(info, color) then
                    local ok = pcall(ChangeChatColor, key, color.r, color.g, color.b)
                    if ok then
                        stats.channelColorsChanged = stats.channelColorsChanged + 1
                    else
                        warn("chat_color_failed")
                    end
                end
            end
        end
    end

    -- 3) Message-type text colours.
    if type(settings.colors) == "table" then
        if type(ChatTypeInfo) ~= "table" or type(ChangeChatColor) ~= "function" then
            warn("chat_color_api_missing")
        else
            for typeName, color in pairs(settings.colors) do
                local info = ChatTypeInfo[typeName]
                if type(info) == "table" and colorDiffers(info, color) then
                    local ok = pcall(ChangeChatColor, typeName, color.r, color.g, color.b)
                    if ok then
                        stats.colorsChanged = stats.colorsChanged + 1
                    else
                        warn("chat_color_failed")
                    end
                end
            end
        end
    end

    -- 4) Additional chat colours (e.g. DISCORD_PLAYER_NAME).
    if type(settings.additionalColors) == "table" then
        if type(ChatAdditionalColors) ~= "table" or type(ChangeChatColor) ~= "function" then
            warn("chat_color_api_missing")
        else
            for typeName, color in pairs(settings.additionalColors) do
                local info = ChatAdditionalColors[typeName]
                if type(info) == "table" and colorDiffers(info, color) then
                    local ok = pcall(ChangeChatColor, typeName, color.r, color.g, color.b)
                    if ok then
                        stats.additionalColorsChanged = stats.additionalColorsChanged + 1
                    else
                        warn("chat_color_failed")
                    end
                end
            end
        end
    end

    stats.anyColors =
        (stats.colorsChanged + stats.channelColorsChanged + stats.additionalColorsChanged) > 0
    stats.any = stats.channelOrderChanged or stats.anyColors
    return stats
end

-- Captures the previous layout for rollback of replace modes. Protected tabs
-- are excluded because applying never changes them.
function ns.BuildRollbackSnapshot(plan)
    local general = _G.ChatFrame1
    if not general or type(general.RemoveAllMessageGroups) ~= "function" then
        return nil
    end
    local snapshot = {
        general = ns.CaptureFrameSpec(1),
        tabs = {},
        chatSettings = ns.CaptureChatSettings(),
    }
    local current = ns.GetCurrentUserTabs()
    for _, entry in ipairs(current.deletable) do
        local spec = ns.CaptureFrameSpec(entry.id)
        snapshot.tabs[#snapshot.tabs + 1] = {
            name = entry.name ~= "" and entry.name or ns.TruncateUTF8(ns.GetChatWindowName(entry.id), ns.MAX_TAB_NAME_BYTES),
            messages = spec.messages,
            channels = spec.channels,
        }
    end
    return snapshot
end

-- Applies messages and channels to one frame. Returns:
--   { messages = <enabled count>, channels = <enabled count>, unavailable = {...} }
-- Raises an error if the frame cannot accept all requested message groups.
function ns.SetFrameSpec(frame, spec, failureSink, label)
    if not frame then
        error("ChatTabPresets: missing chat frame")
    end
    label = label or (L.GENERAL_SHORT_LABEL or "General")

    frame:RemoveAllMessageGroups()
    frame:RemoveAllChannels()

    local stats = { messages = 0, channels = 0, unavailable = {} }

    for _, group in ipairs(spec.messages or {}) do
        if ns.IsValidMessageGroup(group) then
            frame:AddMessageGroup(group)
        end
    end

    -- Verify message groups synchronously against the Lua-side list (no C-side
    -- update delay). ContainsMessageGroup is part of the 12.x ChatFrameMixin.
    local missing = {}
    for _, group in ipairs(spec.messages or {}) do
        if ns.IsValidMessageGroup(group) then
            local present
            if type(frame.ContainsMessageGroup) == "function" then
                present = frame:ContainsMessageGroup(group)
            else
                present = ns.ArrayContains(ns.GetWindowMessages(frame:GetID()), group)
            end
            if present then
                stats.messages = stats.messages + 1
            else
                missing[#missing + 1] = group
            end
        end
    end
    if #missing > 0 then
        error(string.format(L.ERR_VERIFY_MESSAGES_FMT, label, table.concat(missing, ", ")))
    end

    for _, channel in ipairs(spec.channels or {}) do
        -- Only channels the character has actually joined can be displayed.
        -- GetChannelName returns 0/nil for unjoined channels; some client
        -- builds also make AddChannel return 0 (truthy in Lua), so presence is
        -- checked on both sides of AddChannel.
        local canAdd = true
        if type(GetChannelName) == "function" then
            local idOk, channelId = pcall(GetChannelName, channel)
            if idOk and type(channelId) == "number" and channelId <= 0 then
                canAdd = false
            end
        end

        local present = false
        if canAdd then
            local ok, result = pcall(function()
                return frame:AddChannel(channel)
            end)
            if not ok then
                error(string.format("ChatTabPresets: AddChannel('%s') failed: %s", channel, tostring(result)))
            end
            if type(frame.ContainsChannel) == "function" then
                present = frame:ContainsChannel(channel) == true
            else
                present = result ~= nil and result ~= false
                if present and type(result) == "number" and result <= 0 then
                    present = false
                end
            end
            if present and type(GetChannelName) == "function" then
                local idOk, channelId = pcall(GetChannelName, channel)
                if idOk and type(channelId) == "number" and channelId <= 0 then
                    present = false
                end
            end
        end

        if present then
            stats.channels = stats.channels + 1
        else
            local unavailable = { tab = label, channel = channel }
            stats.unavailable[#stats.unavailable + 1] = unavailable
            if failureSink then
                failureSink[#failureSink + 1] = unavailable
            end
        end
    end

    return stats
end

-- Closes a user-created chat window and makes sure the client records it as
-- no longer shown. A minimized window can skip the usual HideUIPanel path, so
-- maximize first, close, and explicitly clear the shown flag.
function ns.CloseChatWindow(frame)
    if not frame then
        return false
    end
    local id = frame:GetID()
    if frame.minimized and type(FCF_MaximizeFrame) == "function" then
        pcall(FCF_MaximizeFrame, frame)
    end
    FCF_Close(frame)
    if type(SetChatWindowShown) == "function" then
        pcall(SetChatWindowShown, id, false)
    end
    frame.minimized = false
    if frame.minFrame and type(frame.minFrame.Hide) == "function" then
        pcall(frame.minFrame.Hide, frame.minFrame)
    end
    return not ns.IsWindowActive(id)
end

-- Selects any still-active chat frame, restoring all legacy selection globals.
local function selectFrame(frame)
    if type(frame) ~= "table" then
        return
    end
    local ok = false
    if type(FCF_SelectDockFrame) == "function" and frame.isDocked ~= false then
        ok = pcall(FCF_SelectDockFrame, frame)
    end
    if not ok and type(FCFDock_SelectWindow) == "function" and type(GENERAL_CHAT_DOCK) == "table"
        and frame.isDocked then
        pcall(FCFDock_SelectWindow, GENERAL_CHAT_DOCK, frame)
    end
    SELECTED_CHAT_FRAME = frame
    if frame.isDocked ~= false then
        SELECTED_DOCK_FRAME = frame
    end
    if type(frame.GetID) == "function" then
        CURRENT_CHAT_FRAME_ID = frame:GetID()
    end
end

local function selectGeneral(general)
    local ok = false
    if type(FCF_SelectDockFrame) == "function" then
        ok = pcall(FCF_SelectDockFrame, general)
    end
    if not ok and type(FCFDock_SelectWindow) == "function" and type(GENERAL_CHAT_DOCK) == "table" then
        pcall(FCFDock_SelectWindow, GENERAL_CHAT_DOCK, general)
    end
    SELECTED_DOCK_FRAME = general
    SELECTED_CHAT_FRAME = general
    if type(DEFAULT_CHAT_FRAME) == "table" and type(DEFAULT_CHAT_FRAME.GetID) == "function" then
        CURRENT_CHAT_FRAME_ID = DEFAULT_CHAT_FRAME:GetID()
    end
end

local function activeRemovableTabs()
    return ns.GetCurrentUserTabs().deletable
end

-- Best-effort restoration for replace modes. Protected tabs are never closed.
-- Returns true on success; false, message on failure.
function ns.RestoreBackup(snapshot)
    if not snapshot then
        return false, "missing rollback snapshot"
    end
    local general = _G.ChatFrame1
    if not hasRequiredAPI(general) then
        return false, L.ERR_API_MISSING
    end

    local ok, err = pcall(function()
        for _, entry in ipairs(activeRemovableTabs()) do
            local frame = ns.GetChatFrameByID(entry.id)
            if frame then
                if not ns.CloseChatWindow(frame) then
                    error(string.format(L.ERR_CLOSE_FAILED_FMT, entry.name))
                end
            end
        end

        local failures = {}
        ns.SetFrameSpec(general, snapshot.general, failures, L.GENERAL_SHORT_LABEL)

        for _, tab in ipairs(snapshot.tabs or {}) do
            local name = ns.TruncateUTF8(ns.SanitizeTabName(tab.name), ns.MAX_TAB_NAME_BYTES)
            if name == "" then
                name = ns.isChinese and "标签页" or "Tab"
            end
            local frame = FCF_OpenNewWindow(name, true)
            if not frame then
                error(string.format(L.ERR_RESTORE_TAB_FMT, name))
            end
            if type(FCF_SetWindowName) == "function" then
                pcall(FCF_SetWindowName, frame, name)
            end
            if type(FCF_SetChatWindowFontSize) == "function" and type(CHAT_FRAME_DEFAULT_FONT_SIZE) == "number" then
                pcall(FCF_SetChatWindowFontSize, nil, frame, CHAT_FRAME_DEFAULT_FONT_SIZE)
            end
            ns.SetFrameSpec(frame, tab, failures, name)
        end

        if snapshot.chatSettings then
            ns.ApplyChatSettings(snapshot.chatSettings)
        end
        selectGeneral(general)
    end)

    if not ok then
        return false, tostring(err)
    end
    return true, nil
end

-- Rollback for add-only modes: only close tabs created by this apply attempt.
-- Existing tabs and General are never touched. Restores the previous selection
-- when possible.
function ns.RollbackAddedTabs(createdIds, originalSelected)
    local ok, err = pcall(function()
        for i = #(createdIds or {}), 1, -1 do
            local id = createdIds[i]
            local frame = ns.GetChatFrameByID(id)
            if frame and ns.IsWindowActive(id) then
                if not ns.CloseChatWindow(frame) then
                    error(string.format(L.ERR_CLOSE_FAILED_FMT, ns.GetChatWindowName(id)))
                end
            end
        end
        local general = _G.ChatFrame1
        local selectedId = originalSelected and ns.GetWindowID(originalSelected)
        if type(originalSelected) == "table" and selectedId and ns.IsWindowActive(selectedId) then
            selectFrame(originalSelected)
        elseif general then
            selectGeneral(general)
        end
    end)
    if not ok then
        return false, tostring(err)
    end
    return true, nil
end

-- Applies config to the current character. Does not write SavedVariables and
-- does not show UI. opts.mode defaults to replace_all; selected modes require
-- opts.selectedIndices (or opts.selectedIndex). Returns a result table.
function ns.ApplyConfig(config, opts)
    opts = opts or {}
    if ns.InCombatLockdown() and not opts.allowCombat then
        return { ok = false, deferred = true, reason = "combat" }
    end
    if not ns.IsChatReadyForMutation() then
        return {
            ok = false,
            stage = "preflight",
            errors = { L.ERR_NOT_READY },
            error = L.ERR_NOT_READY,
        }
    end

    local plan, errors = ns.GetApplyPlan(config, opts)
    if not plan then
        return {
            ok = false,
            stage = "preflight",
            errors = errors or { L.ERR_API_MISSING },
            error = table.concat(errors or { L.ERR_API_MISSING }, "\n"),
        }
    end

    local mode = plan.mode
    local isAdd = ns.IsAddMode(mode)
    local general = _G.ChatFrame1
    local failures = {}
    local generalStats
    local createdNames = {}
    local createdIds = {}
    local originalSelected
    if isAdd then
        originalSelected = ns.GetSelectedChatFrame()
    end
    local snapshot = plan.deleteRemovable and ns.BuildRollbackSnapshot(plan) or nil
    -- Global chat text settings are character-wide, so even add-only modes
    -- take a snapshot to undo them if applying fails midway.
    local chatSettingsSnapshot = ns.CaptureChatSettings()
    local chatSettingsStats

    local debugTrace
    local function errorHandler(message)
        if debug and type(debug.traceback) == "function" then
            debugTrace = debug.traceback(message, 2)
        end
        return tostring(message)
    end

    local ok, err = xpcall(function()
        -- 1) Replace modes close every removable user tab. Kept/protected tabs
        -- and reserved/built-in windows are never touched. Add modes delete
        -- nothing at all.
        if plan.deleteRemovable then
            for _, entry in ipairs(activeRemovableTabs()) do
                local frame = ns.GetChatFrameByID(entry.id)
                if not frame then
                    error(string.format(L.ERR_CLOSE_FAILED_FMT, entry.name))
                end
                if not ns.CloseChatWindow(frame) then
                    error(string.format(L.ERR_CLOSE_FAILED_FMT, entry.name))
                end
            end
        end

        -- 2) Only replace_all rewrites the original General tab. Other modes
        -- leave its name, position, messages and channels completely alone.
        if plan.updateGeneral then
            generalStats = ns.SetFrameSpec(general, plan.general, failures, L.GENERAL_SHORT_LABEL)
        end

        -- 3) Create target tabs in order. noDefaultChannels=true is essential:
        -- otherwise FCF_OpenNewWindow would add SAY/YELL/GUILD/... itself.
        for _, tab in ipairs(plan.tabs) do
            local frame = FCF_OpenNewWindow(tab.name, true)
            if not frame then
                error(string.format(L.ERR_CREATE_FAILED_FMT, tab.name))
            end
            local frameId = ns.GetWindowID(frame)
            if frameId then
                createdIds[#createdIds + 1] = frameId
            end
            if type(FCF_SetWindowName) == "function" then
                local named, nameErr = pcall(FCF_SetWindowName, frame, tab.name)
                if not named then
                    error(string.format("ChatTabPresets: could not name tab '%s': %s", tab.name, tostring(nameErr)))
                end
            end
            if type(FCF_SetChatWindowFontSize) == "function" and type(CHAT_FRAME_DEFAULT_FONT_SIZE) == "number" then
                pcall(FCF_SetChatWindowFontSize, nil, frame, CHAT_FRAME_DEFAULT_FONT_SIZE)
            end
            ns.SetFrameSpec(frame, tab, failures, tab.name)
            createdNames[#createdNames + 1] = tab.name
        end

        -- 4) Verify the final shape before declaring success.
        local afterUser = ns.GetCurrentUserTabs()
        local actual = #afterUser.deletable + #afterUser.kept
        local expected
        if plan.deleteRemovable then
            expected = #plan.kept + #plan.tabs
        else
            expected = plan.currentUserCount + #plan.tabs
        end
        if actual ~= expected then
            error(string.format(L.ERR_VERIFY_TAB_COUNT_FMT, expected, actual))
        end

        -- 4b) Restore character-wide chat text settings (channel order and
        -- message/channel colours) for every apply mode. Legacy presets do not
        -- carry these fields, so ApplyChatSettings leaves everything alone.
        chatSettingsStats = ns.ApplyChatSettings(plan.config)

        -- 5) Replace modes end on General. Add modes preserve the previously
        -- selected chat tab (FCF_OpenNewWindow selected the newest tab).
        if plan.deleteRemovable then
            selectGeneral(general)
        else
            local selectedId = originalSelected and ns.GetWindowID(originalSelected)
            if type(originalSelected) == "table" and selectedId and ns.IsWindowActive(selectedId) then
                selectFrame(originalSelected)
            else
                selectGeneral(general)
            end
        end
    end, errorHandler)

    if not ok then
        local rollbackOk, rollbackErr
        if plan.deleteRemovable then
            rollbackOk, rollbackErr = ns.RestoreBackup(snapshot)
        else
            rollbackOk, rollbackErr = ns.RollbackAddedTabs(createdIds, originalSelected)
            if chatSettingsSnapshot then
                ns.ApplyChatSettings(chatSettingsSnapshot)
            end
        end
        return {
            ok = false,
            stage = "apply",
            mode = mode,
            error = tostring(err),
            debugError = debugTrace,
            rolledBack = rollbackOk == true,
            rollbackError = rollbackErr,
            deleted = listNames(plan.deletable),
            kept = listNames(plan.kept),
            skippedExisting = listNames(plan.skippedExisting),
            unavailable = failures,
        }
    end

    local unavailable = {}
    for _, item in ipairs(failures or {}) do
        unavailable[#unavailable + 1] = item
    end

    return {
        ok = true,
        stage = "done",
        mode = mode,
        revision = plan.revision,
        generalUpdated = plan.updateGeneral == true,
        general = {
            messages = generalStats and generalStats.messages or 0,
            channels = generalStats and generalStats.channels or 0,
        },
        deleted = listNames(plan.deletable),
        kept = listNames(plan.kept),
        created = createdNames,
        skippedExisting = listNames(plan.skippedExisting),
        selected = listNames(plan.selectedTabs),
        unavailable = unavailable,
        chatSettings = chatSettingsStats,
    }
end

-- Applies and records character state in the database. UI code should call
-- ns.RequestApply (Main.lua) rather than this directly, so it can handle
-- combat deferral and dialogs consistently.
function ns.ApplyAndRecord(config, opts)
    local result = ns.ApplyConfig(config, opts)
    if result.ok then
        ns.RecordApplied(result.revision or (config and config.revision) or 0, result)
    end
    return result
end
