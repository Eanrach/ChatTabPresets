-- ChatTabPresets - events, onboarding, apply request flow and slash commands

local addonName, ns = ...

local L = ns.L

-- ---------------------------------------------------------------------------
-- Chat output
-- ---------------------------------------------------------------------------

local function chatPrint(text)
    local message = "|cffd8b45a" .. L.CHAT_PREFIX .. "|r: " .. tostring(text)
    if type(DEFAULT_CHAT_FRAME) == "table" and type(DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        local ok = pcall(DEFAULT_CHAT_FRAME.AddMessage, DEFAULT_CHAT_FRAME, message)
        if ok then
            return
        end
    end
    if type(print) == "function" then
        print(message)
    end
end
ns.Println = chatPrint

local function joinNames(entries)
    local names = {}
    for _, entry in ipairs(entries or {}) do
        if type(entry) == "string" then
            names[#names + 1] = entry
        elseif type(entry) == "table" and type(entry.name) == "string" then
            names[#names + 1] = entry.name
        end
    end
    return table.concat(names, L.LIST_SEPARATOR)
end
ns.JoinNames = joinNames

-- ---------------------------------------------------------------------------
-- Apply request flow
-- ---------------------------------------------------------------------------

function ns.BuildEffectsText(plan)
    local mode = plan.mode or "replace_all"
    local keptNames = joinNames(plan.kept)
    local keptLine = ""
    if keptNames ~= "" then
        keptLine = "\n" .. string.format(L.ASK_KEPT_LINE_FMT, keptNames)
    end
    local globalLines = {}
    local changes = plan.globalChanges
    if type(changes) == "table" then
        if changes.channelOrder then
            globalLines[#globalLines + 1] = L.APPLY_GLOBAL_ORDER
        end
        local colorCount = (changes.colors or 0) + (changes.channelColors or 0) + (changes.additionalColors or 0)
        if colorCount > 0 then
            globalLines[#globalLines + 1] = string.format(L.APPLY_GLOBAL_COLORS_FMT, colorCount)
        end
    end

    local function insertGlobalLines(text)
        if #globalLines == 0 then
            return text
        end
        local lastNewline = text:match(".*()\n")
        if lastNewline and text:sub(lastNewline + 1) == L.PLAN_DO_NOT_CLOSE then
            return text:sub(1, lastNewline) .. table.concat(globalLines, "\n") .. "\n" .. L.PLAN_DO_NOT_CLOSE
        end
        return text .. "\n" .. table.concat(globalLines, "\n")
    end

    if mode == "replace_all" then
        local text = string.format(L.APPLY_CONFIRM_BODY, #(plan.deletable or {}), #(plan.tabs or {}), keptLine)
        return insertGlobalLines((text:gsub("^%s+", "")))
    elseif mode == "replace_selected" then
        local selectedNames = joinNames(plan.tabs)
        local text = string.format(
            L.APPLY_SELECTED_REPLACE_BODY,
            #(plan.deletable or {}),
            selectedNames,
            keptLine
        )
        return insertGlobalLines((text:gsub("^%s+", "")))
    end

    -- Add-only modes (add_all / add_selected).
    local lines = {}
    lines[#lines + 1] = L.APPLY_ADD_HEADER
    if plan.tabs and #plan.tabs > 0 then
        lines[#lines + 1] = string.format(L.APPLY_ADD_WILL_ADD_FMT, #plan.tabs, joinNames(plan.tabs))
    else
        lines[#lines + 1] = L.APPLY_ADD_NONE
    end
    if plan.skippedExisting and #plan.skippedExisting > 0 then
        lines[#lines + 1] = string.format(
            L.APPLY_ADD_SKIP_FMT,
            #plan.skippedExisting,
            joinNames(plan.skippedExisting)
        )
    end
    lines[#lines + 1] = L.APPLY_ADD_UNTOUCHED
    for _, line in ipairs(globalLines) do
        lines[#lines + 1] = line
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = L.PLAN_DO_NOT_CLOSE
    return table.concat(lines, "\n")
end

local function buildResultBody(result)
    local lines = {}
    if result.ok then
        local mode = result.mode or "replace_all"
        if mode ~= "replace_all" then
            lines[#lines + 1] = string.format(L.RESULT_MODE_FMT, ns.GetApplyModeLabel(mode))
        end
        if result.generalUpdated then
            lines[#lines + 1] = string.format(
                L.RESULT_APPLIED_GENERAL_FMT,
                result.general and result.general.messages or 0,
                result.general and result.general.channels or 0
            )
        else
            lines[#lines + 1] = L.RESULT_GENERAL_UNCHANGED
        end

        local isAdd = mode == "add_all" or mode == "add_selected"
        if isAdd then
            if result.created and #result.created > 0 then
                lines[#lines + 1] = string.format(L.RESULT_ADDED_FMT, #result.created, joinNames(result.created))
            else
                lines[#lines + 1] = L.RESULT_ADDED_NONE
            end
            if result.skippedExisting and #result.skippedExisting > 0 then
                lines[#lines + 1] = string.format(
                    L.RESULT_SKIPPED_EXISTING_FMT,
                    #result.skippedExisting,
                    joinNames(result.skippedExisting)
                )
            end
            lines[#lines + 1] = L.RESULT_EXISTING_UNTOUCHED
            if result.kept and #result.kept > 0 then
                lines[#lines + 1] = string.format(L.RESULT_KEPT_FMT, joinNames(result.kept))
            end
        else
            if result.kept and #result.kept > 0 then
                lines[#lines + 1] = string.format(L.RESULT_KEPT_FMT, joinNames(result.kept))
            else
                lines[#lines + 1] = L.RESULT_KEPT_NONE
            end
            if result.deleted and #result.deleted > 0 then
                lines[#lines + 1] = string.format(L.RESULT_DELETED_FMT, #result.deleted, joinNames(result.deleted))
            else
                lines[#lines + 1] = L.RESULT_DELETED_NONE
            end
            if result.created and #result.created > 0 then
                lines[#lines + 1] = string.format(L.RESULT_CREATED_FMT, #result.created, joinNames(result.created))
            else
                lines[#lines + 1] = L.RESULT_CREATED_NONE
            end
        end

        local chatSettings = result.chatSettings
        if type(chatSettings) == "table" then
            if chatSettings.channelOrderChanged then
                lines[#lines + 1] = L.RESULT_GLOBAL_ORDER
            end
            local colorCount = (chatSettings.colorsChanged or 0)
                + (chatSettings.channelColorsChanged or 0)
                + (chatSettings.additionalColorsChanged or 0)
            if colorCount > 0 then
                lines[#lines + 1] = string.format(L.RESULT_GLOBAL_COLORS_FMT, colorCount)
            end
            if type(chatSettings.warnings) == "table" and #chatSettings.warnings > 0 then
                lines[#lines + 1] = L.RESULT_GLOBAL_WARNINGS
            end
        end

        if result.unavailable and #result.unavailable > 0 then
            lines[#lines + 1] = ""
            lines[#lines + 1] = L.RESULT_UNAVAIL_HEADER
            for _, item in ipairs(result.unavailable) do
                lines[#lines + 1] = string.format(L.RESULT_UNAVAIL_LINE_FMT, item.tab or "?", item.channel or "?")
            end
        end
    else
        if result.stage == "preflight" then
            lines[#lines + 1] = L.RESULT_PREFLIGHT_NOTE
            if result.error and result.error ~= "" then
                lines[#lines + 1] = ""
                lines[#lines + 1] = result.error
            end
        else
            lines[#lines + 1] = string.format(L.RESULT_ERROR_FMT, result.error or "unknown error")
            if result.rollbackError then
                lines[#lines + 1] = ""
                lines[#lines + 1] = string.format(L.RESULT_ROLLBACK_FAILED_FMT, tostring(result.rollbackError))
            elseif result.rolledBack then
                lines[#lines + 1] = ""
                lines[#lines + 1] = L.RESULT_ROLLED_BACK
            end
        end
        lines[#lines + 1] = ""
        lines[#lines + 1] = L.RESULT_HINT
    end
    return table.concat(lines, "\n")
end

function ns.ShowApplyResult(result)
    ns.lastResult = result
    if not result or not ns.UI then
        return
    end
    local title = result.ok and L.APPLY_OK_TITLE or L.APPLY_FAILED_TITLE
    if result.ok and result.unavailable and #result.unavailable > 0 then
        title = L.APPLY_OK_WARN_TITLE
    end
    ns.UI:ShowMessage(title, buildResultBody(result))
    if result.ok then
        chatPrint(L.CHAT_APPLIED)
    else
        chatPrint(L.CHAT_APPLY_FAILED)
    end
end

function ns.ProcessPendingApply()
    local pending = ns.pendingApply
    if not pending then
        return nil
    end
    if ns.InCombatLockdown() then
        return nil
    end
    ns.pendingApply = nil
    local result = ns.ApplyAndRecord(pending.config, pending.opts)
    if result.deferred then
        ns.pendingApply = pending
        return nil
    end
    ns.ShowApplyResult(result)
    return result
end

-- Called only after the user explicitly said "apply" (or typed /ctp apply).
-- Handles combat deferral, closes the editor, runs the apply and shows a
-- result dialog. Marks this character as prompted because the user has now
-- made an explicit choice.
function ns.RequestApply(config, opts)
    opts = opts or {}
    if type(config) ~= "table" then
        config = ns.EnsureDB().config
    end
    if type(config) ~= "table" then
        if ns.UI then
            ns.UI:ShowMessage(L.CANNOT_APPLY_TITLE, L.ERR_NO_CONFIG)
        end
        return { ok = false, stage = "preflight", error = L.ERR_NO_CONFIG }
    end

    -- Never start a destructive apply before chat settings have loaded. The
    -- first-load flow waits for readiness; this also covers /ctp used in the
    -- first seconds after login or a reload.
    if not ns.IsChatReadyForMutation() then
        if ns.UI then
            ns.UI:ShowMessage(L.NOT_READY_TITLE, L.NOT_READY_BODY)
        end
        return { ok = false, stage = "preflight", error = L.ERR_NOT_READY }
    end

    -- A new explicit apply supersedes any earlier queued apply (e.g. the user
    -- queued one in combat and then confirmed a newer mode before it ran).
    ns.pendingApply = nil
    ns.MarkPrompted()
    if ns.UI and ns.UI.HideConfig then
        ns.UI:HideConfig()
    end

    if ns.InCombatLockdown() and not opts.allowCombat then
        ns.pendingApply = {
            config = ns.DeepCopy(config),
            opts = ns.DeepCopy(opts),
        }
        if ns.UI then
            ns.UI:ShowMessage(L.APPLY_QUEUED_TITLE, L.APPLY_QUEUED_BODY)
        end
        chatPrint(L.CHAT_QUEUED)
        return { ok = false, deferred = true, reason = "combat" }
    end

    local result = ns.ApplyAndRecord(config, opts)
    if result.deferred then
        ns.pendingApply = {
            config = ns.DeepCopy(config),
            opts = ns.DeepCopy(opts),
        }
        if ns.UI then
            ns.UI:ShowMessage(L.APPLY_QUEUED_TITLE, L.APPLY_QUEUED_BODY)
        end
        chatPrint(L.CHAT_QUEUED)
        return result
    end
    ns.ShowApplyResult(result)
    return result
end

-- Asks whether to apply a preset that was just saved/extracted. Marks the
-- character as prompted because the user is being asked right now.
function ns.AskApplyAfterSave(config, opts)
    opts = opts or {}
    ns.MarkPrompted()
    local plan, errors = ns.GetApplyPlan(config)
    if not plan then
        if ns.UI then
            ns.UI:ShowMessage(
                L.CANNOT_APPLY_TITLE,
                string.format(L.CANNOT_APPLY_BODY, table.concat(errors or { "?" }, "\n"))
            )
        end
        if opts.onLater then
            opts.onLater()
        end
        return
    end

    local intro = opts.intro or L.ASK_AFTER_SAVE_INTRO_FMT
    local body = intro .. "\n\n" .. ns.BuildEffectsText(plan)
    local function later()
        if opts.onLater then
            opts.onLater()
        end
        chatPrint(L.CHAT_LATER)
    end

    ns.UI:ShowDialog({
        title = L.ASK_APPLY_TITLE,
        body = body,
        width = 610,
        height = 430,
        buttons = {
            {
                text = L.BTN_APPLY_NOW,
                primary = true,
                onClick = function()
                    ns.RequestApply(config, { source = opts.source or "save" })
                end,
            },
            {
                text = L.BTN_LATER,
                onClick = later,
            },
        },
        onClose = later,
    })
end

-- Called by the four apply buttons in the configuration window. Validates the
-- current draft, previews the exact effects for the chosen mode, asks for
-- confirmation, then on confirm saves the draft (only bumping the revision if
-- content changed) and applies it. Cancelling saves/applies nothing.
function ns.ConfirmDraftApply(draft, mode, selectedKey, opts)
    opts = opts or {}
    mode = mode or "replace_all"
    ns.EnsureDB()
    if not ns.IsChatReadyForMutation() then
        if ns.UI then
            ns.UI:ShowMessage(L.NOT_READY_TITLE, L.NOT_READY_BODY)
        end
        return nil
    end

    local ok, errors, normalized = ns.ValidateDraft(draft)
    if not ok then
        if ns.UI then
            ns.UI:ShowMessage(
                L.SAVE_FAILED_TITLE,
                string.format(L.SAVE_FAILED_BODY, table.concat(errors or { "?" }, "\n"))
            )
        end
        return nil
    end

    local applyOpts = { mode = mode, source = "config-button" }
    if ns.IsSelectedMode(mode) then
        if type(selectedKey) ~= "number" then
            if ns.UI then
                ns.UI:ShowMessage(L.CANNOT_APPLY_TITLE, L.ERR_NO_PRESET_SELECTED)
            end
            return nil
        end
        applyOpts.selectedIndices = { selectedKey }
    end

    local plan, planErrors = ns.GetApplyPlan(normalized, applyOpts)
    if not plan then
        if ns.UI then
            ns.UI:ShowMessage(
                L.CANNOT_APPLY_TITLE,
                string.format(L.CANNOT_APPLY_BODY, table.concat(planErrors or { "?" }, "\n"))
            )
        end
        return nil
    end
    if ns.IsAddMode(mode) and #(plan.tabs or {}) == 0
        and not (plan.globalChanges and plan.globalChanges.any) then
        if ns.UI then
            ns.UI:ShowMessage(L.NO_ADDITIONS_TITLE, L.NO_ADDITIONS_BODY)
        end
        return nil
    end

    local body = L.CONFIRM_APPLY_INTRO .. "\n\n" .. ns.BuildEffectsText(plan)
    local function cancel()
        if opts.onCancel then
            opts.onCancel()
        end
    end

    ns.UI:ShowDialog({
        title = string.format(L.CONFIRM_APPLY_TITLE_FMT, ns.GetApplyModeLabel(mode)),
        body = body,
        width = 620,
        height = 440,
        buttons = {
            {
                text = L.BTN_CONFIRM_APPLY,
                primary = true,
                onClick = function()
                    local saved, saveErrors = ns.SaveConfigIfChanged(draft)
                    if not saved then
                        ns.UI:ShowMessage(
                            L.SAVE_FAILED_TITLE,
                            string.format(L.SAVE_FAILED_BODY, table.concat(saveErrors or { "?" }, "\n"))
                        )
                        return
                    end
                    ns.RequestApply(saved, applyOpts)
                end,
            },
            {
                text = L.BTN_CANCEL,
                onClick = cancel,
            },
        },
        onClose = cancel,
    })
    return plan
end

-- ---------------------------------------------------------------------------
-- Onboarding and per-character prompt
-- ---------------------------------------------------------------------------

function ns.ShowOnboarding()
    ns.autoFlowDone = true
    ns.UI:ShowDialog({
        title = L.ONBOARDING_TITLE,
        body = L.ONBOARDING_BODY,
        width = 620,
        height = 410,
        buttons = {
            { text = L.BTN_EXTRACT_NOW, primary = true, onClick = function() ns.OnOnboardingExtract() end },
            { text = L.BTN_MANUAL_SETUP, onClick = function() ns.OnOnboardingManual() end },
            { text = L.BTN_LATER_SHORT, onClick = function() ns.OnOnboardingLater() end },
        },
        onClose = function() ns.OnOnboardingLater() end,
    })
end

function ns.OnOnboardingManual()
    ns.UI:OpenConfig()
end

function ns.OnOnboardingLater()
    local db = ns.EnsureDB()
    db.onboardingDismissed = true
    chatPrint(L.CHAT_ONBOARDING_LATER)
end

function ns.OnOnboardingExtract()
    local draft, meta, err = ns.ExtractCurrentLayout()
    if not draft then
        ns.UI:ShowMessage(
            L.EXTRACT_FAILED_TITLE,
            string.format(L.EXTRACT_FAILED_BODY, err or "?"),
            function() ns.ShowOnboarding() end
        )
        return
    end
    local saved, saveErr = ns.SaveConfig(draft)
    if not saved then
        ns.UI:ShowMessage(
            L.SAVE_FAILED_TITLE,
            string.format(L.SAVE_FAILED_BODY, table.concat(saveErr or { "?" }, "\n")),
            function() ns.ShowOnboarding() end
        )
        return
    end
    ns.MarkPrompted()
    local skippedText = ""
    if meta and meta.skipped and #meta.skipped > 0 then
        skippedText = "\n• " .. joinNames(meta.skipped)
    end
    local intro = string.format(
        L.ASK_AFTER_EXTRACT_INTRO_FMT,
        #draft.tabs,
        meta and meta.protectedCount or 0,
        skippedText
    )
    ns.AskApplyAfterSave(saved, {
        intro = intro,
        source = "onboarding-extract",
    })
end

-- Automatic login prompt shown when the live tab layout differs from the
-- saved preset. Kept under its historical name for API/test compatibility.
-- "Apply now" applies the saved preset (replace_all); "Don't apply" / closing
-- the dialog records a sticky per-character opt-out from future auto popups.
function ns.ShowCrossCharacterPrompt(config)
    local plan, errors = ns.GetApplyPlan(config)
    if not plan then
        if ns.UI then
            ns.UI:ShowMessage(
                L.CANNOT_APPLY_TITLE,
                string.format(L.CANNOT_APPLY_BODY, table.concat(errors or { "?" }, "\n"))
            )
        end
        return
    end

    local body = string.format(
        L.CROSS_PROMPT_BODY_FMT,
        #config.tabs,
        ns.BuildEffectsText(plan)
    )
    local function decline()
        ns.RecordAutoApplyChoice(ns.AUTO_APPLY_CHOICE_DECLINE)
        chatPrint(L.CHAT_SKIPPED)
    end
    local function applyChoice()
        local result = ns.RequestApply(config, { source = "auto-prompt" })
        if result and (result.ok or result.deferred) then
            ns.RecordAutoApplyChoice(ns.AUTO_APPLY_CHOICE_APPLY)
        end
    end

    ns.UI:ShowDialog({
        title = L.CROSS_PROMPT_TITLE,
        body = body,
        width = 640,
        height = 480,
        buttons = {
            {
                text = L.BTN_APPLY,
                primary = true,
                onClick = applyChoice,
            },
            {
                text = L.BTN_SKIP,
                onClick = decline,
            },
        },
        onClose = decline,
    })
end

-- Runs the automatic login flow once per session:
--   * no saved preset -> first-account onboarding (unless dismissed);
--   * saved preset, invalid -> error (unless auto popups were declined);
--   * saved preset, live layout differs -> one-click apply / don't apply prompt;
--   * live layout matches -> nothing.
-- A character that chose "don't apply" keeps that choice forever: no automatic
-- popups; login prints a chat hint instead, with a mismatch reminder if needed.
function ns.RunAutoFlow()
    if ns.autoFlowDone then
        return
    end
    local db = ns.EnsureDB()

    if type(db.config) ~= "table" then
        ns.autoFlowDone = true
        if not db.onboardingDismissed then
            ns.ShowOnboarding()
        end
        return
    end

    local config, errors = ns.GetValidSavedConfig()
    ns.autoFlowDone = true
    if not config then
        local state = ns.GetCharacterState(false)
        if state and state.autoApplyDeclined then
            chatPrint(L.CHAT_INVALID_CONFIG_AUTO)
        elseif ns.UI then
            ns.UI:ShowMessage(
                L.INVALID_CONFIG_TITLE,
                string.format(L.INVALID_CONFIG_BODY, table.concat(errors or { "?" }, "\n"))
            )
        end
        return
    end

    local state = ns.GetCharacterState()
    -- Migration safety for presets saved before v1.2: the v1.1.0 activity bug
    -- could leave a saved preset with zero custom tabs even though the
    -- character still had docked user tabs. Never offer a one-click apply
    -- against that suspicious legacy shape; ask the player to re-read/save.
    -- After any v1.2 save, lastSavedByVersion exists and an intentionally
    -- General-only preset is compared/prompted normally.
    if db.lastSavedByVersion == nil and #config.tabs == 0 then
        local current = ns.GetCurrentUserTabs()
        if #current.deletable > 0 then
            chatPrint(string.format(L.CHAT_LEGACY_EMPTY_SAVED_WARNING, #current.deletable))
            return
        end
    end
    local matches, reason = ns.CurrentLayoutMatchesSaved(config)
    if state.autoApplyDeclined then
        if matches == false and reason == "different" then
            chatPrint(L.CHAT_MISMATCH_DECLINED)
        end
        return
    end
    if matches == false and reason == "different" then
        ns.ShowCrossCharacterPrompt(config)
    end
end

function ns.OnStartupReady()
    if ns.autoFlowDone then
        return
    end
    ns.startupAttempts = (ns.startupAttempts or 0) + 1
    if ns.InCombatLockdown() then
        ns.pendingAutoFlow = true
        return
    end

    local hasTimer = type(C_Timer) == "table" and type(C_Timer.After) == "function"
    local now = ns.MonoNow()
    local elapsed = now - (ns.enterWorldAt or now)
    local settingsSettled = ns.settingsLoaded and ns.settingsLoadedAt ~= nil
        and (now - ns.settingsLoadedAt) >= ns.STARTUP_SETTLE_DELAY
    local bothEvents = ns.settingsLoaded and ns.chatWindowsUpdated
    local timedOut = ns.startupAttempts >= ns.STARTUP_MAX_ATTEMPTS
        or elapsed >= ns.STARTUP_TIMEOUT
    local ready = bothEvents or settingsSettled or timedOut or not hasTimer

    if not ready then
        C_Timer.After(ns.STARTUP_RETRY_DELAY, function()
            ns.OnStartupReady()
        end)
        return
    end

    if not bothEvents then
        if settingsSettled then
            ns.startupSettled = true
        else
            ns.startupTimedOut = true
        end
    end
    ns.RunAutoFlow()
end

-- ---------------------------------------------------------------------------
-- Slash commands
-- ---------------------------------------------------------------------------

function ns.PrintStatus()
    chatPrint(L.CHAT_STATUS_HEADER)
    local db = ns.EnsureDB()
    local config, errors = ns.GetValidSavedConfig()
    if not config then
        if type(db.config) ~= "table" then
            chatPrint(L.CHAT_STATUS_NO_CONFIG)
        else
            chatPrint(table.concat(errors or { "?" }, "\n"))
        end
        chatPrint(L.CHAT_HELP)
        return
    end
    chatPrint(string.format(L.CHAT_STATUS_CONFIG_FMT, #config.tabs))
    local state = ns.GetCharacterState(false)
    if ns.CurrentLayoutMatchesSaved(config) then
        chatPrint(L.CHAT_STATUS_CHAR_APPLIED_FMT)
    else
        chatPrint(L.CHAT_STATUS_CHAR_NOT_APPLIED)
    end
    if state and state.autoApplyDeclined then
        chatPrint(L.CHAT_STATUS_AUTO_DECLINED)
    end
    if ns.pendingApply then
        chatPrint(L.CHAT_STATUS_PENDING)
    end
    local plan, planErrors = ns.GetApplyPlan(config)
    if plan then
        chatPrint(string.format(L.CHAT_STATUS_PLAN_FMT, #plan.deletable, #plan.tabs, #plan.kept))
    else
        chatPrint(table.concat(planErrors or { "?" }, "\n"))
    end
end

function ns.ConfirmApplySaved()
    local config, errors = ns.GetValidSavedConfig()
    if not config then
        if ns.UI then
            ns.UI:ShowMessage(
                L.CANNOT_APPLY_TITLE,
                type(ns.EnsureDB().config) == "table"
                    and string.format(L.CANNOT_APPLY_BODY, table.concat(errors or { "?" }, "\n"))
                    or L.ERR_NO_CONFIG
            )
        end
        return
    end
    local plan, planErrors = ns.GetApplyPlan(config)
    if not plan then
        if ns.UI then
            ns.UI:ShowMessage(
                L.CANNOT_APPLY_TITLE,
                string.format(L.CANNOT_APPLY_BODY, table.concat(planErrors or { "?" }, "\n"))
            )
        end
        return
    end
    local intro = ns.isChinese
        and "将把已保存的预设应用到当前角色。"
        or "Apply the saved preset to this character."
    local body = intro .. "\n\n" .. ns.BuildEffectsText(plan)
    ns.UI:ShowDialog({
        title = L.ASK_APPLY_TITLE,
        body = body,
        width = 610,
        height = 420,
        buttons = {
            {
                text = L.BTN_APPLY_NOW,
                primary = true,
                onClick = function()
                    ns.RequestApply(config, { source = "slash-apply" })
                end,
            },
            {
                text = L.BTN_LATER,
            },
        },
    })
end

function ns.HandleSlash(message)
    local command = ns.Trim(message or ""):lower()
    if command == "" or command == "config" or command == "options" or command == "open" then
        if ns.UI and ns.UI.OpenConfig then
            ns.UI:OpenConfig()
        end
    elseif command == "status" then
        ns.PrintStatus()
    elseif command == "apply" then
        ns.ConfirmApplySaved()
    elseif command == "help" or command == "?" then
        chatPrint(L.CHAT_HELP_TITLE)
        chatPrint(L.CHAT_HELP)
    else
        chatPrint(L.CHAT_HELP)
    end
end

ns.SLASH_COMMAND = "CHATTABPRESETS"

function ns.RegisterSlash()
    if ns.slashRegistered then
        return
    end
    ns.slashRegistered = true
    _G.SLASH_CHATTABPRESETS1 = "/ctp"
    _G.SLASH_CHATTABPRESETS2 = "/chattabpresets"
    if type(SlashCmdList) == "table" then
        SlashCmdList[ns.SLASH_COMMAND] = function(message)
            ns.HandleSlash(message)
        end
    end
end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------

function ns.OnAddonLoaded(loadedName)
    if loadedName ~= nil and loadedName ~= ns.ADDON_NAME then
        return
    end
    ns.EnsureDB()
    ns.RegisterSlash()
end

function ns.OnPlayerLogin()
    ns.EnsureDB()
end

function ns.OnEnteringWorld()
    ns.EnsureDB()
    if not ns.loginHintPrinted then
        ns.loginHintPrinted = true
        chatPrint(L.CHAT_LOGIN_HINT)
    end
    if ns.startupScheduled then
        return
    end
    ns.startupScheduled = true
    ns.enterWorldAt = ns.MonoNow()
    ns.startupAttempts = 0
    ns.startupTimedOut = false
    ns.startupSettled = false
    ns.pendingAutoFlow = false
    local delay = ns.STARTUP_DELAY or 2.0
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(delay, function()
            ns.OnStartupReady()
        end)
    else
        ns.OnStartupReady()
    end
end

function ns.OnRegenEnabled()
    -- Keyboard capture is protected in combat and could not be acquired or
    -- transferred there. Re-sync it now that /ctp is out of combat again.
    if ns.UI and type(ns.UI.UpdateEscapeCapture) == "function" then
        ns.UI:UpdateEscapeCapture()
    end
    if ns.pendingApply then
        ns.ProcessPendingApply()
    end
    if ns.pendingAutoFlow then
        ns.pendingAutoFlow = false
        ns.OnStartupReady()
    end
end

function ns.HandleEvent(event, ...)
    if event == "ADDON_LOADED" then
        ns.OnAddonLoaded(...)
    elseif event == "PLAYER_LOGIN" then
        ns.OnPlayerLogin()
    elseif event == "PLAYER_ENTERING_WORLD" then
        ns.OnEnteringWorld(...)
    elseif event == "PLAYER_REGEN_ENABLED" then
        ns.OnRegenEnabled()
    elseif event == "SETTINGS_LOADED" then
        ns.settingsLoaded = true
        ns.settingsLoadedAt = ns.MonoNow()
    elseif event == "UPDATE_CHAT_WINDOWS" then
        -- May fire before settings finish downloading; only a later update is
        -- a reliable readiness signal (see ChatFrameOverrides.lua).
        if ns.settingsLoaded then
            ns.chatWindowsUpdated = true
        end
    end
end

-- Creates the event listener immediately when the WoW API is present. In a
-- headless test environment CreateFrame may be absent; tests can call
-- ns.HandleEvent directly or create their own mock frame.
function ns.Initialize()
    if ns.initialized then
        return
    end
    ns.initialized = true
    if type(CreateFrame) == "function" then
        local frame = CreateFrame("Frame", "ChatTabPresetsEventFrame", UIParent)
        ns.eventFrame = frame
        frame:RegisterEvent("ADDON_LOADED")
        frame:RegisterEvent("PLAYER_LOGIN")
        frame:RegisterEvent("PLAYER_ENTERING_WORLD")
        frame:RegisterEvent("PLAYER_REGEN_ENABLED")
        frame:RegisterEvent("SETTINGS_LOADED")
        frame:RegisterEvent("UPDATE_CHAT_WINDOWS")
        frame:SetScript("OnEvent", function(_, event, ...)
            ns.HandleEvent(event, ...)
        end)
    end
end

ns.Initialize()
