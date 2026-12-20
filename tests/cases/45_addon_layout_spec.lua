-- 45_addon_layout_spec.lua
-- Real 12.1.7 chat-cache shaped layouts: dock order != window id, reserved
-- window 2 renamed "记录", inactive Voice window, channel base names vs
-- display names with a realm suffix, duplicate live tab names.

local F = require("support.fixtures")

-- Mirrors the real 12.1.7.71586 cache described by the lead:
--   window 1 "综合" (General), window 2 (reserved Combat Log) renamed "记录",
--   window 3 "语音" reserved but inactive, windows 4/5/6 have shown=0 but are
--   docked with persisted positions 4/3/5 (so dock order is 5,4,6).
local function realLayoutWorld()
    return {
        reservedWindows = 3,
        voiceTabActive = false,
        channels = { "General", "Trade", "LocalDefense", "LookingForGroup" },
        generalMessages = { "SAY", "YELL", "EMOTE", "WHISPER", "PARTY", "RAID", "GUILD", "OFFICER", "SYSTEM", "CHANNEL", "LOOT", "MONEY" },
        generalChannels = { "General", "Trade" },
        windows = {
            [2] = { name = "记录" },
            [3] = { name = "语音", shown = false, docked = false, messages = {}, channels = {} },
            [4] = { name = "战利品", shown = false, docked = 4, messages = { "LOOT", "MONEY" }, channels = {} },
            [5] = { name = "剧情", shown = false, docked = 3, messages = { "SAY", "EMOTE" }, channels = {} },
            [6] = { name = "团队", shown = false, docked = 5, messages = { "RAID", "RAID_LEADER", "RAID_WARNING" }, channels = {} },
        },
    }
end

