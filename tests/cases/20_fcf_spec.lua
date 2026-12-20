-- 20_fcf_spec.lua
-- Daemon-facing FCF_* chat window management, modelled on live 12.1.7
-- Mainline/FloatingChatFrame.lua + Shared/FloatingChatFrame.lua.

local LIVE_DEFAULT_GROUPS = {
    "SAY", "YELL", "GUILD", "WHISPER", "BN_WHISPER", "PARTY", "PARTY_LEADER", "CHANNEL",
}

Test.describe("Mock: FCF_OpenNewWindow (live allocation + defaults)", function()
    Test.it("allocates the lowest free index above reserved, names it and docks/selects it", function(t)
        local w = t.NewWorld()
        local env = w.env
        local before = w:Snapshot()
        local frame, idx = env.FCF_OpenNewWindow("Trade")
        assertEqual(idx, 3)
        assertEqual(frame, env.ChatFrame3)
        assertEqual(frame:GetID(), 3)
        assertEqual(frame.name, "Trade")
        assertEqual(env.ChatFrame3Tab:GetText(), "Trade")
        assertEqual(env.GetChatWindowInfo(3), "Trade")
        assertEqual(env.GetChatWindowName(3), "Trade")
        local snap = w:Snapshot()
        assertTrue(snap.frames[3].shown)
        assertTrue(snap.frames[3].docked)
        assertEqual(snap.frames[3].dockPosition, 3)
        assertEqual(snap.windows[3].dockIndex, 3)
        assertEqual(snap.selectedDock, 3, "FCF_OpenNewWindow selects the new tab in the dock")
        assertEqual(snap.nextOpenIndex, 4)
        assertListEqual(snap.active, { 1, 2, 3 })
        assertListEqual(snap.dock, { 1, 2, 3 })
        assertEqual(env.FCF_GetNumActiveChatFrames(), 3)
        assertEqual(snap.frames[3].locked, true, "docking locks the frame in live (FCF_DockFrame -> FCF_SetLocked)")
        assertListEqual(snap.frames[1].messages, before.frames[1].messages, "General must be untouched")
        assertListEqual(snap.frames[1].channels, before.frames[1].channels)
    end)

    Test.it("adds the exact live default message groups when noDefaultChannels is not set", function(t)
        local w = t.NewWorld()
        local env = w.env
        local frame = env.FCF_OpenNewWindow("Trade")
        assertListEqual(frame.messageTypeList, LIVE_DEFAULT_GROUPS)
        assertListEqual({ env.GetChatWindowMessages(3) }, LIVE_DEFAULT_GROUPS)
        assertListEqual({ env.GetChatWindowChannels(3) }, {})
        assertListEqual(frame.channelList, {})
    end)

    Test.it("noDefaultChannels=true leaves the new tab without client default groups", function(t)
        local w = t.NewWorld()
        local env = w.env
        local frame = env.FCF_OpenNewWindow("Raid", true)
        assertEqual(frame.name, "Raid")
        assertListEqual(frame.messageTypeList, {})
        assertListEqual({ env.GetChatWindowMessages(3) }, {})
        assertListEqual({ env.GetChatWindowChannels(3) }, {})
        assertListEqual(frame.channelList, {})
        assertEqual(env.GetChatWindowInfo(3), "Raid")
        assertTrue(w.state.windows[3].shown)
        assertEqual(w.state.windows[3].docked, 3)
    end)

    Test.it("nil or empty name falls back to the 'Chat N' template", function(t)
        local w = t.NewWorld()
        local env = w.env
        local f1 = env.FCF_OpenNewWindow(nil, true)
        assertEqual(f1.name, "Chat 3")
        assertEqual(env.ChatFrame3Tab:GetText(), "Chat 3")
        local f2 = env.FCF_OpenNewWindow("", true)
        assertEqual(f2.name, "Chat 4")
        assertEqual(env.GetChatWindowInfo(4), "Chat 4")
    end)

    Test.it("never reuses a reserved index even if a higher window is already active", function(t)
        local w = t.NewWorld({
            windows = {
                [5] = { name = "Trade", shown = true, docked = 3, messages = { "SAY" } },
            },
        })
        local env = w.env
        local snap = w:Snapshot()
        assertListEqual(snap.active, { 1, 2, 5 })
        assertListEqual(snap.dock, { 1, 2, 5 })
        assertEqual(snap.nextOpenIndex, 3, "lowest free non-reserved index wins")
        local f, idx = env.FCF_OpenNewWindow("Raid", true)
        assertEqual(idx, 3)
        assertEqual(f.name, "Raid")
        assertEqual(w:FCF_GetNextOpenChatWindowIndex(), 4)
        local f2, idx2 = env.FCF_OpenNewWindow("Loot", true)
        assertEqual(idx2, 4)
        assertEqual(w:FCF_GetNextOpenChatWindowIndex(), 6, "1,2 reserved; 3,4,5 active -> next is 6")
        local f3, idx3 = env.FCF_OpenNewWindow("Guild", true)
        assertEqual(idx3, 6)
        local s2 = w:Snapshot()
        assertListEqual(s2.dock, { 1, 2, 5, 3, 4, 6 }, "new tabs are appended to the end of the dock")
        assertEqual(s2.windows[5].messages[1], "SAY", "pre-existing tab untouched")
    end)

    Test.it("with 3 reserved windows, Voice stays reserved and new tabs start at 4", function(t)
        local w = t.NewWorld({ reservedWindows = 3 })
        local env = w.env
        local voiceBefore = w:Snapshot().frames[3]
        local f, idx = env.FCF_OpenNewWindow("Trade", true)
        assertEqual(idx, 4)
        assertEqual(f, env.ChatFrame4)
        local s = w:Snapshot()
        assertListEqual(s.dock, { 1, 2, 3, 4 })
        assertListEqual(s.active, { 1, 2, 3, 4 })
        assertEqual(s.frames[3].name, "Voice")
        assertListEqual(s.frames[3].messages, voiceBefore.messages)
        assertListEqual(s.frames[3].channels, voiceBefore.channels)
        assertEqual(env.FCF_GetNextOpenChatWindowIndex(), 5)
    end)

    Test.it("fills all the way to MaxChatWindows and then reports full without throwing", function(t)
        local w = t.NewWorld()
        local env = w.env
        local generalBefore = w:Snapshot().frames[1]
        for i = 3, 10 do
            local f, idx = env.FCF_OpenNewWindow("Tab " .. i, true)
            assertNotNil(f)
            assertEqual(idx, i)
        end
        local snap = w:Snapshot()
        assertListEqual(snap.active, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
        assertListEqual(snap.dock, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
        assertEqual(env.FCF_GetNumActiveChatFrames(), 10)
        assertFalse(env.FCF_CanOpenNewWindow())
        assertNil(env.FCF_GetNextOpenChatWindowIndex())
        local overflow, overflowIdx = env.FCF_OpenNewWindow("Overflow", true)
        assertNil(overflow)
        assertNil(overflowIdx)
        assertListEqual(w:Snapshot().frames[1].messages, generalBefore.messages)
    end)
end)

Test.describe("Mock: FCF_Close (hide + clear, never merge into General)", function()
    local function seeded(t)
        return t.NewWorld({
            generalMessages = { "SAY", "LOOT" },
            generalChannels = { "General" },
            channels = { "General", "Trade" },
            windows = {
                [3] = {
                    name = "Trade", shown = true, docked = 3,
                    messages = { "SAY", "GUILD", "CHANNEL" },
                    channels = { "General", "Trade" },
                },
            },
        })
    end

    Test.it("hides, undocks and clears the tab without merging its chats into General", function(t)
        local w = seeded(t)
        local env = w.env
        local before = w:Snapshot()
        local f = env.ChatFrame3
        env.FCF_SelectDockFrame(f)
        assertEqual(w:Snapshot().selectedDock, 3)

        env.FCF_Close(f)

        local after = w:Snapshot()
        assertListEqual(after.active, { 1, 2 })
        assertNil(env.FCF_IsChatWindowIndexActive(3))
        assertFalse(after.frames[3].shown)
        assertFalse(f:IsShown())
        assertFalse(env.ChatFrame3Tab:IsShown())
        assertFalse(after.frames[3].docked)
        assertNil(f.isDocked)
        assertNil(after.frames[3].dockPosition)
        assertListEqual(after.frames[3].messages, {})
        assertListEqual(after.frames[3].channels, {})
        assertListEqual(after.windows[3].messages, {})
        assertListEqual(after.windows[3].channels, {})
        assertEqual(after.windows[3].shown, false)
        assertNil(after.windows[3].dockIndex)
        assertListEqual(after.dock, { 1, 2 })
        assertEqual(after.nextOpenIndex, 3)
        assertEqual(after.selectedDock, 1, "closing the selected tab selects the first remaining docked tab")

        -- The whole point: unlike FCF_PopInWindow, nothing is merged into General.
        assertListEqual(after.frames[1].messages, before.frames[1].messages, "General messages must be unchanged by FCF_Close")
        assertListEqual(after.frames[1].channels, before.frames[1].channels)
        assertListEqual(after.windows[1].messages, before.windows[1].messages)
        assertListEqual(after.windows[1].channels, before.windows[1].channels)
        assertDeepEqual(after.frames[1], before.frames[1])
    end)

    Test.it("the freed index can be reused with a clean slate (no stale name/messages/channels)", function(t)
        local w = seeded(t)
        local env = w.env
        env.FCF_Close(env.ChatFrame3)
        local f2, idx = env.FCF_OpenNewWindow("Loot", true)
        assertEqual(idx, 3)
        assertEqual(f2, env.ChatFrame3)
        local s = w:Snapshot()
        assertEqual(s.frames[3].name, "Loot")
        assertEqual(s.frames[3].tab, "Loot")
        assertListEqual(s.frames[3].messages, {})
        assertListEqual(s.frames[3].channels, {})
        assertListEqual(s.windows[3].messages, {})
        assertListEqual(s.windows[3].channels, {})
        assertTrue(s.frames[3].shown)
        assertTrue(s.frames[3].docked)
        assertEqual(s.frames[3].dockPosition, 3)
        assertListEqual(s.dock, { 1, 2, 3 })
        assertListEqual(s.active, { 1, 2, 3 })
        assertEqual(s.selectedDock, 3)
    end)

    Test.it("closing DEFAULT_CHAT_FRAME is a no-op", function(t)
        local w = seeded(t)
        local env = w.env
        local before = w:Snapshot()
        env.FCF_Close(env.ChatFrame1)
        assertDeepEqual(w:Snapshot(), before)
    end)

    Test.it("closing an already hidden window is harmless", function(t)
        local w = t.NewWorld()
        local before = w:Snapshot()
        local f = w.env.ChatFrame6
        w.env.FCF_Close(f)
        local after = w:Snapshot()
        assertListEqual(after.active, before.active)
        assertListEqual(after.dock, before.dock)
        assertListEqual(after.frames[6].messages, {})
        assertFalse(after.frames[6].shown)
    end)

    Test.it("FCF_Close handles an undocked floating window as well", function(t)
        local w = t.NewWorld({
            windows = { [4] = { name = "Floater", shown = true, messages = { "SAY" }, channels = { "General" } } },
        })
        local env = w.env
        local f = env.ChatFrame4
        assertTrue(w:Snapshot().frames[4].shown)
        assertFalse(w:Snapshot().frames[4].docked)
        env.FCF_Close(f)
        local s = w:Snapshot()
        assertFalse(s.frames[4].shown)
        assertFalse(s.frames[4].docked)
        assertListEqual(s.frames[4].messages, {})
        assertListEqual(s.frames[4].channels, {})
        assertListEqual(s.windows[4].messages, {})
        assertListEqual(s.windows[4].channels, {})
        assertEqual(s.nextOpenIndex, 3)
    end)
end)

Test.describe("Mock: FCF_PopInWindow (merge into General, then close)", function()
    Test.it("merges messages and channels into General before closing the tab", function(t)
        local w = t.NewWorld({
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            channels = { "General", "Trade", "LocalDefense" },
            windows = {
                [3] = {
                    name = "Trade", shown = true, docked = 3,
                    messages = { "SAY", "GUILD", "CHANNEL" },
                    channels = { "General", "Trade" },
                },
            },
        })
        local env = w.env
        local f = env.ChatFrame3
        env.FCF_PopInWindow(f)
        assertNil(env.FCF_IsChatWindowIndexActive(3))
        assertListEqual(env.ChatFrame1.messageTypeList, { "SAY", "GUILD", "CHANNEL" })
        assertListEqual(env.ChatFrame1.channelList, { "General", "Trade" })
        assertListEqual({ env.GetChatWindowMessages(1) }, { "SAY", "GUILD", "CHANNEL" })
        assertListEqual({ env.GetChatWindowChannels(1) }, { "General", 1, "Trade", 2 })
        local s = w:Snapshot()
        assertListEqual(s.windows[3].messages, {}, "source tab is cleared after merging")
        assertListEqual(s.windows[3].channels, {})
        assertListEqual(s.dock, { 1, 2 })
        assertListEqual(s.active, { 1, 2 })
        assertEqual(s.nextOpenIndex, 3)
    end)

    Test.it("FCF_PopInWindow on DEFAULT_CHAT_FRAME is a no-op", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY" }, generalChannels = { "General" } })
        local before = w:Snapshot()
        w.env.FCF_PopInWindow(w.env.ChatFrame1)
        assertDeepEqual(w:Snapshot(), before)
    end)
end)

Test.describe("Mock: docking (FCF_DockFrame / FCF_UnDockFrame / FCF_SelectDockFrame)", function()
    Test.it("tracks dock order, persisted dock indexes and selection", function(t)
        local w = t.NewWorld({
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            channels = { "General", "Trade" },
            windows = {
                [3] = { name = "Trade", shown = true, messages = { "SAY" } },
                [4] = { name = "Raid", shown = true, messages = { "RAID" } },
            },
        })
        local env = w.env
        local snap = w:Snapshot()
        assertListEqual(snap.active, { 1, 2, 3, 4 }, "shown undocked windows are active")
        assertListEqual(snap.dock, { 1, 2 })
        assertEqual(snap.nextOpenIndex, 5, "3 and 4 are active so 5 is the next free index")

        env.FCF_SelectDockFrame(env.ChatFrame3)
        assertEqual(env.SELECTED_DOCK_FRAME, env.ChatFrame3)
        assertEqual(w.state.dock.selected, env.ChatFrame3)

        env.FCF_DockFrame(env.ChatFrame3, 3, true)
        local s2 = w:Snapshot()
        assertListEqual(s2.dock, { 1, 2, 3 })
        assertTrue(s2.frames[3].docked)
        assertEqual(s2.frames[3].dockPosition, 3)
        assertEqual(s2.windows[3].dockIndex, 3)
        assertEqual(s2.selectedDock, 3)
        assertTrue(s2.frames[3].locked)

        env.FCF_DockFrame(env.ChatFrame4, 2)
        local s3 = w:Snapshot()
        assertListEqual(s3.dock, { 1, 4, 2, 3 }, "FCF_DockFrame(frame, index) inserts at index")
        assertEqual(s3.frames[4].dockPosition, 2)
        assertEqual(s3.windows[4].dockIndex, 2)
        assertEqual(s3.windows[2].dockIndex, 3, "FCF_SaveDock renumbers persisted dock order")
        assertEqual(s3.windows[3].dockIndex, 4)

        env.FCF_SelectDockFrame(env.ChatFrame4)
        assertEqual(w:Snapshot().selectedDock, 4)
        env.FCF_UnDockFrame(env.ChatFrame4)
        local s4 = w:Snapshot()
        assertListEqual(s4.dock, { 1, 2, 3 })
        assertFalse(s4.frames[4].docked)
        assertNil(s4.windows[4].dockIndex)
        assertEqual(s4.selectedDock, 1, "undocking the selected frame selects the first remaining docked tab")
        assertEqual(env.SELECTED_DOCK_FRAME, env.ChatFrame4, "live FCF_UnDockFrame does not clear SELECTED_DOCK_FRAME")
    end)

    Test.it("FCF_UnDockFrame on the default frame or an undocked frame is a no-op", function(t)
        local w = t.NewWorld({ windows = { [3] = { name = "Trade", shown = true, messages = { "SAY" } } } })
        local env = w.env
        local before = w:Snapshot()
        env.FCF_UnDockFrame(env.ChatFrame1)
        assertDeepEqual(w:Snapshot(), before)
        env.FCF_UnDockFrame(env.ChatFrame3)
        assertDeepEqual(w:Snapshot(), before)
        env.FCF_DockFrame(env.ChatFrame3, nil, nil)
        local s = w:Snapshot()
        assertListEqual(s.dock, { 1, 2, 3 })
        assertEqual(s.frames[3].dockPosition, 3)
    end)

    Test.it("FCF_IsChatWindowIndexActive covers shown undocked and docked hidden frames", function(t)
        local w = t.NewWorld({
            windows = {
                [3] = { name = "Floating", shown = true, docked = false, messages = { "SAY" } },
                [4] = { name = "DockedHidden", shown = false, docked = 3, messages = { "GUILD" } },
            },
        })
        local env = w.env
        local snap = w:Snapshot()
        assertListEqual(snap.active, { 1, 2, 3, 4 })
        assertTrue(env.FCF_IsChatWindowIndexActive(3), "shown undocked counts as active")
        assertEqual(env.FCF_IsChatWindowIndexActive(4), 1,
            "docked counts as active even when shown=false; live returns numeric isDocked=1")
        assertEqual(env.FCF_GetNextOpenChatWindowIndex(), 5)
        assertNil(env.FCF_IsChatWindowIndexActive(5))
    end)

    Test.it("a closed ChatFrame3 is not reused while index 3 is reserved (reserved=3)", function(t)
        local w = t.NewWorld({ reservedWindows = 3 })
        local env = w.env
        env.FCF_Close(env.ChatFrame3)
        assertNil(env.FCF_IsChatWindowIndexActive(3))
        assertEqual(env.FCF_GetNextOpenChatWindowIndex(), 4, "allocation loop starts at reserved+1 regardless")
        local f, idx = env.FCF_OpenNewWindow("Trade", true)
        assertEqual(idx, 4)
        assertNotNil(f)
    end)

    Test.it("FCF_IterateActiveChatWindows visits active windows in index order and honours early break", function(t)
        local w = t.NewWorld({
            windows = {
                [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY" } },
                [5] = { name = "Raid", shown = true, docked = 4, messages = { "RAID" } },
            },
        })
        local env = w.env
        local visited = {}
        env.FCF_IterateActiveChatWindows(function(frame, index)
            visited[#visited + 1] = { index = index, name = frame:GetName() }
        end)
        assertDeepEqual(visited, {
            { index = 1, name = "ChatFrame1" },
            { index = 2, name = "ChatFrame2" },
            { index = 3, name = "ChatFrame3" },
            { index = 5, name = "ChatFrame5" },
        })
        local visited2 = {}
        env.FCF_IterateActiveChatWindows(function(frame, index)
            visited2[#visited2 + 1] = index
            if index == 2 then return true end
        end)
        assertListEqual(visited2, { 1, 2 }, "returning true breaks the iteration")
        assertEqual(env.FCF_GetNumActiveChatFrames(), 4)
    end)
end)
