-- 60_addon_apply_spec.lua
-- Scenarios C (apply), D (unavailable channels), E (capacity), I (rollback),
-- builtin/Voice slot protection, CloseChatWindow/minimized ghost tabs, and the
-- selection globals restored after a successful apply.

local F = require("support.fixtures")

local FRAME_FIELDS = { "name", "tab", "shown", "docked", "messages", "channels", "zoneChannels", "font", "locked", "isInitialized" }

local function assertFrameFieldsEqual(actual, expected, fields, label)
    for _, field in ipairs(fields or FRAME_FIELDS) do
        assertDeepEqual(actual[field], expected[field], string.format("%s: field %s differs", label or "frame", field))
    end
end

Test.describe("Scenario C: applying a preset to General + user tabs", function()
    Test.it("apply with no user tabs changes only General (stale groups/channels removed, exact config written)", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General", "Trade" },
                generalMessages = { "SAY", "YELL", "GUILD", "LOOT" },
                generalChannels = { "General", "Trade" },
            },
        })
        local ns = h.ns
        local before = h:Snapshot()
        local config = F.config({
            revision = 5,
            general = { messages = { "EMOTE", "PARTY" }, channels = { "General" } },
            tabs = {},
        })
        local res = ns.ApplyConfig(config)
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.stage, "done")
        assertEqual(res.revision, 5)
        assertDeepEqual(res.general, { messages = 2, channels = 1 })
        assertDeepEqual(res.deleted, {})
        assertDeepEqual(res.kept, {})
        assertDeepEqual(res.created, {})
        assertDeepEqual(res.unavailable, {})

        local after = h:Snapshot()
        assertListEqual(after.frames[1].messages, { "EMOTE", "PARTY" }, "old groups (SAY/YELL/GUILD/LOOT) removed")
        assertListEqual(after.windows[1].messages, { "EMOTE", "PARTY" })
        assertListEqual(after.frames[1].channels, { "General" }, "unconfigured channel Trade removed from General")
        assertListEqual(after.windows[1].channels, { "General" })
        assertListEqual(after.frames[1].zoneChannels, { 1 })
        assertEqual(after.frames[1].name, "General", "General keeps its name/position")
        assertDeepEqual(after.frames[2], before.frames[2], "reserved Combat Log untouched")
        assertDeepEqual(after.windows[2], before.windows[2])
        assertListEqual(after.active, { 1, 2 })
        assertListEqual(after.dock, { 1, 2 })
        assertEqual(after.selectedDock, 1)
        assertEqual(after.selectedDockGlobal, 1)
        assertEqual(after.selectedChat, 1)
        assertEqual(after.currentChatFrameId, 1)
    end)

    Test.it("deletes only removable old tabs, keeps protected tabs untouched, creates new tabs in config order", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General", "Trade", "LocalDefense" },
                generalMessages = { "SAY", "YELL" },
                generalChannels = { "General", "Trade" },
                windows = {
                    [3] = { name = "History", shown = true, docked = 3, messages = { "SAY", "LOOT" }, channels = { "General" } },
                    [4] = { name = "OldTrade", shown = true, docked = 4, messages = { "SAY", "GUILD" }, channels = { "Trade" } },
                    [5] = { name = "OldRaid", shown = true, docked = 5, messages = { "RAID" }, channels = {} },
                },
            },
        })
        local ns = h.ns
        local before = h:Snapshot()
        local config = F.config({
            revision = 3,
            general = { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General" } },
            tabs = {
                { name = "NewA", messages = { "RAID", "PARTY" }, channels = { "LocalDefense" } },
                { name = "NewB", messages = { "CHANNEL" }, channels = {} },
            },
        })
        local res = ns.ApplyConfig(config)
        assertTrue(res.ok, tostring(res.error))
        assertDeepEqual(res.deleted, { "OldTrade", "OldRaid" })
        assertDeepEqual(res.kept, { "History" })
        assertDeepEqual(res.created, { "NewA", "NewB" })
        assertDeepEqual(res.unavailable, {})

        local after = h:Snapshot()
        -- General = config exactly; no chats merged from deleted tabs.
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD", "LOOT" })
        assertListEqual(after.frames[1].channels, { "General" })
        -- Protected tab content untouched (still at dock position 3).
        assertFrameFieldsEqual(after.frames[3], before.frames[3], nil, "kept History")
        assertEqual(after.frames[3].name, "History")
        assertEqual(after.frames[3].dockPosition, 3)
        assertListEqual(after.frames[3].messages, { "SAY", "LOOT" })
        assertListEqual(after.frames[3].channels, { "General" })
        -- New tabs in config order, reusing freed slots 4 and 5.
        assertEqual(after.frames[4].name, "NewA")
        assertEqual(after.frames[4].tab, "NewA")
        assertListEqual(after.frames[4].messages, { "RAID", "PARTY" })
        assertListEqual(after.frames[4].channels, { "LocalDefense" })
        assertListEqual(after.frames[4].zoneChannels, { 3 })
        assertEqual(after.frames[5].name, "NewB")
        assertListEqual(after.frames[5].messages, { "CHANNEL" })
        assertListEqual(after.frames[5].channels, {})
        assertListEqual(after.dock, { 1, 2, 3, 4, 5 })
        assertListEqual(after.active, { 1, 2, 3, 4, 5 })
        -- Persisted window info agrees with the Lua side.
        assertDeepEqual(after.windows[4].messages, { "RAID", "PARTY" })
        assertListEqual(after.windows[4].channels, { "LocalDefense" })
        assertDeepEqual(after.windows[5].messages, { "CHANNEL" })
        assertDeepEqual(after.windows[3], before.windows[3], "kept History window info untouched")
    end)

    Test.it("an empty General is allowed when the preset has at least one tab", function(t)
        local h = t.NewAddon({
            login = false,
            world = { channels = { "General" }, generalMessages = { "SAY", "GUILD" }, generalChannels = { "General" } },
        })
        local ns = h.ns
        local config = {
            revision = 2,
            general = { messages = {}, channels = {} },
            tabs = { { name = "OnlyTab", messages = { "SAY" }, channels = {} } },
        }
        local ok, errors = ns.ValidateDraft(config)
        assertTrue(ok, table.concat(errors or {}, "; "))
        local res = ns.ApplyConfig(config)
        assertTrue(res.ok, tostring(res.error))
        assertDeepEqual(res.general, { messages = 0, channels = 0 })
        assertDeepEqual(res.created, { "OnlyTab" })
        local s = h:Snapshot()
        assertListEqual(s.frames[1].messages, {})
        assertListEqual(s.frames[1].channels, {})
        assertListEqual(s.windows[1].messages, {})
        assertListEqual(s.windows[1].channels, {})
        assertEqual(s.frames[3].name, "OnlyTab")
        assertListEqual(s.frames[3].messages, { "SAY" })
        assertListEqual(s.dock, { 1, 2, 3 })
    end)

    Test.it("new tabs are reset to the client default font size even when reusing large-font slots", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "BigTrade", shown = true, docked = 3, size = 24, messages = { "SAY" } },
                    [4] = { name = "BigRaid", shown = true, docked = 4, size = 26, messages = { "RAID" } },
                },
            },
        })
        local ns, env = h.ns, h.env
        assertEqual(h:Snapshot().frames[3].font, 24)
        assertEqual(h:Snapshot().frames[4].font, 26)
        local config = F.config({
            revision = 6,
            general = { messages = { "SAY" }, channels = { "General" } },
            tabs = {
                { name = "SmallA", messages = { "SAY" }, channels = {} },
                { name = "SmallB", messages = { "GUILD" }, channels = {} },
            },
        })
        local res = ns.ApplyConfig(config)
        assertTrue(res.ok, tostring(res.error))
        local after = h:Snapshot()
        assertEqual(after.frames[3].name, "SmallA")
        assertEqual(after.frames[4].name, "SmallB")
        assertEqual(after.frames[3].font, 18, "reused slot 3 must not inherit the deleted window's 24pt font")
        assertEqual(after.frames[4].font, 18, "reused slot 4 must not inherit the deleted window's 26pt font")
        assertEqual(after.windows[3].font, 18)
        assertEqual(after.windows[4].font, 18)
        assertEqual(select(2, env.GetChatWindowInfo(3)), 18)
        assertEqual(select(2, env.FCF_GetChatWindowInfo(4)), 18)
        local _, f3size = env.ChatFrame3:GetFont()
        local _, f4size = env.ChatFrame4:GetFont()
        assertEqual(f3size, 18)
        assertEqual(f4size, 18)
        -- Third tab (fresh slot) is also the default.
        assertTrue(type(after.frames[4].font) == "number")
    end)

    Test.it("apply restores the General selection and the legacy selection globals even if a user tab was selected", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = { [3] = { name = "OldTab", shown = true, docked = 3, messages = { "SAY" } } },
            },
        })
        local ns, env = h.ns, h.env
        -- Simulate the user having a user tab selected before applying.
        env.SELECTED_CHAT_FRAME = env.ChatFrame3
        env.SELECTED_DOCK_FRAME = env.ChatFrame3
        env.CURRENT_CHAT_FRAME_ID = 3
        env.GENERAL_CHAT_DOCK.selected = env.ChatFrame3
        local before = h:Snapshot()
        assertEqual(before.selectedDock, 3)
        assertEqual(before.selectedChat, 3)
        assertEqual(before.currentChatFrameId, 3)

        local res = ns.ApplyConfig(F.config({
            revision = 2,
            general = { messages = { "SAY", "GUILD" }, channels = { "General" } },
            tabs = { { name = "Fresh", messages = { "SAY" }, channels = {} } },
        }))
        assertTrue(res.ok, tostring(res.error))
        local after = h:Snapshot()
        assertEqual(after.selectedDock, 1, "General is the selected dock tab")
        assertEqual(after.selectedDockGlobal, 1, "SELECTED_DOCK_FRAME = General")
        assertEqual(after.selectedChat, 1, "SELECTED_CHAT_FRAME = General")
        assertEqual(after.currentChatFrameId, 1, "CURRENT_CHAT_FRAME_ID = General's ID")
        assertEqual(env.GENERAL_CHAT_DOCK.selected, env.ChatFrame1)
        assertEqual(env.SELECTED_CHAT_FRAME, env.ChatFrame1)
        assertEqual(env.SELECTED_DOCK_FRAME, env.ChatFrame1)
        assertEqual(env.CURRENT_CHAT_FRAME_ID, 1)
    end)
