-- 98_addon_v111_fixes_spec.lua
-- v1.1.1 follow-up:
--   * "Read all tabs" must visibly show freshly read data and report which
--     presets changed, independent of the in-game selected tab.
--   * Escape is dispatched through the real UI.lua keyboard handlers
--     (mock keyboard model) for clean/dirty config, dialogs, focused name box
--     and combat fallback, without leaving keyboard capture behind.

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

local function mergeWorld()
    return {
        channels = { "General", "Trade", "LocalDefense" },
        generalMessages = { "SAY", "GUILD" },
        generalChannels = { "General", "Trade" },
        windows = {
            [3] = { name = "History", shown = true, docked = 3, messages = { "SAY", "LOOT" }, channels = { "General" } },
            [4] = { name = " trade ", shown = true, docked = 4, messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
            [5] = { name = "NewTab", shown = true, docked = 5, messages = { "LOOT" }, channels = { "General" } },
            [6] = { name = "Raid Log", shown = true, docked = 6, messages = { "RAID" }, channels = {} },
            [7] = { name = "Fresh", shown = true, docked = 7, messages = { "EMOTE", "PARTY" }, channels = { "LocalDefense" } },
            [8] = { name = "HiddenTab", shown = false, docked = false, messages = { "SAY" }, channels = {} },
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

local function openUI(t, db)
    local h = t.NewAddon({ fakeUI = false, world = uiWorld(), db = db or F.db(savedConfig()), advance = 0 })
    h.ns.UI:OpenConfig()
    assertTrue(h.ns.UI.configFrame:IsShown(), "config frame should be open")
    return h
end

local function dirtyUI(t)
    local h = openUI(t)
    h.ns.UI.readAllButton:Click()
    assertEqual(h.ns.UI.dirty, true)
    assertEqual(#h.ns.UI.draft.tabs, 4)
    return h
end

local function ui(t) return t.ns.UI end
local function L(t) return t.ns.L end

local function dialogTitle(h)
    local frame = h.ns.UI.dialogFrame
    if not frame or not frame:IsShown() then return nil end
    return h.ns.UI.dialogTitle:GetText()
end

local function clickReal(h, index)
    local b = h.ns.UI.dialogButtons[index]
    assertNotNil(b, "dialog button " .. tostring(index) .. " missing")
    assertTrue(b:IsShown(), "dialog button " .. tostring(index) .. " should be shown")
    b:Click()
end

local function trackDialogs(h)
    local titles = {}
    local target = h.ns.UI
    local original = target.ShowDialog
    target.ShowDialog = function(self, spec, ...)
        titles[#titles + 1] = spec and spec.title or "<nil>"
        return original(self, spec, ...)
    end
    return titles
end

local function selectGameFrame(env, frame)
    if frame then
        env.FCF_SelectDockFrame(frame)
        env.SELECTED_CHAT_FRAME = frame
        env.CURRENT_CHAT_FRAME_ID = frame.id
    else
        env.SELECTED_CHAT_FRAME = nil
        env.CURRENT_CHAT_FRAME_ID = nil
    end
end

-- One physical Escape press, then flush the zero-second timers it scheduled
-- (keyboard propagation restore / legacy UISpecialFrames reopen).
local function escape(h)
    local consumed = h:PressEscape()
    h:AdvanceTime(0)
    return consumed
end

local function expectOwner(h, frame)
    local owner = h.ns.UI.keyboardOwner
    if frame == nil then
        assertNil(owner, "no frame should own keyboard capture")
    else
        assertEqual(owner, frame, "expected keyboard owner to be " .. tostring(frame:GetName() or "<dialog>"))
    end
    local cfg = h.ns.UI.configFrame
    local dlg = h.ns.UI.dialogFrame
    local cfgOn = cfg ~= nil and rawget(cfg, "__keyboardEnabled") == true
    local dlgOn = dlg ~= nil and rawget(dlg, "__keyboardEnabled") == true
    local wantCfg = frame ~= nil and frame == cfg
    local wantDlg = frame ~= nil and frame == dlg
    assertEqual(cfgOn, wantCfg, "config EnableKeyboard state (cfg=" .. tostring(cfg) .. ", frame=" .. tostring(frame) .. ", owner=" .. tostring(owner) .. ")")
    assertEqual(dlgOn, wantDlg, "dialog EnableKeyboard state")
end

Test.describe("v1.1.1 Core: read-all target metadata", function()
    local function mergeDraft()
        return {
            revision = 5,
            updatedAt = 123,
            general = { messages = { "EMOTE" }, channels = {} },
            tabs = {
                { name = "Trade", messages = { "RAID" }, channels = {} },
                { name = "KeepMe", messages = { "PARTY" }, channels = { "LocalDefense" } },
                { name = "newtab", messages = { "SAY" }, channels = {} },
            },
        }
    end

    Test.it("reports the first updated preset as targetKey and marks every updated/appended preset in affectedKeys", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns = h.ns
        local draft = mergeDraft()
        local result = assertNotNil(ns.MergeAllCurrentTabs(draft))
        assertEqual(result.targetKey, 1, "Trade is the first preset refreshed from the live layout")
        assertListEqual(result.updated, { "Trade", "newtab" })
        assertListEqual(result.added, { "Fresh" })
        assertTrue(result.affectedKeys[1], "updated Trade")
        assertNil(result.affectedKeys[2], "unmatched KeepMe kept but not refreshed")
        assertTrue(result.affectedKeys[3], "updated newtab")
        assertTrue(result.affectedKeys[4], "appended Fresh")
    end)

    Test.it("still targets the first updated preset on a repeated read", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns = h.ns
        local draft = mergeDraft()
        assertNotNil(ns.MergeAllCurrentTabs(draft))
        local second = assertNotNil(ns.MergeAllCurrentTabs(draft))
        assertEqual(second.targetKey, 1)
        assertListEqual(second.updated, { "Trade", "newtab", "Fresh" })
        assertListEqual(second.added, {})
        assertTrue(second.affectedKeys[4], "previously appended Fresh is now an updated preset")
    end)

    Test.it("targets the first appended preset when no existing preset matched", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns = h.ns
        local draft = { revision = 0, updatedAt = 0, general = { messages = {}, channels = {} }, tabs = {} }
        local result = assertNotNil(ns.MergeAllCurrentTabs(draft))
        assertEqual(result.targetKey, 1)
        assertListEqual(result.updated, {})
        assertEqual(#result.added, 3)
        for i = 1, 3 do assertTrue(result.affectedKeys[i], "appended preset " .. i) end
    end)

    Test.it("targets General when only General is eligible and leaves old unrelated presets untouched", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                reservedWindows = 2,
                channels = { "General" },
                generalMessages = { "SAY", "LOOT" },
                generalChannels = { "General" },
                windows = {},
            },
        })
        local ns = h.ns
        local draft = mergeDraft()
        local beforeTabs = copy(draft.tabs)
        local result = assertNotNil(ns.MergeAllCurrentTabs(draft))
        assertEqual(result.targetKey, "general")
        assertListEqual(result.updated, {})
        assertListEqual(result.added, {})
        assertDeepEqual(draft.general, { messages = { "SAY", "LOOT" }, channels = { "General" } })
        assertDeepEqual(draft.tabs, beforeTabs)
        assertNil(next(result.affectedKeys), "no preset was affected")
    end)
end)

-- Shape copied from the real 12.1.7 client's chat-cache.txt for the reporting
-- character: only General is SHOWN 1; every custom tab is docked but SHOWN 0.
-- In that state FCF_IsChatWindowIndexActive(id) returns the numeric isDocked
-- value 1 (not boolean true) for ids 4..6. These tests fail if the addon again
-- compares the result strictly with `true`.
local function liveShapedWorld()
    return {
        reservedWindows = 3,
        voiceTabActive = true,
        channels = { "General", "Trade", "LocalDefense" },
        generalMessages = { "SAY", "GUILD" },
        generalChannels = { "General" },
        windows = {
            [2] = { name = "记录", shown = false, docked = 2, messages = {}, channels = {} },
            [3] = { name = "语音", shown = false, docked = false, messages = {}, channels = {} },
            [4] = { name = "战利品", shown = false, docked = 3, messages = { "LOOT", "MONEY" }, channels = {} },
            [5] = { name = "剧情", shown = false, docked = 4, messages = { "SAY", "MONSTER_SAY" }, channels = {} },
            [6] = { name = "团队", shown = false, docked = 5, messages = { "RAID", "PARTY" }, channels = {} },
        },
    }
end

Test.describe("v1.1.1 Core: hidden docked tabs reported by the live numeric FCF return value", function()
    Test.it("FCF_IsChatWindowIndexActive returns numeric 1 for hidden docked tabs; IsWindowActive accepts it as truthy", function(t)
        local h = t.NewAddon({ login = false, world = liveShapedWorld() })
        local ns, env = h.ns, h.env

        -- These are the exact live values that triggered the bug.
        assertEqual(env.FCF_IsChatWindowIndexActive(1), true, "the shown General tab takes the boolean branch")
        assertEqual(env.FCF_IsChatWindowIndexActive(4), 1, "hidden but docked Trade/Loot tab returns numeric 1")
        assertEqual(env.FCF_IsChatWindowIndexActive(5), 1)
        assertEqual(env.FCF_IsChatWindowIndexActive(6), 1)
        assertEqual(type(env.FCF_IsChatWindowIndexActive(4)), "number")
        assertFalse(env.ChatFrame4:IsShown(), "the frame is hidden and its C SHOWN flag is false")

        assertTrue(ns.IsWindowActive(1))
        assertTrue(ns.IsWindowActive(4), "numeric isDocked must count as active")
        assertTrue(ns.IsWindowActive(5))
        assertTrue(ns.IsWindowActive(6))
        assertFalse(ns.IsWindowActive(3), "reserved Voice is inactive in this layout")

        -- Numeric activity flags follow Lua/C convention: 1 is true, 0 is false.
        local saved = env.FCF_IsChatWindowIndexActive
        env.FCF_IsChatWindowIndexActive = function() return 1 end
        assertTrue(ns.IsWindowActive(4), "numeric 1 is active")
        env.FCF_IsChatWindowIndexActive = function() return 0 end
        assertFalse(ns.IsWindowActive(4), "numeric 0 is inactive, not truthy")
        env.FCF_IsChatWindowIndexActive = saved
    end)

    Test.it("GetCurrentUserTabs enumerates all three hidden docked custom tabs, not only General or a selected tab", function(t)
        local h = t.NewAddon({ login = false, world = liveShapedWorld() })
        local ns = h.ns
        local current = ns.GetCurrentUserTabs()
        assertEqual(#current.deletable, 3)
        assertEqual(#current.kept, 0)
        assertListEqual({ current.deletable[1].id, current.deletable[2].id, current.deletable[3].id }, { 4, 5, 6 })
        assertListEqual({ current.deletable[1].name, current.deletable[2].name, current.deletable[3].name }, { "战利品", "剧情", "团队" })
    end)

    Test.it("MergeAllCurrentTabs imports General and every hidden docked custom tab with its own payload", function(t)
        local h = t.NewAddon({ login = false, world = liveShapedWorld() })
        local ns = h.ns
        local draft = {
            revision = 4,
            updatedAt = 0,
            general = { messages = { "SAY" }, channels = {} },
            tabs = {},
        }
        local result, err = ns.MergeAllCurrentTabs(draft)
        assertNil(err)
        assertNotNil(result)
        assertEqual(#draft.tabs, 3, "all non-selected docked tabs must be appended")
        assertDeepEqual(draft.tabs[1], { name = "战利品", messages = { "LOOT", "MONEY" }, channels = {} })
        assertDeepEqual(draft.tabs[2], { name = "剧情", messages = { "SAY", "MONSTER_SAY" }, channels = {} })
        assertDeepEqual(draft.tabs[3], { name = "团队", messages = { "RAID", "PARTY" }, channels = {} })
        assertDeepEqual(draft.general, { messages = { "SAY", "GUILD" }, channels = { "General" } })
        assertListEqual(result.updated, {})
        assertListEqual(result.added, { "战利品", "剧情", "团队" })
        assertEqual(result.targetKey, 1)
        assertEqual(result.skippedProtectedCount, 1, "only the hidden Combat Log reserved page is counted")
        assertEqual(#result.skippedProtected, 0)
        assertEqual(#result.skippedLimit, 0)
    end)

    Test.it("ExtractCurrentLayout (onboarding path) also includes every hidden docked tab", function(t)
        local h = t.NewAddon({ login = false, world = liveShapedWorld() })
        local draft = assertNotNil(h.ns.ExtractCurrentLayout())
        assertEqual(#draft.tabs, 3)
        assertListEqual({ draft.tabs[1].name, draft.tabs[2].name, draft.tabs[3].name }, { "战利品", "剧情", "团队" })
        assertListEqual(draft.tabs[1].messages, { "LOOT", "MONEY" })
        assertListEqual(draft.tabs[3].messages, { "RAID", "PARTY" })
    end)

    Test.it("the fallback path for a missing/throwing FCF_IsChatWindowIndexActive still accepts a docked frame even when C SHOWN is false", function(t)
        local h = t.NewAddon({ login = false, world = liveShapedWorld() })
        local ns, env = h.ns, h.env
        local saved = env.FCF_IsChatWindowIndexActive
        env.FCF_IsChatWindowIndexActive = nil
        assertTrue(ns.IsWindowActive(4), "docked frame counts even though FCF_GetChatWindowInfo(4) shows SHOWN=false")
        env.FCF_IsChatWindowIndexActive = function() error("simulated call failure") end
        assertTrue(ns.IsWindowActive(5), "a protected/errored helper must not silently hide docked tabs")
        env.FCF_IsChatWindowIndexActive = saved
    end)
end)

Test.describe("v1.1.1 Real UI: live-shaped hidden docked tabs appear after Read all", function()
    Test.it("shows all three imported presets and selects the first one when live user tabs are docked but SHOWN=0", function(t)
        local h = t.NewAddon({ fakeUI = false, advance = 0, db = F.db(savedConfig()), world = liveShapedWorld() })
        local ui, ns, env, L = h.ns.UI, h.ns, h.env, h.ns.L
        local beforeChat = h:Snapshot()
        ui:OpenConfig()
        assertEqual(#ui.draft.tabs, 2, "old saved presets: Trade and KeepMe")
        assertEqual(env.FCF_IsChatWindowIndexActive(4), 1)
        assertTrue(env.ChatFrame5:IsShown() == false)

        ui.readAllButton:Click()
        assertEqual(#ui.draft.tabs, 5, "three imported tabs must be appended alongside the two saved presets")
        assertEqual(ui.draft.tabs[1].name, "Trade", "unmatched saved Trade is kept")
        assertEqual(ui.draft.tabs[2].name, "KeepMe")
        assertEqual(ui.draft.tabs[3].name, "战利品")
        assertEqual(ui.draft.tabs[4].name, "剧情")
        assertEqual(ui.draft.tabs[5].name, "团队")
        assertListEqual(ui.draft.tabs[3].messages, { "LOOT", "MONEY" })
        assertListEqual(ui.draft.tabs[4].messages, { "SAY", "MONSTER_SAY" })
        assertListEqual(ui.draft.tabs[5].messages, { "RAID", "PARTY" })
        assertEqual(ui.selected, 3, "the first newly imported preset is selected so its fresh data is visible")
        assertEqual(ui.nameBox:GetText(), "战利品")
        assertEqual(ui.transientStatus, table.concat({
            L.READ_ALL_PREFIX,
            string.format(L.READ_ALL_ADDED_NAMES_FMT, 3, "战利品" .. L.LIST_SEPARATOR .. "剧情" .. L.LIST_SEPARATOR .. "团队"),
            string.format(L.READ_ALL_SKIPPED_FMT, 1),
        }, L.LIST_SEPARATOR) .. L.READ_PENDING_SAVE_SUFFIX)
        assertEqual(ui.dirty, true)
        assertDeepEqual(h:Snapshot(), beforeChat)
        assertEqual(h:GetDB().config.revision, 2)
    end)
end)

Test.describe("v1.1.1 Real UI: read-all shows fresh data and names it", function()
    Test.it("reads every eligible tab even when a different in-game tab is selected, then selects and displays the first refreshed preset", function(t)
        local h = openUI(t)
        local ns, env, ui = h.ns, h.env, h.ns.UI
        local L = ns.L
        local beforeChat = h:Snapshot()
        local beforeDB = h:GetDB()

        -- In-game Fresh is selected, while the editor is on the unrelated KeepMe preset.
        selectGameFrame(env, env.ChatFrame6)
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame6)
        ui:OnSelect(2)
        assertEqual(ui.selected, 2)
        beforeChat = h:Snapshot()

        ui.readAllButton:Click()

        -- All eligible tabs, not just selected Fresh / old Trade, were read.
        assertDeepEqual(ui.draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        assertEqual(#ui.draft.tabs, 4)
        assertDeepEqual(ui.draft.tabs[1], { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "Trade" } })
        assertDeepEqual(ui.draft.tabs[2], { name = "KeepMe", messages = { "GUILD" }, channels = {} }, "unmatched preset retained")
        assertDeepEqual(ui.draft.tabs[3], { name = "Raid", messages = { "RAID" }, channels = {} })
        assertDeepEqual(ui.draft.tabs[4], { name = "Fresh", messages = { "EMOTE", "PARTY" }, channels = { "LocalDefense" } })

        -- The old selection (KeepMe) was not refreshed, so the editor moves to
        -- the first refreshed preset and shows its freshly read payload.
        assertEqual(ui.selected, 1)
        assertEqual(ui.nameBox:GetText(), "Trade")
        assertEqual(ui.editorTitle:GetText(), string.format(L.EDITOR_TITLE_FMT, "Trade"))
        local msgChecked
        for _, row in ipairs(ui.msgRows) do
            if row.button.rowValue == "CHANNEL" then msgChecked = row.button:GetChecked() end
        end
        assertTrue(msgChecked == true, "the editor's message row reflects the freshly read Trade preset")
        assertTrue(ui.applyButtons[3]:IsEnabled())
        assertTrue(ui.applyButtons[4]:IsEnabled())

        -- The status names every affected preset, not just counts.
        assertEqual(ui.transientStatus, table.concat({
            L.READ_ALL_PREFIX,
            string.format(L.READ_ALL_UPDATED_NAMES_FMT, 1, "Trade"),
            string.format(L.READ_ALL_ADDED_NAMES_FMT, 2, "Raid" .. L.LIST_SEPARATOR .. "Fresh"),
            string.format(L.READ_ALL_SKIPPED_FMT, 2),
        }, L.LIST_SEPARATOR) .. L.READ_PENDING_SAVE_SUFFIX)
        assertTextContains(ui.statusText:GetText(), "Trade")
        assertTextContains(ui.statusText:GetText(), "Raid")
        assertTextContains(ui.statusText:GetText(), "Fresh")

        assertEqual(ui.dirty, true)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:GetDB().config.tabs, beforeDB.config.tabs)
        assertDeepEqual(h:Snapshot(), beforeChat)
    end)

    Test.it("keeps a currently selected preset when that preset itself was refreshed", function(t)
        local h = openUI(t)
        local ns, ui = h.ns, h.ns.UI
        local L = ns.L
        ui.readAllButton:Click()
        ui:OnSelect(3) -- Raid, newly appended
        assertEqual(ui.selected, 3)
        assertEqual(ui.nameBox:GetText(), "Raid")
        h.world:SeedWindow(5, { messages = { "RAID", "PARTY" } })

        ui.readAllButton:Click()
        assertEqual(ui.selected, 3, "an already selected refreshed preset stays displayed")
        assertDeepEqual(ui.draft.tabs[3], { name = "Raid", messages = { "RAID", "PARTY" }, channels = {} })
        assertEqual(ui.nameBox:GetText(), "Raid")
        assertEqual(ui.transientStatus, table.concat({
            L.READ_ALL_PREFIX,
            string.format(L.READ_ALL_UPDATED_NAMES_FMT, 3, "Trade" .. L.LIST_SEPARATOR .. "Raid" .. L.LIST_SEPARATOR .. "Fresh"),
            string.format(L.READ_ALL_SKIPPED_FMT, 2),
        }, L.LIST_SEPARATOR) .. L.READ_PENDING_SAVE_SUFFIX)
    end)

    Test.it("falls back to General when only General was read; apply-selected stays disabled", function(t)
        local h = t.NewAddon({
            fakeUI = false,
            advance = 0,
            db = F.db(savedConfig()),
            world = {
                reservedWindows = 2,
                channels = { "General" },
                generalMessages = { "SAY", "LOOT" },
                generalChannels = { "General" },
                windows = {},
            },
        })
        local ui, L = h.ns.UI, h.ns.L
        ui:OpenConfig()
        local beforeTabs = copy(ui.draft.tabs)
        ui.readAllButton:Click()
        assertEqual(ui.selected, "general")
        assertDeepEqual(ui.draft.general, { messages = { "SAY", "LOOT" }, channels = { "General" } })
        assertDeepEqual(ui.draft.tabs, beforeTabs, "unrelated saved presets remain untouched")
        assertEqual(ui.transientStatus, L.READ_ALL_PREFIX .. L.LIST_SEPARATOR
            .. string.format(L.READ_ALL_SKIPPED_FMT, 1) .. L.READ_PENDING_SAVE_SUFFIX)
        assertFalse(ui.applyButtons[3]:IsEnabled())
        assertFalse(ui.applyButtons[4]:IsEnabled())
        assertEqual(ui.dirty, true)
    end)

    Test.it("a fresh draft selects the first newly appended preset and fills the editor with its live payload", function(t)
        local h = t.NewAddon({ fakeUI = false, world = uiWorld(), advance = 0 })
        local ui = h.ns.UI
        ui:OpenConfig()
        assertEqual(#ui.draft.tabs, 0)
        ui.readAllButton:Click()
        assertEqual(ui.selected, 1)
        assertEqual(ui.nameBox:GetText(), "trade")
        assertEqual(ui.editorTitle:GetText(), string.format(h.ns.L.EDITOR_TITLE_FMT, "trade"))
        assertDeepEqual(ui.draft.tabs[1], { name = "trade", messages = { "SAY", "CHANNEL" }, channels = { "Trade" } })
    end)
end)

Test.describe("v1.1.1 Real UI: Escape closes /ctp (clean, dirty, dialogs, name box)", function()
    Test.it("clean Escape closes the config, clears its draft and releases keyboard capture", function(t)
        local h = openUI(t)
        local ns, ui, L = h.ns, h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        expectOwner(h, ui.configFrame)
        assertEqual(ui.configFrame:GetScript("OnKeyDown") ~= nil, true, "config has a real OnKeyDown handler")

        assertTrue(escape(h), "Escape was consumed by the config")
        assertFalse(ui.configFrame:IsShown())
        assertNil(dialogTitle(h))
        assertNil(ui.draft)
        assertEqual(ui.dirty, false)
        assertFalse(ui.closeConfirmPending == true)
        assertListEqual(titles, {}, "a clean Escape must not open the unsaved-changes prompt")
        expectOwner(h, nil)

        -- With the UI closed, Escape is no longer swallowed by a stale capture.
        assertEqual(h:PressEscape(), false)
        h:AdvanceTime(0)
        assertNil(dialogTitle(h))
        assertFalse(ui.configFrame:IsShown())

        -- Reopening works without stale state, and normal keys are never consumed.
        ui:OpenConfig()
        expectOwner(h, ui.configFrame)
        assertEqual(h.world:PressKey("W"), false, "non-Escape keys keep propagating")
        assertTrue(ui.configFrame:IsShown())
        assertTrue(escape(h))
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        expectOwner(h, nil)
    end)

    Test.it("dirty Escape opens the close confirmation in place; Escape cancels it; next Escape asks again; Don't save closes cleanly", function(t)
        local h = dirtyUI(t)
        local ui, L = h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        local beforeChat = h:Snapshot()
        local beforeDraftNames = { ui.draft.tabs[1].name, ui.draft.tabs[2].name, ui.draft.tabs[3].name, ui.draft.tabs[4].name }
        local beforeDB = h:GetDB()

        assertTrue(escape(h))
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertTrue(ui.configFrame:IsShown(), "config stays visible behind the confirmation; no hide/reopen dance is needed")
        assertEqual(ui.closeConfirmPending, true)
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4)
        assertListEqual({ ui.draft.tabs[1].name, ui.draft.tabs[2].name, ui.draft.tabs[3].name, ui.draft.tabs[4].name }, beforeDraftNames)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:GetDB().config.tabs, beforeDB.config.tabs)
        assertDeepEqual(h:Snapshot(), beforeChat)
        expectOwner(h, ui.dialogFrame)

        -- Second Escape is handled by the confirmation as Cancel.
        assertTrue(escape(h))
        assertNil(dialogTitle(h))
        assertTrue(ui.configFrame:IsShown())
        assertFalse(ui.closeConfirmPending == true)
        assertEqual(ui.dirty, true)
        assertListEqual({ ui.draft.tabs[1].name, ui.draft.tabs[2].name, ui.draft.tabs[3].name, ui.draft.tabs[4].name }, beforeDraftNames)
        expectOwner(h, ui.configFrame)
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE }, "Cancel must not open another dialog")

        -- Third Escape asks once again (no stuck pending guard).
        assertTrue(escape(h))
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertEqual(ui.closeConfirmPending, true)
        assertTrue(ui.configFrame:IsShown())
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE, L.CLOSE_CONFIRM_TITLE })
        expectOwner(h, ui.dialogFrame)

        -- Explicit Don't save closes, discards the draft and drops capture.
        clickReal(h, 2)
        h:AdvanceTime(0)
        assertNil(dialogTitle(h))
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertEqual(ui.dirty, false)
        assertEqual(ui.closeConfirmPending, false)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)
        expectOwner(h, nil)
        assertEqual(h:PressEscape(), false, "no capture or dialog remains after discarding")
    end)

    Test.it("dirty Escape -> Save -> AskApply: Escape on the apply prompt acts as Later and leaves a clean open editor; Escape then closes it without another close prompt", function(t)
        local h = dirtyUI(t)
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local titles = trackDialogs(h)
        local beforeChat = h:Snapshot()
        assertEqual(ui.selected, 1, "read-all selected the refreshed Trade preset")

        assertTrue(escape(h))
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        clickReal(h, 1) -- Save preset
        h:AdvanceTime(0)
        assertEqual(dialogTitle(h), L.ASK_APPLY_TITLE)
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, false)
        assertEqual(h:GetDB().config.revision, 3)
        assertDeepEqual(h:Snapshot(), beforeChat, "saving alone must not apply")
        expectOwner(h, ui.dialogFrame)

        assertTrue(escape(h))
        assertNil(dialogTitle(h), "Escape on AskApply dismisses it via onClose (Later)")
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, false)
        assertEqual(#ui.draft.tabs, 4)
        assertMatches(h.world:GetAllMessageText(), L.CHAT_LATER)
        assertDeepEqual(h:Snapshot(), beforeChat)
        expectOwner(h, ui.configFrame)

        assertTrue(escape(h))
        assertFalse(ui.configFrame:IsShown(), "a clean editor closes directly on Escape")
        assertNil(ui.draft)
        assertNil(dialogTitle(h))
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE, L.ASK_APPLY_TITLE },
            "no second unsaved-changes prompt after saving")
        expectOwner(h, nil)
    end)

    Test.it("Escape on a read-error dialog closes only that dialog, keeps the dirty draft, and the next Escape opens the close prompt", function(t)
        local h = dirtyUI(t)
        local ui, env, L = h.ns.UI, h.env, h.ns.L
        local titles = trackDialogs(h)
        local beforeDB = h:GetDB()

        selectGameFrame(env, env.ChatFrame3) -- History: record tab, rejected by read-selected
        local beforeChat = h:Snapshot()
        ui.readSelectedButton:Click()
        assertEqual(dialogTitle(h), L.READ_FAILED_TITLE)
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4)
        expectOwner(h, ui.dialogFrame)

        assertTrue(escape(h))
        assertNil(dialogTitle(h), "only the read-error dialog is dismissed")
        assertTrue(ui.configFrame:IsShown())
        assertFalse(ui.closeConfirmPending == true)
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4)
        assertListEqual(titles, { L.READ_FAILED_TITLE }, "the error dialog must not be replaced by a close confirmation")
        assertDeepEqual(h:GetDB().config.tabs, beforeDB.config.tabs)
        assertDeepEqual(h:Snapshot(), beforeChat)
        expectOwner(h, ui.configFrame)

        assertTrue(escape(h))
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertEqual(ui.closeConfirmPending, true)
        assertTrue(ui.configFrame:IsShown())
        assertListEqual(titles, { L.READ_FAILED_TITLE, L.CLOSE_CONFIRM_TITLE })
    end)

    Test.it("Escape while the tab-name EditBox has focus routes through its OnEscapePressed: clears focus and asks to close the dirty editor on the first press", function(t)
        local h = dirtyUI(t)
        local ui, L = h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        ui.nameBox:SetFocus()
        assertTrue(ui.nameBox:HasFocus())
        expectOwner(h, ui.configFrame)

        assertTrue(escape(h))
        assertFalse(ui.nameBox:HasFocus(), "focus is cleared")
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.closeConfirmPending, true)
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4)
        expectOwner(h, ui.dialogFrame)

        assertTrue(escape(h)) -- Cancel
        assertNil(dialogTitle(h))
        assertTrue(ui.configFrame:IsShown())
        assertFalse(ui.nameBox:HasFocus())
        assertEqual(ui.dirty, true)
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE })
        expectOwner(h, ui.configFrame)
    end)

    Test.it("a clean editor with the name box focused closes on the first Escape", function(t)
        local h = openUI(t)
        local ui, L = h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        ui.nameBox:SetFocus()
        assertTrue(ui.nameBox:HasFocus())
        assertTrue(escape(h))
        assertFalse(ui.nameBox:HasFocus())
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertNil(dialogTitle(h))
        assertListEqual(titles, {})
        expectOwner(h, nil)
    end)

    Test.it("duplicate routing of the same Escape event is idempotent (one press opens, not closes, the confirmation)", function(t)
        local h = dirtyUI(t)
        local ui, L = h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        -- Both an EditBox callback and a frame OnKeyDown would see the same
        -- GetTime() in one event; the second call must be ignored.
        ui.nameBox:SetFocus()
        assertTrue(ui:HandleEscapeKey())
        assertTrue(ui:HandleEscapeKey())
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.closeConfirmPending, true)
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE })
    end)
