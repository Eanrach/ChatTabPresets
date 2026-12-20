-- 90_addon_v11_core_spec.lua
-- v1.1 Core APIs: GetSelectedChatFrame, MergeAllCurrentTabs,
-- MergeSelectedCurrentTab, ConfigsHaveSameContent, SaveConfigIfChanged.

local F = require("support.fixtures")

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[k] = copy(val) end
    return out
end

-- A live layout with removable, record-named, hidden and floating tabs.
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

local function selectGameFrame(env, frame)
    env.SELECTED_CHAT_FRAME = frame
    env.GENERAL_CHAT_DOCK.selected = frame
    env.SELECTED_DOCK_FRAME = frame
    env.CURRENT_CHAT_FRAME_ID = frame and frame.id or nil
end

Test.describe("v1.1 Core: GetSelectedChatFrame resolution", function()
    local function selWorld(t)
        return t.NewAddon({
            login = false,
            world = {
                channels = { "General", "Trade" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY" } },
                    [4] = { name = "Raid", shown = true, docked = 4, messages = { "RAID" } },
                    [5] = { name = "Floater", shown = true, docked = false, messages = { "SAY" } },
                },
            },
        })
    end

    Test.it("returns the dock-selected window (dock selection is authoritative for docked tabs)", function(t)
        local h = selWorld(t)
        local ns, env = h.ns, h.env
        env.FCF_SelectDockFrame(env.ChatFrame3)
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame3)
        env.FCF_SelectDockFrame(env.ChatFrame4)
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame4)
        env.FCF_SelectDockFrame(env.ChatFrame1)
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame1)
    end)

    Test.it("an undocked, shown SELECTED_CHAT_FRAME wins over the dock selection", function(t)
        local h = selWorld(t)
        local ns, env = h.ns, h.env
        env.FCF_SelectDockFrame(env.ChatFrame3)
        env.SELECTED_CHAT_FRAME = env.ChatFrame5 -- floating (not docked) and shown
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame5)
        -- Once the floating frame is hidden it is no longer "the selected visible page".
        env.ChatFrame5:Hide()
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame3, "hidden floating selection falls back to the dock selection")
    end)

    Test.it("uses GENERAL_CHAT_DOCK.selected when FCFDock_GetSelectedWindow is missing or returns nil", function(t)
        local h = selWorld(t)
        local ns, env = h.ns, h.env
        env.FCF_SelectDockFrame(env.ChatFrame4)
        env.SELECTED_CHAT_FRAME = nil
        local saved = env.FCFDock_GetSelectedWindow
        env.FCFDock_GetSelectedWindow = function() return nil end
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame4, "fallback to dock.selected")
        env.FCFDock_GetSelectedWindow = nil
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame4, "fallback when the API is absent")
        env.FCFDock_GetSelectedWindow = saved
    end)

    Test.it("falls back to CURRENT_CHAT_FRAME_ID / FCF_GetCurrentChatFrameID when only IDs are known", function(t)
        local h = selWorld(t)
        local ns, env = h.ns, h.env
        env.SELECTED_CHAT_FRAME = nil
        env.GENERAL_CHAT_DOCK.selected = nil
        env.CURRENT_CHAT_FRAME_ID = 4
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame4)

        -- FCF_GetCurrentChatFrameID reporting nil should still let the raw global work.
        local saved = env.FCF_GetCurrentChatFrameID
        env.FCF_GetCurrentChatFrameID = function() return nil end
        env.CURRENT_CHAT_FRAME_ID = 3
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame3)
        -- An invalid ID maps to no frame.
        env.CURRENT_CHAT_FRAME_ID = 99
        assertNil(ns.GetSelectedChatFrame())
        env.FCF_GetCurrentChatFrameID = saved
    end)

    Test.it("returns nil when nothing at all is selected", function(t)
        local h = selWorld(t)
        local ns, env = h.ns, h.env
        env.SELECTED_CHAT_FRAME = nil
        env.GENERAL_CHAT_DOCK.selected = nil
        env.SELECTED_DOCK_FRAME = nil
        env.CURRENT_CHAT_FRAME_ID = nil
        assertNil(ns.GetSelectedChatFrame())
    end)

    Test.it("a docked SELECTED_CHAT_FRAME does not override the dock selection", function(t)
        local h = selWorld(t)
        local ns, env = h.ns, h.env
        env.FCF_SelectDockFrame(env.ChatFrame3)
        env.SELECTED_CHAT_FRAME = env.ChatFrame1 -- docked, stale legacy global
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame3)
    end)
