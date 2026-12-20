-- 70_addon_ui_smoke_spec.lua
-- Real UI.lua headless smoke: no fake UI. The real frame-building code runs on
-- the widget mock; tests press the real dialog buttons and call the real config
-- actions (OpenConfig / OnExtract / OnAddTab / OnNameChanged / OnSave / ...).

local F = require("support.fixtures")

local function baselineWorld()
    return {
        channels = { "General", "Trade" },
        generalMessages = { "SAY", "GUILD" },
        generalChannels = { "General" },
        windows = {
            [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
            [4] = { name = "Raid", shown = true, docked = 4, messages = { "RAID" }, channels = {} },
            [5] = { name = "Combat History", shown = true, docked = 5, messages = { "SAY", "LOOT" }, channels = { "General" } },
        },
    }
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
    for i, b in ipairs(ui.dialogButtons or {}) do
        if b:IsShown() then out[#out + 1] = b:GetText() end
    end
    return out
end

local function clickDialog(h, index)
    local b = h.ns.UI.dialogButtons[index]
    assertNotNil(b, "dialog button " .. tostring(index) .. " missing")
    assertTrue(b:IsShown(), "dialog button " .. tostring(index) .. " should be shown")
    b:Click()
end

Test.describe("Real UI smoke: dialogs and the onboarding -> extract -> apply flow", function()
    Test.it("real UI builds the onboarding dialog with the 3 real buttons", function(t)
        local h = t.NewAddon({ fakeUI = false, world = baselineWorld(), advance = 2 })
        local ns, L = h.ns, h.ns.L
        assertNil(h.ui, "fake UI must be disabled for this suite")
        assertNotNil(h.realUI)
        assertEqual(ns.UI, h.realUI)
        assertNotNil(ns.UI.dialogFrame, "real dialog frame should be constructed lazily")
        assertTrue(ns.UI.dialogFrame:IsShown())
        assertEqual(dialogTitle(h), L.ONBOARDING_TITLE)
        assertEqual(dialogBody(h), L.ONBOARDING_BODY)
        assertListEqual(dialogButtonTexts(h), { L.BTN_EXTRACT_NOW, L.BTN_MANUAL_SETUP, L.BTN_LATER_SHORT })
    end)

    Test.it("pressing the real Extract / Apply buttons runs the whole flow and closes on OK", function(t)
        local h = t.NewAddon({ fakeUI = false, world = baselineWorld(), advance = 2 })
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()

        clickDialog(h, 1) -- Extract current tabs
        assertEqual(dialogTitle(h), L.ASK_APPLY_TITLE)
        assertListEqual(dialogButtonTexts(h), { L.BTN_APPLY_NOW, L.BTN_LATER })
        local db = h:GetDB()
        assertNotNil(db.config)
        assertEqual(db.config.revision, 1)
        assertEqual(#db.config.tabs, 2)
        assertDeepEqual(h:Snapshot(), before, "extract + save + ask must not change the chat windows")
        assertMatches(dialogBody(h), "Combat History")

        clickDialog(h, 1) -- Apply now
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)
        assertListEqual(dialogButtonTexts(h), { L.BTN_OK })
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertListEqual(result.created, { "Trade", "Raid" })
        assertDeepEqual(result.kept, { "Combat History" })
        assertListEqual(h:Snapshot().frames[1].messages, { "SAY", "GUILD" })
        assertListEqual(h:Snapshot().frames[1].channels, { "General" })
        assertEqual(h:Snapshot().frames[5].name, "Combat History")
        local guid = h.world.state.player.guid
        assertEqual(h:GetDB().characters[guid].appliedRevision, 1)

        clickDialog(h, 1) -- OK on result -> overlay hides
        assertNil(dialogTitle(h), "dialog overlay should be hidden after OK")
    end)

    Test.it("pressing the real manual-setup button opens the real config frame", function(t)
        local h = t.NewAddon({ fakeUI = false, world = baselineWorld(), advance = 2 })
        local ns, L = h.ns, h.ns.L
        clickDialog(h, 2) -- Set up manually
        assertNil(dialogTitle(h), "onboarding dialog closed")
        assertNotNil(ns.UI.configFrame)
        assertTrue(ns.UI.configFrame:IsShown(), "config frame is shown")
        assertNotNil(ns.UI.draft)
        assertDeepEqual(ns.UI.draft.general.messages, { "SAY", "GUILD" })
        assertEqual(#ns.UI.draft.tabs, 0, "manual draft starts from General only")
        assertEqual(ns.UI.dirty, false)
    end)

    Test.it("pressing the real Later button dismisses onboarding without saving", function(t)
        local h = t.NewAddon({ fakeUI = false, world = baselineWorld(), advance = 2 })
        local before = h:Snapshot()
        clickDialog(h, 3) -- Later
        assertNil(dialogTitle(h))
        assertNil(h:GetDB().config)
        assertEqual(h:GetDB().onboardingDismissed, true)
        assertDeepEqual(h:Snapshot(), before)
        assertMatches(h.world:GetAllMessageText(), h.ns.L.CHAT_ONBOARDING_LATER)
    end)
end)

Test.describe("Real UI smoke: config frame actions", function()
    local function openConfigAddon(t, db)
        local h = t.NewAddon({ fakeUI = false, world = baselineWorld(), db = db, advance = 2 })
        local ns = h.ns
        if db == nil then
            clickDialog(h, 2) -- onboarding "Set up manually" opens the real config frame
        else
            ns.UI:OpenConfig() -- cross-character prompt is open; open the editor explicitly
        end
        assertTrue(ns.UI.configFrame:IsShown(), "config frame should be open")
        return h
    end

    Test.it("OpenConfig / OnExtract / OnAddTab / OnNameChanged / OnSave / OnDeleteTab / OnMoveTab / OnDiscard work", function(t)
        local h = openConfigAddon(t)
        local ns, L = h.ns, h.ns.L
        local ui = ns.UI
        assertEqual(#ui.draft.tabs, 0)

        -- v1.1: OnExtract is an alias of OnReadAll: it MERGES the live layout
        -- into the current draft (General updated, new user tabs appended,
        -- protected/builtin tabs skipped) and does not save.
        assertEqual(#ui.draft.tabs, 0)
        ui:OnExtract()
        assertEqual(#ui.draft.tabs, 2)
        assertEqual(ui.dirty, true)
        assertEqual(ui.draft.tabs[1].name, "Trade")
        assertEqual(ui.draft.tabs[2].name, "Raid")
        assertDeepEqual(ui.draft.general, { messages = { "SAY", "GUILD" }, channels = { "General" } })
        assertEqual(ui.selected, 1, "the editor shows the first preset that received live data")
        assertEqual(ui.transientStatus,
            string.format("Read all tabs: General updated, added: %d (%s), record/reserved skipped: %d; not saved yet",
                2, table.concat({ "Trade", "Raid" }, L.LIST_SEPARATOR), 2))
        assertNil(h:GetDB().config, "reading merges into the draft only; nothing is saved until Save/apply")

        -- Add a tab; default name is made unique and the new tab becomes selected.
        ui:OnSelect("general") -- append after the last preset, as this smoke flow expects
        ui:OnAddTab()
        assertEqual(#ui.draft.tabs, 3)
        assertEqual(type(ui.selected), "number")
        local addedIndex = ui.selected
        local addedName = ui.draft.tabs[addedIndex].name
        assertTrue(type(addedName) == "string" and addedName ~= "")
        ui:OnNameChanged("MyNotes")
        assertEqual(ui.draft.tabs[addedIndex].name, "MyNotes")
        assertEqual(ui.dirty, true)
        assertEqual(ui.editorTitle:GetText(), string.format(L.EDITOR_TITLE_FMT, "MyNotes"))

        -- Select some messages for the new tab through the editor API.
        ui:SetMessageSelected("SAY", true)
        ui:SetMessageSelected("GUILD", true)
        assertListEqual(ui.draft.tabs[addedIndex].messages, { "SAY", "GUILD" })
        ui:SetChannelSelected("General", true)
        assertListEqual(ui.draft.tabs[addedIndex].channels, { "General" })

        -- Move the new tab up one position, then back down.
        ui:OnMoveTab(-1)
        assertEqual(ui.selected, addedIndex - 1)
        assertEqual(ui.draft.tabs[addedIndex - 1].name, "MyNotes")
        ui:OnMoveTab(1)
        assertEqual(ui.selected, addedIndex)
        assertEqual(ui.draft.tabs[addedIndex].name, "MyNotes")

        -- Save: real UI calls SaveConfig then AskApplyAfterSave (dialog).
        ui:OnSave()
        assertEqual(dialogTitle(h), L.ASK_APPLY_TITLE)
        assertMatches(dialogBody(h), "Preset saved%. Apply it to this character now%?")
        assertNotMatches(dialogBody(h), "revision")
        local db = h:GetDB()
        assertNotNil(db.config)
        assertEqual(db.config.revision, 1)
        assertEqual(#db.config.tabs, 3)
        assertEqual(db.config.tabs[3].name, "MyNotes")
        assertDeepEqual(db.config.tabs[3].messages, { "SAY", "GUILD" })
        assertDeepEqual(db.config.tabs[3].channels, { "General" })
        assertEqual(h:Snapshot().frames[4].name, "Raid", "saving alone must not apply")

        -- Later on the apply dialog keeps the saved config, closes the dialog.
        clickDialog(h, 2)
        assertNil(dialogTitle(h))
        assertEqual(#h:GetDB().config.tabs, 3)
        assertEqual(h:Snapshot().frames[1].messages[1], "SAY")

        -- Delete the selected tab.
        ui:OnSelect(3)
        ui:OnDeleteTab()
        assertEqual(#ui.draft.tabs, 2)
        assertEqual(ui.selected, 2)
        ui:OnDiscard()
        assertEqual(#ui.draft.tabs, 3, "discard reloads the saved config")
        assertEqual(ui.dirty, false)
        assertEqual(ui.draft.tabs[3].name, "MyNotes")

        -- Move/delete were only draft edits: DB and live chat are unchanged.
        assertEqual(#h:GetDB().config.tabs, 3)
        assertEqual(h:Snapshot().frames[4].name, "Raid")
    end)

    Test.it("saving an invalid draft shows the real SAVE_FAILED dialog and does not overwrite the DB", function(t)
        local h = openConfigAddon(t, F.db(F.config({ revision = 2 })))
        local ns, L = h.ns, h.ns.L
        local ui = ns.UI
        ui:OnExtract()
        -- Make the first tab name a reserved record keyword.
        ui:OnSelect(1)
        ui:OnNameChanged("Combat History")
        ui:OnSave()
        assertEqual(dialogTitle(h), L.SAVE_FAILED_TITLE)
        assertMatches(dialogBody(h), "History")
        local db = h:GetDB()
        assertEqual(db.config.revision, 2, "invalid draft must not overwrite the saved preset")
        assertEqual(#db.config.tabs, 2)
        -- OK on the error message keeps the editor open with the invalid draft.
        clickDialog(h, 1)
        assertNil(dialogTitle(h))
        assertEqual(ui.draft.tabs[1].name, "Combat History")
    end)

    Test.it("the editor enforces the tab limit when adding tabs (real dialog message)", function(t)
        local tabs = {}
        for i = 1, 7 do tabs[i] = { name = "T" .. i, messages = { "SAY" }, channels = {} } end
        -- Real 12.1.7 reserves 3 windows (General / Combat Log / Voice) -> max 7 preset tabs.
        local h = t.NewAddon({
            fakeUI = false,
            world = {
                reservedWindows = 3,
                voiceTabActive = false,
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
            },
            db = F.db(F.config({ revision = 1, tabs = tabs })),
            advance = 0,
        })
        local ns, L = h.ns, h.ns.L
        local ui = ns.UI
        ui:OpenConfig()
        assertTrue(ui.configFrame:IsShown())
        assertEqual(#ui.draft.tabs, 7, "config with 7 tabs is valid when 3 windows are reserved")
        ui:OnAddTab()
        assertEqual(#ui.draft.tabs, 7, "adding an 8th tab must be refused")
        assertEqual(dialogTitle(h), L.TAB_LIMIT_TITLE)
        assertMatches(dialogBody(h), "7")
    end)
end)

Test.describe("Real UI smoke: pendingApply is cancelled when a new preset version is saved", function()
    local function pendingWorld()
        return {
            channels = { "General" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "OldTab", shown = true, docked = 3, messages = { "SAY" } },
            },
        }
    end

    Test.it("combat queue -> open config -> add tab + save -> Later -> leaving combat applies nothing, old revision does not land", function(t)
        local h = t.NewAddon({
            fakeUI = false,
            world = pendingWorld(),
            db = F.db(F.config({ revision = 1 })),
            advance = 0,
        })
        local ns = h.ns
        local ui = ns.UI
        local before = h:Snapshot()
        h:SetCombat(true)
        local res = ns.RequestApply(ns.GetValidSavedConfig())
        assertTrue(res.deferred)
        assertNotNil(ns.pendingApply)
        assertEqual(ns.pendingApply.config.revision, 1)
        assertEqual(dialogTitle(h), ns.L.APPLY_QUEUED_TITLE)

        -- Open the editor and save a new revision while still in combat.
        ns.UI:OpenConfig()
        assertTrue(ui.configFrame:IsShown())
        ui:OnAddTab()
        ui:OnNameChanged("Fresh")
        ui:OnSave()
        assertEqual(h:GetDB().config.revision, 2)
        assertNil(ns.pendingApply, "saving a new preset version must clear the queued old apply")
        assertEqual(dialogTitle(h), ns.L.ASK_APPLY_TITLE)

        clickDialog(h, 2) -- Later
        assertNil(dialogTitle(h))
        assertNil(ns.pendingApply)

        -- Leaving combat must NOT apply the old revision 1.
        h:SetCombat(false)
        assertNil(ns.pendingApply)
        assertNil(ns.lastResult, "no apply result should be produced after the queue was cancelled")
        assertDeepEqual(h:Snapshot(), before, "the old queued configuration must not land after combat")
        local db = h:GetDB()
        assertEqual(db.config.revision, 2, "the newly saved revision stays in the DB")
        local state = ns.GetCharacterState(false)
        assertNil(state and state.appliedRevision, "nothing was applied, so appliedRevision stays nil")
        assertEqual(h:Snapshot().frames[3].name, "OldTab")
    end)

    Test.it("after saving a new version in combat, choosing Apply now queues the NEW revision and applies it after combat", function(t)
        local h = t.NewAddon({
            fakeUI = false,
            world = pendingWorld(),
            db = F.db(F.config({ revision = 1 })),
            advance = 0,
        })
        local ns = h.ns
        local ui = ns.UI
        h:SetCombat(true)
        assertTrue(ns.RequestApply(ns.GetValidSavedConfig()).deferred)
        assertEqual(ns.pendingApply.config.revision, 1)

        ns.UI:OpenConfig()
        ui:OnAddTab()
        ui:OnNameChanged("Fresh")
        ui:OnSave()
        assertEqual(h:GetDB().config.revision, 2)
        assertNil(ns.pendingApply, "old revision 1 was cleared by saving")
        clickDialog(h, 1) -- Apply now -> RequestApply(rev 2) while still in combat
        assertNotNil(ns.pendingApply, "the new revision should be queued")
        assertEqual(ns.pendingApply.config.revision, 2)
        assertEqual(dialogTitle(h), ns.L.APPLY_QUEUED_TITLE)
        assertNil(ns.lastResult)

        h:SetCombat(false) -- PLAYER_REGEN_ENABLED -> applies revision 2
        assertNil(ns.pendingApply)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.revision, 2)
        assertListEqual(result.created, { "Trade", "Raid", "Fresh" })
        assertDeepEqual(result.deleted, { "OldTab" })
        local s = h:Snapshot()
        assertListEqual(s.frames[1].messages, { "SAY", "GUILD", "LOOT" }, "revision 2 general comes from the editor draft")
        assertListEqual(s.frames[1].channels, { "General" })
        assertEqual(s.frames[3].name, "Trade")
        assertEqual(s.frames[4].name, "Raid")
        assertEqual(s.frames[5].name, "Fresh")
        assertListEqual(s.frames[3].messages, { "SAY", "CHANNEL" })
        local state = ns.GetCharacterState(false)
        assertEqual(state.appliedRevision, 2)
        assertEqual(dialogTitle(h), ns.L.APPLY_OK_TITLE)
    end)
end)