Test.describe("Addon: real 12.1.7 cache layout (dock order != window id)", function()
    Test.it("mock reproduces the lead's cache: dock order is 1,2,剧情(5),战利品(4),团队(6)", function(t)
        local h = t.NewAddon({ world = realLayoutWorld(), login = false })
        local s = h:Snapshot()
        assertListEqual(s.dock, { 1, 2, 5, 4, 6 }, "5=剧情 is docked at position 3, 4=战利品 at 4, 6=团队 at 5")
        assertListEqual(s.active, { 1, 2, 4, 5, 6 }, "shown=0 but docked windows count as active (FCF_IsChatWindowIndexActive)")
        assertEqual(s.nextOpenIndex, 7, "reserved 1..3 are skipped; 4,5,6 are active")
        assertEqual(s.frames[2].name, "记录")
        assertEqual(s.frames[3].name, "语音")
        assertFalse(s.frames[3].shown)
        assertFalse(s.frames[3].docked)
        assertTrue(s.frames[4].docked and not s.frames[4].shown)
        assertTrue(s.frames[5].docked and not s.frames[5].shown)
        assertTrue(s.frames[6].docked and not s.frames[6].shown)
        assertEqual(s.frames[5].dockPosition, 3)
        assertEqual(s.frames[4].dockPosition, 4)
        assertEqual(s.frames[6].dockPosition, 5)
        assertEqual(h.ns.GetReservedChatWindows(), 3)
    end)

    Test.it("GetCurrentUserTabs returns deletable tabs in visible dock order, not window id order", function(t)
        local h = t.NewAddon({ world = realLayoutWorld(), login = false })
        local result = h.ns.GetCurrentUserTabs()
        assertDeepEqual(result.kept, {}, "no user-created record tab; window 2 is reserved and must not be classified")
        assertDeepEqual(result.deletable, {
            { id = 5, name = "剧情" },
            { id = 4, name = "战利品" },
            { id = 6, name = "团队" },
        }, "dock order 5,4,6 beats id order 4,5,6")
        assertNil(h.ns.GetDockOrderMap()[3], "inactive Voice window is not in the dock")
        local order = h.ns.GetDockOrderMap()
        assertEqual(order[5], 3)
        assertEqual(order[4], 4)
        assertEqual(order[6], 5)
    end)

    Test.it("ExtractCurrentLayout orders config.tabs as 剧情、战利品、团队 and skips reserved tabs", function(t)
        local h = t.NewAddon({ world = realLayoutWorld(), login = false })
        local draft, meta, err = h.ns.ExtractCurrentLayout()
        assertNil(err)
        assertNotNil(draft)
        assertListEqual({ draft.tabs[1].name, draft.tabs[2].name, draft.tabs[3].name }, { "剧情", "战利品", "团队" })
        assertDeepEqual(draft.tabs[1].messages, { "SAY", "EMOTE" })
        assertDeepEqual(draft.tabs[2].messages, { "LOOT", "MONEY" })
        assertDeepEqual(draft.tabs[3].messages, { "RAID", "RAID_LEADER", "RAID_WARNING" })
        assertDeepEqual(draft.general, {
            messages = { "SAY", "YELL", "EMOTE", "WHISPER", "PARTY", "RAID", "GUILD", "OFFICER", "SYSTEM", "CHANNEL", "LOOT", "MONEY" },
            channels = { "General", "Trade" },
        })
        assertDeepEqual(meta.skipped, {}, "window 2 (记录) and window 3 (语音) are reserved, not skipped user tabs")
        assertEqual(meta.protectedCount, 0)
        local ok, errors = h.ns.ValidateDraft(draft)
        assertTrue(ok, table.concat(errors or {}, "; "))
    end)

    Test.it("apply keeps window 2 (记录) and window 3 (语音) untouched, closes 5/4/6 and creates in dock order", function(t)
        local h = t.NewAddon({ world = realLayoutWorld(), login = false })
        local ns = h.ns
        local draft = ns.ExtractCurrentLayout()
        local saved = ns.SaveConfig(draft)
        assertNotNil(saved)
        local before = h:Snapshot()
        local result = ns.ApplyConfig(saved)
        assertTrue(result.ok, tostring(result.error))
        local after = h:Snapshot()

        assertListEqual(result.deleted, { "剧情", "战利品", "团队" }, "deletion follows dock order")
        assertListEqual(result.created, { "剧情", "战利品", "团队" }, "creation follows config order")
        assertDeepEqual(result.kept, {})
        assertDeepEqual(result.unavailable, {})
        assertEqual(result.general.messages, #saved.general.messages)
        assertEqual(result.general.channels, #saved.general.channels)

        assertListEqual(after.dock, { 1, 2, 4, 5, 6 }, "General, Combat Log(记录), then the 3 new tabs")
        assertListEqual({ after.frames[1].name, after.frames[2].name, after.frames[4].name, after.frames[5].name, after.frames[6].name }, {
            "General", "记录", "剧情", "战利品", "团队",
        })
        assertListEqual(after.active, { 1, 2, 4, 5, 6 })
        assertListEqual(after.frames[1].messages, saved.general.messages)
        assertListEqual(after.frames[1].channels, saved.general.channels)
        assertListEqual(after.frames[4].messages, { "SAY", "EMOTE" })
        assertListEqual(after.frames[5].messages, { "LOOT", "MONEY" })
        assertListEqual(after.frames[6].messages, { "RAID", "RAID_LEADER", "RAID_WARNING" })
        assertEqual(after.frames[4].tab, "剧情")
        assertEqual(after.frames[5].tab, "战利品")
        assertEqual(after.frames[6].tab, "团队")

        -- Reserved windows are completely untouched, including the "记录" name.
        assertDeepEqual(after.frames[2], before.frames[2], "window 2 (记录) frame must be untouched")
        assertDeepEqual(after.windows[2], before.windows[2], "window 2 (记录) window info must be untouched")
        assertDeepEqual(after.frames[3], before.frames[3], "inactive Voice window 3 must be untouched")
        assertDeepEqual(after.windows[3], before.windows[3], "inactive Voice window 3 info must be untouched")
        assertEqual(after.frames[2].name, "记录")

        -- The original General tab is selected again, including legacy globals.
        assertEqual(after.selectedDock, 1)
        assertEqual(after.selectedDockGlobal, 1)
        assertEqual(after.selectedChat, 1)
        assertEqual(after.currentChatFrameId, 1)
    end)

    Test.it("kept record tabs stay in place while new tabs append in config order", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General", "Trade" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "History", shown = true, docked = 3, messages = { "SAY", "LOOT" }, channels = { "General" } },
                    [4] = { name = "Trade", shown = true, docked = 5, messages = { "SAY" } },
                    [5] = { name = "Raid", shown = true, docked = 4, messages = { "RAID" } },
                    [6] = { name = "Loot Log", shown = true, docked = 6, messages = { "LOOT" } },
                },
            },
        })
        local ns = h.ns
        local before = h:Snapshot()
        assertListEqual(before.dock, { 1, 2, 3, 5, 4, 6 })
        local current = ns.GetCurrentUserTabs()
        assertDeepEqual(current.kept, {
            { id = 3, name = "History", keyword = "history" },
            { id = 6, name = "Loot Log", keyword = "log" },
        })
        assertDeepEqual(current.deletable, {
            { id = 5, name = "Raid" },
            { id = 4, name = "Trade" },
        })

        local config = F.config({
            general = { messages = { "SAY", "GUILD" }, channels = { "General" } },
            tabs = {
                { name = "First", messages = { "SAY" }, channels = {} },
                { name = "Second", messages = { "GUILD" }, channels = {} },
            },
        })
        local result = ns.ApplyConfig(config)
        assertTrue(result.ok, tostring(result.error))
        assertListEqual(result.deleted, { "Raid", "Trade" })
        assertListEqual(result.kept, { "History", "Loot Log" })
        assertListEqual(result.created, { "First", "Second" })
        local after = h:Snapshot()
        -- 5,4 closed; new tabs reuse ids 4,5 and are appended behind the still-docked kept tabs.
        assertListEqual(after.dock, { 1, 2, 3, 6, 4, 5 })
        assertEqual(after.frames[4].name, "First")
        assertEqual(after.frames[5].name, "Second")
        -- Kept tabs are not closed or modified. (Their dockPosition naturally
        -- shifts forward when earlier tabs are removed and new ones append.)
        for _, id in ipairs({ 3, 6 }) do
            for _, field in ipairs({ "name", "tab", "shown", "docked", "messages", "channels", "zoneChannels", "font", "locked", "isInitialized" }) do
                assertDeepEqual(after.frames[id][field], before.frames[id][field],
                    string.format("kept frame %d field %s must be unchanged", id, field))
            end
            for _, field in ipairs({ "name", "shown", "locked", "docked", "messages", "channels", "font" }) do
                assertDeepEqual(after.windows[id][field], before.windows[id][field],
                    string.format("kept window %d field %s must be unchanged", id, field))
            end
        end
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD" })
    end)