end)

Test.describe("v1.1 Core: MergeAllCurrentTabs (read all -> merge into draft)", function()
    Test.it("updates General, overwrites same-name presets in place, appends new names, keeps unmatched presets, skips protected/hidden", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns = h.ns
        local draft = mergeDraft()
        local draftBefore = copy(draft)
        local chatBefore = h:Snapshot()

        local result, err = ns.MergeAllCurrentTabs(draft)
        assertNil(err)
        assertNotNil(result)

        -- General is replaced by the live General spec.
        assertDeepEqual(draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        -- Preset order/name preserved on matches, payload overwritten from the live tab.
        assertEqual(#draft.tabs, 4)
        assertDeepEqual(draft.tabs[1], { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
            "matched by trimmed lower-case name; preset name/position kept")
        assertDeepEqual(draft.tabs[2], { name = "KeepMe", messages = { "PARTY" }, channels = { "LocalDefense" } },
            "unmatched preset retained untouched")
        assertDeepEqual(draft.tabs[3], { name = "newtab", messages = { "LOOT" }, channels = { "General" } },
            "matched case-insensitively; preset's own name casing kept")
        assertDeepEqual(draft.tabs[4], { name = "Fresh", messages = { "EMOTE", "PARTY" }, channels = { "LocalDefense" } },
            "new live tab appended at the end")

        -- revision/updatedAt untouched; merge never saves.
        assertEqual(draft.revision, draftBefore.revision)
        assertEqual(draft.updatedAt, draftBefore.updatedAt)
        assertNil(ns.db, "merge must not initialise/touch the DB")
        assertDeepEqual(h:Snapshot(), chatBefore, "merge is read-only on the live chat")

        assertEqual(result.kind, "all")
        assertEqual(result.generalUpdated, true)
        assertTrue(result.changed == true)
        assertListEqual(result.updated, { "Trade", "newtab" })
        assertListEqual(result.added, { "Fresh" })
        assertListEqual(result.skippedProtected, { "History", "Raid Log" }, "record tabs are skipped, in dock order")
        assertListEqual(result.skippedLimit, {})
        assertEqual(result.skippedBuiltinCount, 1, "active Combat Log is reported as a skipped builtin page")
        assertEqual(result.skippedProtectedCount, 3, "2 record tabs + 1 builtin")
    end)

    Test.it("merging the same live layout again is idempotent (no duplicate appends)", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns = h.ns
        local draft = mergeDraft()
        local first = assertNotNil(ns.MergeAllCurrentTabs(draft))
        assertListEqual(first.added, { "Fresh" })
        assertEqual(#draft.tabs, 4)

        local second, err = ns.MergeAllCurrentTabs(draft)
        assertNil(err)
        assertEqual(#draft.tabs, 4, "no tabs duplicated on a second read")
        assertListEqual(second.added, {})
        assertListEqual(second.updated, { "Trade", "newtab", "Fresh" })
        assertDeepEqual(draft.tabs[4], { name = "Fresh", messages = { "EMOTE", "PARTY" }, channels = { "LocalDefense" } })
    end)

    Test.it("a live tab name that would exceed the preset limit is reported in skippedLimit, not appended", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "Extra", shown = true, docked = 3, messages = { "SAY" } },
                },
            },
        })
        local ns = h.ns
        local tabs = {}
        for i = 1, 8 do tabs[i] = { name = "T" .. i, messages = { "SAY" }, channels = {} } end
        local draft = { revision = 0, updatedAt = 0, general = { messages = { "SAY" }, channels = {} }, tabs = tabs }
        local result, err = ns.MergeAllCurrentTabs(draft)
        assertNil(err)
        assertEqual(#draft.tabs, 8, "draft stays at the limit")
        assertListEqual(result.added, {})
        assertListEqual(result.updated, {})
        assertListEqual(result.skippedLimit, { "Extra" }, "the new live tab cannot be appended; reported")
        assertEqual(draft.general.messages[1], "SAY")
    end)

    Test.it("returns nil + ERR_EXTRACT_EMPTY only when there is genuinely nothing to read (no General, no tabs, no builtin page)", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = {},
                generalMessages = {},
                generalChannels = {},
                windows = {
                    [2] = { name = "Combat Log", shown = false, docked = false, messages = {}, channels = {} },
                },
            },
        })
        local ns = h.ns
        local draft = mergeDraft()
        local before = copy(draft)
        local result, err = ns.MergeAllCurrentTabs(draft)
        assertNil(result)
        assertEqual(err, ns.L.ERR_EXTRACT_EMPTY)
        assertDeepEqual(draft, before, "draft untouched on error")
    end)

    Test.it("an empty General with a user tab still merges (General becomes empty, tab payload read)", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = {},
                generalChannels = {},
                windows = {
                    [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY" }, channels = { "General" } },
                },
            },
        })
        local ns = h.ns
        local draft = { revision = 0, updatedAt = 0, general = { messages = { "GUILD" }, channels = {} }, tabs = {} }
        local result, err = ns.MergeAllCurrentTabs(draft)
        assertNil(err)
        assertDeepEqual(draft.general, { messages = {}, channels = {} })
        assertDeepEqual(draft.tabs, { { name = "Trade", messages = { "SAY" }, channels = { "General" } } })
        assertEqual(result.generalUpdated, true)
    end)

    Test.it("refuses while the login readiness gate is unsatisfied (draft untouched)", function(t)
        local h = t.NewAddon({
            loginEvents = {
                { "ADDON_LOADED", "ChatTabPresets", false },
                { "PLAYER_LOGIN" },
                { "PLAYER_ENTERING_WORLD", true, false },
            },
            advance = 0,
            world = mergeWorld(),
        })
        local ns = h.ns
        assertFalse(ns.IsChatReadyForMutation())
        local draft = mergeDraft()
        local before = copy(draft)
        local result, err = ns.MergeAllCurrentTabs(draft)
        assertNil(result)
        assertEqual(err, ns.L.ERR_NOT_READY)
        assertDeepEqual(draft, before)
        h:FireEvent("SETTINGS_LOADED"); h:FireEvent("UPDATE_CHAT_WINDOWS")
        assertNotNil(ns.MergeAllCurrentTabs(draft))
    end)

    Test.it("a non-table draft returns ERR_GENERAL_MISSING; an empty table draft is accepted and filled", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns = h.ns
        local result, err = ns.MergeAllCurrentTabs(nil)
        assertNil(result)
        assertEqual(err, ns.L.ERR_GENERAL_MISSING)

        local draft = {}
        local res2, err2 = ns.MergeAllCurrentTabs(draft)
        assertNil(err2)
        assertNotNil(res2)
        assertDeepEqual(draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        -- All removable live tabs are appended (none matched in an empty preset).
        assertEqual(#draft.tabs, 3)
        assertEqual(draft.tabs[1].name, "trade")
        assertEqual(draft.tabs[2].name, "NewTab")
        assertEqual(draft.tabs[3].name, "Fresh")
    end)
end)

Test.describe("v1.1 Core: MergeSelectedCurrentTab (read the selected game tab only)", function()
    Test.it("selected General updates only draft.general", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame1)
        local draft = mergeDraft()
        local tabsBefore = copy(draft.tabs)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(err)
        assertDeepEqual(draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        assertDeepEqual(draft.tabs, tabsBefore, "other presets untouched when reading General")
        assertEqual(result.kind, "selected")
        assertEqual(result.targetKey, "general")
        assertEqual(result.generalUpdated, true)
        assertEqual(result.selectedName, "General")
        assertListEqual(result.updated, {})
        assertListEqual(result.added, {})
    end)

    Test.it("selected user tab matching a preset overwrites that preset payload, keeping name and position", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame4) -- " trade "
        local draft = mergeDraft()
        local generalBefore = copy(draft.general)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(err)
        assertDeepEqual(draft.general, generalBefore, "General must not change for a non-General selected tab")
        assertDeepEqual(draft.tabs[1], { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "Trade" } })
        assertDeepEqual(draft.tabs[2], { name = "KeepMe", messages = { "PARTY" }, channels = { "LocalDefense" } })
        assertDeepEqual(draft.tabs[3], { name = "newtab", messages = { "SAY" }, channels = {} })
        assertEqual(#draft.tabs, 3, "no append for a matching name")
        assertEqual(result.kind, "selected")
        assertEqual(result.targetKey, 1)
        assertEqual(result.generalUpdated, false)
        assertListEqual(result.updated, { "Trade" })
        assertListEqual(result.added, {})
        assertEqual(result.selectedName, "Trade")
    end)

    Test.it("selected user tab with a new name is appended", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame7) -- Fresh
        local draft = mergeDraft()
        local generalBefore = copy(draft.general)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(err)
        assertEqual(#draft.tabs, 4)
        assertDeepEqual(draft.tabs[4], { name = "Fresh", messages = { "EMOTE", "PARTY" }, channels = { "LocalDefense" } })
        assertDeepEqual(draft.general, generalBefore)
        assertEqual(result.targetKey, 4)
        assertListEqual(result.added, { "Fresh" })
        assertListEqual(result.updated, {})
        assertEqual(result.selectedName, "Fresh")
        assertEqual(result.generalUpdated, false)
    end)

    Test.it("selected record-named tab is refused and leaves the draft untouched", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame3) -- History
        local draft = mergeDraft()
        local before = copy(draft)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(result)
        assertEqual(err, string.format(ns.L.ERR_SELECTED_RECORD_FMT, "History", "history"))
        assertDeepEqual(draft, before)
    end)

    Test.it("selected reserved/builtin frame is refused (Combat Log; and Voice when reserved=3)", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame2) -- Combat Log
        local draft = mergeDraft()
        local before = copy(draft)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(result)
        assertEqual(err, ns.L.ERR_SELECTED_RESERVED)
        assertDeepEqual(draft, before)

        local h3 = t.NewAddon({
            login = false,
            world = {
                reservedWindows = 3,
                voiceTabActive = true,
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "Voice", shown = true, docked = 3, messages = {}, channels = {} },
                    [4] = { name = "Trade", shown = true, docked = 4, messages = { "SAY" }, channels = {} },
                },
            },
        })
        local ns3, env3 = h3.ns, h3.env
        selectGameFrame(env3, env3.ChatFrame3) -- Voice (reserved 3)
        local r3, e3 = ns3.MergeSelectedCurrentTab(mergeDraft())
        assertNil(r3)
        assertEqual(e3, ns3.L.ERR_SELECTED_RESERVED)
    end)

    Test.it("a temporary window is refused with ERR_SELECTED_TEMP", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        local frame = env.ChatFrame5
        frame.isTemporary = true
        selectGameFrame(env, frame)
        local draft = mergeDraft()
        local before = copy(draft)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(result)
        assertEqual(err, ns.L.ERR_SELECTED_TEMP)
        assertDeepEqual(draft, before)
    end)

    Test.it("a selected but inactive frame is refused with ERR_SELECTED_INACTIVE", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = { [3] = { name = "HiddenTab", shown = false, docked = false, messages = { "SAY" } } },
            },
        })
        local ns, env = h.ns, h.env
        -- Force the selection resolver to point at a hidden frame (dock.selected).
        env.SELECTED_CHAT_FRAME = nil
        env.GENERAL_CHAT_DOCK.selected = env.ChatFrame3
        env.CURRENT_CHAT_FRAME_ID = nil
        assertEqual(ns.GetSelectedChatFrame(), env.ChatFrame3)
        local draft = mergeDraft()
        local before = copy(draft)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(result)
        assertEqual(err, ns.L.ERR_SELECTED_INACTIVE)
        assertDeepEqual(draft, before)
    end)

    Test.it("no selected frame at all -> ERR_NO_SELECTED_TAB", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        env.SELECTED_CHAT_FRAME = nil
        env.GENERAL_CHAT_DOCK.selected = nil
        env.SELECTED_DOCK_FRAME = nil
        env.CURRENT_CHAT_FRAME_ID = nil
        assertNil(ns.GetSelectedChatFrame())
        local draft = mergeDraft()
        local before = copy(draft)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(result)
        assertEqual(err, ns.L.ERR_NO_SELECTED_TAB)
        assertDeepEqual(draft, before)
    end)

    Test.it("appending a new selected tab at the preset limit fails with ERR_READ_TAB_LIMIT_FMT and leaves the draft alone", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame7) -- Fresh (not in draft)
        local tabs = {}
        for i = 1, 8 do tabs[i] = { name = "T" .. i, messages = { "SAY" }, channels = {} } end
        local draft = { revision = 0, updatedAt = 0, general = { messages = { "SAY" }, channels = {} }, tabs = tabs }
        local before = copy(draft)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(result)
        assertEqual(err, string.format(ns.L.ERR_READ_TAB_LIMIT_FMT, 8))
        assertDeepEqual(draft, before)
    end)

    Test.it("refuses while unready (ERR_NOT_READY) and on a nil draft (ERR_GENERAL_MISSING)", function(t)
        local h = t.NewAddon({
            loginEvents = {
                { "ADDON_LOADED", "ChatTabPresets", false },
                { "PLAYER_LOGIN" },
                { "PLAYER_ENTERING_WORLD", true, false },
            },
            advance = 0,
            world = mergeWorld(),
        })
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame4)
        local draft = mergeDraft()
        local before = copy(draft)
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(result)
        assertEqual(err, ns.L.ERR_NOT_READY)
        assertDeepEqual(draft, before)
        local r2, e2 = ns.MergeSelectedCurrentTab(nil)
        assertNil(r2)
        assertEqual(e2, ns.L.ERR_GENERAL_MISSING)
    end)

    Test.it("tolerates draft tables with missing general/tabs fields when merging a selected General", function(t)
        local h = t.NewAddon({ login = false, world = mergeWorld() })
        local ns, env = h.ns, h.env
        selectGameFrame(env, env.ChatFrame1)
        local draft = {}
        local result, err = ns.MergeSelectedCurrentTab(draft)
        assertNil(err)
        assertNotNil(result)
        assertDeepEqual(draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
        assertDeepEqual(draft.tabs, {})
    end)
end)

