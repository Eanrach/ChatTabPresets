-- 00_environment_spec.lua
-- Self-checks for the test runtime, generated live data and mock defaults.

local function pack(...)
    return { n = select("#", ...), ... }
end

Test.describe("Environment: Lua 5.1 runtime + generated live 12.1.7 chat types", function()
    Test.it("runs on a real Lua 5.1 interpreter (not Lua 5.4/5.5 or a JS shim)", function(t)
        assertEqual(t.runtime.lua, "Lua 5.1", "runner must use lupa.lua51, not lupa.LuaRuntime()")
        assertNotNil(t.runtime.python, "python version should be reported")
        assertNotNil(t.runtime.lupa, "lupa version should be reported")
        assertTrue(type(unpack) == "function", "Lua 5.1 unpack must exist")
        assertTrue(type(setfenv) == "function", "Lua 5.1 setfenv must exist")
        assertEqual(select("#", 1, 2, 3), 3)
        assertEqual(_VERSION, "Lua 5.1")
    end)

    Test.it("generated ChatTypeGroup contains all common live groups", function(t)
        local world = t.NewWorld()
        local groups = world.env.ChatTypeGroup
        local expected = {
            "SAY", "EMOTE", "YELL", "WHISPER", "PARTY", "PARTY_LEADER", "RAID",
            "RAID_LEADER", "RAID_WARNING", "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER",
            "GUILD", "OFFICER", "GUILD_DISCORD", "SYSTEM", "PING", "ERRORS",
            "IGNORED", "CHANNEL", "TARGETICONS", "LOOT", "MONEY", "ACHIEVEMENT",
            "BN_WHISPER", "GUILD_ACHIEVEMENT", "AFK", "DND", "SKILL", "CURRENCY",
            "OPENING", "TRADESKILLS", "PET_INFO", "COMBAT_MISC_INFO",
            "COMBAT_XP_GAIN", "COMBAT_HONOR_GAIN", "COMBAT_FACTION_CHANGE",
            "BG_HORDE", "BG_ALLIANCE", "BG_NEUTRAL", "MONSTER_SAY", "MONSTER_YELL",
            "MONSTER_EMOTE", "MONSTER_WHISPER", "MONSTER_BOSS_EMOTE",
            "MONSTER_BOSS_WHISPER", "COMMUNITIES_CHANNEL", "PET_BATTLE_COMBAT_LOG",
            "PET_BATTLE_INFO", "VOICE_TEXT", "COLLECTED_APPEARANCE",
            "BN_INLINE_TOAST_ALERT",
        }
        for _, group in ipairs(expected) do
            assertNotNil(groups[group], "missing ChatTypeGroup[" .. group .. "]")
            assertTrue(type(groups[group]) == "table" and #groups[group] >= 1,
                "ChatTypeGroup[" .. group .. "] should be a non-empty event list")
            for _, ev in ipairs(groups[group]) do
                assertTrue(type(ev) == "string" and ev ~= "", "event name must be a string")
            end
        end
    end)

    Test.it("ChatTypeGroup matches the live 12.1.7 source quirks (SYSTEM, GUILD_DISCORD, PING)", function(t)
        local world = t.NewWorld()
        local groups = world.env.ChatTypeGroup
        assertListEqual(groups.SYSTEM, {
            "CHAT_MSG_SYSTEM", "TIME_PLAYED_MSG", "PLAYER_LEVEL_CHANGED",
            "PLAYER_LEVEL_UP", "UNIT_LEVEL", "CHAT_MSG_BN_WHISPER_PLAYER_OFFLINE",
            "DISPLAY_EVENT_TOAST_LINK",
        }, "SYSTEM group comes from Mainline/ChatTypeInfoConstantsOverride.lua")
        assertListEqual(groups.GUILD_DISCORD, { "CHAT_MSG_GUILD_DISCORD" })
        assertListEqual(groups.PING, { "CHAT_MSG_PING" })
        assertListEqual(groups.CHANNEL, {
            "CHAT_MSG_CHANNEL_JOIN", "CHAT_MSG_CHANNEL_LEAVE", "CHAT_MSG_CHANNEL_NOTICE",
            "CHAT_MSG_CHANNEL_NOTICE_USER", "CHAT_MSG_CHANNEL_LIST",
        })
        assertListEqual(groups.GUILD_ACHIEVEMENT, { "CHAT_MSG_GUILD_ACHIEVEMENT", "CHAT_MSG_GUILD_ITEM_LOOTED" })
        assertListEqual(groups.EMOTE, { "CHAT_MSG_EMOTE", "CHAT_MSG_TEXT_EMOTE" })
        assertListEqual(groups.WHISPER, { "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_AFK", "CHAT_MSG_DND" })
        assertTrue(world.env.ChatTypeInfo.PING.ignoreChatTypeProcessing == true)
        assertTrue(world.env.ChatTypeInfo.SAY.sticky == 1)
        assertEqual(world.env.ChatTypeGroupInverted["CHAT_MSG_GUILD"], "GUILD")
        assertEqual(world.env.ChatTypeGroupInverted["PLAYER_LEVEL_UP"], "SYSTEM")
        assertEqual(world.env.ChatTypeGroupInverted["CHAT_MSG_GUILD_ITEM_LOOTED"], "GUILD_ACHIEVEMENT")
    end)

    Test.it("every event in ChatTypeGroup maps back through ChatTypeGroupInverted", function(t)
        local world = t.NewWorld()
        local inverted = world.env.ChatTypeGroupInverted
        local g = world.env.ChatTypeGroup
        for group, events in pairs(g) do
            for _, ev in ipairs(events) do
                assertNotNil(inverted[ev], "no inverted mapping for " .. ev)
                -- Some events belong to multiple groups in live (e.g. CHAT_MSG_AFK
                -- is in WHISPER and AFK); ChatFrameSetup leaves whichever pairs()
                -- visits last. The mapping only has to be one valid owner group.
                assertTrue(g[inverted[ev]] ~= nil, "inverted owner must be a real group")
                local owned = false
                for _, candidate in ipairs(g[inverted[ev]]) do
                    if candidate == ev then owned = true; break end
                end
                assertTrue(owned, "ChatTypeGroupInverted[" .. ev .. "] = " .. tostring(inverted[ev]) .. " does not contain the event")
            end
        end
    end)

    Test.it("each world gets its own copy of generated types (no cross-test leaks)", function(t)
        local a = t.NewWorld()
        local b = t.NewWorld()
        a.env.ChatTypeGroup.NEW_GROUP = { "CHAT_MSG_NEW_GROUP" }
        a.env.ChatTypeInfo.SAY.r = 0.123
        assertNil(b.env.ChatTypeGroup.NEW_GROUP)
        assertNotEqual(b.env.ChatTypeInfo.SAY.r, 0.123)
    end)
end)