end)

Test.describe("Addon: GetWindowChannels prefers the frame's base channel names", function()
    local function channelWorld()
        return {
            channels = { { name = "General", shortcut = "1. General" }, { name = "Trade", shortcut = "2. Trade" } },
            generalMessages = { "SAY" },
            generalChannels = { "General", "Trade" },
            windows = {
                [3] = { name = "TradeTab", shown = true, docked = 3, messages = { "SAY" }, channels = { "Trade" } },
            },
        }
    end

    Test.it("extraction uses frame.channelList base names even when the C getter returns city-suffixed display names", function(t)
        local h = t.NewAddon({ world = channelWorld(), login = false })
        local env = h.env
        local original = env.GetChatWindowChannels
        local function displayNameGetter(id)
            if id == 1 then return "General - TestRealm", 1, "Trade - TestRealm", 2 end
            if id == 3 then return "Trade - TestRealm", 2 end
            return original(id)
        end
        env.GetChatWindowChannels = displayNameGetter
        local draft = h.ns.ExtractCurrentLayout()
        assertNotNil(draft)
        assertDeepEqual(draft.general.channels, { "General", "Trade" }, "base names from frame.channelList, no realm suffix")
        assertDeepEqual(draft.tabs[1].channels, { "Trade" })
        -- The frame lists are exactly what the mock keeps in sync with the C config.
        assertListEqual(env.ChatFrame1.channelList, { "General", "Trade" })
        assertListEqual(env.ChatFrame3.channelList, { "Trade" })
    end)

    Test.it("GetWindowChannels falls back to GetChatWindowChannels when frame.channelList is empty", function(t)
        local h = t.NewAddon({ world = channelWorld(), login = false })
        local env = h.env
        local original = env.GetChatWindowChannels
        env.GetChatWindowChannels = function(id)
            if id == 3 then return "Trade - TestRealm", 2 end
            return original(id)
        end
        env.ChatFrame3.channelList = {}
        assertDeepEqual(h.ns.GetWindowChannels(3), { "Trade - TestRealm" })
        local draft = h.ns.ExtractCurrentLayout()
        assertNotNil(draft)
        assertDeepEqual(draft.tabs[1].channels, { "Trade - TestRealm" })
        assertDeepEqual(draft.general.channels, { "General", "Trade" }, "window 1 still has its Lua list")
    end)

    Test.it("base channel names extracted this way can be applied back via AddChannel", function(t)
        local h = t.NewAddon({ world = channelWorld(), login = false })
        local env = h.env
        local original = env.GetChatWindowChannels
        env.GetChatWindowChannels = function(id)
            if id == 1 then return "General - TestRealm", 1, "Trade - TestRealm", 2 end
            return original(id)
        end
        local draft = h.ns.ExtractCurrentLayout()
        local saved = h.ns.SaveConfig(draft)
        assertNotNil(saved)
        local result = h.ns.ApplyConfig(saved)
        assertTrue(result.ok, tostring(result.error))
        assertDeepEqual(result.unavailable, {}, "base names are joined channels, so all succeed")
        local after = h:Snapshot()
        assertListEqual(after.frames[1].channels, { "General", "Trade" })
        assertListEqual(after.frames[3].channels, { "Trade" })
    end)
end)