Test.describe("v1.1 Core: ConfigsHaveSameContent", function()
    local function base()
        return {
            revision = 1,
            updatedAt = 111,
            general = { messages = { "SAY", "GUILD" }, channels = { "General" } },
            tabs = {
                { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "General" } },
                { name = "Raid", messages = { "RAID" }, channels = {} },
            },
        }
    end

    Test.it("ignores revision/updatedAt and compares normalised content", function(t)
        local ns = t.NewAddon({ login = false }).ns
        local a = base()
        local b = copy(a)
        b.revision = 99
        b.updatedAt = 99999
        assertTrue(ns.ConfigsHaveSameContent(a, b), "only revision/updatedAt differ -> same content")

        -- Both sides are normalised before comparing: trims, duplicates, unknown groups.
        local c = copy(a)
        c.general = { messages = { "SAY", "BOGUS_GROUP", "SAY", "GUILD" }, channels = { " General ", "General" } }
        c.tabs[1] = { name = " Trade ", messages = { "SAY", "CHANNEL" }, channels = { "General" } }
        assertTrue(ns.ConfigsHaveSameContent(a, c), "normalisation makes these equal")
    end)

    Test.it("detects real content differences: General, tab order, names, payload, count", function(t)
        local ns = t.NewAddon({ login = false }).ns
        local a = base()

        local d1 = copy(a); d1.general.messages = { "SAY" }
        assertFalse(ns.ConfigsHaveSameContent(a, d1), "General messages differ")
        local d2 = copy(a); d2.general.channels = {}
        assertFalse(ns.ConfigsHaveSameContent(a, d2), "General channels differ")
        local d3 = copy(a); d3.general.messages = { "GUILD", "SAY" }
        assertFalse(ns.ConfigsHaveSameContent(a, d3), "message order is content")

        local s1 = copy(a); s1.tabs[1], s1.tabs[2] = s1.tabs[2], s1.tabs[1]
        assertFalse(ns.ConfigsHaveSameContent(a, s1), "tab order matters")
        local n1 = copy(a); n1.tabs[1].name = "trade"
        assertFalse(ns.ConfigsHaveSameContent(a, n1), "name case is content (names are compared after trim, exact case)")
        local p1 = copy(a); p1.tabs[2].messages = { "PARTY" }
        assertFalse(ns.ConfigsHaveSameContent(a, p1), "tab payload differs")
        local p2 = copy(a); p2.tabs[1].channels = {}
        assertFalse(ns.ConfigsHaveSameContent(a, p2), "tab channels differ")
        local c1 = copy(a); table.remove(c1.tabs, 2)
        assertFalse(ns.ConfigsHaveSameContent(a, c1), "tab count differs")
    end)

    Test.it("returns false when either side is nil or invalid", function(t)
        local ns = t.NewAddon({ login = false }).ns
        local a = base()
        assertFalse(ns.ConfigsHaveSameContent(nil, a))
        assertFalse(ns.ConfigsHaveSameContent(a, nil))
        assertFalse(ns.ConfigsHaveSameContent(nil, nil))
        assertFalse(ns.ConfigsHaveSameContent({}, a), "missing general is invalid")
        local bad = copy(a); bad.tabs[1].name = "History"
        assertFalse(ns.ConfigsHaveSameContent(a, bad), "protected tab name is invalid")
        local empty = { general = { messages = {}, channels = {} }, tabs = {} }
        assertFalse(ns.ConfigsHaveSameContent(empty, empty), "an empty preset is invalid, so never 'the same'")
        local dup = copy(a); dup.tabs[2].name = "trade"
        assertFalse(ns.ConfigsHaveSameContent(a, dup), "duplicate names are invalid")
        local tooMany = copy(a)
        for i = 1, 9 do tooMany.tabs[i] = { name = "X" .. i, messages = { "SAY" }, channels = {} } end
        assertFalse(ns.ConfigsHaveSameContent(a, tooMany), "over-limit preset (9 tabs, max 8) is invalid")
    end)