end)

Test.describe("v1.1.1 Real UI: Escape in combat and after combat", function()
    Test.it("opening /ctp in combat does not call protected keyboard APIs; Escape falls back to UISpecialFrames and closes cleanly", function(t)
        local h = t.NewAddon({ fakeUI = false, world = uiWorld(), db = F.db(savedConfig()), advance = 0 })
        local ui = h.ns.UI
        h:SetCombat(true)
        assertTrue(h.env.InCombatLockdown())
        ui:OpenConfig() -- must not error
        assertTrue(ui.configFrame:IsShown())
        expectOwner(h, nil)

        assertTrue(escape(h), "built-in UISpecialFrames path handles the Escape")
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertEqual(ui.dirty, false)
        h:SetCombat(false)
        expectOwner(h, nil)

        -- After combat, opening the editor acquires the explicit handler again.
        ui:OpenConfig()
        expectOwner(h, ui.configFrame)
        assertTrue(escape(h))
        assertFalse(ui.configFrame:IsShown())
        expectOwner(h, nil)
    end)

    Test.it("dirty editor entering combat still closes through the fallback confirmation and Escape cancels it; leaving combat restores explicit capture", function(t)
        local h = dirtyUI(t)
        local ui, L = h.ns.UI, h.ns.L
        local titles = trackDialogs(h)
        h:SetCombat(true)
        local beforeChat = h:Snapshot()

        -- A keyboard-enabled frame must not touch protected propagation APIs in combat.
        assertTrue(h:PressEscape())
        h:AdvanceTime(0)
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertTrue(ui.configFrame:IsShown(), "legacy reopen timer restores the editor behind its confirmation")
        assertEqual(ui.closeConfirmPending, true)
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), beforeChat)

        assertTrue(h:PressEscape(), "dialog's UISpecialFrames fallback handles Escape in combat")
        h:AdvanceTime(0)
        assertNil(dialogTitle(h), "second Escape cancels the confirmation")
        assertTrue(ui.configFrame:IsShown())
        assertEqual(ui.closeConfirmPending, false)
        assertEqual(ui.dirty, true)
        assertEqual(#ui.draft.tabs, 4)
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE })

        h:SetCombat(false) -- OnRegenEnabled re-syncs capture
        expectOwner(h, ui.configFrame)
        assertTrue(escape(h)) -- explicit path again
        assertEqual(dialogTitle(h), L.CLOSE_CONFIRM_TITLE)
        assertTrue(ui.configFrame:IsShown())
        expectOwner(h, ui.dialogFrame)
        assertListEqual(titles, { L.CLOSE_CONFIRM_TITLE, L.CLOSE_CONFIRM_TITLE })
    end)

    Test.it("leaving combat while the editor remains open acquires capture safely; closing with the X button in combat does not error and releases on regen", function(t)
        local h = openUI(t)
        local ui = h.ns.UI
        expectOwner(h, ui.configFrame)
        h:SetCombat(true)
        ui.closeX:Click() -- clean programmatic hide in combat; protected APIs must be skipped
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        h:SetCombat(false)
        expectOwner(h, nil)

        h:SetCombat(true)
        ui:OpenConfig()
        expectOwner(h, nil)
        h:SetCombat(false)
        expectOwner(h, ui.configFrame)
        assertTrue(escape(h))
        assertFalse(ui.configFrame:IsShown())
    end)