Test.describe("Mock: default world shape (ChatFrame1..10 + tabs + dock)", function()
    Test.it("creates ChatFrame1..10, tabs, edit boxes and the default dock", function(t)
        local w = t.NewWorld()
        local env = w.env
        for i = 1, 10 do
            local f = env["ChatFrame" .. i]
            assertNotNil(f, "missing ChatFrame" .. i)
            assertEqual(f:GetID(), i)
            assertEqual(f.id, i)
            assertEqual(f:GetName(), "ChatFrame" .. i)
            assertTrue(type(f.messageTypeList) == "table")
            assertTrue(type(f.channelList) == "table")
            assertTrue(type(f.zoneChannelList) == "table")
            assertNotNil(f.editBox, "ChatFrame" .. i .. " needs editBox")
            local tab = env["ChatFrame" .. i .. "Tab"]
            assertNotNil(tab, "missing ChatFrame" .. i .. "Tab")
            assertEqual(tab:GetID(), i)
        end
        assertEqual(env.DEFAULT_CHAT_FRAME, env.ChatFrame1)
        assertEqual(env.ChatFrame1, w.state.frames[1])
        assertEqual(env.GENERAL_CHAT_DOCK.primary, env.ChatFrame1)
        assertEqual(env.ChatFrame1Tab:GetText(), "General")
        assertEqual(env.ChatFrame2Tab:GetText(), "Combat Log")
        assertEqual(env.UIParent:GetName(), "UIParent")
    end)

    Test.it("reserved windows 1 and 2 are active; next open index is 3", function(t)
        local w = t.NewWorld()
        local env = w.env
        local snap = w:Snapshot()
        assertListEqual(snap.active, { 1, 2 })
        assertListEqual(snap.dock, { 1, 2 })
        assertEqual(snap.reserved, 2)
        assertEqual(snap.maxWindows, 10)
        assertEqual(snap.nextOpenIndex, 3)
        assertEqual(w.env.FCF_GetNextOpenChatWindowIndex(), 3)
        assertEqual(w.env.FCF_GetNumActiveChatFrames(), 2)
        assertTrue(w.env.FCF_CanOpenNewWindow())
        assertTrue(w.env.FCF_IsChatWindowIndexReserved(1))
        assertTrue(w.env.FCF_IsChatWindowIndexReserved(2))
        assertFalse(w.env.FCF_IsChatWindowIndexReserved(3))
        assertTrue(w.env.FCF_IsChatWindowIndexActive(1))
        assertTrue(w.env.FCF_IsChatWindowIndexActive(2))
        assertNil(w.env.FCF_IsChatWindowIndexActive(3), "inactive window: FCF returns nil")
        assertEqual(env.Constants.ChatFrameConstants.MaxChatWindows, 10)
    end)

    Test.it("General defaults are valid message groups and joined, enabled channels", function(t)
        local w = t.NewWorld()
        local env = w.env
        local snap = w:Snapshot()
        local f1 = snap.frames[1]
        assertEqual(f1.name, "General")
        assertEqual(f1.tab, "General")
        assertTrue(f1.shown)
        assertTrue(f1.docked)
        assertEqual(f1.dockPosition, 1)
        assertTrue(f1.isInitialized)
        assertEqual(f1.font, 18)
        assertTrue(#f1.messages > 5, "default General should have a realistic message set")
        for _, group in ipairs(f1.messages) do
            assertNotNil(env.ChatTypeGroup[group], "default General message group missing from ChatTypeGroup: " .. group)
        end
        assertListEqual(f1.channels, { "General", "Trade", "LocalDefense", "LookingForGroup" })
        assertListEqual(f1.zoneChannels, { 1, 2, 3, 4 })
        assertListEqual(f1.messages, snap.windows[1].messages, "frame Lua list and C-side window config must agree")
        assertListEqual(f1.channels, snap.windows[1].channels)
    end)

    Test.it("Combat Log (window 2) is a built-in, empty-filter reserved tab", function(t)
        local snap = t.NewWorld():Snapshot()
        local f2 = snap.frames[2]
        assertEqual(f2.name, "Combat Log")
        assertEqual(f2.tab, "Combat Log")
        assertTrue(f2.shown)
        assertTrue(f2.docked)
        assertEqual(f2.dockPosition, 2)
        assertListEqual(f2.messages, {})
        assertListEqual(f2.channels, {})
        assertListEqual(snap.windows[2].messages, {})
        assertListEqual(snap.windows[2].channels, {})
    end)

    Test.it("windows 3..10 start hidden, undocked and empty", function(t)
        local snap = t.NewWorld():Snapshot()
        for i = 3, 10 do
            local f = snap.frames[i]
            assertEqual(f.name, "Chat " .. i)
            assertFalse(f.shown, "ChatFrame" .. i .. " should start hidden")
            assertFalse(f.docked)
            assertNil(f.dockPosition)
            assertListEqual(f.messages, {})
            assertListEqual(f.channels, {})
            assertEqual(f.font, 18)
            assertFalse(snap.windows[i].shown)
            assertFalse(snap.windows[i].docked)
        end
    end)

    Test.it("three reserved windows (voice/TTS) make ChatFrame3 the built-in Voice tab", function(t)
        local w = t.NewWorld({ reservedWindows = 3 })
        local env = w.env
        local snap = w:Snapshot()
        assertListEqual(snap.active, { 1, 2, 3 })
        assertListEqual(snap.dock, { 1, 2, 3 })
        assertEqual(snap.nextOpenIndex, 4)
        assertEqual(snap.frames[3].name, "Voice")
        assertEqual(snap.frames[3].tab, "Voice")
        assertTrue(snap.frames[3].shown)
        assertTrue(snap.frames[3].docked)
        assertEqual(w.env.FCF_GetNextOpenChatWindowIndex(), 4)
        assertEqual(env.C_ChatInfo.GetNumReservedChatWindows(), 3)
        assertTrue(env.FCF_IsChatWindowIndexReserved(3))
        assertFalse(env.FCF_IsChatWindowIndexReserved(4))
    end)

    Test.it("GetChatWindowInfo returns the live 10-value tuple", function(t)
        local w = t.NewWorld()
        local env = w.env
        local r = pack(env.GetChatWindowInfo(1))
        assertEqual(r.n, 10, "GetChatWindowInfo must return 10 values")
        assertEqual(r[1], "General")
        assertEqual(r[2], 18)
        assertEqual(r[3], 0); assertEqual(r[4], 0); assertEqual(r[5], 0)
        assertEqual(r[6], 0.25)
        assertEqual(r[7], true, "shown")
        assertEqual(r[8], true, "locked")
        assertEqual(r[9], 1, "docked order")
        assertEqual(r[10], false, "uninteractable")
        local f = pack(env.FCF_GetChatWindowInfo(2))
        assertEqual(f[1], "Combat Log")
        assertEqual(f[7], true)
        assertEqual(f[9], 2)
        assertEqual(env.FCF_GetChatWindowInfo(10), "Chat 10")
    end)
end)

Test.describe("Mock: joined channels model", function()
    Test.it("GetChannelList returns id,name,disabled triples in join order", function(t)
        local w = t.NewWorld()
        local env = w.env
        local list = pack(env.GetChannelList())
        assertEqual(list.n, 12, "4 channels x 3 values")
        assertListEqual({ list[1], list[2], list[3], list[4], list[5], list[6] }, {
            1, "General", false, 2, "Trade", false,
        })
        assertListEqual({ list[7], list[8], list[9], list[10], list[11], list[12] }, {
            3, "LocalDefense", false, 4, "LookingForGroup", false,
        })
        assertEqual(env.GetChannelName("General"), 1)
        assertEqual(select(2, env.GetChannelName("Trade")), "Trade")
        assertEqual(env.GetChannelName(4), 4)
        assertEqual(env.GetChannelName("NoSuchChannel"), 0)
    end)

    Test.it("channel names are matched case-insensitively and by shortcut", function(t)
        local w = t.NewWorld({ channels = {
            { name = "General", shortcut = "1. General" },
            { name = "Trade", shortcut = "2. Trade" },
        } })
        local env = w.env
        assertEqual(env.GetChannelName("general"), 1)
        assertEqual(env.GetChannelName("1. General"), 1)
        assertEqual(env.GetChannelName("2. Trade"), 2)
        assertEqual(env.GetChannelName(2), 2)
        assertEqual(select(2, env.GetChannelName("2. Trade")), "Trade")
    end)

    Test.it("a custom channel list can omit Trade and mark channels disabled", function(t)
        local w = t.NewWorld({ channels = {
            { name = "General" },
            { name = "Trade", disabled = true },
            { name = "LocalDefense" },
        } })
        local env = w.env
        assertEqual(env.GetChannelName("Trade"), 2)
        assertTrue(select(3, env.GetChannelList()) == false)
        local list = pack(env.GetChannelList())
        -- third value of the Trade triple is disabled=true
        local tradeDisabled
        for i = 1, list.n, 3 do
            if list[i + 1] == "Trade" then tradeDisabled = list[i + 2] end
        end
        assertEqual(tradeDisabled, true)
        assertEqual(env.AddChatWindowChannel(1, "Trade"), nil, "disabled channels must fail like live")
        assertEqual(#w.state.channelFailures, 1)
        assertEqual(w.state.channelFailures[1].reason, "disabled")
        assertEqual(env.AddChatWindowChannel(1, "General"), 1)
        assertEqual(env.AddChatWindowChannel(1, "LocalDefense"), 3)
    end)

    Test.it("JoinChannel / LeaveChannel update lookup and AddChatWindowChannel availability", function(t)
        local w = t.NewWorld({ channels = { "General" }, generalChannels = { "General" } })
        local env = w.env
        assertEqual(env.GetChannelName("Trade"), 0)
        assertNil(env.AddChatWindowChannel(1, "Trade"))
        local c = w:JoinChannel("Trade")
        assertEqual(c.name, "Trade")
        assertEqual(env.GetChannelName("Trade"), 2)
        assertEqual(env.AddChatWindowChannel(1, "Trade"), 2)
        assertTrue(w:LeaveChannel("Trade"))
        assertEqual(env.GetChannelName("Trade"), 0)
        assertNil(env.AddChatWindowChannel(1, "Trade"), "leaving must make further adds fail")
        assertFalse(w:LeaveChannel("Trade"))
    end)
end)