end)

Test.describe("v1.1 Core: SaveConfigIfChanged", function()
    local function valid(overrides)
        return F.config(overrides)
    end

    Test.it("first save assigns revision 1 and returns changed=true", function(t)
        local h = t.NewAddon({ login = false })
        local ns = h.ns
        local draft = valid({ revision = 77, updatedAt = 55 })
        local draftBefore = copy(draft)
        local saved, warnings, changed = ns.SaveConfigIfChanged(draft)
        assertNotNil(saved)
        assertTrue(changed == true)
        assertTrue(type(warnings) == "table")
        assertEqual(saved.revision, 1, "first save is revision 1 regardless of draft.revision")
        assertEqual(ns.db.config.revision, 1)
        assertEqual(ns.db.onboardingDismissed, true)
        assertEqual(type(saved.updatedAt), "number")
        assertDeepEqual(draft, draftBefore, "draft not mutated")
        -- returned config is a deep copy
        saved.general.messages[1] = "MUTATED"
        assertEqual(ns.db.config.general.messages[1], "SAY")
    end)

    Test.it("same content (ignoring revision/updatedAt/normalisation noise) does NOT bump the revision", function(t)
        local h = t.NewAddon({ login = false })
        local ns = h.ns
        local first = ns.SaveConfigIfChanged(valid())
        assertEqual(first.revision, 1)
        local dbBefore = copy(ns.db.config)
        local cfgRef = ns.db.config

        local draft = copy(ns.db.config)
        draft.revision = 100
        draft.updatedAt = 999
        draft.general.messages = { "SAY", "SAY", "GUILD", "BOGUS_GROUP", "LOOT" } -- normalises to the same order as the saved config
        draft.general.channels = { " General ", "General" }
        draft.tabs[1].name = "  Trade  "
        local saved, warnings, changed = ns.SaveConfigIfChanged(draft)
        assertNotNil(saved)
        assertTrue(changed == false, "normalised content is identical -> changed=false")
        assertEqual(saved.revision, 1, "revision must not bump")
        assertEqual(saved.updatedAt, dbBefore.updatedAt)
        assertEqual(ns.db.config.revision, 1)
        assertEqual(ns.db.config, cfgRef, "DB table untouched on unchanged save")
        assertDeepEqual(ns.db.config, dbBefore)
        assertTrue(type(warnings) == "table")
        -- returned saved config is a deep copy even when unchanged
        saved.general.messages[1] = "MUTATED"
        assertEqual(ns.db.config.general.messages[1], "SAY")
    end)

    Test.it("changed content bumps the revision and stores the normalized new config", function(t)
        local h = t.NewAddon({ login = false, db = F.db(F.config({ revision = 4 })), advance = 0 })
        local ns = h.ns
        local saved0, _, changed0 = ns.SaveConfigIfChanged(F.config({ revision = 4 }))
        assertTrue(changed0 == false, "seeded config matches -> no bump")
        assertEqual(saved0.revision, 4)

        local modified = F.config({
            revision = 1,
            updatedAt = 0,
            general = { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General", "Trade" } },
            tabs = { { name = "Only", messages = { "SAY" }, channels = {} } },
        })
        local saved, warnings, changed = ns.SaveConfigIfChanged(modified)
        assertNotNil(saved)
        assertTrue(changed == true)
        assertEqual(saved.revision, 5, "changed content bumps previous revision 4 -> 5")
        assertEqual(ns.db.config.revision, 5)
        assertDeepEqual(ns.db.config.general, { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General", "Trade" } })
        assertEqual(#ns.db.config.tabs, 1)
        assertEqual(ns.db.config.tabs[1].name, "Only")
        assertTrue(type(warnings) == "table")
        -- A second call with the same modified content does not bump again.
        local saved2, _, changed2 = ns.SaveConfigIfChanged(modified)
        assertTrue(changed2 == false)
        assertEqual(saved2.revision, 5)
    end)

    Test.it("invalid drafts return nil + errors and never touch the DB or revision", function(t)
        local h = t.NewAddon({ login = false, db = F.db(F.config({ revision = 2 })), advance = 0 })
        local ns = h.ns
        ns.EnsureDB() -- login=false skips ADDON_LOADED, so initialise from the seeded SavedVariables like the client would
        local before = copy(ns.db.config)
        local cases = {
            { general = { messages = {}, channels = {} }, tabs = {} }, -- empty preset
            F.config({ tabs = { { name = "Trade", messages = {}, channels = {} }, { name = "trade", messages = {}, channels = {} } } }),
            F.config({ tabs = { { name = "History", messages = {}, channels = {} } } }),
            F.config({ tabs = { { name = "", messages = {}, channels = {} } } }),
        }
        for _, draft in ipairs(cases) do
            local saved, errors, changed = ns.SaveConfigIfChanged(draft)
            assertNil(saved)
            assertTrue(type(errors) == "table" and #errors >= 1)
            assertNil(changed, "error path returns only nil, errors")
        end
        local savedNil, errorsNil = ns.SaveConfigIfChanged(nil)
        assertNil(savedNil)
        assertEqual(errorsNil[1], ns.L.ERR_GENERAL_MISSING)
        assertDeepEqual(ns.db.config, before, "DB config untouched by all failed saves")
        assertEqual(ns.db.config.revision, 2)
    end)

    Test.it("a first save of an invalid draft does not create a config", function(t)
        local h = t.NewAddon({ login = false })
        local ns = h.ns
        local saved, errors = ns.SaveConfigIfChanged({ general = { messages = {}, channels = {} }, tabs = {} })
        assertNil(saved)
        assertEqual(errors[1], ns.L.ERR_EMPTY_PRESET)
        assertNil(ns.db.config)
        assertEqual(ns.db.onboardingDismissed, false)
    end)
end)
