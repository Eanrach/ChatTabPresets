-- 10_chat_api_spec.lua
-- Behaviour of the per-frame ChatFrameMixin API and the C-side window config
-- functions, checked against the live 12.1.7 FrameXML semantics.

Test.describe("Mock: message groups (ChatFrameMixin + GetChatWindowMessages)", function()
    Test.it("AddMessageGroup updates both frame.messageTypeList and GetChatWindowMessages", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY" } })
        local env = w.env
        local f = env.ChatFrame1
        f:AddMessageGroup("LOOT")
        assertTrue(f:ContainsMessageGroup("LOOT"))
        assertListEqual(f.messageTypeList, { "SAY", "LOOT" })
        assertListEqual({ env.GetChatWindowMessages(1) }, { "SAY", "LOOT" })
        assertEqual(w.state.windows[1].messages[2], "LOOT")
    end)

    Test.it("AddMessageGroup is idempotent in the mock (no duplicate entries)", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY" } })
        local env = w.env
        local f = env.ChatFrame1
        f:AddMessageGroup("SAY")
        f:AddMessageGroup("SAY")
        assertListEqual(f.messageTypeList, { "SAY" })
        assertListEqual({ env.GetChatWindowMessages(1) }, { "SAY" })
    end)

    Test.it("AddMessageGroup with an unknown group is a silent no-op (live checks ChatTypeGroup)", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY" } })
        local env = w.env
        local f = env.ChatFrame1
        f:AddMessageGroup("NOT_A_REAL_GROUP")
        f:AddMessageGroup(nil)
        assertListEqual(f.messageTypeList, { "SAY" })
        assertListEqual({ env.GetChatWindowMessages(1) }, { "SAY" })
    end)

    Test.it("RemoveMessageGroup removes the group from both sides (exact ChatTypeGroup key, like live)", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY", "LOOT", "GUILD" } })
        local env = w.env
        local f = env.ChatFrame1
        f:RemoveMessageGroup("LOOT")
        assertFalse(f:ContainsMessageGroup("LOOT"))
        assertListEqual(f.messageTypeList, { "SAY", "GUILD" })
        assertListEqual({ env.GetChatWindowMessages(1) }, { "SAY", "GUILD" })
        -- Live looks up ChatTypeGroup[group] before the inner case-insensitive
        -- comparison, so a lowercase key is a no-op (mirrored by the mock).
        f:RemoveMessageGroup("say")
        assertListEqual(f.messageTypeList, { "SAY", "GUILD" })
        -- Unknown group is a no-op.
        f:RemoveMessageGroup("NOT_A_REAL_GROUP")
        assertListEqual(f.messageTypeList, { "SAY", "GUILD" })
    end)

    Test.it("ContainsMessageGroup reflects the Lua list only", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY" } })
        local env = w.env
        local f = env.ChatFrame1
        assertTrue(f:ContainsMessageGroup("SAY"))
        assertFalse(f:ContainsMessageGroup("LOOT"))
        env.AddChatWindowMessages(1, "LOOT")
        assertFalse(f:ContainsMessageGroup("LOOT"), "C-side config change alone must not mutate the Lua list")
        w:FireEvent("UPDATE_CHAT_WINDOWS")
        assertTrue(f:ContainsMessageGroup("LOOT"))
    end)

    Test.it("UnregisterAllMessageGroups clears only the Lua list; UPDATE_CHAT_WINDOWS restores it", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY", "LOOT" } })
        local env = w.env
        local f = env.ChatFrame1
        f:UnregisterAllMessageGroups()
        assertListEqual(f.messageTypeList, {})
        assertListEqual({ env.GetChatWindowMessages(1) }, { "SAY", "LOOT" }, "C-side config must be untouched")
        w:FireEvent("UPDATE_CHAT_WINDOWS")
        assertListEqual(f.messageTypeList, { "SAY", "LOOT" })
    end)

    Test.it("RemoveAllMessageGroups clears the Lua list and the persisted window config", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY", "LOOT", "GUILD" } })
        local env = w.env
        local f = env.ChatFrame1
        f:RemoveAllMessageGroups()
        assertListEqual(f.messageTypeList, {})
        assertListEqual({ env.GetChatWindowMessages(1) }, {})
        assertListEqual(w.state.windows[1].messages, {})
        -- Can rebuild in a new order.
        f:AddMessageGroup("GUILD")
        f:AddMessageGroup("SAY")
        assertListEqual(f.messageTypeList, { "GUILD", "SAY" })
        assertListEqual({ env.GetChatWindowMessages(1) }, { "GUILD", "SAY" })
    end)

    Test.it("AddSingleMessageType registers the owning message group", function(t)
        local w = t.NewWorld({ generalMessages = {} })
        local env = w.env
        local f = env.ChatFrame1
        f:AddSingleMessageType("CHAT_MSG_BN_WHISPER_PLAYER_OFFLINE")
        assertTrue(f:ContainsMessageGroup("SYSTEM"))
        assertListEqual(f.messageTypeList, { "SYSTEM" })
    end)
end)

