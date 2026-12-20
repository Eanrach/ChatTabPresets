-- 30_events_timers_ui_spec.lua
-- Event dispatch, EventRegistry, C_Timer, combat state, StaticPopup and the
-- minimal headless widget layer.

Test.describe("Mock: event frames (RegisterEvent / SetScript / TriggerEvent)", function()
    Test.it("delivers game events to registered frames in registration order with args", function(t)
        local w = t.NewWorld()
        local env = w.env
        local order = {}
        local f1 = env.CreateFrame("Frame", "ProbeFrameOne", env.UIParent)
        local f2 = env.CreateFrame("Frame", nil, env.UIParent)
        f1:RegisterEvent("PROBE_EVENT")
        f2:RegisterEvent("PROBE_EVENT")
        f2:RegisterEvent("OTHER_EVENT")
        f1:SetScript("OnEvent", function(self, event, a, b)
            order[#order + 1] = "f1:" .. event .. ":" .. tostring(a) .. ":" .. tostring(b)
            assertEqual(self, f1)
        end)
        f2:SetScript("OnEvent", function(self, event, a, b)
            order[#order + 1] = "f2:" .. event .. ":" .. tostring(a) .. ":" .. tostring(b)
        end)
        w:FireEvent("PROBE_EVENT", 5, "x")
        assertListEqual(order, { "f1:PROBE_EVENT:5:x", "f2:PROBE_EVENT:5:x" })
        assertEqual(env.ProbeFrameOne, f1, "named frames are exposed as globals like WoW")
        order = {}
        w:FireEvent("OTHER_EVENT", 1, 2)
        assertListEqual(order, { "f2:OTHER_EVENT:1:2" })
    end)

    Test.it("UnregisterEvent / UnregisterAllEvents stop delivery", function(t)
        local w = t.NewWorld()
        local env = w.env
        local hits = 0
        local f = env.CreateFrame("Frame", nil, env.UIParent)
        f:RegisterEvent("E1")
        f:RegisterEvent("E2")
        f:SetScript("OnEvent", function() hits = hits + 1 end)
        assertTrue(f:IsEventRegistered("E1"))
        assertTrue(f:IsEventRegistered("E2"))
        f:UnregisterEvent("E1")
        assertFalse(f:IsEventRegistered("E1"))
        w:FireEvent("E1"); w:FireEvent("E2")
        assertEqual(hits, 1)
        f:UnregisterAllEvents()
        assertFalse(f:IsEventRegistered("E2"))
        w:FireEvent("E2")
        assertEqual(hits, 1)
    end)

    Test.it("supports direct OnEvent fields and the global TriggerEvent()", function(t)
        local w = t.NewWorld()
        local env = w.env
        local got
        local f = env.CreateFrame("Frame", nil, env.UIParent)
        f.OnEvent = function(self, event, value) got = { event = event, value = value, self = self } end
        f:RegisterEvent("DIRECT_EVENT")
        env.TriggerEvent("DIRECT_EVENT", 42)
        assertNotNil(got)
        assertEqual(got.event, "DIRECT_EVENT")
        assertEqual(got.value, 42)
        assertEqual(got.self, f)
    end)

    Test.it("HookScript runs the original script and then the hook with the same args", function(t)
        local w = t.NewWorld()
        local env = w.env
        local calls = {}
        local b = env.CreateFrame("Button", nil, env.UIParent)
        b:SetScript("OnClick", function(self, button) calls[#calls + 1] = "orig:" .. tostring(button) end)
        b:HookScript("OnClick", function(self, button) calls[#calls + 1] = "hook:" .. tostring(button) end)
        b:Click("RightButton")
        assertListEqual(calls, { "orig:RightButton", "hook:RightButton" })
    end)
end)

Test.describe("Mock: EventRegistry", function()
    Test.it("RegisterCallback receives (owner, ...) and unregisters per owner", function(t)
        local w = t.NewWorld()
        local er = w.env.EventRegistry
        local owner = {}
        local got = {}
        er:RegisterCallback("Custom.Changed", function(o, a, b)
            got[#got + 1] = { isOwner = o == owner, a = a, b = b }
        end, owner)
        assertTrue(er:IsCallbackRegistered("Custom.Changed", owner))
        er:TriggerEvent("Custom.Changed", "A", 2)
        assertDeepEqual(got, { { isOwner = true, a = "A", b = 2 } })
        -- Game events delivered via FireEvent also reach callbacks.
        w:FireEvent("Custom.Changed", "B", 3)
        assertDeepEqual(got[2], { isOwner = true, a = "B", b = 3 })
        er:UnregisterCallback("Custom.Changed", owner)
        assertFalse(er:IsCallbackRegistered("Custom.Changed", owner))
        er:TriggerEvent("Custom.Changed", "C", 4)
        assertEqual(#got, 2)
    end)

    Test.it("RegisterFrameEventAndCallback and UnregisterAllCallbacks work", function(t)
        local w = t.NewWorld()
        local er = w.env.EventRegistry
        local got = {}
        local cb = function(a, b) got[#got + 1] = tostring(a) .. ":" .. tostring(b) end
        er:RegisterFrameEventAndCallback("Custom.FrameEvent", cb)
        er:TriggerEvent("Custom.FrameEvent", 1, "x")
        assertListEqual(got, { "1:x" })
        w:FireEvent("Custom.FrameEvent", 2, "y")
        assertListEqual(got, { "1:x", "2:y" })
        er:UnregisterFrameEventAndCallback("Custom.FrameEvent", cb)
        er:TriggerEvent("Custom.FrameEvent", 3, "z")
        assertEqual(#got, 2)

        local owner = {}
        local hits = 0
        er:RegisterCallback("Custom.One", function() hits = hits + 1 end, owner)
        er:RegisterCallback("Custom.Two", function() hits = hits + 1 end, owner)
        er:UnregisterAllCallbacks(owner)
        er:TriggerEvent("Custom.One"); er:TriggerEvent("Custom.Two")
        assertEqual(hits, 0)
    end)
end)

Test.describe("Mock: C_Timer and GetTime", function()
    Test.it("C_Timer.After runs only once the delay has elapsed", function(t)
        local w = t.NewWorld()
        local env = w.env
        local log = {}
        env.C_Timer.After(2, function() log[#log + 1] = "two@" .. tostring(env.GetTime()) end)
        env.C_Timer.After(1, function() log[#log + 1] = "one@" .. tostring(env.GetTime()) end)
        assertEqual(env.GetTime(), 0)
        w:AdvanceTime(0.5)
        assertEqual(#log, 0)
        assertEqual(env.GetTime(), 0.5)
        w:AdvanceTime(0.5)
        assertListEqual(log, { "one@1" })
        assertEqual(env.GetTime(), 1)
        w:AdvanceTime(0.5)
        assertListEqual(log, { "one@1" })
        w:AdvanceTime(0.5)
        assertListEqual(log, { "one@1", "two@2" })
        w:AdvanceTime(5)
        assertEqual(#log, 2)
    end)

    Test.it("timers scheduled from inside a callback run at their own time, in order", function(t)
        local w = t.NewWorld()
        local env = w.env
        local log = {}
        env.C_Timer.After(1, function()
            log[#log + 1] = "first@" .. tostring(env.GetTime())
            env.C_Timer.After(0.5, function() log[#log + 1] = "nested@" .. tostring(env.GetTime()) end)
        end)
        env.C_Timer.After(2, function() log[#log + 1] = "second@" .. tostring(env.GetTime()) end)
        w:AdvanceTime(2)
        assertListEqual(log, { "first@1", "nested@1.5", "second@2" })
        assertEqual(env.GetTime(), 2)
    end)

    Test.it("NewTimer can be cancelled before it fires", function(t)
        local w = t.NewWorld()
        local env = w.env
        local hits = 0
        local handle = env.C_Timer.NewTimer(1, function() hits = hits + 1 end)
        assertNotNil(handle)
        assertTrue(type(handle.Cancel) == "function")
        handle:Cancel()
        w:AdvanceTime(5)
        assertEqual(hits, 0)
        local handle2 = env.C_Timer.NewTimer(1, function() hits = hits + 10 end)
        w:AdvanceTime(1)
        assertEqual(hits, 10)
        assertTrue(handle2:IsCancelled() == false)
    end)

    Test.it("NewTicker repeats at the interval and stops after `iterations` or Cancel", function(t)
        local w = t.NewWorld()
        local env = w.env
        local ticks = {}
        local handle = env.C_Timer.NewTicker(1, function() ticks[#ticks + 1] = env.GetTime() end, 3)
        w:AdvanceTime(5)
        assertListEqual(ticks, { 1, 2, 3 })
        local count = 0
        local infinite = env.C_Timer.NewTicker(2, function() count = count + 1 end)
        w:AdvanceTime(4)
        assertEqual(count, 2)
        infinite:Cancel()
        w:AdvanceTime(10)
        assertEqual(count, 2)
        assertNotNil(handle)
    end)

    Test.it("FlushTimers runs pending timers chronologically (including far-future ones)", function(t)
        local w = t.NewWorld()
        local env = w.env
        local log = {}
        env.C_Timer.After(10, function() log[#log + 1] = "ten@" .. env.GetTime() end)
        env.C_Timer.After(3, function() log[#log + 1] = "three@" .. env.GetTime() end)
        local ran = w:FlushTimers()
        assertEqual(ran, 2)
        assertListEqual(log, { "three@3", "ten@10" })
        assertEqual(env.GetTime(), 10)
    end)
end)

Test.describe("Mock: combat state, StaticPopup and headless widgets", function()
    Test.it("SetCombat toggles InCombatLockdown and fires the regen events on transitions only", function(t)
        local w = t.NewWorld()
        local env = w.env
        local events = {}
        local f = env.CreateFrame("Frame", nil, env.UIParent)
        f:RegisterEvent("PLAYER_REGEN_DISABLED")
        f:RegisterEvent("PLAYER_REGEN_ENABLED")
        f:SetScript("OnEvent", function(self, event) events[#events + 1] = event end)
        assertFalse(env.InCombatLockdown())
        assertFalse(env.UnitAffectingCombat("player"))
        assertTrue(w:SetCombat(true))
        assertTrue(env.InCombatLockdown())
        assertTrue(env.UnitAffectingCombat("player"))
        assertListEqual(events, { "PLAYER_REGEN_DISABLED" })
        assertFalse(w:SetCombat(true), "no state change -> no event")
        assertListEqual(events, { "PLAYER_REGEN_DISABLED" })
        assertTrue(w:SetCombat(false))
        assertFalse(env.InCombatLockdown())
        assertListEqual(events, { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" })
        assertEqual(w:Snapshot().combat, false)
        w:SetCombat(true)
        assertEqual(w:Snapshot().combat, true)
    end)

    Test.it("StaticPopup_Show records data/text and Accept/Cancel invoke dialog callbacks", function(t)
        local w = t.NewWorld()
        local env = w.env
        local accepted, cancelled
        env.StaticPopupDialogs["PROBE_DIALOG"] = {
            text = "Hello %s",
            button1 = "Yes",
            button2 = "No",
            OnAccept = function(self, data)
                accepted = { which = self.which, text = self.text, textArg = self.textArg, data = data, selfData = self.data }
            end,
            OnCancel = function(self, data)
                cancelled = { which = self.which, data = data }
            end,
        }
        local payload = { foo = "bar" }
        local p = env.StaticPopup_Show("PROBE_DIALOG", "World", nil, payload)
        assertNotNil(p)
        assertEqual(p.which, "PROBE_DIALOG")
        assertEqual(p.textArg, "World")
        assertEqual(env.StaticPopup_Visible("PROBE_DIALOG"), p)
        assertNotNil(w:GetActivePopup("PROBE_DIALOG"))
        assertEqual(w:AcceptPopup("PROBE_DIALOG"), true)
        assertNil(env.StaticPopup_Visible("PROBE_DIALOG"))
        assertNotNil(accepted)
        assertEqual(accepted.which, "PROBE_DIALOG")
        assertEqual(accepted.textArg, "World")
        assertEqual(accepted.data, payload)
        assertEqual(accepted.selfData, payload)
        assertEqual(accepted.text, "Hello %s", "StaticPopup_Show itself does not format text; the popup frame does")

        env.StaticPopup_Show("PROBE_DIALOG", "Again", nil, payload)
        assertEqual(w:CancelPopup("PROBE_DIALOG"), true)
        assertNotNil(cancelled)
        assertEqual(cancelled.which, "PROBE_DIALOG")
        assertEqual(cancelled.data, payload)
        assertEqual(#w:GetPopupHistory("PROBE_DIALOG"), 2)
        assertEqual(w:AcceptPopup("PROBE_DIALOG"), false, "nothing open")
        assertEqual(w:CancelPopup("PROBE_DIALOG"), false)
    end)

    Test.it("unknown StaticPopup_Show names raise (they would be addon bugs)", function(t)
        local w = t.NewWorld()
        local err = assertRaises(function() w.env.StaticPopup_Show("NO_SUCH_DIALOG") end)
        assertMatches(err, "unknown dialog")
    end)

    Test.it("CreateFrame widgets support names, scripts, text, textures and lenient unknown methods", function(t)
        local w = t.NewWorld()
        local env = w.env
        local f = env.CreateFrame("Frame", "ProbeWidget", env.UIParent)
        assertEqual(env.ProbeWidget, f)
        assertEqual(f:GetName(), "ProbeWidget")
        assertEqual(f:GetObjectType(), "Frame")
        assertEqual(f:GetParent(), env.UIParent)
        assertTrue(f:IsShown())
        f:Hide(); assertFalse(f:IsShown())
        f:Show(); assertTrue(f:IsShown())
        f:SetSize(300, 200)
        assertEqual(f:GetWidth(), 300); assertEqual(f:GetHeight(), 200)

        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        fs:SetText("hello")
        assertEqual(fs:GetText(), "hello")
        fs:SetTextColor(1, 0.5, 0)
        fs:SetFont("Fonts\\FRIZQT__.TTF", 16, "")
        local _, size = fs:GetFont()
        assertEqual(size, 16)

        local btn = env.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        btn:SetText("Apply")
        assertEqual(btn:GetText(), "Apply")
        local clicks = {}
        btn:SetScript("OnClick", function(self, mouseButton, down) clicks[#clicks + 1] = tostring(mouseButton) end)
        btn:Click()
        btn:Click("RightButton")
        assertListEqual(clicks, { "LeftButton", "RightButton" })

        local tex = f:CreateTexture(nil, "BACKGROUND")
        tex:SetColorTexture(0.1, 0.2, 0.3, 1)
        tex:SetPoint("TOPLEFT", f, "TOPLEFT")
        local normal = btn:GetNormalTexture()
        assertNotNil(normal)
        assertEqual(normal:GetObjectType(), "Texture")

        -- Unknown widget methods are headless no-ops and are logged for debugging.
        local before = w.state.unknownWidgetCalls.ProbeUnknownMethod or 0
        f:ProbeUnknownMethod("anything")
        assertEqual(w.state.unknownWidgetCalls.ProbeUnknownMethod or 0, before + 1)
    end)

    Test.it("UPDATE_CHAT_WINDOWS resynchronises Lua frame state from C-side window info", function(t)
        local w = t.NewWorld({ generalMessages = { "SAY" }, generalChannels = { "General" } })
        local env = w.env
        local f = env.ChatFrame1
        env.AddChatWindowMessages(1, "GUILD")
        env.AddChatWindowMessages(1, "LOOT")
        env.AddChatWindowChannel(1, "Trade")
        env.SetChatWindowName(1, "Renamed")
        env.SetChatWindowSize(1, 22)
        assertListEqual(f.messageTypeList, { "SAY" })
        assertListEqual(f.channelList, { "General" })
        w:FireEvent("UPDATE_CHAT_WINDOWS")
        assertListEqual(f.messageTypeList, { "SAY", "GUILD", "LOOT" })
        assertListEqual(f.channelList, { "General", "Trade" })
        assertListEqual(f.zoneChannelList, { 1, 2 })
        assertEqual(f.name, "Renamed")
        assertEqual(env.ChatFrame1Tab:GetText(), "Renamed")
        local _, fontSize = f:GetFont()
        assertEqual(fontSize, 22)
    end)

    Test.it("SetReservedWindows updates allocation floors and can activate the Voice tab", function(t)
        local w = t.NewWorld({ reservedWindows = 2 })
        assertEqual(w.env.FCF_GetNextOpenChatWindowIndex(), 3)
        w:SetReservedWindows(3, { activateVoice = true })
        local snap = w:Snapshot()
        assertEqual(w.env.C_ChatInfo.GetNumReservedChatWindows(), 3)
        assertEqual(snap.nextOpenIndex, 4)
        assertEqual(snap.frames[3].name, "Voice")
        assertTrue(snap.frames[3].shown)
        local _, idx = w.env.FCF_OpenNewWindow("Trade", true)
        assertEqual(idx, 4)
    end)

    Test.it("Snapshot reports selection/global state and worlds are fully isolated", function(t)
        local w1 = t.NewWorld()
        local w2 = t.NewWorld()
        assertNotEqual(w1.env.ChatFrame1, w2.env.ChatFrame1)
        assertNotEqual(w1.state, w2.state)
        w1.env.SomeTestGlobal = "only-w1"
        assertNil(w2.env.SomeTestGlobal)
        w1.env.ChatFrame1:AddMessageGroup("SKILL")
        assertTrue(w1.env.ChatFrame1:ContainsMessageGroup("SKILL"))
        assertFalse(w2.env.ChatFrame1:ContainsMessageGroup("SKILL"))
        local s1 = w1:Snapshot()
        assertListEqual(s1.active, { 1, 2 })
        assertListEqual(s1.dock, { 1, 2 })
        assertEqual(s1.selectedDock, 1)
        assertEqual(s1.selectedChat, 1)
        assertEqual(s1.selectedDockGlobal, 1)
        assertNil(s1.currentChatFrameId)
        assertEqual(s1.combat, false)
        assertListEqual(s1.joinedChannels, { "General", "Trade", "LocalDefense", "LookingForGroup" })
        assertEqual(s1.nextOpenIndex, 3)
    end)

    Test.it("chat message capture works for AddMessage and print", function(t)
        local w = t.NewWorld()
        local env = w.env
        env.DEFAULT_CHAT_FRAME:AddMessage("hello chat")
        env.print("hello", "print")
        local msgs = w:GetChatMessages()
        assertEqual(#msgs, 2)
        assertEqual(msgs[1].text, "hello chat")
        assertEqual(msgs[1].kind, "chat")
        assertEqual(msgs[2].text, "hello print")
        assertEqual(msgs[2].kind, "print")
        assertMatches(w:GetAllMessageText(), "hello chat")
        assertMatches(w:GetAllMessageText(), "hello print")
        w:ResetMessages()
        assertEqual(#w:GetChatMessages(), 0)
    end)
end)
