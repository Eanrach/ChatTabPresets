-- 99_addon_v12_login_flow_spec.lua
-- v1.2 login flow:
--   * every login prints a chat usage hint (/ctp);
--   * saved preset + live layout are compared automatically on login;
--   * mismatch -> one-click apply / don't apply prompt;
--   * choice is persisted per character; "don't apply" suppresses all future
--     automatic popups and only prints a chat reminder at login;
--   * user-facing preset text contains no save-version/revision numbers.

local F = require("support.fixtures")

local function deepCopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[k] = deepCopy(val) end
    return out
end

local function countPlain(haystack, needle)
    local count, from = 0, 1
    while true do
        local a, b = haystack:find(needle, from, true)
        if not a then break end
        count = count + 1
        from = b + 1
    end
    return count
end

local function realDialog(h)
    local ui = h.ns.UI
    if ui.dialogFrame and ui.dialogFrame:IsShown() then
        return { title = ui.dialogTitle:GetText(), body = ui.dialogBody:GetText() }
    end
    return nil
end

-- A layout with General, Trade, Raid and one protected record tab.
local function matchingWorld()
    return {
        channels = { "General", "Trade" },
        generalMessages = { "SAY", "GUILD" },
        generalChannels = { "General" },
        windows = {
            [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
            [4] = { name = "Raid", shown = true, docked = 4, messages = { "RAID" }, channels = {} },
            [5] = { name = "History", shown = true, docked = 5, messages = { "SAY" }, channels = {} },
        },
    }
end

-- Build the normalized config for whatever layout `world` really has.
local function configForWorld(t, world)
    local probe = t.NewAddon({ login = false, world = world or matchingWorld() })
    local draft = assertNotNil(probe.ns.ExtractCurrentLayout())
    draft.revision = 3
    draft.updatedAt = 0
    return draft
end

local function matchingDb(t, world)
    return F.db(configForWorld(t, world), { onboardingDismissed = true })
end

-- A layout that does NOT match savedConfig below.
local function mismatchWorld()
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

local function mismatchSaved()
    return {
        revision = 3,
        updatedAt = 0,
        general = { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General" } },
        tabs = {
            { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "General" } },
            { name = "Raid", messages = { "RAID" }, channels = {} },
        },
    }
end

local function promptAddon(t, db)
    return t.NewAddon({
        world = mismatchWorld(),
        db = db or F.db(mismatchSaved(), { onboardingDismissed = true }),
        advance = 2,
    })
end

Test.describe("v1.2 login chat hint and version-free text", function()
    Test.it("prints the /ctp usage hint once on entering the world, not on later loading screens, and again after a relogin", function(t)
        local h = t.NewAddon({ advance = 2 })
        local L = h.ns.L
        assertMatches(L.CHAT_LOGIN_HINT, "/ctp")
        assertMatches(L.CHAT_LOGIN_HINT, "loaded")
        local text = h.world:GetAllMessageText()
        assertEqual(countPlain(text, L.CHAT_LOGIN_HINT), 1, "login hint must appear exactly once")
        assertMatches(h.world:GetAllMessageText(), "ChatTabPresets") -- the colored chat prefix

        h.world:ResetMessages()
        h:FireEvent("PLAYER_ENTERING_WORLD", false, true) -- loading screen / zoning
        assertEqual(countPlain(h.world:GetAllMessageText(), L.CHAT_LOGIN_HINT), 0,
            "a later PLAYER_ENTERING_WORLD in the same session must not repeat the login hint")

        h:Relogin() -- new Lua state: prints once again
        assertEqual(countPlain(h.world:GetAllMessageText(), L.CHAT_LOGIN_HINT), 1)
    end)

    Test.it("prints the login hint for a saved preset / mismatch prompt and for a matching layout too", function(t)
        local promptH = promptAddon(t)
        local L = promptH.ns.L
        assertEqual(promptH:OpenDialogTitle(), L.CROSS_PROMPT_TITLE)
        assertEqual(countPlain(promptH.world:GetAllMessageText(), L.CHAT_LOGIN_HINT), 1)

        local matchH = t.NewAddon({ world = matchingWorld(), db = matchingDb(t), advance = 2 })
        assertNil(matchH:Dialog(), "a matching layout needs no popup")
        assertEqual(countPlain(matchH.world:GetAllMessageText(), L.CHAT_LOGIN_HINT), 1)
    end)

    Test.it("removes preset save-version wording from all zhCN and enUS localisation strings", function(t)
        local en = t.NewAddon({ login = false }).ns.L
        for key, value in pairs(en) do
            if type(value) == "string" then
                assertNil(value:lower():find("revision", 1, true), "enUS " .. key .. " still mentions revision")
                assertNil(value:find("第 %d 版", 1, true), "enUS " .. key .. " has a preset version placeholder")
            end
        end
        local zh = t.NewAddon({ login = false, world = { locale = "zhCN" } })
        assertTrue(zh.ns.isChinese, "zhCN locale should load")
        for key, value in pairs(zh.ns.L) do
            if type(value) == "string" then
                assertNil(value:find("revision", 1, true), "zhCN " .. key .. " still mentions revision")
                assertNil(value:find("第 %d 版", 1, true), "zhCN " .. key .. " still says 第 N 版")
                assertNil(value:find("预设版本", 1, true), "zhCN " .. key .. " still says 预设版本")
            end
        end
    end)

    Test.it("save / apply / status / footer text is version-free in the real UI and slash output", function(t)
        local h = t.NewAddon({ fakeUI = false, world = mismatchWorld(), db = F.db(mismatchSaved()), advance = 0 })
        local ns, ui, L = h.ns, h.ns.UI, h.ns.L
        ui:OpenConfig()
        assertEqual(ui.statusText:GetText(), L.STATUS_SAVED_NOT_APPLIED_FMT)
        assertNotMatches(ui.statusText:GetText(), "%d")

        -- Save button path: no "revision"/"第 N 版" in chat or ask-apply dialog.
        ui:OnSelect(1)
        ui:SetMessageSelected("LOOT", true)
        ui:OnSave()
        local d = realDialog(h)
        assertNotNil(d)
        assertEqual(d.title, L.ASK_APPLY_TITLE)
        assertMatches(d.body, "Preset saved%. Apply it to this character now%?")
        assertNotMatches(d.body, "revision")
        assertNotMatches(d.body, "第 %d 版")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_SAVED_FMT)
        assertNotMatches(h.world:GetAllMessageText(), "revision")
        ui:HideDialog()

        -- Footer branches: applied / outdated never print a revision number.
        local savedNow = ns.GetValidSavedConfig()
        local res = ns.ApplyAndRecord(savedNow)
        assertTrue(res.ok, tostring(res.error))
        ui:RefreshFooter()
        assertEqual(ui.statusText:GetText(), L.STATUS_SAVED_APPLIED_FMT)
        assertNotMatches(ui.statusText:GetText(), "%d")

        local newer = deepCopy(savedNow)
        newer.general.messages = { "SAY" }
        assertNotNil(ns.SaveConfig(newer))
        ui:RefreshFooter()
        assertEqual(ui.statusText:GetText(), L.STATUS_SAVED_OUTDATED_FMT)
        assertNotMatches(ui.statusText:GetText(), "%d")

        h.world:ResetMessages()
        ns.HandleSlash("status")
        local statusText = h.world:GetAllMessageText()
        assertTextContains(statusText, string.format(L.CHAT_STATUS_CONFIG_FMT, #savedNow.tabs))
        assertNil(statusText:lower():find("revision", 1, true))
        assertNil(statusText:find("第 %d 版", 1, true))
        assertNil(statusText:find("已应用第", 1, true))
    end)
end)

Test.describe("v1.2 Core: current layout vs saved preset comparison", function()
    local function isMatch(t, config, world)
        local h = t.NewAddon({ login = false, world = world or matchingWorld(), db = F.db(config) })
        return h.ns.CurrentLayoutMatchesSaved(config)
    end

    Test.it("reports a matching layout (protected History is skipped, not a difference)", function(t)
        local cfg = configForWorld(t)
        local same, reason = isMatch(t, cfg)
        assertTrue(same)
        assertEqual(reason, "same")
        assertEqual(#cfg.tabs, 2)
    end)

    Test.it("detects General, tab payload, tab name, tab order, extra tab and missing tab differences", function(t)
        local base = configForWorld(t)
        local cases = {
            {
                name = "General message group differs",
                mutate = function(c) c.general.messages = { "SAY" } end,
            },
            {
                name = "General channel differs",
                mutate = function(c) c.general.channels = {} end,
            },
            {
                name = "Tab message groups differ",
                mutate = function(c) c.tabs[1].messages = { "SAY" } end,
            },
            {
                name = "Tab channel differs",
                mutate = function(c) c.tabs[1].channels = {} end,
            },
            {
                name = "Tab name differs by case",
                mutate = function(c) c.tabs[1].name = "trade" end,
            },
            {
                name = "Tab order differs",
                mutate = function(c) c.tabs[1], c.tabs[2] = c.tabs[2], c.tabs[1] end,
            },
            {
                name = "Extra saved tab missing live",
                mutate = function(c) c.tabs[3] = { name = "Extra", messages = { "PARTY" }, channels = {} } end,
            },
            {
                name = "Live tab missing from saved preset",
                mutate = function(c) table.remove(c.tabs, 2) end,
            },
        }
        for _, case in ipairs(cases) do
            local cfg = deepCopy(base)
            case.mutate(cfg)
            local same, reason = isMatch(t, cfg)
            assertFalse(same, case.name .. " must be a mismatch")
            assertEqual(reason, "different", case.name)
        end
    end)

    Test.it("ignores saved channels that are not joined or are disabled, but not channels available on this character", function(t)
        local base = configForWorld(t)
        local withUnavailable = deepCopy(base)
        table.insert(withUnavailable.general.channels, "LocalDefense")
        table.insert(withUnavailable.tabs[1].channels, "LocalDefense")

        -- Not joined: applying would skip LocalDefense on this character.
        local unjoined = matchingWorld() -- channels: General, Trade only
        local same = isMatch(t, withUnavailable, unjoined)
        assertTrue(same, "an unjoined channel cannot be enabled and must not cause a repeated mismatch")
        local probe = t.NewAddon({ login = false, world = unjoined })
        assertFalse(probe.ns.IsChannelAvailableForPreset("LocalDefense"))
        assertTrue(probe.ns.IsChannelAvailableForPreset("Trade"))
        local projected = probe.ns.ProjectConfigToAvailableChannels(withUnavailable)
        assertDeepEqual(projected.general.channels, { "General" })
        assertDeepEqual(projected.tabs[1].channels, { "Trade" })

        -- Joined but disabled: applying also skips it.
        local disabledWorld = matchingWorld()
        disabledWorld.channels = { { name = "General" }, { name = "Trade" }, { name = "LocalDefense", disabled = true } }
        local probeDisabled = t.NewAddon({ login = false, world = disabledWorld })
        assertFalse(probeDisabled.ns.IsChannelAvailableForPreset("LocalDefense"))
        assertTrue(probeDisabled.ns.CurrentLayoutMatchesSaved(withUnavailable))

        -- Joined and enabled: now the saved preset really should enable it on General/Trade.
        local joinedWorld = matchingWorld()
        joinedWorld.channels = { "General", "Trade", "LocalDefense" }
        local probeJoined = t.NewAddon({ login = false, world = joinedWorld })
        assertTrue(probeJoined.ns.IsChannelAvailableForPreset("LocalDefense"))
        local joinedSame, joinedReason = probeJoined.ns.CurrentLayoutMatchesSaved(withUnavailable)
        assertFalse(joinedSame, "an available but missing channel is a real mismatch")
        assertEqual(joinedReason, "different")
    end)

    Test.it("returns 'unavailable' instead of claiming a mismatch before chat settings are ready; a truly empty live layout is 'different'", function(t)
        local cfg = configForWorld(t)
        local unready = t.NewAddon({
            loginEvents = {
                { "ADDON_LOADED", "ChatTabPresets", false },
                { "PLAYER_LOGIN" },
                { "PLAYER_ENTERING_WORLD", true, false },
            },
            advance = 0,
            world = matchingWorld(),
        })
        local same, reason = unready.ns.CurrentLayoutMatchesSaved(cfg)
        assertFalse(same)
        assertEqual(reason, "unavailable")

        local empty = t.NewAddon({
            login = false,
            world = { channels = {}, generalMessages = {}, generalChannels = {}, windows = {} },
        })
        local sameEmpty, emptyReason = empty.ns.CurrentLayoutMatchesSaved(cfg)
        assertFalse(sameEmpty, "a valid saved preset against an empty live layout is a mismatch")
        assertEqual(emptyReason, "different")
    end)
end)

Test.describe("v1.2 login mismatch flow: one-click apply", function()
    Test.it("shows the mismatch prompt without changing tabs or recording a choice; text has no revision numbers", function(t)
        local h = promptAddon(t)
        local ns, L = h.ns, h.ns.L
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.CROSS_PROMPT_TITLE)
        assertListEqual({ d.buttons[1].text, d.buttons[2].text }, { L.BTN_APPLY, L.BTN_SKIP })
        assertTrue(d.buttons[1].primary)
        assertMatches(d.body, "differ from the saved preset")
        assertMatches(d.body, "2 new tabs")
        assertMatches(d.body, "not be prompted again")
        assertMatches(d.body, "only a chat message")
        assertNotMatches(d.body, "revision")
        assertNotMatches(d.body, "handled it yet")
        assertEqual(d.buttons[1].text, "Apply now")
        assertEqual(d.buttons[2].text, "Don't apply")

        local before = h:Snapshot()
        local cfgBefore = h:GetDB().config
        assertEqual(h:GetDB().config.revision, 3)
        local state = ns.GetCharacterState(true)
        assertNil(state.prompted, "showing the prompt is not an answer")
        assertNil(state.autoApplyChoice)
        assertNil(state.autoApplyDeclined)
        assertNil(state.appliedRevision)
        assertNil(h:LastResult())
        assertDeepEqual(h:Snapshot(), before, "nothing changes before the player chooses")
        assertDeepEqual(h:GetDB().config, cfgBefore)
    end)

    Test.it("Apply now applies the saved preset, records choice=apply, and a next login with the same layout stays quiet", function(t)
        local h = promptAddon(t)
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        h:ClickDialog(1)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_all")
        assertEqual(result.revision, 3)
        local state = ns.GetCharacterState(false)
        assertEqual(state.prompted, true)
        assertEqual(state.autoApplyChoice, ns.AUTO_APPLY_CHOICE_APPLY)
        assertNil(state.autoApplyDeclined)
        assertEqual(type(state.autoApplyChoiceAt), "number")
        assertEqual(state.appliedRevision, 3)
        assertEqual(h:OpenDialogTitle(), L.APPLY_OK_TITLE)
        assertNotDeepEqual(h:Snapshot(), before)
        assertEqual(h:Snapshot().frames[4].name, "Trade")
        assertEqual(h:Snapshot().frames[5].name, "Raid")
        assertEqual(#h:GetDB().config.tabs, 2, "applying never rewrites the saved preset")

        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog(), "the layout now matches the saved preset")
        assertEqual(#h2.ui.dialogs, 0)
        local text = h2.world:GetAllMessageText()
        assertEqual(countPlain(text, L.CHAT_LOGIN_HINT), 1)
        assertEqual(countPlain(text, L.CHAT_MISMATCH_DECLINED), 0)
        local state2 = h2.ns.GetCharacterState(false)
        assertEqual(state2.autoApplyChoice, ns.AUTO_APPLY_CHOICE_APPLY)
        assertNil(state2.autoApplyDeclined)
        assertEqual(state2.appliedRevision, 3)
    end)

    Test.it("after choosing Apply now, a later live layout drift is detected and prompts again", function(t)
        local h = promptAddon(t)
        h:ClickDialog(1) -- Apply now
        assertTrue(h.ns.lastResult.ok)
        h.world:SeedWindow(4, { messages = { "SAY" } }) -- Trade loses CHANNEL after the apply
        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        local L = h2.ns.L
        assertEqual(h2:OpenDialogTitle(), L.CROSS_PROMPT_TITLE, "apply is not a permanent opt-out")
        assertEqual(#h2.ui.dialogs, 1)
        assertEqual(h2.ns.GetCharacterState(false).autoApplyChoice, h2.ns.AUTO_APPLY_CHOICE_APPLY)
        assertNil(h2.ns.GetCharacterState(false).autoApplyDeclined)
    end)

    Test.it("a successful Apply now with unavailable channels does not prompt again merely because those channels were skipped", function(t)
        local world = mismatchWorld()
        world.channels = { "General", "Trade" } -- no LocalDefense
        local cfg = mismatchSaved()
        table.insert(cfg.general.channels, "LocalDefense")
        table.insert(cfg.tabs[1].channels, "LocalDefense")
        local h = t.NewAddon({ world = world, db = F.db(cfg, { onboardingDismissed = true }), advance = 2 })
        local L, ns = h.ns.L, h.ns
        h:ClickDialog(1)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error or "?"))
        assertEqual(#result.unavailable, 2, "LocalDefense is skipped on General and Trade")
        assertEqual(ns.GetCharacterState(false).autoApplyChoice, ns.AUTO_APPLY_CHOICE_APPLY)
        assertTrue(ns.CurrentLayoutMatchesSaved(ns.GetValidSavedConfig()),
            "unavailable channels are ignored for the comparison")

        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog(), "skipped unavailable channels must not cause a prompt every login")
        assertEqual(countPlain(h2.world:GetAllMessageText(), L.CHAT_LOGIN_HINT), 1)
        assertEqual(countPlain(h2.world:GetAllMessageText(), L.CHAT_MISMATCH_DECLINED), 0)
    end)
end)

Test.describe("v1.2 login mismatch flow: don't apply is a sticky per-character choice", function()
    Test.it("records do_not_apply/autoApplyDeclined, leaves tabs and preset untouched, and prints the chat confirmation", function(t)
        local h = promptAddon(t)
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        local cfgBefore = h:GetDB().config
        h:ClickDialog(2)
        assertNil(h:Dialog())
        local state = ns.GetCharacterState(false)
        assertEqual(state.prompted, true)
        assertEqual(state.autoApplyChoice, ns.AUTO_APPLY_CHOICE_DECLINE)
        assertEqual(state.autoApplyChoice, "do_not_apply")
        assertEqual(state.autoApplyDeclined, true)
        assertEqual(type(state.autoApplyChoiceAt), "number")
        assertNil(state.appliedRevision)
        assertNil(h:LastResult())
        assertDeepEqual(h:Snapshot(), before, "declining changes no chat tab")
        assertDeepEqual(h:GetDB().config, cfgBefore, "declining does not rewrite the saved preset")
        local text = h.world:GetAllMessageText()
        assertMatches(text, L.CHAT_SKIPPED)
        assertMatches(L.CHAT_SKIPPED, "not be prompted")
        assertMatches(L.CHAT_SKIPPED, "/ctp")
    end)

    Test.it("future logins never pop up again, keep the choice persisted, and print only the login chat hint + mismatch reminder", function(t)
        local h = promptAddon(t)
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        h:ClickDialog(2)
        local guid = h.world.state.player.guid

        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog(), "a declined character must not be prompted again")
        assertEqual(#h2.ui.dialogs, 0)
        local text = h2.world:GetAllMessageText()
        assertEqual(countPlain(text, L.CHAT_LOGIN_HINT), 1, "usage hint still appears at login")
        assertEqual(countPlain(text, L.CHAT_MISMATCH_DECLINED), 1, "mismatch is mentioned only in chat")
        assertEqual(countPlain(text, L.CHAT_LOGIN_HINT), 1)
        assertMatches(text, "/ctp")
        assertNil(text:find(L.CROSS_PROMPT_TITLE, 1, true), "no popup text in chat; only the hint")
        local state = h2.ns.GetCharacterState(false)
        assertEqual(state.autoApplyDeclined, true)
        assertEqual(state.autoApplyChoice, ns.AUTO_APPLY_CHOICE_DECLINE)
        assertEqual(type(state.autoApplyChoiceAt), "number")
        assertEqual(state.appliedRevision, nil)
        assertDeepEqual(h2:Snapshot(), before, "no silent apply or tab change on the next login")
        assertEqual(h2:GetDB().characters[guid].autoApplyDeclined, true)
        assertEqual(h2:GetDB().config.revision, 3)
    end)

    Test.it("closing the mismatch dialog counts as don't apply and suppresses future popups", function(t)
        local h = promptAddon(t)
        local L = h.ns.L
        local before = h:Snapshot()
        h:CloseDialog()
        assertNil(h:Dialog())
        local state = h.ns.GetCharacterState(false)
        assertEqual(state.autoApplyDeclined, true)
        assertEqual(state.autoApplyChoice, "do_not_apply")
        assertNil(state.appliedRevision)
        assertDeepEqual(h:Snapshot(), before)
        assertMatches(h.world:GetAllMessageText(), L.CHAT_SKIPPED)

        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog())
        assertEqual(countPlain(h2.world:GetAllMessageText(), L.CHAT_MISMATCH_DECLINED), 1)
    end)

    Test.it("declined character stays popup-free after the layout changes further; only the chat reminder updates", function(t)
        local h = promptAddon(t)
        local L = h.ns.L
        h:ClickDialog(2)
        h.world:SeedWindow(1, { messages = { "SAY" } })
        h.world:SeedWindow(4, { messages = { "RAID" } })
        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog())
        assertEqual(#h2.ui.dialogs, 0)
        local text = h2.world:GetAllMessageText()
        assertEqual(countPlain(text, L.CHAT_LOGIN_HINT), 1)
        assertEqual(countPlain(text, L.CHAT_MISMATCH_DECLINED), 1)
        assertEqual(h2.ns.GetCharacterState(false).autoApplyDeclined, true)
    end)

    Test.it("after declining, a manual apply makes the layout match; later logins print only the generic usage hint, and the opt-out remains recorded", function(t)
        local h = promptAddon(t)
        local ns, L = h.ns, h.ns.L
        h:ClickDialog(2)
        local res = ns.RequestApply(ns.GetValidSavedConfig())
        assertTrue(res.ok, tostring(res.error))
        assertEqual(ns.GetCharacterState(false).autoApplyDeclined, true, "manual apply does not erase the opt-out")
        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog())
        local text = h2.world:GetAllMessageText()
        assertEqual(countPlain(text, L.CHAT_LOGIN_HINT), 1)
        assertEqual(countPlain(text, L.CHAT_MISMATCH_DECLINED), 0, "no mismatch reminder when the layout matches")
    end)

    Test.it("the opt-out is per character: Tester's decline does not suppress Alt's prompt, and each records its own choice", function(t)
        local h = promptAddon(t)
        local ns, L = h.ns, h.ns.L
        local testerGuid = h.world.state.player.guid
        h:ClickDialog(2) -- Tester declines
        local testerBefore = h:Snapshot()

        local alt = h:NextCharacter({ character = F.ALT, advance = 2 })
        local altGuid = alt.world.state.player.guid
        assertNotEqual(altGuid, testerGuid)
        assertEqual(alt:OpenDialogTitle(), L.CROSS_PROMPT_TITLE, "Alt still gets its own prompt")
        local altBefore = alt:Snapshot()
        alt:ClickDialog(1) -- Alt applies
        assertTrue(alt.ns.lastResult.ok)
        local db = alt:GetDB()
        assertEqual(db.characters[testerGuid].autoApplyDeclined, true)
        assertEqual(db.characters[testerGuid].autoApplyChoice, "do_not_apply")
        assertNil(db.characters[testerGuid].appliedRevision)
        assertEqual(db.characters[altGuid].autoApplyDeclined, nil)
        assertEqual(db.characters[altGuid].autoApplyChoice, "apply")
        assertEqual(db.characters[altGuid].appliedRevision, 3)
        assertDeepEqual(h:Snapshot(), testerBefore)

        local testerAgain = alt:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(testerAgain:Dialog(), "Tester remains opted out")
        local altAgain = alt:NextCharacter({ character = F.ALT, advance = 2 })
        assertNil(altAgain:Dialog(), "Alt's applied layout now matches")
    end)
end)