end)

Test.describe("Scenario D: channels that are not joined / disabled are skipped and reported", function()
    local function dWorld()
        return {
            channels = {
                { name = "General" },
                { name = "LookingForGroup", disabled = true },
                { name = "LocalDefense" },
            },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "Old", shown = true, docked = 3, messages = { "SAY" } },
            },
        }
    end
    local function dConfig(revision)
        return F.config({
            revision = revision or 4,
            general = {
                messages = { "SAY" },
                channels = { "General", "Trade", "LookingForGroup", "LocalDefense", "GhostChannel" },
            },
            tabs = {
                { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "General", "Trade" } },
                { name = "Raid", messages = { "RAID" }, channels = { "GhostChannel" } },
            },
        })
    end

    Test.it("apply succeeds, enables the available channels, and lists every unavailable one in result + dialog", function(t)
        local h = t.NewAddon({ world = dWorld(), db = F.db(dConfig(4)), advance = 0 })
        local ns, L = h.ns, h.ns.L
        local config = dConfig(4)
        local res = ns.RequestApply(config)
        assertNotNil(res)
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.stage, "done")
        assertEqual(res.revision, 4)
        assertDeepEqual(res.general, { messages = 1, channels = 2 }, "only General + LocalDefense could be enabled")
        assertDeepEqual(res.deleted, { "Old" })
        assertDeepEqual(res.kept, {})
        assertDeepEqual(res.created, { "Trade", "Raid" })
        assertDeepEqual(res.unavailable, {
            { tab = L.GENERAL_SHORT_LABEL, channel = "Trade" },
            { tab = L.GENERAL_SHORT_LABEL, channel = "LookingForGroup" },
            { tab = L.GENERAL_SHORT_LABEL, channel = "GhostChannel" },
            { tab = "Trade", channel = "Trade" },
            { tab = "Raid", channel = "GhostChannel" },
        })

        local after = h:Snapshot()
        assertListEqual(after.frames[1].channels, { "General", "LocalDefense" })
        assertListEqual(after.windows[1].channels, { "General", "LocalDefense" })
        assertListEqual(after.frames[1].zoneChannels, { 1, 3 })
        assertListEqual(after.frames[1].messages, { "SAY" })
        assertListEqual(after.frames[3].channels, { "General" }, "Trade tab: General enabled, unjoined Trade skipped")
        assertListEqual(after.frames[3].messages, { "SAY", "CHANNEL" })
        assertListEqual(after.frames[4].channels, {}, "Raid tab: only had GhostChannel, so no channel enabled")
        assertListEqual(after.frames[4].messages, { "RAID" })
        assertListEqual(after.dock, { 1, 2, 3, 4 })
        assertListEqual(after.active, { 1, 2, 3, 4 })

        -- SetFrameSpec pre-checks GetChannelName for every requested channel:
        -- unjoined names never reach AddChannel, so the only C-side rejection
        -- that happens is the joined-but-disabled LookingForGroup.
        local failures = h.world.state.channelFailures
        assertEqual(#failures, 1, "only the enabled-check path (GetChannelName > 0) reaches AddChannel")
        assertEqual(failures[1].reason, "disabled")
        assertEqual(failures[1].channel, "LookingForGroup")

        -- Reporting: warning-titled result dialog with the unavailable list, chat line, DB warning flag.
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.APPLY_OK_WARN_TITLE)
        assertEqual(h:LastMessage().title, L.APPLY_OK_WARN_TITLE)
        assertMatches(d.body, L.RESULT_UNAVAIL_HEADER)
        assertMatches(d.body, "Trade")
        assertMatches(d.body, "LookingForGroup")
        assertMatches(d.body, "GhostChannel")
        assertMatches(d.body, "General")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_APPLIED)
        local state = ns.GetCharacterState(false)
        assertEqual(state.prompted, true)
        assertEqual(state.appliedRevision, 4)
        assertEqual(state.lastApplyHadWarnings, true)
    end)

    Test.it("joining the channels later makes them enable; a clean apply clears lastApplyHadWarnings", function(t)
        local h = t.NewAddon({ world = dWorld(), db = F.db(dConfig(4)), advance = 0 })
        local ns = h.ns
        local res = ns.RequestApply(dConfig(4))
        assertTrue(res.ok, tostring(res.error))
        assertEqual(#res.unavailable, 5)

        -- Now Trade is joined and LookingForGroup is no longer disabled.
        h.world:SetJoinedChannels({
            { name = "General" }, { name = "Trade" },
            { name = "LookingForGroup" }, { name = "LocalDefense" },
        })
        local res2 = ns.RequestApply(dConfig(4))
        assertTrue(res2.ok, tostring(res2.error))
        assertDeepEqual(res2.unavailable, {
            { tab = ns.L.GENERAL_SHORT_LABEL, channel = "GhostChannel" },
            { tab = "Raid", channel = "GhostChannel" },
        }, "only the never-joined GhostChannel is left unavailable")
        assertDeepEqual(res2.general, { messages = 1, channels = 4 })
        assertDeepEqual(res2.general, { messages = 1, channels = 4 })
        local s = h:Snapshot()
        assertListEqual(s.frames[1].channels, { "General", "Trade", "LookingForGroup", "LocalDefense" })
        assertListEqual(s.frames[3].channels, { "General", "Trade" })
        assertEqual(h:GetDB().characters[h.world.state.player.guid].lastApplyHadWarnings, true)

        -- A clean config (no GhostChannel) reports no warnings and clears the flag.
        local clean = F.config({
            revision = 5,
            general = {
                messages = { "SAY" },
                channels = { "General", "Trade", "LookingForGroup", "LocalDefense" },
            },
            tabs = {
                { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "General", "Trade" } },
                { name = "Raid", messages = { "RAID" }, channels = {} },
            },
        })
        local res3 = ns.RequestApply(clean)
        assertTrue(res3.ok, tostring(res3.error))
        assertDeepEqual(res3.unavailable, {})
        assertEqual(h:Dialog().title, h.ns.L.APPLY_OK_TITLE)
        local state = ns.GetCharacterState(false)
        assertEqual(state.appliedRevision, 5)
        assertNil(state.lastApplyHadWarnings)
    end)

    Test.it("unavailable channels never trigger rollback or remove the rest of the successful apply", function(t)
        local h = t.NewAddon({ world = dWorld(), login = false })
        local ns = h.ns
        local res = ns.ApplyConfig(dConfig(4))
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.stage, "done")
        assertNil(res.rolledBack)
        assertDeepEqual(res.created, { "Trade", "Raid" })
        -- The failed channels are absent, the valid ones present on both Lua and C sides.
        for _, id in ipairs({ 1, 3, 4 }) do
            local f = h.env["ChatFrame" .. id]
            for _, bad in ipairs({ "Trade", "LookingForGroup", "GhostChannel" }) do
                assertFalse(f:ContainsChannel(bad), "ChatFrame" .. id .. " must not contain unavailable channel " .. bad)
            end
        end
        local s = h:Snapshot()
        assertDeepEqual(s.windows[1].channels, { "General", "LocalDefense" })
        assertListEqual(s.frames[3].channels, { "General" })
    end)