Test.describe("Mock: channels (frame AddChannel/RemoveChannel + window channel config)", function()
    local function baseWorld(t, extra)
        extra = extra or {}
        extra.channels = extra.channels or { "General", "Trade", "LocalDefense", "LookingForGroup" }
        extra.generalChannels = extra.generalChannels or { "General" }
        return t.NewWorld(extra)
    end

    Test.it("AddChannel succeeds for a joined channel and keeps both lists aligned", function(t)
        local w = baseWorld(t)
        local env = w.env
        local f = env.ChatFrame1
        local ret = f:AddChannel("Trade")
        assertEqual(ret, 2, "AddChannel returns the channel local ID on success (live: GetChannelName)")
        assertTrue(f:ContainsChannel("Trade"))
        assertListEqual(f.channelList, { "General", "Trade" })
        assertListEqual(f.zoneChannelList, { 1, 2 })
        assertListEqual({ env.GetChatWindowChannels(1) }, { "General", 1, "Trade", 2 })
        assertListEqual(w.state.windows[1].channels, { "General", "Trade" })
    end)

    Test.it("AddChannel for an unjoined channel returns nil, mutates nothing, and logs a failure", function(t)
        local w = baseWorld(t, { channels = { "General" }, generalChannels = { "General" } })
        local env = w.env
        local f = env.ChatFrame1
        local before = w:Snapshot()
        local ret = f:AddChannel("Trade")
        assertNil(ret)
        assertFalse(f:ContainsChannel("Trade"))
        assertListEqual(f.channelList, { "General" })
        assertListEqual(f.zoneChannelList, { 1 })
        assertListEqual({ env.GetChatWindowChannels(1) }, { "General", 1 })
        assertEqual(#w.state.channelFailures, 1)
        assertDeepEqual(w.state.channelFailures[1], { window = 1, channel = "Trade", reason = "not_joined" })
        assertDeepEqual(w:Snapshot(), before, "a failed AddChannel must not change any state")
    end)

    Test.it("AddChannel for an unknown channel name returns nil and does not throw", function(t)
        local w = baseWorld(t)
        local f = w.env.ChatFrame1
        local ret = f:AddChannel("NoSuchChannel")
        assertNil(ret)
        assertFalse(f:ContainsChannel("NoSuchChannel"))
        assertEqual(w.state.channelFailures[1].reason, "not_joined")
    end)

    Test.it("AddChannel for a disabled channel returns nil (AddChatWindowChannel fails)", function(t)
        local w = baseWorld(t, {
            channels = { { name = "General" }, { name = "Trade", disabled = true } },
            generalChannels = { "General" },
        })
        local env = w.env
        local f = env.ChatFrame1
        local ret = f:AddChannel("Trade")
        assertNil(ret)
        assertFalse(f:ContainsChannel("Trade"))
        assertListEqual(f.channelList, { "General" })
        assertEqual(w.state.channelFailures[1].reason, "disabled")
    end)

    Test.it("AddChannel does not duplicate an already-enabled channel", function(t)
        local w = baseWorld(t)
        local env = w.env
        local f = env.ChatFrame1
        local ret = f:AddChannel("General")
        assertEqual(ret, 1)
        assertListEqual(f.channelList, { "General" })
        assertListEqual({ env.GetChatWindowChannels(1) }, { "General", 1 })
    end)

    Test.it("RemoveChannel matches case-insensitively, clears both arrays and returns the local ID", function(t)
        local w = baseWorld(t, { generalChannels = { "General", "Trade", "LocalDefense" } })
        local env = w.env
        local f = env.ChatFrame1
        local ret = f:RemoveChannel("trade")
        assertEqual(ret, 2)
        assertFalse(f:ContainsChannel("Trade"))
        assertListEqual(f.channelList, { "General", "LocalDefense" })
        assertListEqual(f.zoneChannelList, { 1, 3 })
        assertListEqual({ env.GetChatWindowChannels(1) }, { "General", 1, "LocalDefense", 3 })
        -- Removing a channel that is not enabled is harmless.
        local id = f:RemoveChannel("LookingForGroup")
        assertEqual(id, 4)
        assertListEqual(f.channelList, { "General", "LocalDefense" })
    end)

    Test.it("RemoveAllChannels clears Lua lists and the persisted channel config", function(t)
        local w = baseWorld(t, { generalChannels = { "General", "Trade", "LocalDefense" } })
        local env = w.env
        local f = env.ChatFrame1
        f:RemoveAllChannels()
        assertListEqual(f.channelList, {})
        assertListEqual(f.zoneChannelList, {})
        assertListEqual({ env.GetChatWindowChannels(1) }, {})
        assertListEqual(w.state.windows[1].channels, {})
        -- Channels can be re-added afterwards (still joined).
        assertEqual(f:AddChannel("Trade"), 2)
        assertListEqual(f.channelList, { "Trade" })
    end)

    Test.it("SetChannelEnabled is a toggle over AddChannel/RemoveChannel", function(t)
        local w = baseWorld(t, { generalChannels = { "General" } })
        local env = w.env
        local f = env.ChatFrame1
        f:SetChannelEnabled("Trade", true)
        assertTrue(f:ContainsChannel("Trade"))
        f:SetChannelEnabled("Trade", false)
        assertFalse(f:ContainsChannel("Trade"))
        assertListEqual(f.channelList, { "General" })
        f:SetChannelEnabled("NoSuchChannel", true)
        assertListEqual(f.channelList, { "General" })
    end)

    Test.it("direct AddChatWindowChannel / RemoveChatWindowChannel only touch C-side config until UPDATE_CHAT_WINDOWS", function(t)
        local w = baseWorld(t, { generalChannels = { "General" } })
        local env = w.env
        local f = env.ChatFrame1
        assertEqual(env.AddChatWindowChannel(1, "Trade"), 2)
        assertListEqual(w.state.windows[1].channels, { "General", "Trade" })
        assertListEqual(f.channelList, { "General" }, "frame.channelList is Lua-owned")
        w:FireEvent("UPDATE_CHAT_WINDOWS")
        assertListEqual(f.channelList, { "General", "Trade" })
        assertListEqual(f.zoneChannelList, { 1, 2 })
        env.RemoveChatWindowChannel(1, "Trade")
        assertListEqual(w.state.windows[1].channels, { "General" })
        assertListEqual(f.channelList, { "General", "Trade" }, "still Lua-owned until resync")
        w:FireEvent("UPDATE_CHAT_WINDOWS")
        assertListEqual(f.channelList, { "General" })
        assertListEqual(f.zoneChannelList, { 1 })
    end)

    Test.it("direct AddChatWindowMessages / RemoveChatWindowMessages sync on UPDATE_CHAT_WINDOWS", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY" } })
        local env = w.env
        local f = env.ChatFrame1
        assertEqual(env.AddChatWindowMessages(1, "LOOT"), true)
        assertEqual(env.AddChatWindowMessages(1, "NOT_A_GROUP"), false, "unknown group is rejected")
        assertListEqual({ env.GetChatWindowMessages(1) }, { "SAY", "LOOT" })
        w:FireEvent("UPDATE_CHAT_WINDOWS")
        assertListEqual(f.messageTypeList, { "SAY", "LOOT" })
        assertEqual(env.RemoveChatWindowMessages(1, "say"), true)
        w:FireEvent("UPDATE_CHAT_WINDOWS")
        assertListEqual(f.messageTypeList, { "LOOT" })
    end)
end)

Test.describe("Mock: window info, rename and font size", function()
    Test.it("FCF_SetWindowName updates frame.name, the tab text and GetChatWindowName", function(t)
        local w = t.NewWorld()
        local env = w.env
        local frame = env.ChatFrame3
        -- Activate the tab first so its name is visible (live allows naming any window).
        env.FCF_OpenNewWindow("Placeholder", true)
        env.FCF_SetWindowName(frame, "Raid Alerts")
        assertEqual(frame.name, "Raid Alerts")
        assertEqual(env.ChatFrame3Tab:GetText(), "Raid Alerts")
        assertEqual(env.GetChatWindowName(3), "Raid Alerts")
        assertEqual(env.FCF_GetChatWindowInfo(3), "Raid Alerts")
        assertEqual(select(7, env.FCF_GetChatWindowInfo(3)), true)
    end)

    Test.it("FCF_SetWindowName with doNotSave only affects the tab/frame until UPDATE_CHAT_WINDOWS", function(t)
        local w = t.NewWorld({ windows = { [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY" } } } })
        local env = w.env
        local frame = env.ChatFrame3
        env.FCF_SetWindowName(frame, "Temporary", true)
        assertEqual(frame.name, "Temporary")
        assertEqual(env.ChatFrame3Tab:GetText(), "Temporary")
        assertEqual(env.GetChatWindowName(3), "Trade", "persisted name must not change with doNotSave")
        w:FireEvent("UPDATE_CHAT_WINDOWS")
        assertEqual(frame.name, "Trade")
        assertEqual(env.ChatFrame3Tab:GetText(), "Trade")
    end)

    Test.it("FCF_SetWindowName with an empty name uses the live default names", function(t)
        local w = t.NewWorld()
        local env = w.env
        env.FCF_SetWindowName(env.ChatFrame1, "")
        assertEqual(env.ChatFrame1.name, "General")
        env.FCF_SetWindowName(env.ChatFrame2, "")
        assertEqual(env.ChatFrame2.name, "Combat Log")
        env.FCF_SetWindowName(env.ChatFrame4, "")
        assertEqual(env.ChatFrame4.name, "Chat 4")
        assertEqual(env.ChatFrame4Tab:GetText(), "Chat 4")
    end)

    Test.it("FCF_SetChatWindowFontSize updates the frame font, tab window info and snapshot", function(t)
        local w = t.NewWorld()
        local env = w.env
        local f = env.ChatFrame1
        env.FCF_SetChatWindowFontSize(nil, f, 20)
        local font, size = f:GetFont()
        assertEqual(font, "Fonts\\FRIZQT__.TTF")
        assertEqual(size, 20)
        assertEqual(select(2, env.GetChatWindowInfo(1)), 20)
        assertEqual(select(2, env.FCF_GetChatWindowInfo(1)), 20)
        assertEqual(w:Snapshot().frames[1].font, 20)
        assertEqual(w:Snapshot().windows[1].font, 20)
    end)

    Test.it("GetChatWindowInfo works for an inactive window", function(t)
        local w = t.NewWorld()
        local env = w.env
        local name, size, r, g, b, a, shown, locked, docked = env.GetChatWindowInfo(7)
        assertEqual(name, "Chat 7")
        assertEqual(size, 18)
        assertEqual(r, 0); assertEqual(g, 0); assertEqual(b, 0); assertEqual(a, 0.25)
        assertEqual(shown, false)
        assertEqual(locked, false)
        assertNil(docked)
    end)
end)
