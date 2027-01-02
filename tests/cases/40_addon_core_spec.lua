-- 40_addon_core_spec.lua
-- Addon loading/wiring, validation (scenario H), DB, extraction and planning.
-- Addon code runs inside the per-world mock environment (Harness), never in the
-- test runner's own Lua globals.

local F = require("support.fixtures")

local function noLogin(t, opts)
    opts = opts or {}
    opts.login = false
    return t.NewAddon(opts)
end

Test.describe("Addon: loading, TOC wiring and public API", function()
    Test.it("TOC declares Interface 120107, SavedVariables ChatTabPresetsDB and 5 Lua files in order", function(t)
        local meta, files = t.Harness.ReadTOC(t.Harness.ROOT .. "/addon/ChatTabPresets/ChatTabPresets.toc")
        assertEqual(meta.Interface, "120107")
        assertEqual(meta.SavedVariables, "ChatTabPresetsDB")
        assertEqual(meta.Version, "1.3.0", "v1.3 chat-settings release version")
        assertListEqual(files, { "Locales.lua", "Core.lua", "Apply.lua", "UI.lua", "Main.lua" })
    end)

    Test.it("loads every TOC file through local addonName, ns = ... and exposes ns on _G.ChatTabPresets", function(t)
        local h = noLogin(t)
        local ns = h.ns
        local env = h.env
        assertNotNil(ns, "ns table was not returned")
        assertEqual(env.ChatTabPresets, ns, "_G.ChatTabPresets must be the shared ns table")
        assertListEqual(h.loadedFiles, { "Locales.lua", "Core.lua", "Apply.lua", "UI.lua", "Main.lua" })
        assertEqual(ns.ADDON_NAME, "ChatTabPresets")
        local meta = t.Harness.ReadTOC(t.Harness.ROOT .. "/addon/ChatTabPresets/ChatTabPresets.toc")
        assertEqual(ns.VERSION, meta.Version, "ns.VERSION must match the TOC Version")
        assertEqual(ns.VERSION, "1.3.0")
        assertEqual(ns.SCHEMA_VERSION, 1)
        assertEqual(ns.L.ONBOARDING_TITLE, "Welcome to ChatTabPresets", "locale defaults to enUS in the mock")
        assertTrue(type(ns.L) == "table" and type(ns.L.ERR_NO_CONFIG) == "string")
    end)

    Test.it("exposes the public API functions named in the interface contract", function(t)
        local ns = noLogin(t).ns
        local names = {
            "InitDB", "EnsureDB", "HandleEvent", "OnStartupReady", "RunAutoFlow",
            "ShowOnboarding", "OnOnboardingExtract", "OnOnboardingManual", "OnOnboardingLater",
            "ShowCrossCharacterPrompt", "AskApplyAfterSave", "RequestApply", "ProcessPendingApply",
            "ConfirmApplySaved", "HandleSlash", "OnRegenEnabled",
            "GetValidSavedConfig", "SaveConfig", "ExtractCurrentLayout", "CreateInitialDraft",
            "GetApplyPlan", "ApplyConfig", "ApplyAndRecord", "MarkPrompted", "GetCharacterState",
            "GetCurrentUserTabs", "CloseChatWindow", "IsChatReadyForMutation", "IsProtectedTabName",
            "ValidateDraft", "GetMaxChatWindows", "GetReservedChatWindows", "GetCharacterKey",
            "BuildRollbackSnapshot", "RestoreBackup", "NormalizeSpec", "SetFrameSpec",
            "RecordApplied", "PrintStatus", "RegisterSlash", "IsChatReady",
            "IsChannelAvailableForPreset", "ProjectConfigToAvailableChannels",
            "CurrentLayoutMatchesSaved", "RecordAutoApplyChoice",
        }
        for _, name in ipairs(names) do
            assertTrue(type(ns[name]) == "function", "missing public API ns." .. name)
        end
    end)

    Test.it("Main.lua creates the event frame at load and registers all six events", function(t)
        local h = noLogin(t)
        local ns, env = h.ns, h.env
        assertNotNil(ns.eventFrame, "ns.eventFrame should be created when CreateFrame exists")
        assertEqual(ns.eventFrame, env.ChatTabPresetsEventFrame)
        for _, ev in ipairs({
            "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED",
            "SETTINGS_LOADED", "UPDATE_CHAT_WINDOWS",
        }) do
            assertTrue(ns.eventFrame:IsEventRegistered(ev), "event not registered: " .. ev)
        end
    end)

    Test.it("ADDON_LOADED initialises the DB and registers the /ctp slash command for this addon only", function(t)
        local h = noLogin(t)
        local ns, env = h.ns, h.env
        assertNil(ns.db)
        assertNil(env.ChatTabPresetsDB)
        h:FireEvent("ADDON_LOADED", "SomeOtherAddon", false)
        assertNil(ns.db, "other addons' ADDON_LOADED must be ignored")
        assertNil(env.SLASH_CHATTABPRESETS1)
        h:FireEvent("ADDON_LOADED", "ChatTabPresets", false)
        assertNotNil(ns.db)
        assertEqual(env.ChatTabPresetsDB, ns.db)
        assertEqual(ns.db.schemaVersion, 1)
        assertEqual(ns.db.onboardingDismissed, false)
        assertTrue(type(ns.db.characters) == "table")
        assertEqual(env.SLASH_CHATTABPRESETS1, "/ctp")
        assertEqual(env.SLASH_CHATTABPRESETS2, "/chattabpresets")
        assertTrue(type(env.SlashCmdList["CHATTABPRESETS"]) == "function")
        assertEqual(ns.SLASH_COMMAND, "CHATTABPRESETS")
    end)

    Test.it("loads UI.lua but tests can replace ns.UI with the headless fake", function(t)
        local h = t.NewAddon({ login = false })
        assertNotNil(h.realUI, "UI.lua should define ns.UI")
        assertTrue(type(h.realUI.ShowDialog) == "function")
        assertTrue(type(h.realUI.ShowMessage) == "function")
        assertTrue(type(h.realUI.OpenConfig) == "function")
        assertTrue(type(h.realUI.HideConfig) == "function")
        assertEqual(h.ns.UI, h.ui, "Harness swaps ns.UI for the fake by default")
        assertNotEqual(h.ui, h.realUI)
    end)
end)

