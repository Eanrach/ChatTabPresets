-- 95_addon_v11_apply_spec.lua
-- v1.1 apply modes: GetApplyPlan/ApplyConfig for replace_all, add_all,
-- replace_selected, add_selected; skippedExisting/generalUpdated/mode results;
-- add-mode rollback, selection preservation, capacity, and ConfirmDraftApply
-- (save-if-changed on confirm, cancel saves nothing, add-mode no-op message,
-- selected General rejected).

local F = require("support.fixtures")

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[k] = copy(val) end
    return out
end

-- reserved=2: kept record tab History(3), removable Trade(4) and Raid(5).
local function modeWorld()
    return {
        channels = { "General", "Trade" },
        generalMessages = { "SAY" },
        generalChannels = { "General" },
        windows = {
            [3] = { name = "History", shown = true, docked = 3, messages = { "SAY", "LOOT" }, channels = { "General" } },
            [4] = { name = "Trade", shown = true, docked = 4, messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
            [5] = { name = "Raid", shown = true, docked = 5, messages = { "RAID" }, channels = {} },
        },
    }
end

local function modeConfig(overrides)
    local cfg = {
        revision = 4,
        updatedAt = 0,
        general = { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General", "Trade" } },
        tabs = {
            { name = "Trade", messages = { "SAY" }, channels = {} },              -- existing (id 4)
            { name = "NewTab", messages = { "PARTY" }, channels = { "General" } }, -- new
            { name = "raid", messages = { "RAID", "PARTY" }, channels = {} },      -- existing (id 5) by lower name
            { name = "Another", messages = { "LOOT" }, channels = {} },             -- new
        },
    }
    for k, v in pairs(overrides or {}) do cfg[k] = v end
    return cfg
end

local function selectGameFrame(env, frame)
    env.FCF_SelectDockFrame(frame)
    env.SELECTED_CHAT_FRAME = frame
    env.CURRENT_CHAT_FRAME_ID = frame and frame.id or nil
end

local function tabNameList(tabs)
    local out = {}
    for i, t in ipairs(tabs or {}) do out[i] = t.name end
    return out
end

local function newModeAddon(t, opts)
    opts = opts or {}
    return t.NewAddon({
        login = false,
        world = opts.world or modeWorld(),
        db = opts.db,
    })
end

Test.describe("v1.1 apply modes: GetApplyPlan shape and mode semantics", function()
    Test.it("replace_all (default) plans all preset tabs, all removable deletions, General update", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local before = h:Snapshot()
        local plan, errors = ns.GetApplyPlan(modeConfig())
        assertNotNil(plan, table.concat(errors or {}, "; "))
        assertNil(errors)
        assertEqual(plan.mode, "replace_all")
        assertEqual(plan.updateGeneral, true)
        assertEqual(plan.deleteRemovable, true)
        assertEqual(plan.generalUpdated, nil, "plan uses updateGeneral; result uses generalUpdated")
        assertListEqual(tabNameList(plan.tabs), { "Trade", "NewTab", "raid", "Another" })
        assertListEqual(tabNameList(plan.targetTabs), { "Trade", "NewTab", "raid", "Another" })
        assertListEqual(plan.selectedTabs, {})
        assertListEqual(plan.selectedIndices, {})
        assertListEqual(plan.skippedExisting, {})
        assertDeepEqual(plan.deletable, { { id = 4, name = "Trade" }, { id = 5, name = "Raid" } })
        assertDeepEqual(plan.kept, { { id = 3, name = "History", keyword = "history" } })
        assertEqual(plan.currentUserCount, 3)
        assertEqual(plan.available, 8)
        assertEqual(plan.remaining, 7)
        assertDeepEqual(h:Snapshot(), before, "planning never mutates chat state")
    end)

    Test.it("add_all plans only tabs whose name is absent from all active windows; skips same-name tabs", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local before = h:Snapshot()
        local plan = assertNotNil(ns.GetApplyPlan(modeConfig(), { mode = "add_all" }))
        assertEqual(plan.mode, "add_all")
        assertEqual(plan.updateGeneral, false)
        assertEqual(plan.deleteRemovable, false)
        assertListEqual(tabNameList(plan.targetTabs), { "Trade", "NewTab", "raid", "Another" })
        assertListEqual(tabNameList(plan.tabs), { "NewTab", "Another" }, "only names not currently present are created")
        assertDeepEqual(plan.skippedExisting, {
            { name = "Trade", messages = { "SAY" }, channels = {} },
            { name = "raid", messages = { "RAID", "PARTY" }, channels = {} },
        })
        assertDeepEqual(plan.deletable, {}, "add_all deletes nothing")
        assertDeepEqual(plan.currentDeletable, { { id = 4, name = "Trade" }, { id = 5, name = "Raid" } })
        assertDeepEqual(plan.kept, { { id = 3, name = "History", keyword = "history" } })
        assertEqual(plan.currentUserCount, 3)
        assertEqual(plan.remaining, 5, "8 available - 3 existing user tabs")
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("replace_selected targets only selectedIndices (sorted/deduped), deletes removable tabs, leaves General alone", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local plan = assertNotNil(ns.GetApplyPlan(modeConfig(), { mode = "replace_selected", selectedIndices = { 2 } }))
        assertEqual(plan.mode, "replace_selected")
        assertEqual(plan.updateGeneral, false)
        assertEqual(plan.deleteRemovable, true)
        assertListEqual(plan.selectedIndices, { 2 })
        assertListEqual(tabNameList(plan.tabs), { "NewTab" })
        assertListEqual(tabNameList(plan.selectedTabs), { "NewTab" })
        assertListEqual(tabNameList(plan.targetTabs), { "NewTab" })
        assertListEqual(plan.skippedExisting, {})
        assertDeepEqual(plan.deletable, { { id = 4, name = "Trade" }, { id = 5, name = "Raid" } })
        assertEqual(plan.remaining, 7, "8 available - 1 kept")

        -- selectedIndex (singular) is accepted; duplicates removed; order normalised.
        local planMulti = assertNotNil(ns.GetApplyPlan(modeConfig(), {
            mode = "replace_selected", selectedIndices = { 4, 2, 4, 1 },
        }))
        assertListEqual(planMulti.selectedIndices, { 1, 2, 4 })
        assertListEqual(tabNameList(planMulti.tabs), { "Trade", "NewTab", "Another" })
        local planSingle = assertNotNil(ns.GetApplyPlan(modeConfig(), { mode = "replace_selected", selectedIndex = 3 }))
        assertListEqual(planSingle.selectedIndices, { 3 })
        assertListEqual(tabNameList(planSingle.tabs), { "raid" })
    end)

    Test.it("add_selected creates only selected tabs that do not exist; reports skipped selected tabs", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local plan = assertNotNil(ns.GetApplyPlan(modeConfig(), { mode = "add_selected", selectedIndices = { 2 } }))
        assertEqual(plan.mode, "add_selected")
        assertEqual(plan.updateGeneral, false)
        assertEqual(plan.deleteRemovable, false)
        assertListEqual(tabNameList(plan.tabs), { "NewTab" })
        assertListEqual(plan.skippedExisting, {})
        assertEqual(plan.remaining, 5)
        assertDeepEqual(plan.deletable, {})

        -- Selected tab whose name already exists -> nothing to create, reported in skippedExisting.
        local planSkip = assertNotNil(ns.GetApplyPlan(modeConfig(), { mode = "add_selected", selectedIndices = { 1, 3 } }))
        assertListEqual(tabNameList(planSkip.tabs), {})
        assertListEqual({ planSkip.skippedExisting[1].name, planSkip.skippedExisting[2].name }, { "Trade", "raid" })
        -- Multi selection: one existing, one new.
        local planMix = assertNotNil(ns.GetApplyPlan(modeConfig(), { mode = "add_selected", selectedIndices = { 1, 4 } }))
        assertListEqual(tabNameList(planMix.tabs), { "Another" })
        assertListEqual({ planMix.skippedExisting[1].name }, { "Trade" })
    end)

    Test.it("rejects unknown modes and invalid/missing selectedIndices (selected General cannot be expressed)", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local before = h:Snapshot()
        local plan, errs = ns.GetApplyPlan(modeConfig(), { mode = "bogus_mode" })
        assertNil(plan)
        assertEqual(errs[1], ns.L.ERR_INVALID_APPLY_MODE)

        for _, opts in ipairs({
            { mode = "replace_selected" },
            { mode = "replace_selected", selectedIndices = {} },
            { mode = "replace_selected", selectedIndices = { 0 } },
            { mode = "replace_selected", selectedIndices = { 5 } },
            { mode = "add_selected", selectedIndices = { "2" } },
            { mode = "add_selected", selectedIndices = { 1.5 } },
            { mode = "add_selected", selectedIndices = { "general" } },
            { mode = "add_selected", selectedIndex = 0 },
        }) do
            local p, e = ns.GetApplyPlan(modeConfig(), opts)
            assertNil(p, "opts should be rejected: selectedIndices must be 1..n tab indices")
            assertEqual(e[1], ns.L.ERR_NO_PRESET_SELECTED)
        end
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("add modes account for existing user tabs in capacity (ERR_CAPACITY_ADD_FMT)", function(t)
        -- 3 kept + 5 removable = 8 existing user tabs on a 10-window client with 2 reserved.
        local world = {
            channels = { "General" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                [4] = { name = "Loot Log", shown = true, docked = 4, messages = { "LOOT" } },
                [5] = { name = "Raid Log", shown = true, docked = 5, messages = { "RAID" } },
                [6] = { name = "Old1", shown = true, docked = 6, messages = { "SAY" } },
                [7] = { name = "Old2", shown = true, docked = 7, messages = { "SAY" } },
                [8] = { name = "Old3", shown = true, docked = 8, messages = { "SAY" } },
                [9] = { name = "Old4", shown = true, docked = 9, messages = { "SAY" } },
                [10] = { name = "Old5", shown = true, docked = 10, messages = { "SAY" } },
            },
        }
        local h = newModeAddon(t, { world = world })
        local ns = h.ns
        local config = F.config({
            revision = 1,
            general = { messages = { "SAY" }, channels = {} },
            tabs = { { name = "BrandNew", messages = { "SAY" }, channels = {} } },
        })
        local plan, errs = ns.GetApplyPlan(config, { mode = "add_all" })
        assertNil(plan)
        assertEqual(errs[1], string.format(ns.L.ERR_CAPACITY_ADD_FMT, 8, 3, 1, 0))

        -- replace_all can still free the removable tabs: kept 3 -> remaining 5, 1 tab fits.
        local planReplace = assertNotNil(ns.GetApplyPlan(config, { mode = "replace_all" }))
        assertEqual(planReplace.remaining, 5)

        local before = h:Snapshot()
        local res = ns.ApplyConfig(config, { mode = "add_all" })
        assertFalse(res.ok)
        assertEqual(res.stage, "preflight")
        assertEqual(res.error, string.format(ns.L.ERR_CAPACITY_ADD_FMT, 8, 3, 1, 0))
        assertNil(res.rolledBack)
        assertDeepEqual(h:Snapshot(), before, "failed add-mode preflight touches nothing")
    end)

    Test.it("replace_selected capacity counts kept tabs and selection size", function(t)
        local world = {
            channels = { "General" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                [4] = { name = "Loot Log", shown = true, docked = 4, messages = { "LOOT" } },
                [5] = { name = "Raid Log", shown = true, docked = 5, messages = { "RAID" } },
                [6] = { name = "Old1", shown = true, docked = 6, messages = { "SAY" } },
            },
        }
        local h = newModeAddon(t, { world = world })
        local ns = h.ns
        local tabs = {}
        for i = 1, 6 do tabs[i] = { name = "P" .. i, messages = { "SAY" }, channels = {} } end
        local config = F.config({ general = { messages = { "SAY" }, channels = { "General" } }, tabs = tabs })
        -- available 8, kept 3 -> remaining 5; selecting all 6 does not fit.
        local plan, errs = ns.GetApplyPlan(config, { mode = "replace_selected", selectedIndices = { 1, 2, 3, 4, 5, 6 } })
        assertNil(plan)
        assertEqual(errs[1], string.format(ns.L.ERR_CAPACITY_FMT, 3, 6, 5))
        -- 5 of 6 fit.
        local plan5 = assertNotNil(ns.GetApplyPlan(config, { mode = "replace_selected", selectedIndices = { 1, 2, 3, 4, 5 } }))
        assertEqual(plan5.remaining, 5)
        assertEqual(#plan5.tabs, 5)
    end)

    Test.it("invalid presets fail before any mode plan is built", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local bad = {
            general = { messages = {}, channels = {} },
            tabs = {},
        }
        for _, mode in ipairs({ "replace_all", "add_all" }) do
            local p, e = ns.GetApplyPlan(bad, { mode = mode })
            assertNil(p)
            assertEqual(e[1], ns.L.ERR_EMPTY_PRESET)
        end
        local p2, e2 = ns.GetApplyPlan(F.config({ tabs = { { name = "History", messages = {}, channels = {} } } }), { mode = "add_all" })
        assertNil(p2)
        assertEqual(e2[1], string.format(ns.L.ERR_NAME_PROTECTED_FMT, "History", "history"))
    end)
end)

Test.describe("v1.1 apply modes: ApplyConfig add_all / add_selected", function()
    local function addAddon(t)
        local h = newModeAddon(t)
        selectGameFrame(h.env, h.env.ChatFrame4) -- original selection = existing user tab
        return h
    end

    Test.it("add_all leaves General and existing tabs byte-identical, adds only missing tabs, reports skipped, keeps selection", function(t)
        local h = addAddon(t)
        local ns = h.ns
        local before = h:Snapshot()
        local res = ns.ApplyConfig(modeConfig(), { mode = "add_all" })
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.stage, "done")
        assertEqual(res.mode, "add_all")
        assertEqual(res.revision, 4)
        assertEqual(res.generalUpdated, false)
        assertDeepEqual(res.general, { messages = 0, channels = 0 })
        assertDeepEqual(res.deleted, {})
        assertDeepEqual(res.kept, { "History" })
        assertListEqual(res.created, { "NewTab", "Another" })
        assertListEqual(res.skippedExisting, { "Trade", "raid" })
        assertDeepEqual(res.selected, {})
        assertDeepEqual(res.unavailable, {})

        local after = h:Snapshot()
        -- General untouched, even though config.general differs.
        assertDeepEqual(after.frames[1], before.frames[1], "add_all must not touch General")
        assertDeepEqual(after.windows[1], before.windows[1])
        -- Existing tabs (kept + removable) untouched.
        for _, id in ipairs({ 2, 3, 4, 5 }) do
            assertDeepEqual(after.frames[id], before.frames[id], "existing frame " .. id .. " must be untouched")
            assertDeepEqual(after.windows[id], before.windows[id], "existing window " .. id .. " must be untouched")
        end
        -- Two new tabs appended in config order at the next free slots.
        assertEqual(after.frames[6].name, "NewTab")
        assertListEqual(after.frames[6].messages, { "PARTY" })
        assertListEqual(after.frames[6].channels, { "General" })
        assertEqual(after.frames[7].name, "Another")
        assertListEqual(after.frames[7].messages, { "LOOT" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6, 7 })
        assertListEqual(after.active, { 1, 2, 3, 4, 5, 6, 7 })
        -- Selection stays on the previously selected chat page.
        assertEqual(after.selectedDock, 4)
        assertEqual(after.selectedDockGlobal, 4)
        assertEqual(after.selectedChat, 4)
        assertEqual(after.currentChatFrameId, 4)
        assertEqual(ns.GetSelectedChatFrame(), h.env.ChatFrame4)
    end)

    Test.it("add_all preserves a General selection when General was the selected chat page", function(t)
        local h = newModeAddon(t)
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame1)
        local before = h:Snapshot()
        assertEqual(before.selectedDock, 1)
        local res = ns.ApplyConfig(modeConfig(), { mode = "add_all" })
        assertTrue(res.ok, tostring(res.error))
        local after = h:Snapshot()
        assertEqual(after.selectedDock, 1)
        assertEqual(after.selectedDockGlobal, 1)
        assertEqual(after.selectedChat, 1)
        assertEqual(after.currentChatFrameId, 1)
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame1)
        assertListEqual(res.created, { "NewTab", "Another" })
    end)

    Test.it("add_all preserves a floating (undocked, shown) selection as the selected chat page", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "OldTab", shown = true, docked = 3, messages = { "SAY" } },
                    [4] = { name = "Floater", shown = true, docked = false, messages = { "SAY" } },
                },
            },
        })
        local ns, env = h.ns, h.env
        env.FCF_SelectDockFrame(env.ChatFrame3)
        env.SELECTED_CHAT_FRAME = env.ChatFrame4 -- undocked + shown -> authoritative
        env.CURRENT_CHAT_FRAME_ID = 4
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame4)
        local res = ns.ApplyConfig(F.config({
            revision = 1,
            general = { messages = { "SAY" }, channels = {} },
            tabs = { { name = "NewTab", messages = { "SAY" }, channels = {} } },
        }), { mode = "add_all" })
        assertTrue(res.ok, tostring(res.error))
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame4, "the floating page stays selected")
        local s = h:Snapshot()
        assertEqual(s.selectedChat, 4)
        assertEqual(s.currentChatFrameId, 4)
        local f = env.ChatFrame4
        assertTrue(f:IsShown())
        assertTrue(not f.isDocked, "the floating frame stays undocked")
    end)

    Test.it("add_selected adds only the chosen preset; skipped selected tab creates nothing but still succeeds", function(t)
        local h = addAddon(t)
        local ns = h.ns
        local before = h:Snapshot()
        local res = ns.ApplyConfig(modeConfig(), { mode = "add_selected", selectedIndices = { 2 } })
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.mode, "add_selected")
        assertEqual(res.generalUpdated, false)
        assertDeepEqual(res.deleted, {})
        assertDeepEqual(res.kept, { "History" })
        assertListEqual(res.created, { "NewTab" })
        assertDeepEqual(res.skippedExisting, {})
        assertDeepEqual(res.selected, { "NewTab" })
        local after = h:Snapshot()
        assertEqual(after.frames[6].name, "NewTab")
        assertListEqual(after.frames[6].messages, { "PARTY" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6 })
        for _, id in ipairs({ 1, 2, 3, 4, 5 }) do
            assertDeepEqual(after.frames[id], before.frames[id])
            assertDeepEqual(after.windows[id], before.windows[id])
        end
        assertEqual(after.selectedDock, 4, "selection restored after FCF_OpenNewWindow selected the new tab")
        assertEqual(after.selectedChat, 4)
        assertEqual(after.currentChatFrameId, 4)

        -- Selecting a preset whose name already exists: nothing created, reported, no error.
        local afterFirst = h:Snapshot()
        local res2 = ns.ApplyConfig(modeConfig(), { mode = "add_selected", selectedIndices = { 1, 3 } })
        assertTrue(res2.ok, tostring(res2.error))
        assertListEqual(res2.created, {})
        assertListEqual(res2.skippedExisting, { "Trade", "raid" })
        assertDeepEqual(res2.selected, { "Trade", "raid" })
        assertDeepEqual(h:Snapshot(), afterFirst, "a no-op add_selected changes no chat tab and no selection")
    end)

    Test.it("add modes skip a name that exists only as an inactive (stale) window name; trim/case matching includes General", function(t)
        -- Inactive slot 3 has a stale name "Trade" but is NOT active: add_all may create "Trade".
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "Trade", shown = false, docked = false, messages = {} },
                },
            },
        })
        local ns = h.ns
        local config = F.config({
            revision = 1,
            general = { messages = { "SAY" }, channels = {} },
            tabs = { { name = "  trade  ", messages = { "SAY" }, channels = {} } },
        })
        local res = ns.ApplyConfig(config, { mode = "add_all" })
        assertTrue(res.ok, tostring(res.error))
        -- The preset name is trimmed by validation ("trade"); an inactive stale
        -- window name is not an existing name, so it is created with the preset name.
        assertListEqual(res.created, { "trade" })
        assertDeepEqual(res.skippedExisting, {}, "inactive windows do not count as existing")
        local s = h:Snapshot()
        assertEqual(s.frames[3].name, "trade")
        assertTrue(s.frames[3].shown)

        -- "General" (trimmed/lowercased) matches the active General window -> skipped.
        local h2 = newModeAddon(t)
        selectGameFrame(h2.env, h2.env.ChatFrame4)
        local config2 = F.config({
            revision = 1,
            general = { messages = { "SAY" }, channels = {} },
            tabs = { { name = "  general  ", messages = { "SAY" }, channels = {} } },
        })
        local before2 = h2:Snapshot()
        local res2 = h2.ns.ApplyConfig(config2, { mode = "add_all" })
        assertTrue(res2.ok, tostring(res2.error))
        assertListEqual(res2.created, {})
        assertDeepEqual(res2.skippedExisting, { "general" }, "matches existing General via trimmed lower-case name")
        assertDeepEqual(h2:Snapshot(), before2)
    end)

    Test.it("add modes ignore selectedIndices and selected is empty for add_all", function(t)
        local h = addAddon(t)
        local ns = h.ns
        local res = ns.ApplyConfig(modeConfig(), { mode = "add_all", selectedIndices = { 2 } })
        assertTrue(res.ok, tostring(res.error))
        assertListEqual(res.created, { "NewTab", "Another" }, "add_all always considers every preset tab")
        assertDeepEqual(res.selected, {})
    end)