end)

Test.describe("Scenario D2: SetFrameSpec channel guards (GetChannelName pre/post checks)", function()
    Test.it("unjoined channels are recorded unavailable without ever calling AddChannel", function(t)
        local h = t.NewAddon({
            login = false,
            world = { channels = { "General" }, generalMessages = { "SAY" }, generalChannels = { "General" } },
        })
        local ns, env = h.ns, h.env
        local calls = {}
        local original = env.ChatFrame1.AddChannel
        env.ChatFrame1.AddChannel = function(self, channel)
            calls[#calls + 1] = channel
            return original(self, channel)
        end
        local sink = {}
        local stats = ns.SetFrameSpec(env.ChatFrame1, {
            messages = { "SAY" },
            channels = { "General", "GhostChannel", "Trade" },
        }, sink, "General")
        assertListEqual(calls, { "General" }, "only the joined channel reaches AddChannel")
        assertEqual(stats.messages, 1)
        assertEqual(stats.channels, 1)
        assertDeepEqual(stats.unavailable, {
            { tab = "General", channel = "GhostChannel" },
            { tab = "General", channel = "Trade" },
        })
        assertDeepEqual(sink, stats.unavailable)
        assertEqual(#h.world.state.channelFailures, 0, "unjoined names are filtered before AddChatWindowChannel is attempted")
        assertListEqual(env.ChatFrame1.channelList, { "General" })
        env.ChatFrame1.AddChannel = original
    end)

    Test.it("GetChannelName>0 but AddChannel returns 0 and writes nothing -> unavailable, apply still succeeds", function(t)
        local h = t.NewAddon({
            login = false,
            world = { channels = { "General", "Trade" }, generalMessages = { "SAY" }, generalChannels = { "General" } },
        })
        local ns, env = h.ns, h.env
        local calls = {}
        local original = env.ChatFrame1.AddChannel
        env.ChatFrame1.AddChannel = function(self, channel)
            if channel == "Trade" then
                calls[#calls + 1] = channel
                return 0 -- well-formed "not added" return, but 0 is truthy in Lua
            end
            return original(self, channel)
        end
        local config = F.config({
            revision = 2,
            general = { messages = { "SAY" }, channels = { "General", "Trade" } },
            tabs = {},
        })
        local res = ns.ApplyConfig(config)
        assertTrue(res.ok, tostring(res.error))
        assertDeepEqual(res.unavailable, { { tab = ns.L.GENERAL_SHORT_LABEL, channel = "Trade" } })
        assertDeepEqual(res.general, { messages = 1, channels = 1 })
        assertListEqual(calls, { "Trade" }, "Trade is joined (GetChannelName>0), so AddChannel is attempted")
        local s = h:Snapshot()
        assertListEqual(s.frames[1].channels, { "General" })
        assertListEqual(s.windows[1].channels, { "General" })
        assertEqual(res.stage, "done")
        assertNil(res.rolledBack)
        env.ChatFrame1.AddChannel = original
    end)

    Test.it("a channel that disappears mid-apply (GetChannelName>0 before, 0 after AddChannel) is reported unavailable", function(t)
        local h = t.NewAddon({
            login = false,
            world = { channels = { "General", "Trade" }, generalMessages = { "SAY" }, generalChannels = { "General" } },
        })
        local ns, env = h.ns, h.env
        local realGet = env.GetChannelName
        local tradeLookups = 0
        env.GetChannelName = function(ref)
            if ref == "Trade" then
                tradeLookups = tradeLookups + 1
                if tradeLookups == 1 then return 2, "Trade" end
                return 0, nil
            end
            return realGet(ref)
        end
        local stats = ns.SetFrameSpec(env.ChatFrame1, {
            messages = { "SAY" },
            channels = { "General", "Trade" },
        }, nil, "General")
        assertTrue(tradeLookups >= 2, "GetChannelName must be consulted both before and after AddChannel")
        assertDeepEqual(stats.unavailable, { { tab = "General", channel = "Trade" } },
            "post-add GetChannelName<=0 turns an apparently successful add into unavailable")
        assertEqual(stats.channels, 1)
        env.GetChannelName = realGet
    end)
end)

Test.describe("Scenario E: capacity preflight never mutates any tab", function()
    local function keptWorld()
        return {
            channels = { "General" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                [4] = { name = "Loot Log", shown = true, docked = 4, messages = { "LOOT" } },
                [5] = { name = "Raid Log", shown = true, docked = 5, messages = { "RAID" } },
                [6] = { name = "OldTab", shown = true, docked = 6, messages = { "SAY" } },
            },
        }
    end
    local function tabs(n, extra)
        local out = {}
        for i = 1, n do
            out[i] = { name = (extra and extra.prefix or "New") .. i, messages = { "SAY" }, channels = (extra and extra.channels) or {} }
        end
        return out
    end

    Test.it("protected tabs occupying slots cause a preflight capacity error; nothing changes (no rollback involved)", function(t)
        local config = F.config({
            revision = 3,
            general = { messages = { "SAY" }, channels = { "General" } },
            tabs = tabs(6),
        })
        local h = t.NewAddon({ world = keptWorld(), db = F.db(config), advance = 0 })
        local ns, L = h.ns, h.ns.L
        local plan, planErrors = ns.GetApplyPlan(config)
        assertNil(plan)
        assertEqual(planErrors[1], string.format(L.ERR_CAPACITY_FMT, 3, 6, 5))

        local before = h:Snapshot()
        local res = ns.ApplyConfig(config)
        assertFalse(res.ok)
        assertEqual(res.stage, "preflight")
        assertEqual(res.error, string.format(L.ERR_CAPACITY_FMT, 3, 6, 5))
        assertEqual(res.errors[1], string.format(L.ERR_CAPACITY_FMT, 3, 6, 5))
        assertNil(res.rolledBack, "preflight failures must not enter the rollback path")
        assertNil(res.deleted)
        assertNil(res.created)
        assertNil(res.kept)
        assertDeepEqual(h:Snapshot(), before, "no window may be touched by a failed preflight")

        -- Through RequestApply the user gets an explicit failure dialog; state is not recorded as applied.
        local res2 = ns.RequestApply(config)
        assertFalse(res2.ok)
        assertEqual(res2.stage, "preflight")
        assertDeepEqual(h:Snapshot(), before, "still no mutation after the UI-level preflight failure")
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.APPLY_FAILED_TITLE)
        assertMatches(d.body, L.RESULT_PREFLIGHT_NOTE)
        assertMatches(d.body, "Too many tabs")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_APPLY_FAILED)
        assertEqual(ns.lastResult, res2)
        local state = ns.GetCharacterState(false)
        assertNotNil(state)
        assertEqual(state.prompted, true, "the user explicitly asked to apply")
        assertNil(state.appliedRevision, "but nothing was applied")
        assertEqual(h:GetDB().config.revision, 3)
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("exactly the remaining capacity (7 tabs after 1 kept record tab) applies and fills the client", function(t)
        local config = F.config({
            revision = 8,
            general = { messages = { "SAY", "GUILD" }, channels = { "General" } },
            tabs = tabs(7, { prefix = "N" }),
        })
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "History", shown = true, docked = 3, messages = { "SAY", "LOOT" }, channels = { "General" } },
                    [4] = { name = "Old", shown = true, docked = 4, messages = { "SAY" } },
                },
            },
        })
        local ns = h.ns
        local plan, planErrors = ns.GetApplyPlan(config)
        assertNotNil(plan, table.concat(planErrors or {}, "; "))
        assertEqual(plan.remaining, 7)
        assertEqual(plan.available, 8)
        assertEqual(#plan.kept, 1)
        local before = h:Snapshot()
        local res = ns.ApplyConfig(config)
        assertTrue(res.ok, tostring(res.error))
        assertDeepEqual(res.deleted, { "Old" })
        assertDeepEqual(res.kept, { "History" })
        assertListEqual(res.created, { "N1", "N2", "N3", "N4", "N5", "N6", "N7" })
        local after = h:Snapshot()
        assertListEqual(after.active, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
        assertEqual(after.nextOpenIndex, nil, "client is full")
        assertFalse(h.env.FCF_CanOpenNewWindow())
        assertEqual(after.frames[3].name, "History")
        assertFrameFieldsEqual(after.frames[3], before.frames[3], nil, "kept History")
        for i, name in ipairs({ "N1", "N2", "N3", "N4", "N5", "N6", "N7" }) do
            assertEqual(after.frames[3 + i].name, name, "new tab order")
            assertEqual(after.frames[3 + i].dockPosition, 3 + i)
            assertListEqual(after.frames[3 + i].messages, { "SAY" })
        end
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD" })
    end)

    Test.it("a preset with more tabs than MaxChatWindows - reserved is rejected at validation/preflight with no changes", function(t)
        local h = t.NewAddon({
            login = false,
            world = { channels = { "General" }, generalMessages = { "SAY" }, generalChannels = { "General" } },
        })
        local ns, L = h.ns, h.ns.L
        local config = F.config({ revision = 1, general = { messages = { "SAY" }, channels = { "General" } }, tabs = tabs(9) })
        local before = h:Snapshot()
        local ok, errors = ns.ValidateDraft(config)
        assertFalse(ok)
        assertEqual(errors[1], string.format(L.ERR_TOO_MANY_TABS_FMT, 9, 8))
        local plan, planErrors = ns.GetApplyPlan(config)
        assertNil(plan)
        assertEqual(planErrors[1], string.format(L.ERR_TOO_MANY_TABS_FMT, 9, 8))
        local res = ns.ApplyConfig(config)
        assertFalse(res.ok)
        assertEqual(res.stage, "preflight")
        assertMatches(res.error, "Too many preset tabs")
        assertNil(res.rolledBack)
        assertDeepEqual(h:Snapshot(), before)
    end)
end)