end)

Test.describe("v1.1.1 Real UI: Escape closes dialogs shown after the config itself hides", function()
    Test.it("an apply-result dialog opened after config hide owns keyboard capture and Escape dismisses it", function(t)
        local h = dirtyUI(t)
        local ui, ns, L = h.ns.UI, h.ns, h.ns.L
        local titles = trackDialogs(h)
        local beforeChat = h:Snapshot()
        ui:OnSelect("general")
        ui.applyButtonByMode.replace_all:Click()
        assertEqual(dialogTitle(h), string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_REPLACE_ALL))
        expectOwner(h, ui.dialogFrame)
        clickReal(h, 1) -- confirm -> save + apply; config hidden; result dialog shown
        h:AdvanceTime(0)

        assertNotNil(ns.lastResult)
        assertTrue(ns.lastResult.ok)
        assertFalse(ui.configFrame:IsShown())
        assertNil(ui.draft)
        assertEqual(dialogTitle(h), L.APPLY_OK_TITLE)
        expectOwner(h, ui.dialogFrame)
        assertNotDeepEqual(h:Snapshot(), beforeChat)

        assertTrue(escape(h))
        assertNil(dialogTitle(h), "Escape dismisses the result dialog")
        assertFalse(ui.configFrame:IsShown())
        expectOwner(h, nil)
        assertEqual(h:PressEscape(), false)
    end)

    Test.it("the onboarding dialog, shown with no config frame, owns capture and Escape closes it through its onClose path", function(t)
        local h = t.NewAddon({ fakeUI = false, world = uiWorld(), advance = 2 }) -- no DB -> onboarding
        local ui, L = h.ns.UI, h.ns.L
        assertEqual(dialogTitle(h), L.ONBOARDING_TITLE)
        assertNil(ui.configFrame)
        expectOwner(h, ui.dialogFrame)
        assertTrue(escape(h))
        assertNil(dialogTitle(h))
        assertEqual(h:GetDB().onboardingDismissed, true)
        expectOwner(h, nil)
        assertNil(h:GetDB().config)
    end)
end)