end)

Test.describe("v1.1 apply modes: ApplyConfig replace_selected", function()
    Test.it("replace_selected leaves General alone, deletes removable tabs, keeps record tabs, creates only selected tabs, selects General", function(t)
        local h = newModeAddon(t)
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame4)
        local before = h:Snapshot()
        local res = ns.ApplyConfig(modeConfig(), { mode = "replace_selected", selectedIndices = { 2 } })
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.stage, "done")
        assertEqual(res.mode, "replace_selected")
        assertEqual(res.generalUpdated, false)
        assertDeepEqual(res.general, { messages = 0, channels = 0 })
        assertDeepEqual(res.deleted, { "Trade", "Raid" })
        assertDeepEqual(res.kept, { "History" })
        assertListEqual(res.created, { "NewTab" })
        assertDeepEqual(res.skippedExisting, {})
        assertDeepEqual(res.selected, { "NewTab" })
        assertDeepEqual(res.unavailable, {})

        local after = h:Snapshot()
        -- General unchanged (config.general is ignored in this mode).
        assertDeepEqual(after.frames[1], before.frames[1], "replace_selected must not touch General")
        assertDeepEqual(after.windows[1], before.windows[1])
        assertListEqual(after.frames[1].messages, { "SAY" })
        assertListEqual(after.frames[1].channels, { "General" })
        -- Kept record tab untouched.
        assertDeepEqual(after.frames[3], before.frames[3])
        assertDeepEqual(after.windows[3], before.windows[3])
        -- Old removable tabs closed; only the selected preset was rebuilt at the first free slot.
        assertEqual(after.frames[4].name, "NewTab")
        assertListEqual(after.frames[4].messages, { "PARTY" })
        assertListEqual(after.frames[4].channels, { "General" })
        assertListEqual(after.dock, { 1, 2, 3, 4 })
        assertListEqual(after.active, { 1, 2, 3, 4 })
        assertFalse(after.frames[5].shown)
        assertListEqual(after.frames[5].messages, {})
        assertEqual(after.selectedDock, 1, "replace modes end on General")
        assertEqual(after.selectedDockGlobal, 1)
        assertEqual(after.selectedChat, 1)
        assertEqual(after.currentChatFrameId, 1)
    end)

    Test.it("replace_selected supports multiple selectedIndices: creates them in config order and deletes old removable tabs", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local before = h:Snapshot()
        local res = ns.ApplyConfig(modeConfig(), { mode = "replace_selected", selectedIndices = { 3, 1 } })
        assertTrue(res.ok, tostring(res.error))
        assertDeepEqual(res.selected, { "Trade", "raid" }, "selected indices are sorted into config order")
        assertListEqual(res.created, { "Trade", "raid" })
        assertDeepEqual(res.deleted, { "Trade", "Raid" })
        assertDeepEqual(res.kept, { "History" })
        local after = h:Snapshot()
        assertEqual(after.frames[4].name, "Trade")
        assertEqual(after.frames[5].name, "raid")
        assertListEqual(after.frames[4].messages, { "SAY" })
        assertListEqual(after.frames[5].messages, { "RAID", "PARTY" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5 })
        assertEqual(after.selectedDock, 1)
        assertDeepEqual(after.frames[1], before.frames[1], "General not modified by replace_selected")
        assertDeepEqual(after.windows[1], before.windows[1])
        assertListEqual(after.frames[1].messages, { "SAY" })
    end)

    Test.it("replace_selected without selectedIndices / with a non-tab selection is a zero-mutation preflight failure", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local before = h:Snapshot()
        for _, opts in ipairs({
            { mode = "replace_selected" },
            { mode = "replace_selected", selectedIndices = {} },
            { mode = "replace_selected", selectedIndices = { 0 } },
            { mode = "replace_selected", selectedIndices = { 99 } },
            { mode = "replace_selected", selectedIndices = { "general" } },
            { mode = "add_selected" },
            { mode = "add_selected", selectedIndices = { 0 } },
        }) do
            local res = ns.ApplyConfig(modeConfig(), opts)
            assertFalse(res.ok)
            assertEqual(res.stage, "preflight")
            assertEqual(res.error, ns.L.ERR_NO_PRESET_SELECTED)
            assertEqual(res.errors[1], ns.L.ERR_NO_PRESET_SELECTED)
            assertNil(res.rolledBack)
            assertDeepEqual(h:Snapshot(), before, "no mutation for invalid selected-mode options")
        end
    end)

    Test.it("unknown mode is a zero-mutation preflight failure (ERR_INVALID_APPLY_MODE)", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local before = h:Snapshot()
        local res = ns.ApplyConfig(modeConfig(), { mode = "not_a_mode" })
        assertFalse(res.ok)
        assertEqual(res.stage, "preflight")
        assertEqual(res.error, ns.L.ERR_INVALID_APPLY_MODE)
        assertNil(res.rolledBack)
        assertDeepEqual(h:Snapshot(), before)
    end)
