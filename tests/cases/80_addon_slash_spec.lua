-- 80_addon_slash_spec.lua
-- Slash commands (/ctp ...), ConfirmApplySaved and the reserved-window fallback.

local F = require("support.fixtures")

Test.describe("Addon: slash commands and ConfirmApplySaved", function()
    Test.it("registers SLASH_CHATTABPRESETS1/2 and a SlashCmdList handler after ADDON_LOADED", function(t)
        local h = t.NewAddon({ advance = 0 })
        local env = h.env
        assertEqual(env.SLASH_CHATTABPRESETS1, "/ctp")
        assertEqual(env.SLASH_CHATTABPRESETS2, "/chattabpresets")
        assertTrue(type(env.SlashCmdList["CHATTABPRESETS"]) == "function")
        assertEqual(h.ns.SLASH_COMMAND, "CHATTABPRESETS")
        -- RegisterSlash is idempotent.
        h.ns.RegisterSlash()
        h.ns.RegisterSlash()
        assertTrue(type(env.SlashCmdList["CHATTABPRESETS"]) == "function")
    end)

    Test.it("empty/config/options/open open the config UI; help and unknown commands print help", function(t)
        local h = t.NewAddon({ login = false })
        local ns, L = h.ns, h.ns.L
        for _, cmd in ipairs({ "", "config", "options", "open", "  CONFIG  " }) do
            ns.HandleSlash(cmd)
        end
        assertEqual(h.ui.openConfigCalls, 5)
        assertEqual(#h.ui.dialogs, 0)

        h.world:ResetMessages()
        ns.HandleSlash("help")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_HELP_TITLE)
        h.world:ResetMessages()
        ns.HandleSlash("definitely-not-a-command")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_HELP)
        assertNotMatches(h.world:GetAllMessageText(), L.CHAT_HELP_TITLE,
            "unknown commands print the help line only, not the help title")
    end)

    Test.it("status reports no config, then the saved revision / applied state / plan", function(t)
        local h = t.NewAddon({
            login = false,
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = { [3] = { name = "OldTab", shown = true, docked = 3, messages = { "SAY" } } },
            },
        })
        local ns, L = h.ns, h.ns.L
        ns.HandleSlash("status")
        assertMatches(h.world:GetAllMessageText(), L.CHAT_STATUS_HEADER)
        assertMatches(h.world:GetAllMessageText(), L.CHAT_STATUS_NO_CONFIG)

        ns.SaveConfig(F.config({ revision = 7, general = { messages = { "SAY" }, channels = { "General" } }, tabs = {} }))
        h.world:ResetMessages()
        ns.HandleSlash("status")
        local text = h.world:GetAllMessageText()
        assertTextContains(text, string.format(L.CHAT_STATUS_CONFIG_FMT, 0))
        assertTextContains(text, L.CHAT_STATUS_CHAR_NOT_APPLIED)
        assertTextContains(text, string.format(L.CHAT_STATUS_PLAN_FMT, 1, 0, 0))
        -- After an apply, status shows the applied revision.
        local res = ns.ApplyAndRecord(ns.GetValidSavedConfig())
        assertTrue(res.ok)
        h.world:ResetMessages()
        ns.HandleSlash("status")
        assertTextContains(h.world:GetAllMessageText(), string.format(L.CHAT_STATUS_CHAR_APPLIED_FMT, 1))
    end)

    Test.it("'apply' with no saved config shows an explicit error message", function(t)
        local h = t.NewAddon({ login = false })
        local ns, L = h.ns, h.ns.L
        ns.HandleSlash("apply")
        assertNotNil(h:Dialog())
        assertEqual(h:Dialog().title, L.CANNOT_APPLY_TITLE)
        assertMatches(h:Dialog().body, L.ERR_NO_CONFIG)
        assertNil(h:LastResult())
    end)

    Test.it("'apply' confirms via a dialog, then Apply now applies the saved revision", function(t)
        local config = F.config({
            revision = 3,
            general = { messages = { "SAY", "GUILD" }, channels = { "General" } },
            tabs = { { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "General" } } },
        })
        local h = t.NewAddon({ db = F.db(config), advance = 0 })
        local ns, L = h.ns, h.ns.L
        local before = h:Snapshot()
        ns.HandleSlash(" apply ")
        local d = h:Dialog()
        assertNotNil(d)
        assertEqual(d.title, L.ASK_APPLY_TITLE)
        assertListEqual({ d.buttons[1].text, d.buttons[2].text }, { L.BTN_APPLY_NOW, L.BTN_LATER })
        assertMatches(d.body, "Apply the saved preset to this character%.")
        assertNotMatches(d.body, "revision")
        assertDeepEqual(h:Snapshot(), before, "confirm dialog alone changes nothing")

        -- Later: nothing applied, nothing marked.
        h:ClickDialog(2)
        assertNil(h:Dialog())
        assertNil(ns.lastResult)
        assertDeepEqual(h:Snapshot(), before)
        assertNil(ns.GetCharacterState(false))

        -- Again, this time Apply now.
        ns.HandleSlash("apply")
        h:ClickDialog(1)
        local res = ns.lastResult
        assertNotNil(res)
        assertTrue(res.ok, tostring(res.error))
        assertEqual(res.revision, 3)
        local after = h:Snapshot()
        assertListEqual(after.frames[1].messages, { "SAY", "GUILD" })
        assertListEqual(after.frames[3].messages, { "SAY", "CHANNEL" })
        assertEqual(after.frames[3].name, "Trade")
        local state = ns.GetCharacterState(false)
        assertEqual(state.prompted, true)
        assertEqual(state.appliedRevision, 3)
    end)

    Test.it("the SlashCmdList entry dispatches to ns.HandleSlash", function(t)
        local h = t.NewAddon({ login = false })
        local ns = h.ns
        h:FireEvent("ADDON_LOADED", "ChatTabPresets", false)
        h.env.SlashCmdList["CHATTABPRESETS"]("config")
        assertEqual(h.ui.openConfigCalls, 1)
        h.world:ResetMessages()
        h.env.SlashCmdList["CHATTABPRESETS"]("help")
        assertMatches(h.world:GetAllMessageText(), ns.L.CHAT_HELP_TITLE)
    end)