Test.describe("v1.2 login mismatch detection: matching, migration and invalid presets", function()
    Test.it("a character whose layout already matches gets no prompt, even with no prompted/applied state", function(t)
        local h = t.NewAddon({ world = matchingWorld(), db = matchingDb(t), advance = 2 })
        local L, ns = h.ns.L, h.ns
        assertNil(h:Dialog())
        assertEqual(#h.ui.dialogs, 0)
        local state = ns.GetCharacterState(false)
        assertNotNil(state, "RunAutoFlow may create an empty character entry")
        assertNil(state.prompted)
        assertNil(state.appliedRevision)
        assertNil(state.autoApplyChoice)
        assertNil(state.autoApplyDeclined)
        assertEqual(countPlain(h.world:GetAllMessageText(), L.CHAT_LOGIN_HINT), 1)
    end)

    Test.it("legacy prompted/applied state does not hide a new mismatch: an old character is still checked and prompted", function(t)
        local probe = t.NewAddon({ login = false, world = mismatchWorld() })
        local guid = probe.world.state.player.guid
        local db = F.db(mismatchSaved(), {
            onboardingDismissed = true,
            characters = {
                [guid] = { prompted = true, promptedAt = 1, appliedRevision = 3, appliedAt = 1 },
            },
        })
        local h = t.NewAddon({ world = mismatchWorld(), db = db, advance = 2 })
        assertEqual(h:OpenDialogTitle(), h.ns.L.CROSS_PROMPT_TITLE,
            "the new version must detect drift even for characters prompted by an older version")
        assertEqual(h.ns.GetCharacterState(false).prompted, true)
        assertNil(h.ns.GetCharacterState(false).autoApplyDeclined,
            "legacy prompted=true is not a permanent don't-apply opt-out")
    end)

    Test.it("protects a legacy saved preset with zero tabs from one-click applying over live tabs; after re-reading and saving, normal mismatch detection resumes", function(t)
        local legacy = {
            revision = 4,
            updatedAt = 0,
            general = { messages = { "SAY", "GUILD" }, channels = { "General" } },
            tabs = {},
        }
        local h = t.NewAddon({
            world = matchingWorld(),
            db = F.db(legacy, { onboardingDismissed = true }),
            advance = 2,
        })
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        assertNil(h:Dialog(), "do not offer to delete live tabs for a suspicious empty legacy preset")
        assertEqual(#h.ui.dialogs, 0)
        assertTextContains(h.world:GetAllMessageText(), string.format(L.CHAT_LEGACY_EMPTY_SAVED_WARNING, 2))
        assertDeepEqual(h:Snapshot(), before)
        local state = ns.GetCharacterState(false)
        assertNil(state.autoApplyDeclined, "no choice was recorded by the safety warning")
        assertNil(state.autoApplyChoice)

        -- The player re-reads and saves: tab list is populated and the DB is marked v1.2+.
        local draft = assertNotNil(ns.ExtractCurrentLayout())
        local saved = assertNotNil(ns.SaveConfig(draft))
        assertEqual(#saved.tabs, 2)
        assertEqual(h:GetDB().lastSavedByVersion, ns.VERSION)
        local h2 = h:NextCharacter({ character = F.TESTER, advance = 2 })
        assertNil(h2:Dialog(), "freshly saved layout matches, so no prompt")

        -- A later drift is detected again now that the preset is complete/current.
        h2.world:SeedWindow(4, { messages = { "SAY" } })
        local h3 = h2:NextCharacter({ character = F.TESTER, advance = 2 })
        assertEqual(h3:OpenDialogTitle(), h3.ns.L.CROSS_PROMPT_TITLE)
    end)

    Test.it("a preset saved by v1.2+ with intentionally zero tabs is compared normally and can be one-click applied", function(t)
        local cfg = {
            revision = 4,
            updatedAt = 0,
            general = { messages = { "SAY" }, channels = { "General" } },
            tabs = {},
        }
        local db = F.db(cfg, { onboardingDismissed = true })
        db.lastSavedByVersion = "1.2.0"
        local h = t.NewAddon({ world = matchingWorld(), db = db, advance = 2 })
        local d = h:Dialog()
        assertNotNil(d, "marked current-version preset with empty tabs is eligible for normal mismatch prompt")
        assertEqual(d.title, h.ns.L.CROSS_PROMPT_TITLE)
        assertMatches(d.body, "Delete 2 removable tabs")
        assertMatches(d.body, "Create 0 new tabs")
        local before = h:Snapshot()
        h:ClickDialog(2) -- do not apply
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("a legacy declined=false state is re-evaluated; decline only takes effect after an explicit choice", function(t)
        local probe = t.NewAddon({ login = false, world = mismatchWorld() })
        local guid = probe.world.state.player.guid
        local h = t.NewAddon({ world = mismatchWorld(), db = F.db(mismatchSaved(), {
            onboardingDismissed = true,
            characters = { [guid] = { prompted = true, autoApplyChoice = "apply" } },
        }), advance = 2 })
        assertEqual(h:OpenDialogTitle(), h.ns.L.CROSS_PROMPT_TITLE)
        assertNil(h.ns.GetCharacterState(false).autoApplyDeclined)
    end)

    Test.it("an invalid saved preset with a declined character produces a chat error instead of a popup", function(t)
        local probe = t.NewAddon({ login = false, world = mismatchWorld() })
        local guid = probe.world.state.player.guid
        local bad = F.config({ tabs = { { name = "History", messages = {}, channels = {} } } })
        local db = F.db(bad, {
            onboardingDismissed = true,
            characters = { [guid] = { prompted = true, autoApplyDeclined = true, autoApplyChoice = "do_not_apply" } },
        })
        local h = t.NewAddon({ world = mismatchWorld(), db = db, advance = 2 })
        local L = h.ns.L
        assertNil(h:Dialog(), "a declined character gets no automatic popup, even for invalid config")
        assertEqual(#h.ui.dialogs, 0)
        assertMatches(h.world:GetAllMessageText(), L.CHAT_INVALID_CONFIG_AUTO)
        assertEqual(countPlain(h.world:GetAllMessageText(), L.CHAT_LOGIN_HINT), 1)
    end)
end)
