-- 75_addon_v11_ui_spec.lua
-- Real UI.lua smoke for v1.1: the two read buttons (merge into draft), the four
-- apply-mode buttons (confirm -> SaveConfigIfChanged -> RequestApply), selected
-- General guards, close confirmation (Close/X/Esc), Save/Don't save/Cancel,
-- programmatic hide, and onboarding/cross-character prompts staying replace_all.

local F = require("support.fixtures")

local function uiWorld()
    return {
        channels = { "General", "Trade", "LocalDefense" },
        generalMessages = { "SAY", "GUILD" },
        generalChannels = { "General", "Trade" },
        windows = {
            [3] = { name = "History", shown = true, docked = 3, messages = { "SAY", "LOOT" }, channels = { "General" } },
            [4] = { name = " trade ", shown = true, docked = 4, messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
            [5] = { name = "Raid", shown = true, docked = 5, messages = { "RAID" }, channels = {} },
            [6] = { name = "Fresh", shown = true, docked = 6, messages = { "EMOTE", "PARTY" }, channels = { "LocalDefense" } },
        },
    }
end

local function savedConfig(overrides)
    local cfg = {
        revision = 2,
        updatedAt = 0,
        general = { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General" } },
        tabs = {
            { name = "Trade", messages = { "SAY" }, channels = {} },
            { name = "KeepMe", messages = { "GUILD" }, channels = {} },
        },
    }
    for k, v in pairs(overrides or {}) do cfg[k] = v end
    return cfg
end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[k] = copy(val) end
    return out
end

-- Opens a v1.1 real-UI addon (no fake UI) and shows the config frame.
local function openUI(t, opts)
    opts = opts or {}
    local h = t.NewAddon({
        fakeUI = false,
        world = opts.world or uiWorld(),
        db = opts.db,
        advance = opts.advance or 0,
    })
    h.ns.UI:OpenConfig()
    assertTrue(h.ns.UI.configFrame:IsShown(), "config frame should be open")
    return h
end

local function dialogTitle(h)
    local ui = h.ns.UI
    if not ui.dialogFrame or not ui.dialogFrame:IsShown() then return nil end
    return ui.dialogTitle:GetText()
end

local function dialogBody(h)
    return h.ns.UI.dialogBody:GetText()
end

local function dialogButtonTexts(h)
    local ui = h.ns.UI
    local out = {}
    for _, b in ipairs(ui.dialogButtons or {}) do
        if b:IsShown() then out[#out + 1] = b:GetText() end
    end
    return out
end

local function clickReal(h, index)
    local b = h.ns.UI.dialogButtons[index]
    assertNotNil(b, "dialog button " .. tostring(index) .. " missing")
    assertTrue(b:IsShown(), "dialog button " .. tostring(index) .. " should be shown (open dialog: "
        .. tostring(dialogTitle(h)) .. ")")
    b:Click()
end

local function selectGameFrame(env, frame)
    if frame then
        env.FCF_SelectDockFrame(frame)
        env.SELECTED_CHAT_FRAME = frame
        env.CURRENT_CHAT_FRAME_ID = frame.id
    else
        env.SELECTED_CHAT_FRAME = nil
        env.GENERAL_CHAT_DOCK.selected = nil
        env.SELECTED_DOCK_FRAME = nil
        env.CURRENT_CHAT_FRAME_ID = nil
    end
end

-- Records every dialog title shown through the real UI. Successive dialogs
-- replace each other, so this is how we assert "no close confirmation appeared".
local function trackDialogs(h)
    local titles = {}
    local ui = h.ns.UI
    local original = ui.ShowDialog
    ui.ShowDialog = function(self, spec, ...)
        titles[#titles + 1] = spec and spec.title or "<nil>"
        return original(self, spec, ...)
    end
    return titles
end

local function readAllStatus(L, updated, added, skipped, limited)
    local parts = { L.READ_ALL_PREFIX }
    if updated and #updated > 0 then
        parts[#parts + 1] = string.format(L.READ_ALL_UPDATED_NAMES_FMT, #updated, table.concat(updated, L.LIST_SEPARATOR))
    end
    if added and #added > 0 then
        parts[#parts + 1] = string.format(L.READ_ALL_ADDED_NAMES_FMT, #added, table.concat(added, L.LIST_SEPARATOR))
    end
    if skipped and skipped > 0 then parts[#parts + 1] = string.format(L.READ_ALL_SKIPPED_FMT, skipped) end
    if limited and limited > 0 then parts[#parts + 1] = string.format(L.READ_ALL_LIMIT_FMT, limited) end
    return table.concat(parts, L.LIST_SEPARATOR) .. L.READ_PENDING_SAVE_SUFFIX
end

Test.describe("Real UI v1.1: buttons, layout and selected-apply state", function()
    Test.it("exposes the two read buttons, four apply buttons and close controls with the new labels", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, L = h.ns.UI, h.ns.L
        assertEqual(ui.readAllButton:GetText(), L.BTN_READ_ALL)
        assertEqual(ui.readSelectedButton:GetText(), L.BTN_READ_SELECTED)
        assertEqual(ui.saveButton:GetText(), L.BTN_SAVE)
        assertEqual(ui.discardButton:GetText(), L.BTN_DISCARD)
        assertEqual(ui.closeButton:GetText(), L.BTN_CLOSE)
        assertNotNil(ui.closeX, "the X close button should exist")
        assertNotNil(ui.applyGroupLabel)
        assertEqual(ui.applyGroupLabel:GetText(), L.APPLY_GROUP_LABEL)

        assertEqual(#ui.applyButtons, 4)
        assertListEqual({
            ui.applyButtons[1]:GetText(), ui.applyButtons[2]:GetText(),
            ui.applyButtons[3]:GetText(), ui.applyButtons[4]:GetText(),
        }, {
            L.BTN_APPLY_ALL_REPLACE, L.BTN_APPLY_ALL_ADD,
            L.BTN_APPLY_SELECTED_REPLACE, L.BTN_APPLY_SELECTED_ADD,
        })
        assertListEqual(ui.applyModes, { "replace_all", "add_all", "replace_selected", "add_selected" })
        for i, mode in ipairs(ui.applyModes) do
            assertEqual(ui.applyButtonByMode[mode], ui.applyButtons[i], "applyButtonByMode lookup for " .. mode)
        end
        assertTrue(h.ns.ArrayContains(h.env.UISpecialFrames, "ChatTabPresetsConfigFrame"),
            "the config frame is registered in UISpecialFrames so Escape hides it")
        -- ChatTabPresetsDialogFrame joins UISpecialFrames when the dialog frame is first created
        -- (asserted after the first dialog opens, in the apply-confirm tests below).
    end)

    Test.it("selected-apply buttons are disabled on General and enabled after selecting a preset tab (and back)", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        assertEqual(ui.selected, "general")
        assertTrue(ui.applyButtons[1]:IsEnabled(), "Apply all (delete others) is always available")
        assertTrue(ui.applyButtons[2]:IsEnabled(), "Apply all (add only) is always available")
        assertFalse(ui.applyButtons[3]:IsEnabled(), "Apply selected (delete others) disabled on General")
        assertFalse(ui.applyButtons[4]:IsEnabled(), "Apply selected (add only) disabled on General")

        ui:OnSelect(1)
        assertTrue(ui.applyButtons[3]:IsEnabled())
        assertTrue(ui.applyButtons[4]:IsEnabled())
        ui:OnSelect("general")
        assertFalse(ui.applyButtons[3]:IsEnabled())
        assertFalse(ui.applyButtons[4]:IsEnabled())

        -- With no preset tabs at all, selecting a numeric key falls back to General and buttons stay disabled.
        ui:OnSelect(9) -- invalid key -> general
        assertEqual(ui.selected, "general")
        assertFalse(ui.applyButtons[3]:IsEnabled())
    end)

    Test.it("a disabled selected-apply button cannot be clicked; calling OnApplyMode on General shows a prompt, saves/applies nothing", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local beforeChat = h:Snapshot()
        assertEqual(ui.selected, "general")

        -- Real button: disabled -> Click does nothing.
        ui.applyButtons[3]:Click()
        assertNil(dialogTitle(h), "disabled button must not open a dialog")
        ui.applyButtons[4]:Click()
        assertNil(dialogTitle(h))

        -- Direct calls (programmatic) are rejected with the explicit message.
        for _, mode in ipairs({ "replace_selected", "add_selected" }) do
            ui:OnApplyMode(mode)
            assertEqual(dialogTitle(h), L.CANNOT_APPLY_TITLE, "mode " .. mode .. " with General selected")
            assertTextContains(dialogBody(h), L.ERR_NO_PRESET_SELECTED)
            assertEqual(h:GetDB().config.revision, 2, "no save for a rejected selection")
            assertDeepEqual(h:Snapshot(), beforeChat)
            assertNil(ns.lastResult)
            assertTrue(ui.configFrame:IsShown(), "config stays open")
            clickReal(h, 1) -- OK
            assertNil(dialogTitle(h))
        end
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)
    end)
end)

Test.describe("Real UI v1.1: read buttons merge into the draft (never auto-save)", function()
    Test.it("Read all tabs: General updated, same-name preset overwritten in place, new tabs appended, unmatched kept, protected/builtin skipped", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local beforeChat = h:Snapshot()
        local beforeDB = h:GetDB()
        local beforeTabs = copy(ui.draft.tabs)
        assertEqual(#beforeTabs, 2)

        ui.readAllButton:Click()

        -- General from live layout.
        assertDeepEqual(ui.draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        -- Same-name preset updated in place (name/position preserved); unmatched preset kept; new tabs appended.
        assertEqual(#ui.draft.tabs, 4)
        assertDeepEqual(ui.draft.tabs[1], { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "Trade" } })
        assertDeepEqual(ui.draft.tabs[2], beforeTabs[2], "KeepMe is unmatched and must stay untouched")
        assertDeepEqual(ui.draft.tabs[3], { name = "Raid", messages = { "RAID" }, channels = {} })
        assertDeepEqual(ui.draft.tabs[4], { name = "Fresh", messages = { "EMOTE", "PARTY" }, channels = { "LocalDefense" } })
        -- Protected (History) and builtin (Combat Log) tabs are skipped; the live layout is untouched.
        assertEqual(ui.dirty, true)
        assertEqual(ui.selected, 1, "read-all moves the editor to the first preset that got live data")
        assertEqual(ui.transientStatus, readAllStatus(L, { "Trade" }, { "Raid", "Fresh" }, 2))
        assertDeepEqual(h:Snapshot(), beforeChat, "reading must not touch the live chat")
        local afterDB = h:GetDB()
        assertEqual(afterDB.config.revision, 2, "reading must not save")
        assertDeepEqual(afterDB.config.tabs, beforeDB.config.tabs)
        assertDeepEqual(afterDB.config.general, beforeDB.config.general)
        assertTrue(ui.configFrame:IsShown())
        assertTrue(ui.applyButtons[3]:IsEnabled(), "a refreshed preset is shown, so selected-apply is usable")
        assertTrue(ui.applyButtons[4]:IsEnabled())

        -- OnExtract is an alias for OnReadAll; reading again is idempotent (no new tabs, 3 same-name updates)
        -- and keeps the already-selected refreshed preset.
        ui:OnExtract()
        assertEqual(#ui.draft.tabs, 4)
        assertEqual(ui.selected, 1)
        assertEqual(ui.transientStatus, readAllStatus(L, { "Trade", "Raid", "Fresh" }, {}, 2))
        assertEqual(ui.dirty, true)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)
    end)

    Test.it("Read all tabs on a fresh unsaved draft merges the live layout (General + appended user tabs, skipped protected)", function(t)
        local h = openUI(t) -- no saved config: draft = CreateInitialDraft (live General, no tabs)
        local ui, L = h.ns.UI, h.ns.L
        assertEqual(#ui.draft.tabs, 0)
        ui.readAllButton:Click()
        assertDeepEqual(ui.draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        assertListEqual({ ui.draft.tabs[1].name, ui.draft.tabs[2].name, ui.draft.tabs[3].name }, { "trade", "Raid", "Fresh" })
        assertEqual(ui.selected, 1, "the first newly read preset is shown instead of leaving General selected")
        assertEqual(ui.transientStatus, readAllStatus(L, {}, { "trade", "Raid", "Fresh" }, 2))
        assertEqual(ui.dirty, true)
        assertNil(h:GetDB().config, "reading never saves; DB still has no config")
        assertEqual(h:GetDB().onboardingDismissed, false)
    end)

    Test.it("Read selected tab: General selected in-game updates only draft.general and does not save", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, env, L = h.ns.UI, h.env, h.ns.L
        local beforeTabs = copy(ui.draft.tabs)
        selectGameFrame(env, env.ChatFrame1)
        local beforeChat = h:Snapshot()
        assertEqual(h.ns.GetSelectedChatFrame(), env.ChatFrame1)

        ui.readSelectedButton:Click()
        assertDeepEqual(ui.draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        assertDeepEqual(ui.draft.tabs, beforeTabs, "only General was read")
        assertEqual(ui.dirty, true)
        assertEqual(ui.selected, "general")
        assertEqual(ui.transientStatus, L.READ_SELECTED_GENERAL)
        assertEqual(h:GetDB().config.revision, 2)
        assertEqual(h:GetDB().config.general.messages[3], "LOOT", "saved config untouched (not saved yet)")
        assertDeepEqual(h:Snapshot(), beforeChat)
        assertTrue(ui.configFrame:IsShown())
    end)

    Test.it("Read selected tab: a matching in-game user tab overwrites that preset in place, selects it and enables selected-apply", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, env, L = h.ns.UI, h.env, h.ns.L
        selectGameFrame(env, env.ChatFrame4) -- " trade " -> matches preset "Trade"
        local beforeChat = h:Snapshot()
        ui.readSelectedButton:Click()

        assertDeepEqual(ui.draft.tabs[1], { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "Trade" } })
        assertDeepEqual(ui.draft.tabs[2], { name = "KeepMe", messages = { "GUILD" }, channels = {} })
        assertEqual(#ui.draft.tabs, 2, "matching name does not append")
        assertEqual(ui.selected, 1, "the matched preset becomes the selected editor tab")
        assertEqual(ui.transientStatus, string.format(L.READ_SELECTED_UPDATED_FMT, "Trade"))
        assertEqual(ui.dirty, true)
        assertTrue(ui.applyButtons[3]:IsEnabled(), "selected-apply buttons enable because a preset tab is selected")
        assertTrue(ui.applyButtons[4]:IsEnabled())
        assertDeepEqual(h:Snapshot(), beforeChat)
        assertEqual(h:GetDB().config.revision, 2)
    end)

    Test.it("Read selected tab: a new in-game tab name is appended and selected; a second read adds it only once", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, env, L = h.ns.UI, h.env, h.ns.L
        selectGameFrame(env, env.ChatFrame6) -- "Fresh"
        ui.readSelectedButton:Click()
        assertEqual(#ui.draft.tabs, 3)
        assertDeepEqual(ui.draft.tabs[3], { name = "Fresh", messages = { "EMOTE", "PARTY" }, channels = { "LocalDefense" } })
        assertEqual(ui.selected, 3)
        assertEqual(ui.transientStatus, string.format(L.READ_SELECTED_ADDED_FMT, "Fresh"))
        assertEqual(ui.dirty, true)

        ui.readSelectedButton:Click()
        assertEqual(#ui.draft.tabs, 3, "second read of the same tab updates in place, no duplicate")
        assertEqual(ui.transientStatus, string.format(L.READ_SELECTED_UPDATED_FMT, "Fresh"))
        assertEqual(ui.selected, 3)
    end)

    Test.it("Read selected tab on a protected / builtin / missing selection shows READ_FAILED and leaves draft + dirty untouched", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, env, ns, L = h.ns.UI, h.env, h.ns, h.ns.L
        local draftBefore = copy(ui.draft)
        local function expectReadFailure(pattern)
            local snapBefore = h:Snapshot()
            ui.readSelectedButton:Click()
            assertEqual(dialogTitle(h), L.READ_FAILED_TITLE)
            assertTextContains(dialogBody(h), pattern)
            assertDeepEqual(ui.draft, draftBefore, "failed read must not modify the draft")
            assertEqual(ui.dirty, false, "failed read must not mark dirty")
            assertEqual(ui.selected, "general")
            assertEqual(h:GetDB().config.revision, 2)
            assertDeepEqual(h:Snapshot(), snapBefore)
            assertTrue(ui.configFrame:IsShown())
            clickReal(h, 1) -- OK
            assertNil(dialogTitle(h))
        end

        selectGameFrame(env, env.ChatFrame3) -- "History" (record-type user tab)
        expectReadFailure(string.format(L.ERR_SELECTED_RECORD_FMT, "History", "history"))

        selectGameFrame(env, env.ChatFrame2) -- Combat Log (reserved)
        expectReadFailure(L.ERR_SELECTED_RESERVED)

        selectGameFrame(env, nil) -- nothing selected
        assertNil(ns.GetSelectedChatFrame())
        ui.readSelectedButton:Click()
        expectReadFailure(L.ERR_NO_SELECTED_TAB)
    end)

    Test.it("Read all fails loudly on a genuinely empty live layout and does not dirty the draft", function(t)
        local h = openUI(t, {
            db = F.db(savedConfig()),
            world = {
                reservedWindows = 2,
                channels = {},
                generalMessages = {},
                generalChannels = {},
                windows = { [2] = { name = "Combat Log", shown = false, docked = false, messages = {}, channels = {} } },
            },
        })
        local ui, L = h.ns.UI, h.ns.L
        local draftBefore = copy(ui.draft)
        ui.readAllButton:Click()
        assertEqual(dialogTitle(h), L.READ_FAILED_TITLE)
        assertTextContains(dialogBody(h), L.ERR_EXTRACT_EMPTY)
        assertDeepEqual(ui.draft, draftBefore)
        assertEqual(ui.dirty, false)
        assertEqual(h:GetDB().config.revision, 2)
    end)
end)

Test.describe("Real UI v1.1: four apply-mode buttons -> confirm -> save-if-changed -> apply", function()
    local function dirtySavedAddon(t, db)
        local h = openUI(t, { db = db or F.db(savedConfig()) })
        h.ns.UI.readAllButton:Click() -- dirty draft: [Trade(updated), KeepMe, Raid, Fresh], general = live
        assertEqual(h.ns.UI.dirty, true)
        assertEqual(#h.ns.UI.draft.tabs, 4)
        -- Most apply tests exercise the General rows; select General explicitly
        -- because read-all now moves the editor to the first refreshed preset.
        h.ns.UI:OnSelect("general")
        return h
    end

    Test.it("each apply button opens its mode-titled confirmation with mode-specific effects; Cancel saves/applies nothing", function(t)
        local h = dirtySavedAddon(t)
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local beforeChat = h:Snapshot()
        local beforeDB = h:GetDB()

        local cases = {
            {
                mode = "replace_all",
                select = "general",
                checks = {
                    "Update the original General tab's messages and channels",
                    "Delete 3 removable tabs",
                    "Create 4 new tabs from the preset",
                },
            },
            {
                mode = "add_all",
                select = "general",
                checks = {
                    L.APPLY_ADD_HEADER,
                    string.format(L.APPLY_ADD_WILL_ADD_FMT, 1, "KeepMe"),
                    string.format(L.APPLY_ADD_SKIP_FMT, 3, "Trade, Raid, Fresh"),
                    L.APPLY_ADD_UNTOUCHED,
                },
                notContains = "Update the original General tab",
            },
            {
                mode = "replace_selected",
                select = 1,
                checks = {
                    "Keep the original General tab unchanged",
                    "Delete 3 removable tabs",
                    "Add the selected tab(s): Trade",
                },
                notContains = "Update the original General tab",
            },
            {
                mode = "add_selected",
                select = 2,
                checks = {
                    L.APPLY_ADD_HEADER,
                    string.format(L.APPLY_ADD_WILL_ADD_FMT, 1, "KeepMe"),
                    L.APPLY_ADD_UNTOUCHED,
                },
                notContains = "Update the original General tab",
            },
        }

        for _, case in ipairs(cases) do
            ui:OnSelect(case.select)
            local button = ui.applyButtonByMode[case.mode]
            assertNotNil(button, "button for " .. case.mode)
            assertTrue(button:IsEnabled(), "button for " .. case.mode .. " should be enabled")
            button:Click()
            assertNotNil(dialogTitle(h), "confirm dialog for " .. case.mode)
            assertEqual(dialogTitle(h), string.format(L.CONFIRM_APPLY_TITLE_FMT, ns.GetApplyModeLabel(case.mode)))
            assertListEqual(dialogButtonTexts(h), { L.BTN_CONFIRM_APPLY, L.BTN_CANCEL })
            assertTextContains(dialogBody(h), L.CONFIRM_APPLY_INTRO)
            for _, needle in ipairs(case.checks) do
                assertTextContains(dialogBody(h), needle, "mode " .. case.mode .. " confirm body")
            end
            if case.notContains then
                assertNotMatches(dialogBody(h), case.notContains, "mode " .. case.mode .. " must not promise this")
            end
            -- Cancel: nothing saved, nothing applied, draft still dirty, config still open.
            clickReal(h, 2)
            assertNil(dialogTitle(h), "cancel closes the confirm dialog for " .. case.mode)
            assertTrue(ui.configFrame:IsShown(), "config stays open after cancel (" .. case.mode .. ")")
            assertEqual(ui.dirty, true)
            assertEqual(#ui.draft.tabs, 4)
            assertEqual(h:GetDB().config.revision, 2, "cancel must not save (" .. case.mode .. ")")
            assertDeepEqual(h:Snapshot(), beforeChat, "cancel must not apply (" .. case.mode .. ")")
            assertNil(ns.lastResult, "no apply result after cancel (" .. case.mode .. ")")
            assertNil(ns.pendingApply)
            assertDeepEqual(h:GetDB().config.tabs, beforeDB.config.tabs)
        end
    end)

    Test.it("Apply all (delete others): confirm saves changed draft as rev+1, applies replace_all, hides config with no close prompt", function(t)
        local h = dirtySavedAddon(t)
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local titles = trackDialogs(h)
        local beforeChat = h:Snapshot()
        assertEqual(ui.selected, "general")
        ui.applyButtonByMode.replace_all:Click()
        assertEqual(dialogTitle(h), string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_REPLACE_ALL))
        assertTrue(h.ns.ArrayContains(h.env.UISpecialFrames, "ChatTabPresetsDialogFrame"),
            "dialog frame is registered in UISpecialFrames once created")
        -- nothing saved before confirm
        assertEqual(h:GetDB().config.revision, 2)
        clickReal(h, 1) -- Apply

        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_all")
        assertEqual(result.stage, "done")
        assertEqual(result.revision, 3)
        assertEqual(result.generalUpdated, true)
        assertDeepEqual(result.general, { messages = 2, channels = 2 })
        assertDeepEqual(result.deleted, { "trade", "Raid", "Fresh" })
        assertDeepEqual(result.kept, { "History" })
        assertListEqual(result.created, { "Trade", "KeepMe", "Raid", "Fresh" })
        assertDeepEqual(result.skippedExisting, {})

        local db = h:GetDB()
        assertEqual(db.config.revision, 3, "confirm saved the changed draft with a bumped revision")
        assertDeepEqual(db.config.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        assertListEqual({ db.config.tabs[1].name, db.config.tabs[2].name, db.config.tabs[3].name, db.config.tabs[4].name },
            { "Trade", "KeepMe", "Raid", "Fresh" })
        assertEqual(db.config.tabs[1].messages[2], "CHANNEL", "saved draft contains the read-all payload")
        assertEqual(db.characters[h.world.state.player.guid].appliedRevision, 3)

        -- Config was hidden programmatically on confirm: no close-confirm dialog anywhere.
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertFalse(ui.closeConfirmPending == true)
        -- Dialog sequence: confirm -> result only. The programmatic hide inside
        -- RequestApply must not add a close confirmation.
        assertNotContains(titles, L.CLOSE_CONFIRM_TITLE, "programmatic hide must not ask about unsaved changes")
        assertListEqual(titles, { string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_REPLACE_ALL), L.APPLY_OK_TITLE })
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)

        local after = h:Snapshot()
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6, 7 })
        assertListEqual(after.active, { 1, 2, 3, 4, 5, 6, 7 })
        assertListEqual({ after.frames[1].name, after.frames[3].name, after.frames[4].name, after.frames[5].name, after.frames[6].name, after.frames[7].name },
            { "General", "History", "Trade", "KeepMe", "Raid", "Fresh" })
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD" })
        assertListEqual(after.frames[1].channels, { "General", "Trade" })
        assertListEqual(after.frames[4].messages, { "SAY", "CHANNEL" })
        assertListEqual(after.frames[5].messages, { "GUILD" })
        assertEqual(after.selectedDock, 1)
        assertEqual(after.currentChatFrameId, 1)
        assertEqual(ui.dialogButtons[1]:GetText(), L.BTN_OK)
    end)

    Test.it("Apply all (add only): confirm saves rev+1, adds only missing names, keeps existing tabs + selection, reports skipped", function(t)
        local h = dirtySavedAddon(t)
        local ui, ns, env, L = h.ns.UI, h.ns, h.env, h.ns.L
        selectGameFrame(env, env.ChatFrame4)
        local before = h:Snapshot()
        ui.applyButtonByMode.add_all:Click()
        assertEqual(dialogTitle(h), string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_ADD_ALL))
        clickReal(h, 1) -- Apply

        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "add_all")
        assertEqual(result.revision, 3)
        assertEqual(result.generalUpdated, false)
        assertDeepEqual(result.general, { messages = 0, channels = 0 })
        assertDeepEqual(result.deleted, {})
        assertDeepEqual(result.kept, { "History" })
        assertListEqual(result.created, { "KeepMe" })
        assertListEqual(result.skippedExisting, { "Trade", "Raid", "Fresh" })
        assertDeepEqual(result.selected, {})

        local db = h:GetDB()
        assertEqual(db.config.revision, 3, "changed draft (read-all payload + 4 tabs) saved on confirm")
        assertEqual(#db.config.tabs, 4)
        assertEqual(db.characters[h.world.state.player.guid].appliedRevision, 3)

        local after = h:Snapshot()
        -- Existing tabs including General completely unchanged.
        for _, id in ipairs({ 1, 2, 3, 4, 5, 6 }) do
            assertDeepEqual(after.frames[id], before.frames[id], "existing frame " .. id .. " untouched by add_all")
            assertDeepEqual(after.windows[id], before.windows[id], "existing window " .. id .. " untouched by add_all")
        end
        assertEqual(after.frames[7].name, "KeepMe")
        assertListEqual(after.frames[7].messages, { "GUILD" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6, 7 })
        assertListEqual(after.active, { 1, 2, 3, 4, 5, 6, 7 })
        -- The previously selected in-game chat page (ChatFrame4) is preserved.
        assertEqual(after.selectedDock, 4)
        assertEqual(after.selectedDockGlobal, 4)
        assertEqual(after.selectedChat, 4)
        assertEqual(after.currentChatFrameId, 4)
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame4)
        assertFalse(ui.configFrame:IsShown())

        -- Result dialog reports mode, no General change, additions, skipped names and untouched tabs.
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)
        local body = dialogBody(h)
        assertTextContains(body, string.format(L.RESULT_MODE_FMT, L.MODE_ADD_ALL))
        assertTextContains(body, L.RESULT_GENERAL_UNCHANGED)
        assertTextContains(body, string.format(L.RESULT_ADDED_FMT, 1, "KeepMe"))
        assertTextContains(body, string.format(L.RESULT_SKIPPED_EXISTING_FMT, 3, "Trade, Raid, Fresh"))
        assertTextContains(body, L.RESULT_EXISTING_UNTOUCHED)
        assertTextContains(body, string.format(L.RESULT_KEPT_FMT, "History"))
    end)

    Test.it("Apply selected (delete others): confirm saves, replaces removable tabs with the selected preset, keeps General, selects General", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, ns, env, L = h.ns.UI, h.ns, h.env, h.ns.L
        ui:OnSelect(2) -- KeepMe
        ui:SetMessageSelected("PARTY", true)
        assertEqual(ui.dirty, true)
        assertDeepEqual(ui.draft.tabs[2].messages, { "GUILD", "PARTY" })
        local before = h:Snapshot()
        assertTrue(ui.applyButtonByMode.replace_selected:IsEnabled())
        ui.applyButtonByMode.replace_selected:Click()
        assertEqual(dialogTitle(h), string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_REPLACE_SELECTED))
        clickReal(h, 1)

        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_selected")
        assertEqual(result.revision, 3)
        assertEqual(result.generalUpdated, false)
        assertDeepEqual(result.general, { messages = 0, channels = 0 })
        assertDeepEqual(result.deleted, { "trade", "Raid", "Fresh" })
        assertDeepEqual(result.kept, { "History" })
        assertListEqual(result.created, { "KeepMe" })
        assertDeepEqual(result.selected, { "KeepMe" })
        assertDeepEqual(result.skippedExisting, {})

        local db = h:GetDB()
        assertEqual(db.config.revision, 3)
        assertDeepEqual(db.config.general, { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General" } },
            "saved draft general (not applied in replace_selected)")
        assertDeepEqual(db.config.tabs[2].messages, { "GUILD", "PARTY" })
        assertEqual(db.characters[h.world.state.player.guid].appliedRevision, 3)

        local after = h:Snapshot()
        -- General untouched by replace_selected (live values, not the saved draft's general).
        assertDeepEqual(after.frames[1], before.frames[1])
        assertDeepEqual(after.windows[1], before.windows[1])
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD" })
        assertListEqual(after.frames[1].channels, { "General", "Trade" })
        -- Kept record tab untouched; only the selected preset was recreated at the first free slot.
        assertDeepEqual(after.frames[3], before.frames[3])
        assertEqual(after.frames[4].name, "KeepMe")
        assertListEqual(after.frames[4].messages, { "GUILD", "PARTY" })
        assertListEqual(after.frames[4].channels, {})
        assertListEqual(after.dock, { 1, 2, 3, 4 })
        assertListEqual(after.active, { 1, 2, 3, 4 })
        assertFalse(after.frames[5].shown)
        assertFalse(after.frames[6].shown)
        assertEqual(after.selectedDock, 1)
        assertEqual(after.selectedDockGlobal, 1)
        assertEqual(after.selectedChat, 1)
        assertEqual(after.currentChatFrameId, 1)
        assertFalse(ui.configFrame:IsShown())
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)
        local body = dialogBody(h)
        assertTextContains(body, string.format(L.RESULT_MODE_FMT, L.MODE_REPLACE_SELECTED))
        assertTextContains(body, L.RESULT_GENERAL_UNCHANGED)
        assertTextContains(body, string.format(L.RESULT_CREATED_FMT, 1, "KeepMe"))
    end)

    Test.it("Apply selected (add only) on an unchanged draft does NOT bump the revision, adds the selected tab, keeps the selection", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, ns, env, L = h.ns.UI, h.ns, h.env, h.ns.L
        selectGameFrame(env, env.ChatFrame4)
        ui:OnSelect(2) -- KeepMe (not yet present in the live layout)
        assertEqual(ui.dirty, false, "just selecting a preset tab does not dirty the draft")
        local before = h:Snapshot()
        assertTrue(ui.applyButtonByMode.add_selected:IsEnabled())
        ui.applyButtonByMode.add_selected:Click()
        assertEqual(dialogTitle(h), string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_ADD_SELECTED))
        assertTextContains(dialogBody(h), string.format(L.APPLY_ADD_WILL_ADD_FMT, 1, "KeepMe"))
        clickReal(h, 1)

        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "add_selected")
        assertEqual(result.revision, 2, "unchanged content keeps the saved revision")
        assertEqual(result.generalUpdated, false)
        assertDeepEqual(result.general, { messages = 0, channels = 0 })
        assertListEqual(result.created, { "KeepMe" })
        assertDeepEqual(result.deleted, {})
        assertDeepEqual(result.kept, { "History" })
        assertDeepEqual(result.selected, { "KeepMe" })
        assertDeepEqual(result.skippedExisting, {})

        local db = h:GetDB()
        assertEqual(db.config.revision, 2, "SaveConfigIfChanged did not bump the revision")
        assertEqual(#db.config.tabs, 2)
        assertEqual(db.characters[h.world.state.player.guid].appliedRevision, 2)

        local after = h:Snapshot()
        for _, id in ipairs({ 1, 2, 3, 4, 5, 6 }) do
            assertDeepEqual(after.frames[id], before.frames[id], "existing frame " .. id .. " untouched")
        end
        assertEqual(after.frames[7].name, "KeepMe")
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6, 7 })
        assertEqual(after.selectedDock, 4)
        assertEqual(after.selectedDockGlobal, 4)
        assertEqual(after.selectedChat, 4)
        assertEqual(after.currentChatFrameId, 4)
        assertFalse(ui.configFrame:IsShown())
        local body = dialogBody(h)
        assertTextContains(body, string.format(L.RESULT_MODE_FMT, L.MODE_ADD_SELECTED))
        assertTextContains(body, L.RESULT_GENERAL_UNCHANGED)
        assertTextContains(body, string.format(L.RESULT_ADDED_FMT, 1, "KeepMe"))
    end)

    Test.it("add modes with nothing new show NO_ADDITIONS and save/apply nothing (both add_all and add_selected)", function(t)
        local h = openUI(t, {
            db = F.db(F.config({
                revision = 2,
                general = { messages = { "SAY" }, channels = {} },
                tabs = {
                    { name = "Trade", messages = { "SAY" }, channels = {} },
                    { name = "Raid", messages = { "RAID" }, channels = {} },
                },
            })),
        })
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local beforeChat = h:Snapshot()
        assertEqual(ui.dirty, false)

        -- add_all: both preset names already exist as active windows (trade, Raid).
        ui.applyButtons[2]:Click()
        assertEqual(dialogTitle(h), L.NO_ADDITIONS_TITLE)
        assertEqual(dialogBody(h), L.NO_ADDITIONS_BODY)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)
        assertNil(ns.lastResult)
        assertTrue(ui.configFrame:IsShown())
        clickReal(h, 1) -- OK
        assertNil(dialogTitle(h))

        -- add_selected on the existing "Trade" name: same prompt, no save/apply.
        ui:OnSelect(1)
        ui.applyButtonByMode.add_selected:Click()
        assertEqual(dialogTitle(h), L.NO_ADDITIONS_TITLE)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)
        assertNil(ns.lastResult)
        clickReal(h, 1)
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, false)
    end)
end)

Test.describe("Real UI v1.1: close confirmation (Close / X / Esc / programmatic hide)", function()
    local function dirtyAddon(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        h.ns.UI.readAllButton:Click()
        assertEqual(h.ns.UI.dirty, true)
        return h
    end

    Test.it("clean config closes directly via Close button and via X without any dialog", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, L = h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        assertEqual(ui.dirty, false)
        assertEqual(dialogTitle(h), nil)
        ui.closeButton:Click()
        assertFalse(ui.configFrame:IsShown())
        assertNil(dialogTitle(h), "clean close must not open a confirmation")
        assertListEqual(titles, {}, "clean Close must not show any dialog")
        assertNil(ui.draft)
        assertEqual(ui.dirty, false)

        ui:OpenConfig()
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, false)
        ui.closeX:Click()
        assertFalse(ui.configFrame:IsShown())
        assertNil(dialogTitle(h))
        assertListEqual(titles, {}, "clean X must not show any dialog")
        assertEqual(h:GetDB().config.revision, 2)
    end)

    Test.it("dirty config: Close asks Save / Don't save and close / Cancel; Cancel keeps editing, Don't save discards without saving", function(t)
        local h = dirtyAddon(t)
        local ui, L = h.ns.UI, h.ns.L
        local beforeChat = h:Snapshot()
        local beforeDB = h:GetDB()
        local tabNamesBefore = { ui.draft.tabs[1].name, ui.draft.tabs[2].name, ui.draft.tabs[3].name, ui.draft.tabs[4].name }

        ui.closeButton:Click()
        assertNotNil(dialogTitle(h))
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertEqual(dialogBody(h), L.CLOSE_CONFIRM_BODY)
        assertListEqual(dialogButtonTexts(h), { L.BTN_SAVE, L.BTN_DISCARD_CLOSE, L.BTN_CANCEL })
        assertTrue(ui.configFrame:IsShown(), "the config stays visible behind the close confirmation")
        assertEqual(h:GetDB().config.revision, 2, "asking does not save")

        -- Cancel: back to editing with the draft intact and dirty.
        clickReal(h, 3)
        assertNil(dialogTitle(h))
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4)
        assertListEqual({ ui.draft.tabs[1].name, ui.draft.tabs[2].name, ui.draft.tabs[3].name, ui.draft.tabs[4].name }, tabNamesBefore)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)

        -- Don't save and close: config hides, draft is discarded, DB keeps the old preset.
        ui.closeButton:Click()
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        clickReal(h, 2)
        assertNil(dialogTitle(h))
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertEqual(ui.dirty, false)
        assertEqual(ui.closeConfirmPending, false)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:GetDB().config.tabs, beforeDB.config.tabs)
        assertEqual(#h:GetDB().config.tabs, 2)
        assertDeepEqual(h:Snapshot(), beforeChat, "discarding the draft must not touch the chat")

        -- Reopening loads the saved preset, not the discarded draft.
        ui:OpenConfig()
        assertEqual(#ui.draft.tabs, 2)
        assertEqual(ui.dirty, false)
        assertEqual(ui.draft.tabs[2].name, "KeepMe")
    end)

    Test.it("dirty config: the X button also asks; Cancel via the dialog's X/onClose stays in the editor", function(t)
        local h = dirtyAddon(t)
        local ui, L = h.ns.UI, h.ns.L
        ui.closeX:Click()
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, true)
        -- Dialog close (X) triggers onClose = cancel.
        h.ns.UI.dialogClose:Click()
        assertNil(dialogTitle(h))
        assertTrue(ui.configFrame:IsShown(), "cancel keeps the editor open")
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4)
        assertEqual(h:GetDB().config.revision, 2)
    end)

    Test.it("dirty config: Save in the close dialog saves (always bumps) and shows the existing AskApply dialog; Later keeps config open", function(t)
        local h = dirtyAddon(t)
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local titles = trackDialogs(h)
        local beforeChat = h:Snapshot()
        ui.closeButton:Click()
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        clickReal(h, 1) -- Save preset

        -- Save preset path: SaveConfig always assigns the next revision, then AskApplyAfterSave.
        assertEqual(dialogTitle(h), L.ASK_APPLY_TITLE)
        assertListEqual(dialogButtonTexts(h), { L.BTN_APPLY_NOW, L.BTN_LATER })
        local db = h:GetDB()
        assertEqual(db.config.revision, 3, "Save button/close-confirm Save always bumps")
        assertEqual(#db.config.tabs, 4)
        assertEqual(db.config.tabs[4].name, "Fresh")
        assertTrue(ui.configFrame:IsShown(), "saving from the close dialog keeps the editor open")
        assertEqual(ui.dirty, false)
        assertDeepEqual(h:Snapshot(), beforeChat, "saving alone must not apply")
        assertNil(ns.lastResult)

        clickReal(h, 2) -- Later
        assertNil(dialogTitle(h))
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, false)
        assertEqual(#ui.draft.tabs, 4)
        assertEqual(h:GetDB().config.revision, 3)
        assertDeepEqual(h:Snapshot(), beforeChat)
        assertMatches(h.world:GetAllMessageText(), L.CHAT_LATER)
        -- Now clean: closing is direct and asks nothing (exactly one close confirmation in this flow).
        ui.closeButton:Click()
        assertFalse(ui.configFrame:IsShown())
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE, L.ASK_APPLY_TITLE },
            "clean close after Later must not ask again")
    end)

    Test.it("dirty config: Save -> Apply now in the close flow applies replace_all and hides config without a second close prompt", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local titles = trackDialogs(h)
        ui:OnSelect(1)
        ui:SetMessageSelected("LOOT", true) -- change the draft: Trade gets LOOT
        assertDeepEqual(ui.draft.tabs[1].messages, { "SAY", "LOOT" })
        assertEqual(ui.dirty, true)
        ui.closeButton:Click()
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        clickReal(h, 1) -- Save preset
        assertEqual(dialogTitle(h), L.ASK_APPLY_TITLE)
        assertEqual(h:GetDB().config.revision, 3)
        clickReal(h, 1) -- Apply now -> RequestApply default replace_all

        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_all")
        assertEqual(result.revision, 3)
        assertEqual(result.generalUpdated, true)
        assertListEqual(result.created, { "Trade", "KeepMe" })
        assertDeepEqual(result.deleted, { "trade", "Raid", "Fresh" })
        assertDeepEqual(result.kept, { "History" })

        local after = h:Snapshot()
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD", "LOOT" })
        assertListEqual(after.frames[1].channels, { "General" })
        assertEqual(after.frames[4].name, "Trade")
        assertListEqual(after.frames[4].messages, { "SAY", "LOOT" })
        assertEqual(after.frames[5].name, "KeepMe")
        assertListEqual(after.frames[5].messages, { "GUILD" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5 })
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)
        assertEqual(h:GetDB().characters[h.world.state.player.guid].appliedRevision, 3)
        -- Dialog sequence: close confirm -> ask apply -> result. The programmatic
        -- hide inside RequestApply must not add a second close confirmation.
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE, L.ASK_APPLY_TITLE, L.APPLY_OK_TITLE })
    end)

    Test.it("dirty invalid draft: Save in the close dialog shows SAVE_FAILED, keeps config open and dirty, DB unchanged", function(t)
        local h = dirtyAddon(t)
        local ui, L = h.ns.UI, h.ns.L
        ui:OnSelect(1)
        ui:OnNameChanged("History") -- reserved record name -> invalid
        ui.closeButton:Click()
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        clickReal(h, 1) -- Save preset
        assertEqual(dialogTitle(h), L.SAVE_FAILED_TITLE)
        assertTextContains(dialogBody(h), "history")
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, true)
        assertEqual(ui.draft.tabs[1].name, "History")
        assertEqual(h:GetDB().config.revision, 2, "invalid draft does not overwrite the saved preset")
        assertEqual(#h:GetDB().config.tabs, 2)
        clickReal(h, 1) -- OK on the error -> back to the editor, still dirty
        assertNil(dialogTitle(h))
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, true)
        -- Don't save now closes cleanly.
        ui.closeButton:Click()
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        clickReal(h, 2)
        assertFalse(ui.configFrame:IsShown())
        assertEqual(h:GetDB().config.revision, 2)
    end)

    Test.it("Esc / UISpecialFrames: hiding the config while dirty shows the close confirm and re-shows the config after the 0s timer", function(t)
        local h = dirtyAddon(t)
        local ui, L = h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        local beforeChat = h:Snapshot()
        local beforeDraftNames = { ui.draft.tabs[1].name, ui.draft.tabs[2].name, ui.draft.tabs[3].name, ui.draft.tabs[4].name }

        -- Simulate Escape via UISpecialFrames: WoW hides ChatTabPresetsConfigFrame.
        ui.configFrame:Hide()
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE, "Esc on a dirty config must ask")
        assertListEqual(dialogButtonTexts(h), { L.BTN_SAVE, L.BTN_DISCARD_CLOSE, L.BTN_CANCEL })
        assertFalse(ui.configFrame:IsShown(), "the Esc hide happened; the reopen is scheduled via C_Timer.After(0)")
        assertEqual(ui.closeConfirmPending, true)
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4, "the Esc hide must not clear the draft")
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)

        h:AdvanceTime(0) -- run the C_Timer.After(0, reopen)
        assertTrue(ui.configFrame:IsShown(), "config comes back behind the confirmation")
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)

        -- Cancel: dialog closes, config stays visible, draft intact.
        clickReal(h, 3)
        assertNil(dialogTitle(h))
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.closeConfirmPending, false)
        assertEqual(ui.dirty, true)
        assertListEqual({ ui.draft.tabs[1].name, ui.draft.tabs[2].name, ui.draft.tabs[3].name, ui.draft.tabs[4].name }, beforeDraftNames)

        -- Esc again, then Don't save and close: config hides and the draft is discarded; DB/chat unchanged.
        ui.configFrame:Hide()
        h:AdvanceTime(0)
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertTrue(ui.configFrame:IsShown())
        clickReal(h, 2)
        assertNil(dialogTitle(h))
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertEqual(ui.dirty, false)
        assertEqual(ui.closeConfirmPending, false)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)

        -- Clean config: Esc closes directly, no confirmation, draft cleared.
        ui:OpenConfig()
        assertEqual(ui.dirty, false)
        ui.configFrame:Hide()
        assertNil(dialogTitle(h))
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE, L.CLOSE_CONFIRM_TITLE },
            "two dirty Esc attempts ask twice; the clean Esc adds no dialog")
        assertEqual(ui.closeConfirmPending, false)
    end)

    Test.it("Esc while dirty -> Save in the close confirm saves, asks to apply, and does not double-prompt on the programmatic hide", function(t)
        local h = dirtyAddon(t)
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local titles = trackDialogs(h)
        local beforeChat = h:Snapshot()
        ui.configFrame:Hide()
        h:AdvanceTime(0)
        assertTrue(ui.configFrame:IsShown())
        clickReal(h, 1) -- Save preset
        assertEqual(dialogTitle(h), L.ASK_APPLY_TITLE)
        assertEqual(h:GetDB().config.revision, 3)
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, false)
        clickReal(h, 2) -- Later
        assertNil(dialogTitle(h))
        assertTrue(ui.configFrame:IsShown(), "Later returns to the editor (now clean)")
        assertDeepEqual(h:Snapshot(), beforeChat)
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE, L.ASK_APPLY_TITLE },
            "only one close confirmation in this flow; the programmatic hide adds no extra prompt")
        -- Now clean: closing asks nothing.
        ui.closeButton:Click()
        assertFalse(ui.configFrame:IsShown())
        assertNil(dialogTitle(h))
        assertNil(ns.lastResult)
    end)

    Test.it("programmatic hide (HideConfig / ForceHideConfig) discards a dirty draft without any close confirmation", function(t)
        local h = dirtyAddon(t)
        local ui, L = h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        local beforeChat = h:Snapshot()
        ui:HideConfig() -- used by RequestApply
        assertFalse(ui.configFrame:IsShown())
        assertNil(dialogTitle(h), "programmatic hide must not ask")
        assertListEqual(titles, {}, "HideConfig must not show any dialog")
        assertNil(ui.draft)
        assertEqual(ui.dirty, false)
        assertEqual(ui.closeConfirmPending, false)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)

        ui:OpenConfig()
        ui:OnSelect(1)
        ui:OnNameChanged("ChangedName")
        assertEqual(ui.dirty, true)
        ui:ForceHideConfig()
        assertFalse(ui.configFrame:IsShown())
        assertNil(dialogTitle(h))
        assertListEqual(titles, {}, "ForceHideConfig must not show any dialog")
        assertNil(ui.draft)
        assertEqual(ui.closeConfirmPending, false)
    end)

    Test.it("RequestCloseConfig() on dirty config asks; on clean config closes directly", function(t)
        local h = dirtyAddon(t)
        local ui, L = h.ns.UI, h.ns.L
        ui:RequestCloseConfig()
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        clickReal(h, 3) -- Cancel
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, true)
        ui:OnDiscard()
        assertEqual(ui.dirty, false)
        ui:RequestCloseConfig()
        assertNil(dialogTitle(h))
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
    end)