Test.describe("Addon: builtin Voice slot protection and capacity accounting", function()
    local function voiceWorld()
        return {
            reservedWindows = 2,
            voiceTabActive = true, -- ChatFrame3 is the live built-in Voice window even though only 2 slots are reserved
            channels = { "General" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "Voice", shown = true, docked = 3, messages = {}, channels = {} },
                [4] = { name = "History", shown = true, docked = 4, messages = { "SAY", "LOOT" }, channels = { "General" } },
                [5] = { name = "OldTab", shown = true, docked = 5, messages = { "SAY" } },
            },
        }
    end
    local function tabs(n)
        local out = {}
        for i = 1, n do out[i] = { name = "New" .. i, messages = { "SAY" }, channels = {} } end
        return out
    end

    Test.it("an active builtin ChatFrame3 above the reserved range is not a user tab and is never extracted or deleted", function(t)
        local h = t.NewAddon({ world = voiceWorld(), login = false })
        local ns, env = h.ns, h.env
        assertTrue(ns.IsBuiltinWindow(env.ChatFrame1))
        assertTrue(ns.IsBuiltinWindow(env.ChatFrame2))
        assertTrue(ns.IsBuiltinWindow(env.ChatFrame3), "active Voice frame must be treated as builtin")
        assertFalse(ns.IsBuiltinWindow(env.ChatFrame4))
        assertFalse(ns.IsBuiltinWindow(env.ChatFrame5))
        assertFalse(ns.IsBuiltinWindow(nil))
        assertFalse(ns.IsBuiltinWindow("not a frame"))
        assertEqual(ns.CountBuiltinExtraSlots(), 1, "Voice at index 3 is outside reserved 1..2 and active -> 1 extra slot")
        assertEqual(ns.GetReservedChatWindows(), 2)

        local current = ns.GetCurrentUserTabs()
        assertDeepEqual(current.kept, { { id = 4, name = "History", keyword = "history" } })
        assertDeepEqual(current.deletable, { { id = 5, name = "OldTab" } }, "Voice (id 3) must not be listed as deletable")

        local draft, meta, err = ns.ExtractCurrentLayout()
        assertNil(err)
        assertNotNil(draft)
        assertEqual(#draft.tabs, 1, "Voice is not extracted into the preset")
        assertEqual(draft.tabs[1].name, "OldTab")
        assertDeepEqual(draft.general, { messages = { "SAY" }, channels = { "General" } })
        assertDeepEqual(meta.skipped, { { id = 4, name = "History", keyword = "history" } })
    end)

    Test.it("capacity = max - reserved - builtinExtraSlots - kept; over-capacity preflight leaves everything alone", function(t)
        local h = t.NewAddon({ world = voiceWorld(), login = false })
        local ns = h.ns
        local cfg7 = F.config({ revision = 1, general = { messages = { "SAY" }, channels = { "General" } }, tabs = tabs(7) })
        local ok = ns.ValidateDraft(cfg7)
        assertTrue(ok, "7 tabs are within maxNew = 10 - 2 = 8, so validation alone accepts them")
        local plan, errors = ns.GetApplyPlan(cfg7)
        assertNil(plan)
        assertEqual(errors[1], string.format(ns.L.ERR_CAPACITY_FMT, 1, 7, 6), "builtin Voice + kept History leave 6 slots")
        local before = h:Snapshot()
        local res = ns.ApplyConfig(cfg7)
        assertFalse(res.ok)
        assertEqual(res.stage, "preflight")
        assertNil(res.rolledBack)
        assertDeepEqual(h:Snapshot(), before, "preflight capacity failure must not touch Voice, History or OldTab")
    end)

    Test.it("an apply within the reduced capacity keeps Voice + History untouched, deletes OldTab and fills the remaining slots", function(t)
        local h = t.NewAddon({ world = voiceWorld(), login = false })
        local ns, env = h.ns, h.env
        local cfg6 = F.config({ revision = 1, general = { messages = { "SAY" }, channels = { "General" } }, tabs = tabs(6) })
        local plan = assertNotNil(ns.GetApplyPlan(cfg6))
        assertEqual(plan.available, 7, "10 - 2 reserved - 1 builtin extra")
        assertEqual(plan.remaining, 6)
        local before = h:Snapshot()
        local res = ns.ApplyConfig(cfg6)
        assertTrue(res.ok, tostring(res.error))
        assertDeepEqual(res.deleted, { "OldTab" })
        assertDeepEqual(res.kept, { "History" })
        assertListEqual(res.created, { "New1", "New2", "New3", "New4", "New5", "New6" })
        local after = h:Snapshot()
        assertListEqual(after.active, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
        assertListEqual(after.dock, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
        -- Builtin Voice untouched.
        assertDeepEqual(after.frames[3], before.frames[3], "Voice frame must be untouched")
        assertDeepEqual(after.windows[3], before.windows[3], "Voice window info must be untouched")
        assertEqual(after.frames[3].name, "Voice")
        assertTrue(ns.IsBuiltinWindow(env.ChatFrame3))
        -- Kept History untouched.
        assertDeepEqual(after.frames[4], before.frames[4])
        assertDeepEqual(after.windows[4], before.windows[4])
        assertEqual(after.frames[4].name, "History")
        -- New tabs fill slots 5..10 in config order.
        for i = 1, 6 do
            assertEqual(after.frames[4 + i].name, "New" .. i, "new tab order")
            assertListEqual(after.frames[4 + i].messages, { "SAY" })
        end
    end)

    Test.it("with reserved=2 and no active Voice, a user tab named 'Voice' at index 3 is an ordinary removable tab", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = { [3] = { name = "Voice", shown = true, docked = 3, messages = { "SAY" } } },
            },
        })
        local ns, env = h.ns, h.env
        assertFalse(ns.IsBuiltinWindow(env.ChatFrame3))
        assertEqual(ns.CountBuiltinExtraSlots(), 0)
        assertDeepEqual(ns.GetCurrentUserTabs().deletable, { { id = 3, name = "Voice" } })
        local draft = ns.ExtractCurrentLayout()
        assertEqual(draft.tabs[1].name, "Voice")
    end)

    Test.it("a reserved=3 client (real 12.1.7) allows at most 7 preset tabs", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                reservedWindows = 3,
                voiceTabActive = false,
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
            },
        })
        local ns, env = h.ns, h.env
        assertEqual(ns.GetReservedChatWindows(), 3)
        assertEqual(ns.GetMaxNewTabs(), 7)
        assertTrue(ns.IsBuiltinWindow(env.ChatFrame3), "the reserved Voice window is still builtin when inactive")
        assertEqual(ns.CountBuiltinExtraSlots(), 0, "reserved windows are not counted as extra slots")
        local ok7 = ns.ValidateDraft(F.config({ general = { messages = { "SAY" }, channels = {} }, tabs = tabs(7) }))
        assertTrue(ok7)
        local ok8, errors8 = ns.ValidateDraft(F.config({ general = { messages = { "SAY" }, channels = {} }, tabs = tabs(8) }))
        assertFalse(ok8)
        assertEqual(errors8[1], string.format(ns.L.ERR_TOO_MANY_TABS_FMT, 8, 7))
    end)