end)

Test.describe("Addon: reserved window fallback", function()
    Test.it("DEFAULT_RESERVED_WINDOWS is 3 for 12.1.7 and is used when C_ChatInfo reports <= 0", function(t)
        local h = t.NewAddon({ login = false })
        local ns, env = h.ns, h.env
        assertEqual(ns.DEFAULT_RESERVED_WINDOWS, 3, "General / Combat Log / Voice are reserved in 12.1.7 mainline")
        assertEqual(ns.DEFAULT_MAX_CHAT_WINDOWS, 10)
        assertEqual(ns.GetReservedChatWindows(), 2, "runtime value still comes from C_ChatInfo in the mock")

        env.C_ChatInfo.GetNumReservedChatWindows = function() return 0 end
        assertEqual(ns.GetReservedChatWindows(), 3, "0/nil falls back to DEFAULT_RESERVED_WINDOWS")
        assertEqual(ns.GetMaxNewTabs(), 7)

        env.C_ChatInfo.GetNumReservedChatWindows = function() return nil end
        assertEqual(ns.GetReservedChatWindows(), 3)

        env.C_ChatInfo.GetNumReservedChatWindows = function() return 20 end
        assertEqual(ns.GetReservedChatWindows(), 10, "reserved is clamped to MaxChatWindows")
        assertEqual(ns.GetMaxNewTabs(), 0)
    end)

    Test.it("C_ChatInfo missing entirely falls back to 3 reserved windows", function(t)
        local h = t.NewAddon({ login = false })
        local ns, env = h.ns, h.env
        local saved = env.C_ChatInfo
        env.C_ChatInfo = nil
        assertEqual(ns.GetReservedChatWindows(), 3)
        env.C_ChatInfo = saved
        assertEqual(ns.GetReservedChatWindows(), 2)
    end)
end)