end)

Test.describe("Real UI v1.1: Save button, onboarding and cross-character prompt stay replace_all", function()
    Test.it("the Save button always bumps the revision (SaveConfig) and asks to apply; Apply now applies replace_all", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local beforeChat = h:Snapshot()
        assertEqual(ui.dirty, false)
        ui.saveButton:Click()
        assertEqual(dialogTitle(h), L.ASK_APPLY_TITLE)
        assertMatches(dialogBody(h), "Preset saved%. Apply it to this character now%?")
        assertNotMatches(dialogBody(h), "revision")
        assertEqual(h:GetDB().config.revision, 3, "Save always bumps even when content is unchanged")
        assertTrue(ui.configFrame:IsShown())
        assertDeepEqual(h:Snapshot(), beforeChat, "saving alone does not apply")
        clickReal(h, 1) -- Apply now -> default replace_all
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_all")
        assertEqual(result.revision, 3)
        assertEqual(result.generalUpdated, true)
        assertDeepEqual(result.created, { "Trade", "KeepMe" })
        assertDeepEqual(result.deleted, { "trade", "Raid", "Fresh" })
        assertDeepEqual(result.kept, { "History" })
        local after = h:Snapshot()
        assertListEqual(after.dock, { 1, 2, 3, 4, 5 })
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD", "LOOT" })
        assertFalse(ui.configFrame:IsShown())
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)
        assertEqual(h:GetDB().characters[h.world.state.player.guid].appliedRevision, 3)
    end)

    Test.it("onboarding first button is now 'Read all tabs'; it reads all, saves rev 1, asks, and Apply now applies replace_all", function(t)
        local h = t.NewAddon({ fakeUI = false, world = uiWorld(), advance = 2 })
        local ns, ui, L = h.ns, h.ns.UI, h.ns.L
        assertEqual(dialogTitle(h), L.ONBOARDING_TITLE)
        assertEqual(ui.dialogButtons[1]:GetText(), L.BTN_EXTRACT_NOW)
        assertEqual(L.BTN_EXTRACT_NOW, "Read all tabs")
        assertListEqual(dialogButtonTexts(h), { L.BTN_EXTRACT_NOW, L.BTN_MANUAL_SETUP, L.BTN_LATER_SHORT })
        local beforeChat = h:Snapshot()

        clickReal(h, 1) -- Read all tabs
        assertEqual(dialogTitle(h), L.ASK_APPLY_TITLE)
        local db = h:GetDB()
        assertNotNil(db.config)
        assertEqual(db.config.revision, 1)
        assertEqual(#db.config.tabs, 3, "Trade, Raid, Fresh (History skipped)")
        assertListEqual({ db.config.tabs[1].name, db.config.tabs[2].name, db.config.tabs[3].name }, { "trade", "Raid", "Fresh" })
        assertDeepEqual(h:Snapshot(), beforeChat, "extract + save + ask changes nothing in chat yet")

        clickReal(h, 1) -- Apply now -> replace_all (default)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_all")
        assertEqual(result.generalUpdated, true)
        assertEqual(result.revision, 1)
        assertListEqual({ result.created[1], result.created[2], result.created[3] }, { "trade", "Raid", "Fresh" })
        assertDeepEqual(result.kept, { "History" })
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)
        assertEqual(h:GetDB().characters[h.world.state.player.guid].appliedRevision, 1)
    end)

    Test.it("cross-character prompt Apply applies replace_all (deletes old removable tabs, updates General)", function(t)
        local h = t.NewAddon({ fakeUI = false, world = uiWorld(), db = F.db(savedConfig()), advance = 2 })
        local ns, ui, L = h.ns, h.ns.UI, h.ns.L
        assertEqual(dialogTitle(h), L.CROSS_PROMPT_TITLE)
        assertListEqual(dialogButtonTexts(h), { L.BTN_APPLY, L.BTN_SKIP })
        local beforeChat = h:Snapshot()
        clickReal(h, 1) -- Apply preset
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_all")
        assertEqual(result.generalUpdated, true)
        assertEqual(result.revision, 2)
        assertDeepEqual(result.deleted, { "trade", "Raid", "Fresh" })
        assertDeepEqual(result.kept, { "History" })
        assertDeepEqual(result.created, { "Trade", "KeepMe" })
        local after = h:Snapshot()
        assertNotDeepEqual(after, beforeChat)
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD", "LOOT" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5 })
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)
        assertNotNil(h:GetDB().characters[h.world.state.player.guid].appliedRevision)
    end)
end)