end)

Test.describe("v1.1 apply modes: default replace_all keeps old fields plus new mode fields", function()
    Test.it("default (no opts) behaves as replace_all and exposes mode/generalUpdated/skippedExisting/selected", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local res = ns.ApplyConfig(modeConfig())
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.mode, "replace_all")
        assertEqual(res.generalUpdated, true)
        assertDeepEqual(res.skippedExisting, {})
        assertDeepEqual(res.selected, {})
        assertEqual(res.stage, "done")
        assertEqual(res.revision, 4)
        assertDeepEqual(res.general, { messages = 3, channels = 2 })
        assertDeepEqual(res.deleted, { "Trade", "Raid" })
        assertDeepEqual(res.kept, { "History" })
        assertListEqual(res.created, { "Trade", "NewTab", "raid", "Another" })
        assertDeepEqual(res.unavailable, {})
        local after = h:Snapshot()
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD", "LOOT" })
        assertListEqual(after.frames[1].channels, { "General", "Trade" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6, 7 })
        assertEqual(after.selectedDock, 1)
    end)

    Test.it("explicit {mode='replace_all'} equals the default and ignores selectedIndices", function(t)
        local h = newModeAddon(t)
        local ns = h.ns
        local res = ns.ApplyConfig(modeConfig(), { mode = "replace_all", selectedIndices = { 2 } })
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.mode, "replace_all")
        assertEqual(res.generalUpdated, true)
        assertListEqual(res.created, { "Trade", "NewTab", "raid", "Another" })
        assertDeepEqual(res.selected, {})
        assertListEqual(h:Snapshot().dock, { 1, 2, 3, 4, 5, 6, 7 })
    end)