end)

Test.describe("Addon: empty preset is invalid", function()
    Test.it("ValidateDraft rejects a completely empty preset with ERR_EMPTY_PRESET", function(t)
        local ns = t.NewAddon({ login = false }).ns
        local L = ns.L
        local ok, errors = ns.ValidateDraft({ general = { messages = {}, channels = {} }, tabs = {} })
        assertFalse(ok)
        assertEqual(#errors, 1)
        assertEqual(errors[1], L.ERR_EMPTY_PRESET)

        -- Emptiness is judged after normalisation: only unknown groups / blank
        -- channels still counts as empty.
        local ok2, errors2 = ns.ValidateDraft({ general = { messages = { "NOT_A_GROUP" }, channels = { "  ", "" } }, tabs = {} })
        assertFalse(ok2)
        assertEqual(errors2[1], L.ERR_EMPTY_PRESET)

        -- Any one of: a General message, a General channel, or a tab makes it non-empty.
        assertTrue(ns.ValidateDraft({ general = { messages = { "SAY" }, channels = {} }, tabs = {} }))
        assertTrue(ns.ValidateDraft({ general = { messages = {}, channels = { "General" } }, tabs = {} }))
        assertTrue(ns.ValidateDraft({ general = { messages = {}, channels = {} }, tabs = { { name = "Tab", messages = {}, channels = {} } } }))
    end)

    Test.it("SaveConfig rejects an empty preset and leaves the previous config intact", function(t)
        local ns = t.NewAddon({ login = false }).ns
        local first = ns.SaveConfig(F.config())
        assertNotNil(first)
        local previous = ns.db.config
        local saved, errors = ns.SaveConfig({ revision = 44, general = { messages = {}, channels = {} }, tabs = {} })
        assertNil(saved)
        assertEqual(errors[1], ns.L.ERR_EMPTY_PRESET)
        assertEqual(ns.db.config, previous)
        assertEqual(ns.db.config.revision, 1)
    end)

    Test.it("ApplyConfig refuses an empty preset at preflight without changing any tab", function(t)
        local h = t.NewAddon({
            login = false,
            world = { channels = { "General" }, generalMessages = { "SAY" }, generalChannels = { "General" } },
        })
        local ns = h.ns
        local before = h:Snapshot()
        local res = ns.ApplyConfig({ general = { messages = {}, channels = {} }, tabs = {} })
        assertFalse(res.ok)
        assertEqual(res.stage, "preflight")
        assertEqual(res.error, ns.L.ERR_EMPTY_PRESET)
        assertEqual(res.errors[1], ns.L.ERR_EMPTY_PRESET)
        assertNil(res.rolledBack)
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("onboarding extract of a layout with only a protected tab cannot be saved (empty after skipping protected tabs)", function(t)
        local h = t.NewAddon({
            world = {
                channels = {},
                generalMessages = {},
                generalChannels = {},
                windows = {
                    [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                },
            },
            advance = 2,
        })
        local ns, L = h.ns, h.ns.L
        assertEqual(h:OpenDialogTitle(), L.ONBOARDING_TITLE)
        h:ClickDialog(1) -- extract: allowed (protected tab exists), but saving fails
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.SAVE_FAILED_TITLE)
        assertMatches(d.body, L.ERR_EMPTY_PRESET)
        assertNil(h:GetDB().config, "no empty preset may be persisted")
        assertNil(ns.GetCharacterState(false), "not marked prompted by the failed save")
        h:ClickDialog(1) -- OK -> ShowOnboarding again
        assertEqual(h:OpenDialogTitle(), L.ONBOARDING_TITLE)
    end)
end)

Test.describe("Scenario I: failure during apply rolls back and is reported", function()
    local function rollbackWorld()
        return {
            channels = { "General", "Trade", "LocalDefense" },
            generalMessages = { "SAY", "YELL" },
            generalChannels = { "General", "Trade" },
            windows = {
                [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } },
                [4] = { name = "Raid", shown = true, docked = 4, messages = { "RAID", "PARTY" }, channels = {} },
                [5] = { name = "Combat History", shown = true, docked = 5, messages = { "SAY", "LOOT" }, channels = { "General" } },
            },
        }
    end
    local function rollbackConfig()
        return F.config({
            revision = 7,
            general = { messages = { "SAY", "LOOT" }, channels = { "General" } },
            tabs = {
                { name = "Mythic", messages = { "PARTY" }, channels = { "General" } },
                { name = "Raid2", messages = { "RAID" }, channels = {} },
            },
        })
    end

    Test.it("FCF_OpenNewWindow failing on the 2nd new tab restores General + previous tabs and reports rolledBack=true", function(t)
        local h = t.NewAddon({ world = rollbackWorld(), advance = 0 })
        local ns, env, L = h.ns, h.env, h.ns.L
        local before = h:Snapshot()
        local originalOpen = env.FCF_OpenNewWindow
        local attempted = {}
        env.FCF_OpenNewWindow = function(name, noDefaults)
            attempted[#attempted + 1] = name
            if name == "Raid2" then return nil end
            return originalOpen(name, noDefaults)
        end

        local res = ns.RequestApply(rollbackConfig())
        assertNotNil(res)
        assertFalse(res.ok)
        assertEqual(res.stage, "apply")
        assertMatches(res.error, "Raid2")
        assertEqual(res.rolledBack, true, "rollback must succeed: " .. tostring(res.rollbackError))
        assertNil(res.rollbackError)
        assertDeepEqual(res.deleted, { "Trade", "Raid" })
        assertDeepEqual(res.kept, { "Combat History" })
        assertDeepEqual(attempted, { "Mythic", "Raid2", "Trade", "Raid" }, "apply attempt then rollback recreation")

        -- Explicit, non-silent failure dialog + chat line.
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.APPLY_FAILED_TITLE)
        assertMatches(d.body, "Raid2")
        assertMatches(d.body, L.RESULT_ROLLED_BACK)
        assertEqual(h:LastMessage().title, L.APPLY_FAILED_TITLE)
        assertMatches(h.world:GetAllMessageText(), L.CHAT_APPLY_FAILED)
        assertEqual(ns.lastResult, res)

        -- State restored: same tabs, names, messages and channels.
        local after = h:Snapshot()
        assertListEqual(after.active, { 1, 2, 3, 4, 5 })
        assertEqual(h.env.FCF_GetNumActiveChatFrames(), 5)
        assertEqual(after.selectedDock, 1)
        assertEqual(after.currentChatFrameId, 1)
        assertListEqual(after.frames[1].messages, { "SAY", "YELL" })
        assertListEqual(after.frames[1].channels, { "General", "Trade" })
        assertListEqual(after.windows[1].messages, { "SAY", "YELL" })
        assertListEqual(after.windows[1].channels, { "General", "Trade" })
        assertEqual(after.frames[3].name, "Trade")
        assertListEqual(after.frames[3].messages, { "SAY", "GUILD" })
        assertListEqual(after.frames[3].channels, { "General", "Trade" })
        assertListEqual(after.windows[3].messages, { "SAY", "GUILD" })
        assertEqual(after.frames[4].name, "Raid")
        assertListEqual(after.frames[4].messages, { "RAID", "PARTY" })
        assertListEqual(after.windows[4].messages, { "RAID", "PARTY" })
        assertFrameFieldsEqual(after.frames[5], before.frames[5], nil, "kept Combat History")
        -- The kept tab's persisted dock order shifts because restored tabs append after it.
        for _, field in ipairs({ "name", "shown", "locked", "docked", "messages", "channels", "font" }) do
            assertDeepEqual(after.windows[5][field], before.windows[5][field], "kept window info field " .. field)
        end
        assertEqual(after.frames[3].tab, "Trade")
        assertEqual(after.frames[4].tab, "Raid")
        assertTrue(after.nextOpenIndex ~= nil and after.nextOpenIndex >= 6, "no leaked/occupied slot beyond the restored tabs")
        -- Known live limitation: FCF_OpenNewWindow always appends, so rollback
        -- puts recreated tabs behind the still-docked kept tab.
        assertListEqual(after.dock, { 1, 2, 5, 3, 4 }, "content restored; restored tabs append after kept tab")

        -- Character state: prompted (explicit request) but not applied.
        local state = ns.GetCharacterState(false)
        assertEqual(state.prompted, true)
        assertNil(state.appliedRevision)
        assertNil(h:GetDB().config, "nothing was saved to the DB by this flow")
        -- Restore the wrapper for later tests (each test has its own env, but be tidy).
        env.FCF_OpenNewWindow = originalOpen
    end)

    Test.it("an error thrown by AddMessageGroup while building a new tab rolls back to an identical layout", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    -- Docked windows are locked in live (FCF_DockFrame -> FCF_SetLocked);
                    -- model the restored slot's expected locked state accurately.
                    [3] = { name = "Old", shown = true, docked = 3, locked = true, messages = { "SAY" } },
                },
            },
        })
        local ns, env = h.ns, h.env
        local originalAdd = env.ChatFrame4.AddMessageGroup
        local injected = false
        env.ChatFrame4.AddMessageGroup = function(self, group)
            if not injected and group == "GUILD" then
                injected = true
                error("boom-add-group")
            end
            return originalAdd(self, group)
        end
        local config = F.config({
            revision = 2,
            general = { messages = { "SAY" }, channels = { "General" } },
            tabs = {
                { name = "First", messages = { "SAY" }, channels = {} },
                { name = "Second", messages = { "GUILD" }, channels = {} },
            },
        })
        local before = h:Snapshot()
        local res = ns.ApplyConfig(config)
        assertTrue(injected, "failure injection should have fired")
        assertFalse(res.ok)
        assertEqual(res.stage, "apply")
        assertMatches(res.error, "boom%-add%-group")
        assertEqual(res.rolledBack, true, "rollback must succeed: " .. tostring(res.rollbackError))
        assertNil(res.rollbackError)
        local after = h:Snapshot()
        -- Visible content is restored. (The failed attempt's abandoned slot 4
        -- keeps a stale hidden name "Second" and the successful rollback selects
        -- General so CURRENT_CHAT_FRAME_ID becomes 1 -- neither changes visible tabs.)
        assertListEqual(after.active, { 1, 2, 3 })
        assertListEqual(after.dock, { 1, 2, 3 })
        assertEqual(after.nextOpenIndex, 4)
        assertFrameFieldsEqual(after.frames[1], before.frames[1], nil, "restored General")
        assertDeepEqual(after.windows[1], before.windows[1], "restored General window info")
        assertFrameFieldsEqual(after.frames[3], before.frames[3], nil, "restored Old tab")
        assertDeepEqual(after.windows[3], before.windows[3], "restored Old tab window info")
        assertEqual(after.frames[1].name, "General")
        assertListEqual(after.frames[1].messages, { "SAY" })
        assertListEqual(after.frames[1].channels, { "General" })
        assertEqual(after.frames[3].name, "Old")
        assertEqual(after.frames[3].tab, "Old")
        assertListEqual(after.frames[3].messages, { "SAY" })
        assertListEqual(after.windows[3].messages, { "SAY" })
        assertEqual(after.frames[4].shown, false, "abandoned slot 4 is hidden")
        assertFalse(after.frames[4].docked)
        assertListEqual(after.frames[4].messages, {})
        assertListEqual(after.frames[4].channels, {})
        assertEqual(after.windows[4].shown, false)
        assertListEqual(after.windows[4].messages, {})
        assertEqual(after.selectedDock, 1)
        assertEqual(after.currentChatFrameId, 1)
        env.ChatFrame4.AddMessageGroup = originalAdd
    end)

    Test.it("when rollback itself cannot recreate an old tab, the result says so instead of pretending success", function(t)
        local h = t.NewAddon({ world = rollbackWorld(), advance = 0 })
        local ns, env, L = h.ns, h.env, h.ns.L
        local before = h:Snapshot()
        local originalOpen = env.FCF_OpenNewWindow
        -- Let only "Mythic" be created: the 2nd new tab fails, and so does every
        -- attempt to recreate the previous user tabs during rollback.
        env.FCF_OpenNewWindow = function(name, noDefaults)
            if name == "Mythic" then return originalOpen(name, noDefaults) end
            return nil
        end
        local res = ns.RequestApply(rollbackConfig())
        assertNotNil(res)
        assertFalse(res.ok)
        assertEqual(res.stage, "apply")
        assertMatches(res.error, "Raid2")
        assertEqual(res.rolledBack, false, "rollback could not recreate the old tabs")
        assertNotNil(res.rollbackError)
        assertMatches(res.rollbackError, "Trade")
        assertMatches(res.rollbackError, "recreate")

        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.APPLY_FAILED_TITLE)
        assertMatches(d.body, "Raid2")
        assertMatches(d.body, "Automatic rollback was not fully successful")
        assertMatches(d.body, "Trade")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_APPLY_FAILED)
        assertEqual(ns.lastResult, res)
        assertNil(ns.GetCharacterState(false).appliedRevision)

        -- Partial rollback: General was restored, but the old user tabs are gone
        -- (this is why the failure is surfaced loudly). The kept tab survives.
        local s = h:Snapshot()
        assertListEqual(s.frames[1].messages, { "SAY", "YELL" })
        assertListEqual(s.frames[1].channels, { "General", "Trade" })
        assertEqual(s.frames[5].name, "Combat History")
        assertFrameFieldsEqual(s.frames[5], before.frames[5], nil, "kept Combat History")
        assertListEqual(s.frames[3].messages, {}, "old user tab could not be recreated")
        assertListEqual(s.frames[4].messages, {})
        env.FCF_OpenNewWindow = originalOpen
    end)