Test.describe("Addon: duplicate live tab names during extraction", function()
    Test.it("keeps every tab and adds a numeric suffix to later duplicates so the draft validates", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY" } },
                    [4] = { name = "trade", shown = true, docked = 4, messages = { "GUILD" } },
                    [5] = { name = "Trade", shown = true, docked = 5, messages = { "LOOT" } },
                },
            },
        })
        local ns = h.ns
        local draft, meta, err = ns.ExtractCurrentLayout()
        assertNil(err)
        assertNotNil(draft)
        assertEqual(#draft.tabs, 3, "no tab may be dropped")
        assertListEqual({ draft.tabs[1].name, draft.tabs[2].name, draft.tabs[3].name }, { "Trade", "trade 2", "Trade 3" })
        assertDeepEqual(draft.tabs[1].messages, { "SAY" })
        assertDeepEqual(draft.tabs[2].messages, { "GUILD" })
        assertDeepEqual(draft.tabs[3].messages, { "LOOT" })
        local ok, errors = ns.ValidateDraft(draft)
        assertTrue(ok, "disambiguated draft must validate: " .. table.concat(errors or {}, "; "))
        local saved = ns.SaveConfig(draft)
        assertNotNil(saved)
        assertListEqual({ saved.tabs[1].name, saved.tabs[2].name, saved.tabs[3].name }, { "Trade", "trade 2", "Trade 3" })
    end)

    Test.it("MakeUniqueTabName respects the 32-byte cap when adding the numeric suffix", function(t)
        local h = t.NewAddon({ login = false })
        local ns = h.ns
        local base = string.rep("A", 32)
        local used = { [ns.Lower(base)] = true }
        local name = ns.MakeUniqueTabName(base, used)
        assertTrue(#name <= 32, "must stay within 32 bytes, got " .. #name)
        assertTrue(name ~= base)
        assertMatches(name, " 2$")
        -- UTF-8: base is 10 x "汉" = 30 bytes; suffix " 2" fits (32).
        local cjk = string.rep("汉", 10)
        local used2 = { [ns.Lower(cjk)] = true }
        local name2 = ns.MakeUniqueTabName(cjk, used2)
        assertTrue(#name2 <= 32)
        assertEqual(#name2, 32)
    end)
end)