end)

Test.describe("v1.1 apply modes: add-mode rollback only closes tabs created by this attempt", function()
    local function addRollbackAddon(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "OldTab", shown = true, docked = 3, messages = { "SAY", "GUILD" }, channels = { "General" } },
                },
            },
        })
        selectGameFrame(h.env, h.env.ChatFrame3)
        return h
    end

    Test.it("add_all failure on the 2nd new tab closes only the 1st new tab; General/old tabs/selection survive", function(t)
        local h = addRollbackAddon(t)
        local ns, env, L = h.ns, h.env, h.ns.L
        local before = h:Snapshot()
        local originalOpen = env.FCF_OpenNewWindow
        local attempted = {}
        env.FCF_OpenNewWindow = function(name, noDefaults)
            attempted[#attempted + 1] = name
            if name == "NewB" then return nil end
            return originalOpen(name, noDefaults)
        end
        local config = F.config({
            revision = 6,
            general = { messages = { "RAID" }, channels = { "LocalDefense" } },
            tabs = {
                { name = "NewA", messages = { "SAY" }, channels = {} },
                { name = "NewB", messages = { "GUILD" }, channels = {} },
                { name = "NewC", messages = { "LOOT" }, channels = {} },
            },
        })
        local res = ns.ApplyConfig(config, { mode = "add_all" })
        assertFalse(res.ok)
        assertEqual(res.stage, "apply")
        assertEqual(res.mode, "add_all")
        assertMatches(res.error, "NewB")
        assertEqual(res.rolledBack, true, "add-mode rollback should succeed: " .. tostring(res.rollbackError))
        assertNil(res.rollbackError)
        assertDeepEqual(res.deleted, {}, "add mode never deletes pre-existing tabs")
        assertDeepEqual(res.kept, {})
        assertDeepEqual(res.skippedExisting, {})
        assertListEqual(attempted, { "NewA", "NewB" }, "only the two add attempts; no restoration of old tabs")

        local after = h:Snapshot()
        assertListEqual(after.active, { 1, 2, 3 }, "only the pre-existing General/Combat Log/OldTab remain active")
        assertListEqual(after.dock, { 1, 2, 3 })
        assertEqual(after.nextOpenIndex, 4)
        -- Original tab, General and protected windows are intact.
        for _, field in ipairs({ "name", "tab", "shown", "docked", "dockPosition", "messages", "channels", "zoneChannels", "font", "locked" }) do
            assertDeepEqual(after.frames[3][field], before.frames[3][field], "OldTab field unchanged: " .. field)
            assertDeepEqual(after.frames[1][field], before.frames[1][field], "General field unchanged: " .. field)
        end
        assertDeepEqual(after.windows[3], before.windows[3])
        assertDeepEqual(after.windows[1], before.windows[1])
        -- The partially created tab at slot 4 was closed/cleared; the abandoned hidden name is the only residue.
        assertEqual(after.frames[4].shown, false)
        assertFalse(after.frames[4].docked)
        assertListEqual(after.frames[4].messages, {})
        assertListEqual(after.frames[4].channels, {})
        assertEqual(after.windows[4].shown, false)
        assertListEqual(after.windows[4].messages, {})
        -- Original selection restored (OldTab), not the newly created/rolled-back tab.
        assertEqual(after.selectedDock, 3)
        assertEqual(after.selectedDockGlobal, 3)
        assertEqual(after.selectedChat, 3)
        assertEqual(after.currentChatFrameId, 3)
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame3)
        env.FCF_OpenNewWindow = originalOpen
    end)

    Test.it("add_selected multi-select failure rolls back created tabs and restores the selection", function(t)
        local h = addRollbackAddon(t)
        local ns, env = h.ns, h.env
        local before = h:Snapshot()
        local originalOpen = env.FCF_OpenNewWindow
        local attempted = {}
        env.FCF_OpenNewWindow = function(name, noDefaults)
            attempted[#attempted + 1] = name
            if name == "Second" then return nil end
            return originalOpen(name, noDefaults)
        end
        local config = F.config({
            revision = 1,
            general = { messages = { "RAID" }, channels = {} },
            tabs = {
                { name = "First", messages = { "SAY" }, channels = {} },
                { name = "Second", messages = { "GUILD" }, channels = {} },
            },
        })
        local res = ns.ApplyConfig(config, { mode = "add_selected", selectedIndices = { 1, 2 } })
        assertFalse(res.ok)
        assertEqual(res.stage, "apply")
        assertEqual(res.mode, "add_selected")
        assertMatches(res.error, "Second")
        assertEqual(res.rolledBack, true, tostring(res.rollbackError))
        assertNil(res.rollbackError)
        assertListEqual(attempted, { "First", "Second" })
        local after = h:Snapshot()
        assertListEqual(after.active, { 1, 2, 3 })
        assertListEqual(after.dock, { 1, 2, 3 })
        for _, field in ipairs({ "name", "tab", "shown", "docked", "dockPosition", "messages", "channels", "zoneChannels", "font", "locked" }) do
            assertDeepEqual(after.frames[3][field], before.frames[3][field], "OldTab field unchanged: " .. field)
            assertDeepEqual(after.frames[1][field], before.frames[1][field], "General field unchanged: " .. field)
        end
        assertDeepEqual(after.windows[3], before.windows[3])
        assertEqual(after.selectedDock, 3)
        assertEqual(after.selectedDockGlobal, 3)
        assertEqual(after.selectedChat, 3)
        assertEqual(after.currentChatFrameId, 3)
        assertEqual(after.frames[4].shown, false)
        assertListEqual(after.frames[4].messages, {})
        env.FCF_OpenNewWindow = originalOpen
    end)

    Test.it("replace_selected failure restores the deleted old tabs through the replace-mode snapshot and selects General", function(t)
        local h = newModeAddon(t)
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame4)
        local before = h:Snapshot()
        local originalOpen = env.FCF_OpenNewWindow
        local attempted = {}
        env.FCF_OpenNewWindow = function(name, noDefaults)
            attempted[#attempted + 1] = name
            if name == "NewTab" then return nil end
            return originalOpen(name, noDefaults)
        end
        local config = modeConfig({
            tabs = {
                { name = "Trade", messages = { "SAY" }, channels = {} },
                { name = "NewTab", messages = { "PARTY" }, channels = { "General" } },
                { name = "raid", messages = { "RAID", "PARTY" }, channels = {} },
                { name = "Another", messages = { "LOOT" }, channels = {} },
            },
        })
        local res = ns.ApplyConfig(config, { mode = "replace_selected", selectedIndices = { 2 } })
        assertFalse(res.ok)
        assertEqual(res.stage, "apply")
        assertEqual(res.mode, "replace_selected")
        assertMatches(res.error, "NewTab")
        assertEqual(res.rolledBack, true, "replace-mode snapshot rollback: " .. tostring(res.rollbackError))
        assertNil(res.rollbackError)
        assertDeepEqual(res.deleted, { "Trade", "Raid" })
        assertDeepEqual(res.kept, { "History" })
        local after = h:Snapshot()
        -- General + old tabs restored (content/name/messages/channels); kept tab untouched.
        for _, id in ipairs({ 1, 3 }) do
            for _, field in ipairs({ "name", "tab", "shown", "docked", "dockPosition", "messages", "channels", "zoneChannels", "font" }) do
                assertDeepEqual(after.frames[id][field], before.frames[id][field],
                    string.format("frame %d field %s restored", id, field))
            end
        end
        assertListEqual(after.frames[1].messages, { "SAY" })
        assertListEqual(after.frames[1].channels, { "General" })
        assertEqual(after.frames[4].name, "Trade")
        assertListEqual(after.frames[4].messages, { "SAY", "CHANNEL" })
        assertListEqual(after.frames[4].channels, { "Trade" })
        assertEqual(after.frames[5].name, "Raid")
        assertListEqual(after.frames[5].messages, { "RAID" })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5 })
        assertListEqual(after.active, { 1, 2, 3, 4, 5 })
        -- Replace modes end on General even after a rollback.
        assertEqual(after.selectedDock, 1)
        assertEqual(after.selectedDockGlobal, 1)
        assertEqual(after.selectedChat, 1)
        assertEqual(after.currentChatFrameId, 1)
        env.FCF_OpenNewWindow = originalOpen
    end)

    Test.it("add-mode rollback failure is surfaced (rolledBack=false + rollbackError) and never closes pre-existing tabs", function(t)
        local h = addRollbackAddon(t)
        local ns, env, L = h.ns, h.env, h.ns.L
        selectGameFrame(env, env.ChatFrame3)
        local originalOpen = env.FCF_OpenNewWindow
        env.FCF_OpenNewWindow = function(name, noDefaults)
            if name == "First" then return originalOpen(name, noDefaults) end
            return nil
        end
        -- Make closing the created tab fail: CloseChatWindow returns false when the slot stays active.
        local originalSetShown = env.SetChatWindowShown
        env.SetChatWindowShown = function(id, shown)
            if id == 4 and shown == false then return true end -- refuse to clear shown
            return originalSetShown(id, shown)
        end
        local originalClose = env.FCF_Close
        env.FCF_Close = function(frame, fallback)
            if frame == env.ChatFrame4 then return end -- refuse to close the newly created tab
            return originalClose(frame, fallback)
        end
        local res = ns.ApplyConfig(F.config({
            revision = 1,
            general = { messages = { "SAY" }, channels = {} },
            tabs = {
                { name = "First", messages = { "SAY" }, channels = {} },
                { name = "Second", messages = { "SAY" }, channels = {} },
            },
        }), { mode = "add_all" })
        assertFalse(res.ok)
        assertEqual(res.stage, "apply")
        assertEqual(res.mode, "add_all")
        assertEqual(res.rolledBack, false, "rollback could not close the created tab")
        assertNotNil(res.rollbackError)
        assertMatches(res.rollbackError, "First")
        assertTrue(h.env.ChatFrame3:IsShown(), "the pre-existing old tab was never closed")
        assertListEqual(h:Snapshot().frames[3].messages, { "SAY", "GUILD" })
        env.FCF_OpenNewWindow = originalOpen
        env.ChatFrame4:Hide() -- cleanup so the test ends quietly
        env.SetChatWindowShown = originalSetShown
        env.FCF_Close = originalClose
    end)
