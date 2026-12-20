-- 50_addon_flow_spec.lua
-- Scenarios A (first-load onboarding), B (extract -> apply), F (login mismatch
-- prompt, including its earlier cross-character cases), G (combat deferral),
-- plus the startup readiness retry loop.

local F = require("support.fixtures")

local function baselineWorld(overrides)
    local world = {
        channels = { "General", "Trade" },
        generalMessages = { "SAY", "GUILD" },
        generalChannels = { "General" },
        windows = {
            [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
            [4] = { name = "Raid", shown = true, docked = 4, messages = { "RAID" }, channels = {} },
            [5] = { name = "Combat History", shown = true, docked = 5, messages = { "SAY", "LOOT" }, channels = { "General" } },
        },
    }
    for k, v in pairs(overrides or {}) do world[k] = v end
    return world
end

local function noSettingsLogin()
    return {
        { "ADDON_LOADED", "ChatTabPresets", false },
        { "PLAYER_LOGIN" },
        { "PLAYER_ENTERING_WORLD", true, false },
    }
end

Test.describe("Scenario A: first account load onboarding", function()
    Test.it("shows nothing before the startup delay, then the onboarding dialog with the 3 buttons in order", function(t)
        local h = t.NewAddon({}) -- login, but do not advance timers
        local L = h.ns.L
        assertNil(h:OpenDialogTitle(), "no dialog directly at login")
        assertEqual(#h.ui.dialogs, 0)
        assertTrue(h.ns.IsChatReadyForMutation(), "default login sequence delivered SETTINGS_LOADED then UPDATE_CHAT_WINDOWS")
        h:AdvanceTime(1.5)
        assertNil(h:OpenDialogTitle(), "still waiting before the 2s startup delay")
        h:AdvanceTime(0.5)
        local d = h:Dialog()
        assertNotNil(d, "onboarding dialog should be open at t=2.0")
        assertEqual(d.title, L.ONBOARDING_TITLE)
        assertEqual(d.body, L.ONBOARDING_BODY)
        assertEqual(#d.buttons, 3)
        assertListEqual({
            d.buttons[1].text, d.buttons[2].text, d.buttons[3].text,
        }, { L.BTN_EXTRACT_NOW, L.BTN_MANUAL_SETUP, L.BTN_LATER_SHORT })
        assertTrue(d.buttons[1].primary == true, "Extract is the primary button")
        assertEqual(#h.ui.dialogs, 1)
        assertTrue(h.ns.autoFlowDone)
        assertNil(h:GetDB().config, "onboarding alone must not create a config")
        assertDeepEqual(h:Snapshot(), t.NewWorld():Snapshot(), "onboarding alone must not change any chat window")
    end)

    Test.it("does not re-show the onboarding for the same session or when RunAutoFlow is called again", function(t)
        local h = t.NewAddon({ advance = 2 })
        assertEqual(h:OpenDialogTitle(), h.ns.L.ONBOARDING_TITLE)
        local count = #h.ui.dialogs
        h:AdvanceTime(30)
        h.ns.RunAutoFlow()
        h.ns.OnStartupReady()
        assertEqual(#h.ui.dialogs, count, "no duplicate onboarding dialogs or timers")
        assertEqual(h:OpenDialogTitle(), h.ns.L.ONBOARDING_TITLE)
    end)

    Test.it("Later button dismisses onboarding (onboardingDismissed=true) and a later login does not show it again", function(t)
        local h = t.NewAddon({ advance = 2 })
        local L = h.ns.L
        local before = h:Snapshot()
        h:ClickDialog(3)
        assertNil(h:Dialog())
        local db = h:GetDB()
        assertEqual(db.onboardingDismissed, true)
        assertNil(db.config, "dismissing onboarding must not save a preset")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_ONBOARDING_LATER)
        assertDeepEqual(h:Snapshot(), before, "no chat window changed")

        local h2 = h:NextCharacter({ character = F.ALT, advance = 2 })
        assertNil(h2:Dialog(), "dismissed onboarding must not re-appear (same account, still no config)")
        assertEqual(#h2.ui.dialogs, 0)
        assertEqual(h2:GetDB().onboardingDismissed, true)
    end)

    Test.it("closing the onboarding dialog (X/Escape) counts as Later", function(t)
        local h = t.NewAddon({ advance = 2 })
        local before = h:Snapshot()
        assertTrue(h:CloseDialog(), "there should be an open onboarding dialog to close")
        assertNil(h:Dialog())
        assertEqual(h:GetDB().onboardingDismissed, true)
        assertNil(h:GetDB().config)
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("Manual setup button opens the config UI and leaves the DB/config untouched", function(t)
        local h = t.NewAddon({ advance = 2 })
        local before = h:Snapshot()
        h:ClickDialog(2)
        assertEqual(h.ui.openConfigCalls, 1)
        assertNil(h:Dialog(), "the onboarding dialog is replaced/closed by the config UI")
        local db = h:GetDB()
        assertEqual(db.onboardingDismissed, false)
        assertNil(db.config)
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("no onboarding when a previous session dismissed it and no config was saved", function(t)
        local db = F.db(nil, { missingConfig = true, onboardingDismissed = true })
        local h = t.NewAddon({ db = db, advance = 10 })
        assertNil(h:Dialog())
        assertEqual(#h.ui.dialogs, 0)
        assertNil(h:GetDB().config)
        assertTrue(h.ns.autoFlowDone)
    end)
end)

Test.describe("Scenario A/readiness: startup retry and fallback timeouts", function()
    Test.it("retries every 0.5s while unready, then falls back after the 9s timeout", function(t)
        local h = t.NewAddon({ loginEvents = noSettingsLogin(), advance = 0 })
        local ns = h.ns
        assertNotNil(ns.enterWorldAt)
        assertFalse(ns.IsChatReadyForMutation())
        h:AdvanceTime(1.5)
        assertNil(h:Dialog(), "startup delay is 2s")
        assertEqual(ns.startupAttempts, 0)
        h:AdvanceTime(7.0) -- t=8.5: attempts at 2.0, 2.5, ..., 8.5 = 14
        assertNil(h:Dialog(), "must not open the flow before the timeout")
        assertEqual(ns.startupAttempts, 14)
        assertFalse(ns.startupTimedOut)
        assertFalse(ns.IsChatReadyForMutation())
        h:AdvanceTime(0.5) -- t=9.0, 15th attempt -> elapsed >= STARTUP_TIMEOUT
        assertTrue(ns.startupTimedOut)
        assertEqual(ns.startupAttempts, 15)
        assertEqual(h:OpenDialogTitle(), ns.L.ONBOARDING_TITLE, "timeout fallback shows onboarding")
        h:AdvanceTime(10)
        assertEqual(#h.ui.dialogs, 1, "no further retries after the flow has run")
    end)

    Test.it("a late SETTINGS_LOADED opens the flow 2s later (settle fallback) when UPDATE_CHAT_WINDOWS never arrives", function(t)
        local h = t.NewAddon({ loginEvents = noSettingsLogin(), advance = 0 })
        local ns = h.ns
        h:AdvanceTime(1.5)
        h:FireEvent("SETTINGS_LOADED") -- settingsLoadedAt = 1.5
        assertTrue(ns.settingsLoaded)
        assertFalse(ns.IsChatReadyForMutation())
        h:AdvanceTime(1.5) -- t=3.0; attempts at 2.0, 2.5, 3.0 -> settle at 3.5 not yet
        assertNil(h:Dialog())
        assertEqual(ns.startupAttempts, 3)
        assertFalse(ns.startupSettled)
        h:AdvanceTime(0.5) -- t=3.5: now - 1.5 == 2.0 -> settled
        assertTrue(ns.startupSettled)
        assertEqual(h:OpenDialogTitle(), ns.L.ONBOARDING_TITLE)
        assertFalse(ns.chatWindowsUpdated)
        assertTrue(ns.IsChatReadyForMutation())
    end)

    Test.it("UPDATE_CHAT_WINDOWS received BEFORE SETTINGS_LOADED does not count as ready", function(t)
        local h = t.NewAddon({
            loginEvents = {
                { "ADDON_LOADED", "ChatTabPresets", false },
                { "PLAYER_LOGIN" },
                { "UPDATE_CHAT_WINDOWS" }, -- too early
                { "PLAYER_ENTERING_WORLD", true, false },
            },
            advance = 0,
        })
        local ns = h.ns
        assertFalse(ns.settingsLoaded)
        assertFalse(ns.chatWindowsUpdated, "an UPDATE before SETTINGS_LOADED must be ignored")
        h:AdvanceTime(1.0) -- t=1.0
        h:FireEvent("SETTINGS_LOADED")
        assertTrue(ns.settingsLoaded)
        assertFalse(ns.chatWindowsUpdated, "the early UPDATE still does not count")
        assertFalse(ns.IsChatReadyForMutation())
        h:AdvanceTime(1.0) -- t=2.0: first attempt; settle is (2-1)=1 < 2 -> retry
        assertNil(h:Dialog())
        assertFalse(ns.startupSettled)
        h:AdvanceTime(1.0) -- t=3.0: attempts 2.5, 3.0; settle (3-1)=2 -> ready
        assertTrue(ns.startupSettled)
        assertFalse(ns.chatWindowsUpdated)
        assertEqual(h:OpenDialogTitle(), ns.L.ONBOARDING_TITLE)
    end)

    Test.it("RequestApply and ExtractCurrentLayout refuse while unready and do not mark the character prompted", function(t)
        local h = t.NewAddon({ loginEvents = noSettingsLogin(), advance = 0 })
        local ns = h.ns
        local before = h:Snapshot()
        local res = ns.RequestApply(F.config())
        assertFalse(res.ok)
        assertEqual(res.stage, "preflight")
        assertEqual(res.error, ns.L.ERR_NOT_READY)
        assertNil(ns.GetCharacterState(false), "unready refusal must not create/mark character state")
        assertEqual(h:OpenDialogTitle(), ns.L.NOT_READY_TITLE)
        local draft, meta, err = ns.ExtractCurrentLayout()
        assertNil(draft); assertNil(meta); assertEqual(err, ns.L.ERR_NOT_READY)
        assertDeepEqual(h:Snapshot(), before)
        -- Once the ready events arrive, both work.
        h:FireEvent("SETTINGS_LOADED")
        h:FireEvent("UPDATE_CHAT_WINDOWS")
        assertTrue(ns.IsChatReadyForMutation())
        local draft2 = ns.ExtractCurrentLayout()
        assertNotNil(draft2)
        h:ClickDialog(1) -- dismiss the NOT_READY message
        local res2 = ns.RequestApply(F.config())
        assertTrue(res2.ok, tostring(res2.error))
    end)

    Test.it("a cross-character prompt opened before readiness refuses Apply, keeps prompted=false, and can be retried later", function(t)
        local h = t.NewAddon({
            loginEvents = noSettingsLogin(),
            db = F.db(F.config({ revision = 3 })),
            advance = 0,
        })
        local ns = h.ns
        local config = ns.GetValidSavedConfig()
        assertNotNil(config)
        ns.ShowCrossCharacterPrompt(config)
        assertEqual(h:OpenDialogTitle(), ns.L.CROSS_PROMPT_TITLE)
        local before = h:Snapshot()
        h:ClickDialog(1) -- "Apply preset" while unready
        local res = ns.lastResult
        assertEqual(h:OpenDialogTitle(), ns.L.NOT_READY_TITLE, "user gets an explicit 'still loading' message")
        assertNil(res, "no apply result should be recorded")
        assertNil(ns.GetCharacterState(false), "prompted must stay false so the character is asked again")
        assertDeepEqual(h:Snapshot(), before, "nothing may be applied while unready")
        local refusedDB = h:GetDB()
        assertNil(refusedDB.characters[h.world.state.player.guid], "no character state may be written on an unready refusal")
        -- become ready, dismiss the message, ask again
        h:FireEvent("SETTINGS_LOADED")
        h:FireEvent("UPDATE_CHAT_WINDOWS")
        assertTrue(ns.IsChatReadyForMutation())
        h:ClickDialog(1) -- OK on NOT_READY message (no onAck)
        assertNil(h:Dialog())
        ns.ShowCrossCharacterPrompt(config)
        assertEqual(h:OpenDialogTitle(), ns.L.CROSS_PROMPT_TITLE)
        h:ClickDialog(1)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        local state = ns.GetCharacterState(false)
        assertNotNil(state)
        assertEqual(state.prompted, true)
        assertEqual(state.appliedRevision, 3)
    end)
end)

Test.describe("Scenario B: onboarding extract -> save -> ask -> apply (or Later)", function()
    local function extractedBaseline(t)
        return t.NewAddon({ world = baselineWorld(), advance = 2 })
    end

    Test.it("extract captures General + removable tabs, skips protected tabs, saves rev 1, and asks whether to apply", function(t)
        local h = extractedBaseline(t)
        local ns, L = h.ns, h.ns.L
        assertEqual(h:OpenDialogTitle(), L.ONBOARDING_TITLE)
        local before = h:Snapshot()
        h:ClickDialog(1) -- Extract current tabs

        local db = h:GetDB()
        assertNotNil(db.config, "extraction must save a config")
        assertEqual(db.config.revision, 1)
        assertEqual(db.onboardingDismissed, true)
        assertDeepEqual(db.config.general, { messages = { "SAY", "GUILD" }, channels = { "General" } })
        assertEqual(#db.config.tabs, 2)
        assertDeepEqual(db.config.tabs[1], { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "Trade" } })
        assertDeepEqual(db.config.tabs[2], { name = "Raid", messages = { "RAID" }, channels = {} })
        local guid = h.world.state.player.guid
        assertEqual(db.characters[guid].prompted, true)
        assertNil(db.characters[guid].appliedRevision, "not applied yet")

        local d = h:Dialog()
        assertNotNil(d, "a follow-up dialog should ask whether to apply")
        assertEqual(d.title, L.ASK_APPLY_TITLE)
        assertEqual(#d.buttons, 2)
        assertListEqual({ d.buttons[1].text, d.buttons[2].text }, { L.BTN_APPLY_NOW, L.BTN_LATER })
        assertTrue(d.buttons[1].primary == true)
        assertMatches(d.body, "Combat History", "body should mention the skipped protected tab")
        assertMatches(d.body, "Delete 2 removable tabs")
        assertMatches(d.body, "Create 2 new tabs from the preset")
        assertMatches(d.body, "Apply it to this character now?")
        assertNotMatches(d.body, "revision")
        assertNotMatches(d.body, "Preset revision")
        assertDeepEqual(h:Snapshot(), before, "extract/save/ask must not change any chat window yet")
    end)

    Test.it("Apply now applies the saved config; protected tab kept, old user tabs replaced in order, selection restored", function(t)
        local h = extractedBaseline(t)
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        h:ClickDialog(1) -- extract
        h:ClickDialog(1) -- Apply now

        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.revision, 1)
        assertDeepEqual(result.deleted, { "Trade", "Raid" })
        assertDeepEqual(result.kept, { "Combat History" })
        assertDeepEqual(result.created, { "Trade", "Raid" })
        assertDeepEqual(result.unavailable, {})
        assertEqual(result.general.messages, 2)
        assertEqual(result.general.channels, 1)

        local after = h:Snapshot()
        -- General becomes the captured config.
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD" })
        assertListEqual(after.frames[1].channels, { "General" })
        assertListEqual(after.windows[1].messages, { "SAY", "GUILD" })
        assertListEqual(after.windows[1].channels, { "General" })
        assertEqual(after.frames[1].name, "General")
        -- Old user tabs 3/4 were closed and recreated in config order.
        assertListEqual({ after.frames[3].name, after.frames[4].name }, { "Trade", "Raid" })
        assertListEqual(after.frames[3].messages, { "SAY", "CHANNEL" })
        assertListEqual(after.frames[3].channels, { "Trade" })
        assertListEqual(after.frames[4].messages, { "RAID" })
        assertListEqual(after.frames[4].channels, {})
        -- Protected tab content untouched. (Its dock position shifts: new tabs append.)
        local keptBefore, keptAfter = before.frames[5], after.frames[5]
        for _, field in ipairs({ "name", "tab", "shown", "docked", "messages", "channels", "zoneChannels", "font", "locked" }) do
            assertDeepEqual(keptAfter[field], keptBefore[field], "protected tab field must be unchanged: " .. field)
        end
        assertEqual(keptAfter.name, "Combat History")
        assertListEqual(keptAfter.messages, { "SAY", "LOOT" })
        -- Live appends new tabs after the still-docked protected tab.
        assertListEqual(after.dock, { 1, 2, 5, 3, 4 })
        assertEqual(after.selectedDock, 1)
        assertEqual(after.selectedDockGlobal, 1)
        assertEqual(after.selectedChat, 1)
        assertEqual(after.currentChatFrameId, 1)

        -- Result dialog + chat feedback + DB character state.
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.APPLY_OK_TITLE)
        assertEqual(h:LastMessage().title, L.APPLY_OK_TITLE)
        assertMatches(d.body, "Combat History")
        assertMatches(d.body, "Trade")
        assertMatches(d.body, "Raid")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_APPLIED)
        local db = h:GetDB()
        local guid = h.world.state.player.guid
        assertEqual(db.characters[guid].prompted, true)
        assertEqual(db.characters[guid].appliedRevision, 1)
        assertNil(db.characters[guid].lastApplyHadWarnings)
        assertEqual(db.config.revision, 1)
        assertNil(ns.pendingApply)
    end)

    Test.it("Later after saving keeps the saved config and does not apply; a next login with the same layout has no mismatch to prompt", function(t)
        local h = extractedBaseline(t)
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        h:ClickDialog(1) -- extract
        assertEqual(h:OpenDialogTitle(), L.ASK_APPLY_TITLE)
        h:ClickDialog(2) -- Later
        assertNil(h:Dialog())
        local db = h:GetDB()
        assertNotNil(db.config)
        assertEqual(db.config.revision, 1)
        local guid = h.world.state.player.guid
        assertEqual(db.characters[guid].prompted, true)
        assertNil(db.characters[guid].appliedRevision)
        assertDeepEqual(h:Snapshot(), before, "Later must not change any chat tab")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_LATER)

        -- Same character logs in again: the layout still matches the saved config,
        -- so there is no mismatch prompt and no silent apply.
        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog(), "matching layout must not be asked again")
        assertEqual(#h2.ui.dialogs, 0)
        assertDeepEqual(h2:Snapshot(), before, "a fresh login must not silently apply the saved preset")
    end)

    Test.it("closing the apply-after-save dialog counts as Later", function(t)
        local h = extractedBaseline(t)
        local before = h:Snapshot()
        h:ClickDialog(1) -- extract
        assertEqual(h:OpenDialogTitle(), h.ns.L.ASK_APPLY_TITLE)
        h:CloseDialog()
        assertNil(h:Dialog())
        assertNotNil(h:GetDB().config)
        assertDeepEqual(h:Snapshot(), before)
        assertMatches(h.world:GetAllMessageText(), h.ns.L.CHAT_LATER)
    end)

    Test.it("onboarding extract with no user tabs saves General only and applies cleanly", function(t)
        local h = t.NewAddon({
            world = { channels = { "General" }, generalMessages = { "SAY", "GUILD", "LOOT" }, generalChannels = { "General" } },
            advance = 2,
        })
        local ns, L = h.ns, h.ns.L
        h:ClickDialog(1)
        local db = h:GetDB()
        assertEqual(#db.config.tabs, 0)
        assertDeepEqual(db.config.general, { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General" } })
        assertEqual(h:OpenDialogTitle(), L.ASK_APPLY_TITLE)
        h:ClickDialog(1)
        local result = ns.lastResult
        assertTrue(result.ok, tostring(result.error))
        assertDeepEqual(result.created, {})
        assertDeepEqual(result.deleted, {})
        assertDeepEqual(result.kept, {})
        local s = h:Snapshot()
        assertListEqual(s.active, { 1, 2 })
        assertListEqual(s.dock, { 1, 2 })
        assertListEqual(s.frames[1].messages, { "SAY", "GUILD", "LOOT" })
        assertEqual(s.selectedDock, 1)
        assertEqual(h:GetDB().characters[h.world.state.player.guid].appliedRevision, 1)
    end)

    Test.it("onboarding extract on an entirely empty layout reports an error, saves nothing, and returns to onboarding", function(t)
        local h = t.NewAddon({
            world = { channels = {}, generalMessages = {}, generalChannels = {} },
            advance = 2,
        })
        local ns, L = h.ns, h.ns.L
        h:ClickDialog(1) -- extract -> refused (ERR_EXTRACT_EMPTY)
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.EXTRACT_FAILED_TITLE)
        assertMatches(d.body, L.ERR_EXTRACT_EMPTY)
        assertNil(h:GetDB().config, "no empty preset may be saved")
        assertNil(ns.GetCharacterState(false), "failed extract must not mark the character prompted")
        assertNil(h:LastResult())
        h:ClickDialog(1) -- OK -> ShowOnboarding again
        assertEqual(h:OpenDialogTitle(), L.ONBOARDING_TITLE)
        assertEqual(h:LastMessage().title, L.EXTRACT_FAILED_TITLE)
    end)

    Test.it("onboarding extract while unready reports the error and saves nothing", function(t)
        local h = t.NewAddon({ loginEvents = noSettingsLogin(), advance = 0 })
        local ns, L = h.ns, h.ns.L
        ns.ShowOnboarding()
        assertEqual(h:OpenDialogTitle(), L.ONBOARDING_TITLE)
        h:ClickDialog(1)
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.EXTRACT_FAILED_TITLE)
        assertMatches(d.body, L.ERR_NOT_READY)
        assertNil(h:GetDB().config)
        assertNil(ns.GetCharacterState(false))
    end)
end)

Test.describe("Scenario F: login mismatch prompt (saved preset differs from live layout)", function()
    local function crossWorld()
        return {
            channels = { "General", "Trade" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                [4] = { name = "OldTrade", shown = true, docked = 4, messages = { "SAY" } },
                [5] = { name = "OldRaid", shown = true, docked = 5, messages = { "RAID" } },
            },
        }
    end
    local function crossConfig()
        return F.config({
            revision = 3,
            general = { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General" } },
            tabs = {
                { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "General" } },
                { name = "Raid", messages = { "RAID" }, channels = {} },
            },
        })
    end
    local function crossAddon(t, opts)
        opts = opts or {}
        return t.NewAddon({
            world = opts.world or crossWorld(),
            db = opts.db or F.db(crossConfig()),
            loginEvents = opts.loginEvents,
            advance = opts.advance or 2,
        })
    end

    Test.it("asks whether to apply the saved preset when the layout differs, without changing any tab yet", function(t)
        local h = crossAddon(t)
        local ns, L = h.ns, h.ns.L
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.CROSS_PROMPT_TITLE)
        assertEqual(#d.buttons, 2)
        assertListEqual({ d.buttons[1].text, d.buttons[2].text }, { L.BTN_APPLY, L.BTN_SKIP })
        assertTrue(d.buttons[1].primary == true)
        assertMatches(d.body, "differ from the saved preset")
        assertMatches(d.body, "2 new tabs")
        assertMatches(d.body, "History")
        assertNotMatches(d.body, "revision")
        assertNotMatches(d.body, "handled it yet")
        assertEqual(h:OpenDialogTitle(), L.CROSS_PROMPT_TITLE, "onboarding must not appear when a config exists")
        assertEqual(#h.ui.dialogs, 1)
        local state = ns.GetCharacterState(false)
        assertNotNil(state, "GetCurrentUserTabs-style flow may create the state entry, but prompted must not be set")
        assertNil(state.prompted)
        assertNil(state.appliedRevision)
        assertNil(h:LastResult(), "nothing is applied until the user chooses")
        assertEqual(h:Snapshot().frames[4].name, "OldTrade", "old tabs still present before applying")
    end)

    Test.it("Apply now applies the config, records choice=apply and appliedRevision, and deletes only removable tabs", function(t)
        local h = crossAddon(t)
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        h:ClickDialog(1) -- Apply preset
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.revision, 3)
        assertDeepEqual(result.deleted, { "OldTrade", "OldRaid" })
        assertDeepEqual(result.kept, { "History" })
        assertDeepEqual(result.created, { "Trade", "Raid" })
        assertDeepEqual(result.unavailable, {})
        local after = h:Snapshot()
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD", "LOOT" })
        assertListEqual(after.frames[1].channels, { "General" })
        assertEqual(after.frames[3].name, "History", "protected tab untouched")
        for _, field in ipairs({ "name", "tab", "shown", "docked", "messages", "channels" }) do
            assertDeepEqual(after.frames[3][field], before.frames[3][field])
        end
        assertListEqual({ after.frames[4].name, after.frames[5].name }, { "Trade", "Raid" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5 }, "kept 3 stays; new tabs append/reuse 4,5")
        assertEqual(h:OpenDialogTitle(), L.APPLY_OK_TITLE)
        local state = ns.GetCharacterState(false)
        assertEqual(state.prompted, true)
        assertEqual(state.appliedRevision, 3)
        local db = h:GetDB()
        assertEqual(db.config.revision, 3, "applying does not rewrite the shared config")
        assertEqual(db.characters[h.world.state.player.guid].appliedRevision, 3)
    end)

    Test.it("Don't apply records the sticky opt-out, changes nothing, and does not pop up on the next login", function(t)
        local h = crossAddon(t)
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        h:ClickDialog(2) -- Not now
        assertNil(h:Dialog())
        local state = ns.GetCharacterState(false)
        assertNotNil(state)
        assertEqual(state.prompted, true)
        assertEqual(state.autoApplyDeclined, true)
        assertEqual(state.autoApplyChoice, "do_not_apply")
        assertNil(state.appliedRevision)
        assertNil(h:LastResult())
        assertDeepEqual(h:Snapshot(), before, "declining must not change any chat tab")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_SKIPPED)

        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog(), "prompted character is not asked again")
        assertEqual(#h2.ui.dialogs, 0)
        assertDeepEqual(h2:Snapshot(), before, "declining must not silently apply on next login")
    end)

    Test.it("closing the cross-character prompt counts as Not now", function(t)
        local h = crossAddon(t)
        local before = h:Snapshot()
        h:CloseDialog()
        assertNil(h:Dialog())
        local state = h.ns.GetCharacterState(false)
        assertEqual(state.prompted, true)
        assertNil(state.appliedRevision)
        assertDeepEqual(h:Snapshot(), before)
        assertMatches(h.world:GetAllMessageText(), h.ns.L.CHAT_SKIPPED)
    end)

    Test.it("after applying, a next login with the same layout is not asked again (a later layout drift would prompt)", function(t)
        local h = crossAddon(t)
        h:ClickDialog(1)
        assertTrue(h.ns.lastResult.ok)
        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog())
        assertEqual(#h2.ui.dialogs, 0)
    end)

    Test.it("a second character (Alt) is prompted independently and applying does not affect the first character's state", function(t)
        local h = crossAddon(t)
        h:ClickDialog(2) -- Tester declines
        local testerGuid = h.world.state.player.guid
        local testerStateBefore = h:GetDB().characters[testerGuid]
        assertEqual(testerStateBefore.prompted, true)

        local alt = h:NextCharacter({ character = F.ALT, advance = 2 })
        local altGuid = alt.world.state.player.guid
        assertNotEqual(altGuid, testerGuid)
        assertEqual(alt:OpenDialogTitle(), alt.ns.L.CROSS_PROMPT_TITLE, "Alt gets its own first-load prompt")
        local beforeAlt = alt:Snapshot()
        alt:ClickDialog(1) -- Alt applies
        assertTrue(alt.ns.lastResult.ok)
        local db = alt:GetDB()
        assertEqual(db.characters[altGuid].prompted, true)
        assertEqual(db.characters[altGuid].appliedRevision, 3)
        assertEqual(db.characters[testerGuid].prompted, true)
        assertNil(db.characters[testerGuid].appliedRevision, "Tester's decline state must not be overwritten")
        assertEqual(#alt.ui.dialogs, 2, "Alt: cross prompt then result message")
        assertNotDeepEqual(alt:Snapshot(), beforeAlt)
        -- Tester's own next login still gets no prompt.
        local testerAgain = alt:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(testerAgain:Dialog())
    end)

    Test.it("an invalid saved config produces an explicit error message instead of a prompt or silent failure", function(t)
        local db = F.db(F.config({
            revision = 6,
            tabs = { { name = "History", messages = {}, channels = {} } },
        }))
        local h = t.NewAddon({ world = crossWorld(), db = db, advance = 2 })
        local ns, L = h.ns, h.ns.L
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.INVALID_CONFIG_TITLE)
        assertMatches(d.body, "history") -- the validation error is included
        assertEqual(#h.ui.dialogs, 1)
        assertNil(ns.GetCharacterState(false), "nothing should mark the character prompted")
        assertNil(h:LastResult())
        assertListEqual(h:Snapshot().active, { 1, 2, 3, 4, 5 }, "no tab may be touched")
    end)
end)

Test.describe("Scenario G: combat defers apply until PLAYER_REGEN_ENABLED", function()
    local function combatSetup(t, opts)
        opts = opts or {}
        local config = F.config({ revision = 2 })
        local world = {
            channels = { "General", "Trade" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "OldTrade", shown = true, docked = 3, messages = { "SAY" } },
                [4] = { name = "OldRaid", shown = true, docked = 4, messages = { "RAID" } },
            },
        }
        local db = F.db(config, opts.dbOpts)
        local h = t.NewAddon({ world = world, db = db, advance = opts.advance or 0 })
        return h, config
    end

    Test.it("RequestApply in combat returns deferred, changes nothing, and applies on PLAYER_REGEN_ENABLED", function(t)
        local h, config = combatSetup(t)
        local ns, L = h.ns, h.ns.L
        h:SetCombat(true)
        assertTrue(h.env.InCombatLockdown())
        local before = h:Snapshot()
        local res = ns.RequestApply(config)
        assertFalse(res.ok)
        assertTrue(res.deferred)
        assertEqual(res.reason, "combat")
        assertNil(ns.lastResult, "no result dialog yet")
        assertNotNil(ns.pendingApply)
        assertDeepEqual(ns.pendingApply.config, config)
        assertDeepEqual(h:Snapshot(), before, "combat deferral must not touch any chat tab")
        assertEqual(h:OpenDialogTitle(), L.APPLY_QUEUED_TITLE)
        assertMatches(h.world:GetAllMessageText(), L.CHAT_QUEUED)
        local guid = h.world.state.player.guid
        local db = h:GetDB()
        assertEqual(db.characters[guid].prompted, true, "explicit request marks prompted")
        assertNil(db.characters[guid].appliedRevision)
        -- Still in combat: processing explicitly is a no-op and keeps the request queued.
        assertNil(ns.ProcessPendingApply())
        assertNotNil(ns.pendingApply)
        assertDeepEqual(h:Snapshot(), before)

        h:SetCombat(false) -- fires PLAYER_REGEN_ENABLED
        assertNil(ns.pendingApply, "pending apply consumed after combat ends")
        local result = ns.lastResult
        assertNotNil(result, "result should be shown after leaving combat")
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.revision, 2)
        assertDeepEqual(h:Snapshot().frames[1].messages, config.general.messages)
        assertListEqual(h:Snapshot().frames[1].channels, config.general.channels)
        assertListEqual({ h:Snapshot().frames[3].name, h:Snapshot().frames[4].name }, { "Trade", "Raid" })
        assertEqual(h:OpenDialogTitle(), L.APPLY_OK_TITLE)
        assertEqual(h:GetDB().characters[guid].appliedRevision, 2)
        assertEqual(#h.ui.messages, 2, "queued message + result message")
    end)

    Test.it("pending apply does not fire on an unrelated event; only PLAYER_REGEN_ENABLED processes it", function(t)
        local h, config = combatSetup(t)
        local ns = h.ns
        h:SetCombat(true)
        ns.RequestApply(config)
        assertNotNil(ns.pendingApply)
        h:FireEvent("PLAYER_ENTERING_WORLD", false, true)
        h:FireEvent("UPDATE_CHAT_WINDOWS")
        assertNotNil(ns.pendingApply)
        assertNil(ns.lastResult)
        assertEqual(h:Snapshot().frames[3].name, "OldTrade")
        h:SetCombat(false)
        assertNil(ns.pendingApply)
        assertNotNil(ns.lastResult)
        assertTrue(ns.lastResult.ok)
    end)

    Test.it("allowCombat=true forces the apply through in combat (test escape hatch)", function(t)
        local h, config = combatSetup(t)
        local ns = h.ns
        h:SetCombat(true)
        local res = ns.RequestApply(config, { allowCombat = true })
        assertTrue(res.ok, tostring(res.error))
        assertNil(ns.pendingApply)
        assertTrue(h.env.InCombatLockdown(), "still in combat; only the guard was bypassed")
        assertListEqual(h:Snapshot().frames[1].messages, config.general.messages)
        assertEqual(h:OpenDialogTitle(), h.ns.L.APPLY_OK_TITLE)
    end)

    Test.it("startup auto-flow waits for combat to end before showing the mismatch prompt", function(t)
        local config = F.config({ revision = 3 })
        local h = t.NewAddon({
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
            },
            db = F.db(config),
            advance = 0,
        })
        local ns, L = h.ns, h.ns.L
        h:SetCombat(true)
        local before = h:Snapshot()
        h:AdvanceTime(2.0) -- first startup attempt happens while in combat
        assertNil(h:Dialog(), "no prompt while the player is in combat")
        assertTrue(ns.pendingAutoFlow)
        assertEqual(ns.startupAttempts, 1)
        h:AdvanceTime(15)
        assertNil(h:Dialog(), "no retry timers are scheduled while in combat")
        assertDeepEqual(h:Snapshot(), before)
        assertNil(ns.GetCharacterState(false))
        h:SetCombat(false) -- PLAYER_REGEN_ENABLED -> pendingAutoFlow -> OnStartupReady -> RunAutoFlow
        assertFalse(ns.pendingAutoFlow == true)
        assertEqual(h:OpenDialogTitle(), L.CROSS_PROMPT_TITLE)
        assertNotNil(ns.GetCharacterState(false))
        assertNil(ns.GetCharacterState(false).prompted, "asking must not count as answered")
        before.combat = false -- compare the chat shape only; leaving combat necessarily flips this flag
        assertDeepEqual(h:Snapshot(), before, "the prompt itself must not change chat tabs")
        h:ClickDialog(1)
        assertTrue(ns.lastResult.ok, tostring(ns.lastResult.error))
        assertListEqual(h:Snapshot().frames[1].messages, config.general.messages)
    end)

    Test.it("startup in combat with no config shows onboarding after combat ends", function(t)
        local h = t.NewAddon({ advance = 0 })
        local ns, L = h.ns, h.ns.L
        h:SetCombat(true)
        h:AdvanceTime(2.0)
        assertNil(h:Dialog())
        assertTrue(ns.pendingAutoFlow)
        h:AdvanceTime(10)
        assertNil(h:Dialog())
        h:SetCombat(false)
        assertEqual(h:OpenDialogTitle(), L.ONBOARDING_TITLE)
    end)
end)