end)

Test.describe("Addon: CloseChatWindow and minimized (ghost) tabs", function()
    local function minimizedWorld()
        return {
            channels = { "General" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "MinimizedTab", shown = true, docked = 3, messages = { "SAY" }, channels = { "General" } },
            },
        }
    end

    Test.it("mock fidelity: FCF_MinimizeFrame hides the frame/tab but keeps shown=true; FCF_Close alone leaves a ghost slot", function(t)
        local h = t.NewAddon({ world = minimizedWorld(), login = false })
        local env = h.env
        env.FCF_MinimizeFrame(env.ChatFrame3)
        local s = h:Snapshot()
        assertTrue(env.ChatFrame3.minimized)
        assertFalse(s.frames[3].shown, "frame is hidden while minimized")
        assertFalse(env.ChatFrame3Tab:IsShown())
        assertTrue(s.frames[3].docked, "still docked while minimized")
        assertTrue(s.windows[3].shown, "live OnHide suppresses shown=false for minimized frames")
        assertTrue(env.FCF_IsChatWindowIndexActive(3), "ghost tab: shown=true or docked -> active")
        assertTrue(env.ChatFrame3.minFrame:IsShown(), "minimized button is shown")

        env.FCF_Close(env.ChatFrame3) -- without maximizing first
        assertTrue(env.FCF_IsChatWindowIndexActive(3), "FCF_Close alone cannot clear shown for an already hidden (minimized) frame")
        assertTrue(h.world.state.windows[3].shown)
        assertEqual(h.world:FCF_GetNextOpenChatWindowIndex(), 4, "the ghost slot still occupies index 3")
        assertListEqual(h:Snapshot().active, { 1, 2, 3 })
    end)

    Test.it("FCF_MaximizeFrame restores visibility and minimized=false (the live behaviour CloseChatWindow relies on)", function(t)
        local h = t.NewAddon({ world = minimizedWorld(), login = false })
        local env = h.env
        env.FCF_MinimizeFrame(env.ChatFrame3)
        env.FCF_MaximizeFrame(env.ChatFrame3)
        assertFalse(env.ChatFrame3.minimized)
        assertTrue(env.ChatFrame3:IsShown())
        assertTrue(env.ChatFrame3Tab:IsShown())
        assertFalse(env.ChatFrame3.minFrame:IsShown())
        assertTrue(env.FCF_IsChatWindowIndexActive(3))
    end)

    Test.it("ns.CloseChatWindow maximizes first, closes the tab, clears shown and frees the slot", function(t)
        local h = t.NewAddon({ world = minimizedWorld(), login = false })
        local ns, env = h.ns, h.env
        env.FCF_MinimizeFrame(env.ChatFrame3)
        assertTrue(env.FCF_IsChatWindowIndexActive(3))
        assertTrue(ns.CloseChatWindow(env.ChatFrame3))
        local s = h:Snapshot()
        assertNil(env.FCF_IsChatWindowIndexActive(3))
        assertFalse(s.frames[3].shown)
        assertFalse(s.frames[3].docked)
        assertFalse(s.windows[3].shown, "SetChatWindowShown(id, false) must be applied explicitly")
        assertFalse(env.ChatFrame3.minimized)
        assertFalse(env.ChatFrame3.minFrame:IsShown())
        assertListEqual(s.frames[3].messages, {})
        assertListEqual(s.frames[3].channels, {})
        assertListEqual(s.windows[3].messages, {})
        assertListEqual(s.windows[3].channels, {})
        assertEqual(s.nextOpenIndex, 3)
        assertListEqual(s.active, { 1, 2 })
        assertListEqual(s.dock, { 1, 2 })
        -- The slot can be reused immediately with the default font.
        local f, idx = env.FCF_OpenNewWindow("Fresh", true)
        assertEqual(idx, 3)
        assertEqual(f.name, "Fresh")
    end)

    Test.it("applying a preset closes a minimized old tab via CloseChatWindow and reuses its slot (no ghost leak)", function(t)
        local h = t.NewAddon({ world = minimizedWorld(), login = false })
        local ns, env = h.ns, h.env
        env.FCF_MinimizeFrame(env.ChatFrame3)
        assertEqual(h.world:FCF_GetNextOpenChatWindowIndex(), 4, "before apply the ghost occupies 3")
        local res = ns.ApplyConfig(F.config({
            revision = 1,
            general = { messages = { "SAY" }, channels = { "General" } },
            tabs = { { name = "NewTab", messages = { "SAY" }, channels = {} } },
        }))
        assertTrue(res.ok, tostring(res.error))
        assertDeepEqual(res.deleted, { "MinimizedTab" })
        assertDeepEqual(res.created, { "NewTab" })
        assertDeepEqual(res.kept, {})
        local s = h:Snapshot()
        assertEqual(s.frames[3].name, "NewTab")
        assertEqual(s.frames[3].tab, "NewTab")
        assertTrue(s.frames[3].shown)
        assertTrue(s.frames[3].docked)
        assertTrue(s.windows[3].shown)
        assertFalse(env.ChatFrame3.minimized)
        assertFalse(env.ChatFrame3.minFrame:IsShown())
        assertListEqual(s.active, { 1, 2, 3 })
        assertListEqual(s.dock, { 1, 2, 3 })
        assertEqual(s.nextOpenIndex, 4)
        assertEqual(h:Snapshot().selectedDock, 1)
    end)
end)