end)

Test.describe("v1.1 ConfirmDraftApply: confirm saves-if-changed, cancel saves nothing, add-mode no-op message", function()
    local function draftAddon(t, opts)
        opts = opts or {}
        return t.NewAddon({
            login = false,
            world = opts.world or modeWorld(),
            db = opts.db,
        })
    end

    Test.it("shows a mode-titled confirmation; Cancel saves/applies nothing and keeps the draft dirty", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        local draft = modeConfig({ revision = 2 })
        local draftBefore = copy(draft)
        local chatBefore = h:Snapshot()
        local plan = ns.ConfirmDraftApply(draft, "replace_all", "general")
        assertNotNil(plan)
        assertEqual(plan.mode, "replace_all")

        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_REPLACE_ALL))
        assertListEqual({ d.buttons[1].text, d.buttons[2].text }, { L.BTN_CONFIRM_APPLY, L.BTN_CANCEL })
        assertTrue(d.buttons[1].primary == true)
        assertTextContains(d.body, L.CONFIRM_APPLY_INTRO)
        assertTextContains(d.body, "Update the original General tab's messages and channels")
        assertTextContains(d.body, "Delete 2 removable tabs")
        assertTextContains(d.body, "Create 4 new tabs")
        -- Nothing saved/applied until the user confirms.
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), chatBefore)
        assertDeepEqual(draft, draftBefore)

        h:ClickDialog(2) -- Cancel
        assertNil(h:Dialog())
        assertEqual(h:GetDB().config.revision, 2, "cancel must not save the draft")
        assertNil(ns.lastResult)
        assertDeepEqual(h:Snapshot(), chatBefore)
        assertDeepEqual(draft, draftBefore, "cancel must not mutate the draft")
        assertNil(ns.pendingApply)
    end)

    Test.it("Cancel via the dialog's onClose also saves/applies nothing", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns = h.ns
        local chatBefore = h:Snapshot()
        ns.ConfirmDraftApply(modeConfig({ revision = 2 }), "add_all", "general")
        assertNotNil(h:Dialog())
        assertTrue(h:CloseDialog())
        assertNil(h:Dialog())
        assertEqual(h:GetDB().config.revision, 2)
        assertNil(ns.lastResult)
        assertDeepEqual(h:Snapshot(), chatBefore)
    end)

    Test.it("confirm saves changed content with a bumped revision and applies it in the chosen mode", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        local draft = modeConfig({ revision = 2 })
        local plan = ns.ConfirmDraftApply(draft, "replace_all", "general")
        assertNotNil(plan)
        h:ClickDialog(1) -- Apply
        local saved = h:GetDB().config
        assertNotNil(saved)
        assertEqual(saved.revision, 3, "changed draft bumps revision 2 -> 3 on confirm")
        assertDeepEqual(saved.general, { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General", "Trade" } })
        assertEqual(#saved.tabs, 4)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_all")
        assertEqual(result.revision, 3)
        assertDeepEqual(result.deleted, { "Trade", "Raid" })
        assertListEqual(result.created, { "Trade", "NewTab", "raid", "Another" })
        assertEqual(h:OpenDialogTitle(), L.APPLY_OK_TITLE)
        assertEqual(h:GetDB().characters[h.world.state.player.guid].appliedRevision, 3)
    end)

    Test.it("confirm with content identical to the saved preset does NOT bump the revision; applies the existing revision", function(t)
        local savedCfg = F.config({ revision = 2 })
        local h = draftAddon(t, { db = F.db(savedCfg) })
        local ns = h.ns
        local draft = copy(savedCfg)
        draft.revision = 99
        draft.updatedAt = 5
        local before = h:Snapshot()
        local plan = ns.ConfirmDraftApply(draft, "replace_all", "general")
        assertNotNil(plan)
        h:ClickDialog(1)
        local db = h:GetDB()
        assertEqual(db.config.revision, 2, "unchanged content must not bump the revision")
        assertEqual(db.config.updatedAt, savedCfg.updatedAt)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.revision, 2, "applied revision is the existing saved revision")
        assertEqual(db.characters[h.world.state.player.guid].appliedRevision, 2)
        assertNotDeepEqual(h:Snapshot(), before, "the layout was still applied")
        assertListEqual(h:Snapshot().frames[1].messages, { "SAY", "GUILD", "LOOT" })
    end)

    Test.it("first-ever save via confirm assigns revision 1", function(t)
        local h = draftAddon(t) -- no DB config yet
        local ns = h.ns
        local draft = modeConfig({ revision = 0, updatedAt = 0 })
        -- Avoid replace_all collisions: only adding is enough for this assertion.
        local plan = ns.ConfirmDraftApply(draft, "add_all", "general")
        assertNotNil(plan)
        assertNil(ns.db.config, "nothing is saved before confirming")
        h:ClickDialog(1)
        local db = h:GetDB()
        assertNotNil(db.config)
        assertEqual(db.config.revision, 1)
        assertEqual(db.config.updatedAt, ns.Now())
        assertEqual(ns.lastResult.revision, 1)
        assertEqual(ns.lastResult.mode, "add_all")
        assertEqual(db.characters[h.world.state.player.guid].appliedRevision, 1)
    end)

    Test.it("invalid draft is rejected with SAVE_FAILED_TITLE and no confirm dialog / no DB change", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        local bad = F.config({
            revision = 2,
            tabs = { { name = "History", messages = {}, channels = {} } },
        })
        local before = h:Snapshot()
        local plan = ns.ConfirmDraftApply(bad, "replace_all", "general")
        assertNil(plan)
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.SAVE_FAILED_TITLE)
        assertTextContains(d.body, "history")
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), before)
        assertNil(ns.lastResult)
    end)

    Test.it("selected modes reject a non-tab selection (General/'general'/nil) with an explicit message and save nothing", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        for _, selectedKey in ipairs({ "general", 0, 99 }) do
            local plan = ns.ConfirmDraftApply(modeConfig({ revision = 2 }), "replace_selected", selectedKey)
            assertNil(plan)
            local d = h:Dialog()
            assertNotNil(d)
            assertEqual(d.title, L.CANNOT_APPLY_TITLE)
            assertTextContains(d.body, L.ERR_NO_PRESET_SELECTED)
            assertEqual(h:GetDB().config.revision, 2, "rejected selection saves nothing")
            assertDeepEqual(h:Snapshot(), before)
            assertNil(ns.lastResult)
        end
        -- nil selectedKey is also rejected with the same message.
        local planNil = ns.ConfirmDraftApply(modeConfig({ revision = 2 }), "replace_selected", nil)
        assertNil(planNil)
        assertEqual(h:Dialog().title, L.CANNOT_APPLY_TITLE)
        assertTextContains(h:Dialog().body, L.ERR_NO_PRESET_SELECTED)
        -- add_selected also rejects a General selection.
        local plan = ns.ConfirmDraftApply(modeConfig({ revision = 2 }), "add_selected", "general")
        assertNil(plan)
        assertTextContains(h:Dialog().body, L.ERR_NO_PRESET_SELECTED)
    end)

    Test.it("add modes with nothing new to add show an explicit 'no additions' message and save/apply nothing", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        local draft = modeConfig({
            revision = 2,
            tabs = {
                { name = "Trade", messages = { "SAY" }, channels = {} },
                { name = "raid", messages = { "RAID" }, channels = {} },
            },
        })
        local before = h:Snapshot()
        local plan = ns.ConfirmDraftApply(draft, "add_all", "general")
        assertNil(plan)
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.NO_ADDITIONS_TITLE)
        assertEqual(d.body, L.NO_ADDITIONS_BODY)
        assertEqual(h:GetDB().config.revision, 2, "no-op add must not save (even though the draft has different payloads)")
        assertDeepEqual(h:Snapshot(), before)
        assertNil(ns.lastResult)
        assertNil(ns.pendingApply)

        -- add_selected with the selected tab already existing behaves the same.
        h:ClickDialog(1) -- dismiss the info message
        local plan2 = ns.ConfirmDraftApply(draft, "add_selected", 1) -- "Trade" already exists
        assertNil(plan2)
        assertEqual(h:Dialog().title, L.NO_ADDITIONS_TITLE)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("add_all confirm dialog lists additions, skipped same-name tabs and untouched existing tabs; confirm applies add-only and bumps revision", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        selectGameFrame(h.env, h.env.ChatFrame4)
        local before = h:Snapshot()
        local draft = modeConfig({ revision = 2 })
        local plan = ns.ConfirmDraftApply(draft, "add_all", "general")
        assertNotNil(plan)
        local d = h:Dialog()
        assertEqual(d.title, string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_ADD_ALL))
        assertTextContains(d.body, L.CONFIRM_APPLY_INTRO)
        assertTextContains(d.body, L.APPLY_ADD_HEADER)
        assertTextContains(d.body, string.format(L.APPLY_ADD_WILL_ADD_FMT, 2, "NewTab, Another"))
        assertTextContains(d.body, string.format(L.APPLY_ADD_SKIP_FMT, 2, "Trade, raid"))
        assertTextContains(d.body, L.APPLY_ADD_UNTOUCHED)
        assertNotMatches(d.body, "Update the original General tab")

        h:ClickDialog(1)
        local db = h:GetDB()
        assertEqual(db.config.revision, 3)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "add_all")
        assertEqual(result.revision, 3)
        assertEqual(result.generalUpdated, false)
        assertListEqual(result.created, { "NewTab", "Another" })
        assertListEqual(result.skippedExisting, { "Trade", "raid" })
        assertDeepEqual(result.deleted, {})
        assertEqual(h:OpenDialogTitle(), L.APPLY_OK_TITLE)
        assertTextContains(h:Dialog().body, L.RESULT_ADDED_FMT:gsub("%%d", "2"):gsub("%%s", "NewTab, Another"))
        assertTextContains(h:Dialog().body, L.RESULT_EXISTING_UNTOUCHED)
        -- Existing tabs untouched, selection preserved.
        local after = h:Snapshot()
        for _, id in ipairs({ 1, 2, 3, 4, 5 }) do
            assertDeepEqual(after.frames[id], before.frames[id])
            assertDeepEqual(after.windows[id], before.windows[id])
        end
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6, 7 })
        assertEqual(after.selectedDock, 4)
        assertEqual(after.selectedChat, 4)
        assertEqual(after.currentChatFrameId, 4)
    end)

    Test.it("replace_selected confirm dialog names only the selected tab(s) and does not promise a General update", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        local draft = modeConfig({ revision = 2 })
        local plan = ns.ConfirmDraftApply(draft, "replace_selected", 2)
        assertNotNil(plan)
        local d = h:Dialog()
        assertEqual(d.title, string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_REPLACE_SELECTED))
        assertTextContains(d.body, "Keep the original General tab unchanged")
        assertTextContains(d.body, "Delete 2 removable tabs")
        assertTextContains(d.body, "Add the selected tab(s): NewTab")
        assertNotMatches(d.body, "Update the original General tab")
        -- Before confirm: nothing saved/applied.
        assertEqual(h:GetDB().config.revision, 2)
        h:ClickDialog(1)
        assertEqual(h:GetDB().config.revision, 3)
        local result = ns.lastResult
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "replace_selected")
        assertEqual(result.generalUpdated, false)
        assertDeepEqual(result.selected, { "NewTab" })
        assertListEqual(result.created, { "NewTab" })
        assertDeepEqual(result.deleted, { "Trade", "Raid" })
        local after = h:Snapshot()
        assertListEqual(after.frames[1].messages, { "SAY" }, "General unchanged by replace_selected")
        assertEqual(after.selectedDock, 1)
    end)

    Test.it("selected add mode confirm dialog says add-only; confirm applies only selected and keeps selection", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        selectGameFrame(h.env, h.env.ChatFrame4)
        local draft = modeConfig({ revision = 2 })
        local plan = ns.ConfirmDraftApply(draft, "add_selected", 2)
        assertNotNil(plan)
        local d = h:Dialog()
        assertEqual(d.title, string.format(L.CONFIRM_APPLY_TITLE_FMT, L.MODE_ADD_SELECTED))
        assertTextContains(d.body, L.APPLY_ADD_HEADER)
        assertTextContains(d.body, string.format(L.APPLY_ADD_WILL_ADD_FMT, 1, "NewTab"))
        assertTextContains(d.body, L.APPLY_ADD_UNTOUCHED)
        h:ClickDialog(1)
        assertEqual(h:GetDB().config.revision, 3)
        local result = ns.lastResult
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "add_selected")
        assertListEqual(result.created, { "NewTab" })
        assertDeepEqual(result.selected, { "NewTab" })
        assertEqual(result.generalUpdated, false)
        assertListEqual(h:Snapshot().frames[1].messages, { "SAY" })
        assertEqual(h:Snapshot().selectedDock, 4)
        assertEqual(h:Snapshot().currentChatFrameId, 4)
    end)

    Test.it("in combat: confirm queues the chosen mode; after PLAYER_REGEN_ENABLED only that mode is applied and saved once", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns, L = h.ns, h.ns.L
        selectGameFrame(h.env, h.env.ChatFrame4)
        h:SetCombat(true)
        local before = h:Snapshot()
        local draft = modeConfig({ revision = 2 })
        local plan = ns.ConfirmDraftApply(draft, "add_selected", 2)
        assertNotNil(plan)
        h:ClickDialog(1) -- confirm while in combat
        local db1 = h:GetDB()
        assertEqual(db1.config.revision, 3, "confirm saves the changed draft even though the apply is queued")
        assertNotNil(ns.pendingApply)
        assertEqual(ns.pendingApply.opts.mode, "add_selected")
        assertDeepEqual(ns.pendingApply.opts.selectedIndices, { 2 })
        assertEqual(h:OpenDialogTitle(), L.APPLY_QUEUED_TITLE)
        assertNotNil(h:Dialog())
        assertDeepEqual(h:Snapshot(), before, "nothing may change during combat")
        assertNil(ns.lastResult)

        -- A second confirm of the same (now saved) draft while queued: content unchanged -> no bump.
        h:SetCombat(false) -- fires PLAYER_REGEN_ENABLED -> applies the queued add_selected
        assertNil(ns.pendingApply)
        local result = ns.lastResult
        assertNotNil(result)
        assertTrue(result.ok, tostring(result.error))
        assertEqual(result.mode, "add_selected")
        assertEqual(result.revision, 3)
        assertListEqual(result.created, { "NewTab" })
        assertDeepEqual(result.deleted, {})
        local after = h:Snapshot()
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6 })
        assertEqual(after.frames[6].name, "NewTab")
        assertEqual(after.selectedDock, 4, "add mode keeps the original selection after combat")
        assertEqual(after.selectedChat, 4)
        assertEqual(after.currentChatFrameId, 4)
        assertEqual(h:GetDB().characters[h.world.state.player.guid].appliedRevision, 3)
    end)

    Test.it("ConfirmDraftApply refuses while the login readiness gate is unsatisfied (no dialog, no save)", function(t)
        local h = t.NewAddon({
            loginEvents = {
                { "ADDON_LOADED", "ChatTabPresets", false },
                { "PLAYER_LOGIN" },
                { "PLAYER_ENTERING_WORLD", true, false },
            },
            advance = 0,
            db = F.db(F.config({ revision = 2 })),
            world = modeWorld(),
        })
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        local plan = ns.ConfirmDraftApply(modeConfig({ revision = 2 }), "replace_all", "general")
        assertNil(plan)
        assertEqual(h:OpenDialogTitle(), L.NOT_READY_TITLE)
        assertEqual(h:GetDB().config.revision, 2)
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("ApplyAndRecord records the applied revision for a non-default mode", function(t)
        local h = draftAddon(t, { db = F.db(F.config({ revision = 2 })) })
        local ns = h.ns
        local res = ns.ApplyAndRecord(modeConfig({ revision = 4 }), { mode = "add_all" })
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.mode, "add_all")
        local state = ns.GetCharacterState(false)
        assertNotNil(state)
        assertEqual(state.appliedRevision, 4)
        assertEqual(state.prompted, true)
    end)
end)