Test.describe("Addon: validation and name rules (scenario H)", function()
    local L
    local function nsOf(t, opts)
        local h = noLogin(t, opts)
        L = h.ns.L
        return h.ns, h
    end

    Test.it("a valid draft passes, is normalised, and the input draft is not mutated", function(t)
        local ns = nsOf(t)
        local draft = {
            revision = 7,
            updatedAt = 99,
            general = {
                messages = { "SAY", "GUILD", "SAY", "NOT_A_GROUP", "", "LOOT" },
                channels = { " General ", "Trade", "General", "", 42 },
            },
            tabs = {
                { name = "  Trade  ", messages = { "SAY", "SAY", "BOGUS_GROUP" }, channels = { " Trade ", "Trade" } },
                { name = "Raid", messages = { "RAID" }, channels = {} },
            },
        }
        local ok, errors, normalized, warnings = ns.ValidateDraft(draft)
        assertTrue(ok, "valid config should pass: " .. table.concat(errors or {}, "; "))
        assertListEqual(errors, {})
        assertEqual(normalized.revision, 7)
        assertEqual(normalized.updatedAt, 99)
        assertListEqual(normalized.general.messages, { "SAY", "GUILD", "LOOT" }, "dedupe + drop unknown group in order")
        assertListEqual(normalized.general.channels, { "General", "Trade" }, "trim + dedupe channels")
        assertEqual(#normalized.tabs, 2)
        assertDeepEqual(normalized.tabs[1], { name = "Trade", messages = { "SAY" }, channels = { "Trade" } })
        assertDeepEqual(normalized.tabs[2], { name = "Raid", messages = { "RAID" }, channels = {} })
        assertTrue(type(warnings) == "table" and #warnings >= 2, "unknown groups should produce warnings")
        local joined = table.concat(warnings, "\n")
        assertMatches(joined, "NOT_A_GROUP")
        assertMatches(joined, "BOGUS_GROUP")
        -- input untouched
        assertListEqual(draft.general.messages, { "SAY", "GUILD", "SAY", "NOT_A_GROUP", "", "LOOT" })
        assertEqual(draft.tabs[1].name, "  Trade  ")
        assertListEqual(draft.general.channels, { " General ", "Trade", "General", "", 42 })
        assertListEqual(draft.tabs[1].messages, { "SAY", "SAY", "BOGUS_GROUP" })
    end)

    Test.it("missing/invalid structure reports the General-missing error", function(t)
        local ns = nsOf(t)
        local ok, errors = ns.ValidateDraft(nil)
        assertFalse(ok)
        assertEqual(errors[1], L.ERR_GENERAL_MISSING)
        ok, errors = ns.ValidateDraft({ tabs = {} })
        assertFalse(ok)
        assertEqual(errors[1], L.ERR_GENERAL_MISSING)
        ok, errors = ns.ValidateDraft({ general = "nope", tabs = {} })
        assertFalse(ok)
        assertEqual(errors[1], L.ERR_GENERAL_MISSING)
    end)

    Test.it("empty and whitespace-only tab names are rejected", function(t)
        local ns = nsOf(t)
        local ok, errors = ns.ValidateDraft(F.config({
            tabs = {
                { name = "", messages = {}, channels = {} },
                { name = "   ", messages = {}, channels = {} },
                { name = {}, messages = {}, channels = {} },
                { name = "Valid", messages = {}, channels = {} },
            },
        }))
        assertFalse(ok)
        assertEqual(#errors, 3, "three bad names -> three errors, Valid still accepted")
        assertEqual(errors[1], string.format(L.ERR_NAME_REQUIRED_FMT, 1))
        assertEqual(errors[2], string.format(L.ERR_NAME_REQUIRED_FMT, 2))
        assertEqual(errors[3], string.format(L.ERR_NAME_REQUIRED_FMT, 3))
    end)

    Test.it("names longer than 32 bytes are rejected; 32 bytes and UTF-8 boundaries are respected", function(t)
        local ns = nsOf(t)
        local function check(name, expectedOk)
            local ok, errors = ns.ValidateDraft(F.config({ tabs = { { name = name, messages = {}, channels = {} } } }))
            assertEqual(ok, expectedOk, string.format("name %q (#%d bytes) -> ok should be %s; errors=%s",
                name, #name, tostring(expectedOk), table.concat(errors or {}, " | ")))
            return errors
        end
        check(string.rep("A", 32), true)
        local errors = check(string.rep("A", 33), false)
        assertEqual(errors[1], string.format(L.ERR_NAME_TOO_LONG_FMT, string.rep("A", 33)))
        check(string.rep("汉", 10), true)   -- 30 bytes
        check(string.rep("汉", 11), false)  -- 33 bytes
        check("汉" .. string.rep("A", 30), false) -- 33 bytes
        check("  " .. string.rep("A", 32) .. "  ", true) -- trimmed to 32 bytes
    end)

    Test.it("reserved record keywords are rejected in tab names and reported with the keyword", function(t)
        local ns = nsOf(t)
        local cases = {
            { name = "Combat Log", keyword = "log" },
            { name = "History", keyword = "history" },
            { name = "Loot Log", keyword = "log" },
            { name = "Chat-Log", keyword = "log" },
            { name = "战斗记录", keyword = "记录" },
            { name = "Journal", keyword = "journal" },
        }
        for _, case in ipairs(cases) do
            local ok, errors = ns.ValidateDraft(F.config({
                tabs = { { name = case.name, messages = {}, channels = {} } },
            }))
            assertFalse(ok, "expected reserved name to be rejected: " .. case.name)
            assertEqual(errors[1], string.format(L.ERR_NAME_PROTECTED_FMT, case.name, case.keyword))
        end
    end)

    Test.it("ordinary names that merely contain the letters l-o-g are allowed (word-boundary rule)", function(t)
        local ns = nsOf(t)
        for _, name in ipairs({ "Catalogue", "Dialog", "Login", "Raid", "Trade", "General" }) do
            local ok, errors = ns.ValidateDraft(F.config({ tabs = { { name = name, messages = {}, channels = {} } } }))
            assertTrue(ok, "name should be allowed: " .. name .. " (" .. table.concat(errors or {}, "; ") .. ")")
        end
    end)

    Test.it("names containing | or control characters are rejected", function(t)
        local ns = nsOf(t)
        local badNames = { "Bad|Name", "|cff00ff00Colored", "Tab\tName", "Line\nBreak" }
        for _, name in ipairs(badNames) do
            local ok, errors = ns.ValidateDraft(F.config({ tabs = { { name = name, messages = {}, channels = {} } } }))
            assertFalse(ok, "expected invalid-char rejection for: " .. string.format("%q", name))
            assertEqual(errors[1], string.format(L.ERR_NAME_INVALID_FMT, ns.Trim(name)))
        end
    end)

    Test.it("duplicate tab names are rejected (exact and after trimming)", function(t)
        local ns = nsOf(t)
        local ok, errors = ns.ValidateDraft(F.config({
            tabs = {
                { name = "Trade", messages = { "SAY" }, channels = {} },
                { name = "Trade", messages = { "GUILD" }, channels = {} },
            },
        }))
        assertFalse(ok, "duplicate tab names must fail validation (product requirement)")
        assertEqual(#errors, 1, "one duplicate -> one error")
        assertEqual(errors[1], string.format(L.ERR_NAME_DUPLICATE_FMT, "Trade"))

        local ok2, errors2 = ns.ValidateDraft(F.config({
            tabs = {
                { name = "Trade", messages = {}, channels = {} },
                { name = "  Trade  ", messages = {}, channels = {} },
            },
        }))
        assertFalse(ok2, "duplicate names after trimming must also fail validation")
        assertEqual(#errors2, 1)
        assertEqual(errors2[1], string.format(L.ERR_NAME_DUPLICATE_FMT, "Trade"))
    end)

    Test.it("duplicate tab names are rejected case-insensitively (consistent with MakeUniqueTabName)", function(t)
        local ns = nsOf(t)
        local ok, errors = ns.ValidateDraft(F.config({
            tabs = {
                { name = "Trade", messages = {}, channels = {} },
                { name = "trade", messages = {}, channels = {} },
            },
        }))
        assertFalse(ok, "case-insensitive duplicate names should fail validation; MakeUniqueTabName uses lower-case keys")
        assertEqual(#errors, 1)
        assertEqual(errors[1], string.format(L.ERR_NAME_DUPLICATE_FMT, "trade"))
    end)

    Test.it("unknown message groups are dropped with warnings while fatal errors still fail", function(t)
        local ns = nsOf(t)
        local ok, errors, normalized, warnings = ns.ValidateDraft({
            general = {
                messages = { "SAY", "FUTURE_PATCH_GROUP", "LOOT" },
                channels = { "General" },
            },
            tabs = { { name = "History", messages = { "SAY", "ANOTHER_UNKNOWN" }, channels = {} } },
        })
        assertFalse(ok, "a protected tab name is still fatal")
        assertEqual(#errors, 1)
        assertEqual(errors[1], string.format(L.ERR_NAME_PROTECTED_FMT, "History", "history"))
        assertTrue(type(warnings) == "table" and #warnings >= 1)
        assertNotNil(normalized, "normalized config with warnings returned alongside fatal errors")
        assertListEqual(normalized.general.messages, { "SAY", "LOOT" })
    end)

    Test.it("the tab count limit is MaxChatWindows - reserved windows", function(t)
        local ns = nsOf(t)
        local function tabs(n)
            local out = {}
            for i = 1, n do out[i] = { name = "Tab" .. i, messages = {}, channels = {} } end
            return out
        end
        local ok, errors = ns.ValidateDraft(F.config({ tabs = tabs(8) }))
        assertTrue(ok, "8 tabs fit when 2 windows are reserved: " .. table.concat(errors or {}, "; "))
        local ok9, errors9 = ns.ValidateDraft(F.config({ tabs = tabs(9) }))
        assertFalse(ok9)
        assertEqual(errors9[1], string.format(L.ERR_TOO_MANY_TABS_FMT, 9, 8))

        local ns3 = nsOf(t, { world = { reservedWindows = 3 } })
        local ok7 = ns3.ValidateDraft(F.config({ tabs = tabs(7) }))
        assertTrue(ok7, "7 tabs fit when 3 windows are reserved")
        local ok8, errors8 = ns3.ValidateDraft(F.config({ tabs = tabs(8) }))
        assertFalse(ok8)
        assertEqual(errors8[1], string.format(ns3.L.ERR_TOO_MANY_TABS_FMT, 8, 7))
    end)

    Test.it("multiple name errors are all reported in tab order", function(t)
        local ns = nsOf(t)
        local ok, errors = ns.ValidateDraft(F.config({
            tabs = {
                { name = "", messages = {}, channels = {} },
                { name = "History", messages = {}, channels = {} },
                { name = string.rep("B", 40), messages = {}, channels = {} },
                { name = "Good", messages = {}, channels = {} },
            },
        }))
        assertFalse(ok)
        assertEqual(#errors, 3)
        assertEqual(errors[1], string.format(L.ERR_NAME_REQUIRED_FMT, 1))
        assertEqual(errors[2], string.format(L.ERR_NAME_PROTECTED_FMT, "History", "history"))
        assertEqual(errors[3], string.format(L.ERR_NAME_TOO_LONG_FMT, string.rep("B", 40)))
    end)
end)

Test.describe("Addon: database, SaveConfig and character state", function()
    Test.it("InitDB fills schema defaults without discarding an existing saved table", function(t)
        local ns = noLogin(t).ns
        local saved = { schemaVersion = 0, config = { marker = true }, characters = { ["P-1"] = { prompted = true } }, onboardingDismissed = true }
        local db = ns.InitDB(saved)
        assertEqual(db, saved)
        assertEqual(db.schemaVersion, 1, "old schema is migrated in place")
        assertDeepEqual(db.config, { marker = true }, "existing config is preserved for later validation")
        assertDeepEqual(db.characters, { ["P-1"] = { prompted = true } })
        assertEqual(db.onboardingDismissed, true)
        assertEqual(ns.db, saved)
        assertEqual(ns.EnsureDB(), saved)
    end)

    Test.it("InitDB creates a fresh DB from nil or junk and sets the SavedVariables global", function(t)
        local h = noLogin(t)
        local ns, env = h.ns, h.env
        env.ChatTabPresetsDB = "junk"
        local db = ns.InitDB()
        assertEqual(db, env.ChatTabPresetsDB)
        assertEqual(db.schemaVersion, 1)
        assertTrue(type(db.characters) == "table")
        assertEqual(db.onboardingDismissed, false)
        assertNil(db.config)
        assertEqual(ns.EnsureDB(), db)
    end)

    Test.it("ValidateDraft does not modify the draft; SaveConfig assigns revisions 1 then 2", function(t)
        local ns = noLogin(t).ns
        local draft = F.config({ revision = 99, updatedAt = 123 })
        local before = {
            revision = 99, updatedAt = 123,
            general = { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General" } },
            tabs = {
                { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "General" } },
                { name = "Raid", messages = { "RAID", "PARTY" }, channels = {} },
            },
        }
        local saved, warnings = ns.SaveConfig(draft)
        assertNotNil(saved, "valid draft should save")
        assertEqual(saved.revision, 1, "revision is assigned, not taken from the draft")
        assertEqual(type(saved.updatedAt), "number")
        assertEqual(saved.updatedAt, ns.Now())
        assertEqual(saved.general.messages[1], "SAY")
        assertEqual(ns.db.config, ns.db.config)
        assertEqual(ns.db.config.revision, 1)
        assertEqual(ns.db.onboardingDismissed, true, "saving dismisses onboarding")
        -- draft untouched
        assertEqual(draft.revision, 99)
        assertEqual(draft.updatedAt, 123)
        assertEqual(draft.tabs[1].name, "Trade")
        -- second save increments
        local saved2 = ns.SaveConfig(F.config({ revision = 500, general = { messages = { "SAY" }, channels = {} }, tabs = {} }))
        assertEqual(saved2.revision, 2)
        assertEqual(ns.db.config.revision, 2)
        assertListEqual(ns.db.config.tabs, {})
        -- saved result is a deep copy
        saved2.general.messages[1] = "MUTATED"
        assertEqual(ns.db.config.general.messages[1], "SAY", "mutating the returned config must not modify DB")
    end)

    Test.it("SaveConfig returns nil, errors and leaves the previous config untouched when validation fails", function(t)
        local ns = noLogin(t).ns
        local first = ns.SaveConfig(F.config())
        assertNotNil(first)
        local previous = ns.db.config
        local bad, errors = ns.SaveConfig(F.config({
            tabs = {
                { name = "History", messages = {}, channels = {} },
                { name = string.rep("X", 40), messages = {}, channels = {} },
            },
        }))
        assertNil(bad)
        assertTrue(type(errors) == "table" and #errors == 2)
        assertEqual(ns.db.config, previous, "db.config table identity is preserved on failed save")
        assertEqual(ns.db.config.revision, 1)
        assertEqual(ns.db.config.tabs[1].name, "Trade")
        local bad2, errors2 = ns.SaveConfig(nil)
        assertNil(bad2)
        assertEqual(errors2[1], ns.L.ERR_GENERAL_MISSING)
        assertEqual(ns.db.config.revision, 1)
    end)

    Test.it("SaveConfig rejects duplicate names (product requirement) and does not overwrite DB", function(t)
        local ns = noLogin(t).ns
        ns.SaveConfig(F.config())
        local previous = ns.db.config
        local saved, errors = ns.SaveConfig(F.config({
            tabs = {
                { name = "Trade", messages = {}, channels = {} },
                { name = "Trade", messages = {}, channels = {} },
            },
        }))
        assertNil(saved, "duplicate tab names must not be saved")
        assertTrue(type(errors) == "table" and #errors >= 1)
        assertEqual(ns.db.config, previous)
    end)

    Test.it("GetValidSavedConfig distinguishes no config, invalid config and valid config", function(t)
        local ns = noLogin(t).ns
        local cfg, errors = ns.GetValidSavedConfig()
        assertNil(cfg)
        assertEqual(errors[1], ns.L.ERR_NO_CONFIG)

        ns.db.config = F.config({ revision = 5, tabs = { { name = "History", messages = {}, channels = {} } } })
        local cfg2, errors2, warnings2 = ns.GetValidSavedConfig()
        assertNil(cfg2)
        assertEqual(errors2[1], string.format(ns.L.ERR_NAME_PROTECTED_FMT, "History", "history"))
        assertTrue(type(warnings2) == "table")

        ns.db.config = F.config({ revision = 5 })
        local cfg3, errors3 = ns.GetValidSavedConfig()
        assertNotNil(cfg3)
        assertNil(errors3)
        assertEqual(cfg3.revision, 5, "saved revision is preserved")
        assertEqual(#cfg3.tabs, 2)
    end)

    Test.it("character state is keyed by UnitGUID and stores prompted / appliedRevision", function(t)
        local h = noLogin(t, { character = F.TESTER })
        local ns = h.ns
        local guid = h.world.state.player.guid
        assertMatches(guid, "^Player%-")
        assertEqual(ns.GetCharacterKey(), guid)
        local none, key = ns.GetCharacterState(false)
        assertNil(none)
        assertEqual(key, guid)
        local state = ns.GetCharacterState()
        assertDeepEqual(state, {})
        assertEqual(ns.db.characters[guid], state, "state stored under the GUID key")
        ns.MarkPrompted()
        assertEqual(state.prompted, true)
        assertEqual(type(state.promptedAt), "number")
        ns.RecordApplied(7, { ok = true, unavailable = {} })
        assertEqual(state.prompted, true)
        assertEqual(state.appliedRevision, 7)
        assertEqual(type(state.appliedAt), "number")
        assertNil(state.lastApplyHadWarnings)
        ns.RecordApplied(8, { ok = true, unavailable = { { tab = "Trade", channel = "Ghost" } } })
        assertEqual(state.appliedRevision, 8)
        assertEqual(state.lastApplyHadWarnings, true)
        ns.RecordApplied(9, { ok = true, unavailable = {} })
        assertNil(state.lastApplyHadWarnings, "warning flag clears after a clean apply")
        -- a second character gets a distinct key
        local alt = h:NextCharacter({ character = F.ALT, login = false, loadAddon = true })
        assertNotEqual(alt.ns.GetCharacterKey(), guid)
        assertNil(alt.ns.GetCharacterState(false))
    end)

    Test.it("rename does not lose character state (GUID key, not name)", function(t)
        local h = noLogin(t, { character = F.TESTER })
        local ns = h.ns
        local guid = h.world.state.player.guid
        ns.MarkPrompted()
        h.world:SetPlayer({ name = "RenamedTester", realm = "TestRealm", guid = guid })
        assertEqual(ns.GetCharacterKey(), guid)
        assertNotNil(ns.GetCharacterState(false))
        assertTrue(ns.GetCharacterState(false).prompted == true)
    end)
end)

Test.describe("Addon: protected tab names and current user tabs", function()
    Test.it("IsProtectedTabName matches the documented record keywords", function(t)
        local ns = noLogin(t).ns
        local truthy = {
            "Combat Log", "History", "Combat History", "Record", "Loot Log", "Chat-Log",
            "Battle log", "战斗记录", "聊天記錄", "履歴", "기록", "Protokoll", "Historial",
            "Journal", "Damage Record",
        }
        for _, name in ipairs(truthy) do
            local protected, keyword = ns.IsProtectedTabName(name)
            assertTrue(protected == true, "expected protected: " .. name)
            assertTrue(type(keyword) == "string" and keyword ~= "", "keyword should be reported for " .. name)
        end
        local falsy = { "Catalogue", "Dialog", "Login", "Raid", "Trade", "General", "My Tabs", "", nil }
        for _, name in ipairs(falsy) do
            local protected = ns.IsProtectedTabName(name)
            assertFalse(protected == true, "expected NOT protected: " .. tostring(name))
        end
        local p1, k1 = ns.IsProtectedTabName("Combat Log")
        assertTrue(p1 and k1 == "log")
        local p2, k2 = ns.IsProtectedTabName("战斗记录")
        assertTrue(p2 and k2 == "记录")
    end)

    Test.it("GetCurrentUserTabs scans only active windows above the reserved indices", function(t)
        local h = noLogin(t, {
            world = {
                reservedWindows = 2,
                windows = {
                    [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                    [4] = { name = "Trade", shown = true, docked = 4, messages = { "SAY" } },
                    [5] = { name = "Raid", shown = true, docked = 5, messages = { "RAID" } },
                    [6] = { name = "HiddenTab", shown = false, docked = false, messages = { "SAY" } },
                },
            },
        })
        local result = h.ns.GetCurrentUserTabs()
        assertDeepEqual(result.kept, { { id = 3, name = "History", keyword = "history" } })
        assertDeepEqual(result.deletable, {
            { id = 4, name = "Trade" },
            { id = 5, name = "Raid" },
        })
    end)

    Test.it("GetCurrentUserTabs skips a third reserved (Voice) window", function(t)
        local h = noLogin(t, {
            world = {
                reservedWindows = 3,
                windows = {
                    [4] = { name = "Loot Log", shown = true, docked = 4, messages = { "LOOT" } },
                    [5] = { name = "Trade", shown = true, docked = 5, messages = { "SAY" } },
                },
            },
        })
        local result = h.ns.GetCurrentUserTabs()
        assertDeepEqual(result.kept, { { id = 4, name = "Loot Log", keyword = "log" } })
        assertDeepEqual(result.deletable, { { id = 5, name = "Trade" } })
    end)

    Test.it("a minimized (ghost) tab still appearing active is listed as deletable", function(t)
        local h = noLogin(t, {
            world = { windows = { [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY" } } } },
        })
        h.env.FCF_MinimizeFrame(h.env.ChatFrame3)
        assertFalse(h.env.ChatFrame3:IsShown())
        assertTrue(h.env.FCF_IsChatWindowIndexActive(3), "minimized tab keeps its window shown flag in live")
        local result = h.ns.GetCurrentUserTabs()
        assertDeepEqual(result.deletable, { { id = 3, name = "Trade" } })
    end)
end)

Test.describe("Addon: ExtractCurrentLayout and CreateInitialDraft", function()
    local function extractionWorld()
        return {
            channels = { "General", "Trade", "LocalDefense" },
            generalMessages = { "SAY", "GUILD", "LOOT" },
            generalChannels = { "General", "Trade" },
            windows = {
                [3] = { name = "History", shown = true, docked = 3, messages = { "SAY", "LOOT" }, channels = { "General" } },
                [4] = { name = "Trade", shown = true, docked = 4, messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
                [5] = { name = "Raid", shown = true, docked = 5, messages = { "RAID" }, channels = {} },
                [6] = { name = "HiddenTab", shown = false, docked = false, messages = { "SAY" } },
            },
        }
    end

    Test.it("extracts General and removable user tabs, skips protected tabs, ignores inactive windows", function(t)
        local h = noLogin(t, { world = extractionWorld() })
        local draft, meta, err = h.ns.ExtractCurrentLayout()
        assertNil(err)
        assertNotNil(draft)
        assertEqual(draft.revision, 0)
        assertEqual(draft.updatedAt, 0)
        assertDeepEqual(draft.general, { messages = { "SAY", "GUILD", "LOOT" }, channels = { "General", "Trade" } })
        assertDeepEqual(draft.tabs, {
            { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "Trade" } },
            { name = "Raid", messages = { "RAID" }, channels = {} },
        })
        assertDeepEqual(meta.skipped, { { id = 3, name = "History", keyword = "history" } })
        assertEqual(meta.protectedCount, 1)
        -- sanity: the extracted draft validates
        local ok, errors = h.ns.ValidateDraft(draft)
        assertTrue(ok, table.concat(errors or {}, "; "))
    end)

    Test.it("extraction drops unknown message groups but keeps the valid order", function(t)
        local h = noLogin(t, {
            world = {
                channels = { "General" },
                generalMessages = { "SAY", "LEGACY_GROUP", "GUILD" },
                generalChannels = { "General" },
            },
        })
        local draft = h.ns.ExtractCurrentLayout()
        assertNotNil(draft)
        assertListEqual(draft.general.messages, { "SAY", "GUILD" })
    end)

    Test.it("long tab names are truncated to 32 bytes and empty names use the fallback", function(t)
        local h = noLogin(t, {
            world = {
                channels = { "General" },
                windows = {
                    [3] = { name = string.rep("A", 40), shown = true, docked = 3, messages = { "SAY" } },
                    [4] = { name = "", shown = true, docked = 4, messages = { "SAY" } },
                },
            },
        })
        local draft = h.ns.ExtractCurrentLayout()
        assertNotNil(draft)
        assertEqual(#draft.tabs, 2)
        assertEqual(draft.tabs[1].name, string.rep("A", 32))
        assertEqual(draft.tabs[2].name, string.format(h.ns.L.TAB_FALLBACK_NAME_FMT, 4))
        local ok = h.ns.ValidateDraft(draft)
        assertTrue(ok)
    end)

    Test.it("refuses an entirely empty layout (General empty AND no user/protected tabs)", function(t)
        local h = noLogin(t, {
            world = { channels = {}, generalMessages = {}, generalChannels = {} },
        })
        local draft, meta, err = h.ns.ExtractCurrentLayout()
        assertNil(draft)
        assertNil(meta)
        assertEqual(err, h.ns.L.ERR_EXTRACT_EMPTY)
    end)

    Test.it("allows an empty General when other tabs exist (non-empty layout)", function(t)
        local h = noLogin(t, {
            world = {
                channels = { "General" },
                generalMessages = {},
                generalChannels = {},
                windows = {
                    [3] = { name = "Trade", shown = true, docked = 3, messages = { "SAY" } },
                },
            },
        })
        local draft, meta, err = h.ns.ExtractCurrentLayout()
        assertNil(err)
        assertNotNil(draft)
        assertDeepEqual(draft.general, { messages = {}, channels = {} })
        assertEqual(#draft.tabs, 1)
        assertEqual(draft.tabs[1].name, "Trade")
        assertEqual(meta.protectedCount, 0)
    end)

    Test.it("allows an empty General when only a protected tab exists", function(t)
        local h = noLogin(t, {
            world = {
                channels = {},
                generalMessages = {},
                generalChannels = {},
                windows = {
                    [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                },
            },
        })
        local draft, meta, err = h.ns.ExtractCurrentLayout()
        assertNil(err)
        assertNotNil(draft)
        assertListEqual(draft.tabs, {})
        assertEqual(meta.protectedCount, 1)
        assertDeepEqual(meta.skipped, { { id = 3, name = "History", keyword = "history" } })
    end)

    Test.it("is refused with ERR_NOT_READY while the login readiness gate is unsatisfied", function(t)
        local h = t.NewAddon({
            loginEvents = {
                { "ADDON_LOADED", "ChatTabPresets", false },
                { "PLAYER_LOGIN" },
                { "PLAYER_ENTERING_WORLD", true, false },
            },
            advance = 0,
        })
        local ns = h.ns
        assertNotNil(ns.enterWorldAt)
        assertFalse(ns.IsChatReadyForMutation())
        assertTrue(ns.IsChatReady(), "low-level IsChatReady stays true; the stricter mutation gate is false")
        local draft, meta, err = ns.ExtractCurrentLayout()
        assertNil(draft)
        assertNil(meta)
        assertEqual(err, ns.L.ERR_NOT_READY)
        h:FireEvent("SETTINGS_LOADED")
        assertFalse(ns.IsChatReadyForMutation(), "SETTINGS_LOADED alone is not enough")
        h:FireEvent("UPDATE_CHAT_WINDOWS")
        assertTrue(ns.IsChatReadyForMutation(), "UPDATE_CHAT_WINDOWS after SETTINGS_LOADED unlocks mutation")
        local draft2 = ns.ExtractCurrentLayout()
        assertNotNil(draft2)
    end)

    Test.it("CreateInitialDraft starts from the live General tab", function(t)
        local h = noLogin(t, {
            world = {
                channels = { "General", "Trade" },
                generalMessages = { "SAY", "GUILD" },
                generalChannels = { "General", "Trade" },
            },
        })
        local draft = h.ns.CreateInitialDraft()
        assertEqual(draft.revision, 0)
        assertEqual(draft.updatedAt, 0)
        assertListEqual(draft.tabs, {})
        assertDeepEqual(draft.general, { messages = { "SAY", "GUILD" }, channels = { "General", "Trade" } })
    end)

    Test.it("CreateInitialDraft falls back to a valid default General when the live General is empty", function(t)
        local h = noLogin(t, {
            world = { channels = {}, generalMessages = {}, generalChannels = {} },
        })
        local draft = h.ns.CreateInitialDraft()
        assertTrue(#draft.general.messages > 5, "fallback should contain the default message set")
        for _, group in ipairs(draft.general.messages) do
            assertNotNil(h.env.ChatTypeGroup[group], "fallback group must exist in ChatTypeGroup: " .. group)
        end
        assertListEqual(draft.general.channels, {})
        local ok, errors = h.ns.ValidateDraft(draft)
        assertTrue(ok, table.concat(errors or {}, "; "))
    end)
end)

Test.describe("Addon: GetApplyPlan preflight", function()
    local function planWorld(t, extra)
        local world = {
            channels = { "General", "Trade", "LocalDefense" },
            generalMessages = { "SAY", "GUILD" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                [4] = { name = "OldTab", shown = true, docked = 4, messages = { "SAY" } },
            },
        }
        if extra then
            for k, v in pairs(extra) do world[k] = v end
        end
        return noLogin(t, { world = world })
    end

    Test.it("builds a plan with deletable/kept tabs, capacities and normalized config, without mutating state", function(t)
        local h = planWorld(t)
        local before = h:Snapshot()
        local plan, errors = h.ns.GetApplyPlan(F.config({ revision = 4 }))
        assertNotNil(plan)
        assertNil(errors)
        assertEqual(plan.revision, 4)
        assertEqual(plan.reserved, 2)
        assertEqual(plan.maxWindows, 10)
        assertEqual(plan.available, 8)
        assertDeepEqual(plan.kept, { { id = 3, name = "History", keyword = "history" } })
        assertDeepEqual(plan.deletable, { { id = 4, name = "OldTab" } })
        assertEqual(plan.remaining, 7)
        assertEqual(#plan.tabs, 2)
        assertEqual(#plan.general.messages, 3)
        assertDeepEqual(h:Snapshot(), before, "building a plan must not modify any chat window")
    end)

    Test.it("fails preflight with ERR_CAPACITY when protected tabs leave too few slots", function(t)
        local h = noLogin(t, {
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                    [4] = { name = "Loot Log", shown = true, docked = 4, messages = { "LOOT" } },
                    [5] = { name = "Raid Log", shown = true, docked = 5, messages = { "RAID" } },
                },
            },
        })
        local tabs = {}
        for i = 1, 6 do tabs[i] = { name = "New" .. i, messages = { "SAY" }, channels = {} } end
        local before = h:Snapshot()
        local plan, errors = h.ns.GetApplyPlan(F.config({ tabs = tabs }))
        assertNil(plan)
        assertEqual(#errors, 1)
        assertEqual(errors[1], string.format(h.ns.L.ERR_CAPACITY_FMT, 3, 6, 5))
        assertDeepEqual(h:Snapshot(), before)
    end)

    Test.it("accepts exactly the remaining capacity after protected tabs", function(t)
        local h = noLogin(t, {
            world = {
                channels = { "General" },
                generalMessages = { "SAY" },
                generalChannels = { "General" },
                windows = {
                    [3] = { name = "History", shown = true, docked = 3, messages = { "SAY" } },
                    [4] = { name = "Loot Log", shown = true, docked = 4, messages = { "LOOT" } },
                    [5] = { name = "Raid Log", shown = true, docked = 5, messages = { "RAID" } },
                },
            },
        })
        local tabs = {}
        for i = 1, 5 do tabs[i] = { name = "New" .. i, messages = { "SAY" }, channels = {} } end
        local plan, errors = h.ns.GetApplyPlan(F.config({ tabs = tabs }))
        assertNotNil(plan, table.concat(errors or {}, "; "))
        assertEqual(plan.remaining, 5)
    end)

    Test.it("returns validation errors instead of a plan for invalid presets", function(t)
        local h = planWorld(t)
        local plan, errors = h.ns.GetApplyPlan(F.config({
            tabs = { { name = "History", messages = {}, channels = {} } },
        }))
        assertNil(plan)
        assertEqual(errors[1], string.format(h.ns.L.ERR_NAME_PROTECTED_FMT, "History", "history"))
        local plan2, errors2 = h.ns.GetApplyPlan(nil)
        assertNil(plan2)
        assertEqual(errors2[1], h.ns.L.ERR_NO_CONFIG)
    end)

    Test.it("reports ERR_API_MISSING when the chat window API is unavailable", function(t)
        local h = planWorld(t)
        local env = h.env
        local savedOpen = env.FCF_OpenNewWindow
        env.FCF_OpenNewWindow = nil
        local plan, errors = h.ns.GetApplyPlan(F.config())
        assertNil(plan)
        assertEqual(errors[1], h.ns.L.ERR_API_MISSING)
        env.FCF_OpenNewWindow = savedOpen
        assertNotNil(h.ns.GetApplyPlan(F.config()))
    end)
end)
