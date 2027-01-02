-- 100_addon_v13_chat_settings_spec.lua
-- v1.3 chat text settings:
--   * per-tab channel order is read faithfully from frame.channelList;
--   * global channel order is captured from GetChannelList and restored with
--     C_ChatInfo.SwapChatChannelsByChannelIndex (+ ChatTypeInfo CHANNEL<n> swap);
--   * message-type, channel and additional text colors are captured/restored;
--   * legacy presets without the new fields keep them unmanaged;
--   * login comparison and rollback include the new settings.

local F = require("support.fixtures")

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[k] = copy(val) end
    return out
end

local function color(r, g, b)
    return { r = r, g = g, b = b }
end

local function assertColor(actual, expected, message)
    assertNotNil(actual, message or "color missing")
    assertTrue(math.abs(actual.r - expected.r) <= 0.0001, (message or "color") .. " r")
    assertTrue(math.abs(actual.g - expected.g) <= 0.0001, (message or "color") .. " g")
    assertTrue(math.abs(actual.b - expected.b) <= 0.0001, (message or "color") .. " b")
end

local function channelNames(env)
    local out = {}
    local packed = { env.GetChannelList() }
    for i = 2, #packed, 3 do
        out[#out + 1] = packed[i]
    end
    return out
end

local function colorsBackToDefault(env)
    local meta = getmetatable(env.ChatTypeInfo)
    local entries = meta and meta.__index or env.ChatTypeInfo
    for _, info in pairs(entries) do
        info.r, info.g, info.b = 1, 1, 1
    end
    for _, info in pairs(env.ChatAdditionalColors) do
        info.r, info.g, info.b = 1, 1, 1
    end
end

local function settingsConfig(overrides)
    local cfg = {
        revision = 5,
        updatedAt = 0,
        general = { messages = { "SAY", "GUILD" }, channels = { "Trade", "General" } },
        tabs = {
            { name = "TradeTab", messages = { "SAY", "CHANNEL" }, channels = { "LocalDefense", "Trade", "General" } },
        },
        channelOrder = { "LocalDefense", "General", "Trade" },
        colors = {
            SAY = color(0.25, 0.5, 0.75),
            GUILD = color(0.1, 0.2, 0.3),
        },
        channelColors = {
            General = color(0.4, 0.5, 0.6),
            LocalDefense = color(0.7, 0.2, 0.1),
        },
        additionalColors = {
            DISCORD_PLAYER_NAME = color(0.9, 0.8, 0.7),
        },
    }
    for k, v in pairs(overrides or {}) do cfg[k] = v end
    return cfg
end

local function settingsWorld()
    return {
        channels = { "General", "Trade", "LocalDefense" },
        generalMessages = { "SAY" },
        generalChannels = { "General" },
        windows = {
            [3] = { name = "OldTab", shown = true, docked = 3, messages = { "SAY" }, channels = { "Trade" } },
        },
    }
end

local function newAddon(t, opts)
    opts = opts or {}
    return t.NewAddon({ login = false, world = opts.world or settingsWorld(), db = opts.db })
end

Test.describe("v1.3 chat settings: capture", function()
    Test.it("reads per-tab channel order, global channel order and all text colors", function(t)
        local world = {
            channels = { "General", "Trade", "LocalDefense" },
            generalMessages = { "SAY" },
            generalChannels = { "Trade", "General" },
            windows = {
                [3] = {
                    name = "ChatTab", shown = true, docked = 3, messages = { "SAY", "GUILD" },
                    channels = { "LocalDefense", "General", "Trade" },
                },
            },
        }
        local h = newAddon(t, { world = world })
        local ns, env = h.ns, h.env
        colorsBackToDefault(env)
        env.ChatTypeInfo.SAY.r, env.ChatTypeInfo.SAY.g, env.ChatTypeInfo.SAY.b = 0.1234, 0.5, 0.75
        env.ChatTypeInfo.CHANNEL1.r, env.ChatTypeInfo.CHANNEL1.g, env.ChatTypeInfo.CHANNEL1.b = 0.11, 0.22, 0.33
        env.ChatTypeInfo.CHANNEL2.r, env.ChatTypeInfo.CHANNEL2.g, env.ChatTypeInfo.CHANNEL2.b = 0.44, 0.55, 0.66
        env.ChatAdditionalColors.DISCORD_PLAYER_NAME.r = 0.4321

        local draft = assertNotNil(ns.ExtractCurrentLayout())
        assertListEqual(draft.channelOrder, { "General", "Trade", "LocalDefense" })
        assertListEqual(draft.general.channels, { "Trade", "General" },
            "per-tab channel order must be read in frame.channelList order")
        assertListEqual(draft.tabs[1].channels, { "LocalDefense", "General", "Trade" },
            "custom tab channel order must be preserved")
        assertColor(draft.colors.SAY, color(0.1234, 0.5, 0.75), "SAY")
        assertNil(draft.colors.CHANNEL1, "channel colors belong to channelColors, not colors")
        assertColor(draft.channelColors.General, color(0.11, 0.22, 0.33), "General")
        assertColor(draft.channelColors.Trade, color(0.44, 0.55, 0.66), "Trade")
        assertColor(draft.additionalColors.DISCORD_PLAYER_NAME, color(0.4321, 1, 1), "discord")
        local ok, errors = ns.ValidateDraft(draft)
        assertTrue(ok, table.concat(errors or {}, "; "))
    end)

    Test.it("walks numeric channelList indices even when a live removal leaves a hole", function(t)
        local h = newAddon(t)
        local ns, env = h.ns, h.env
        env.ChatFrame1.channelList = { [1] = "General", [2] = "Trade", [3] = "LocalDefense" }
        env.ChatFrame1.channelList[2] = nil
        local spec = ns.CaptureFrameSpec(1)
        assertListEqual(spec.channels, { "General", "LocalDefense" })
    end)

    Test.it("reads colors through the live ChatTypeInfo proxy even when pairs() is empty", function(t)
        local h = newAddon(t)
        local ns, env = h.ns, h.env
        colorsBackToDefault(env)
        env.ChatTypeInfo.SAY.r, env.ChatTypeInfo.SAY.g, env.ChatTypeInfo.SAY.b = 0.12, 0.34, 0.56
        env.ChatTypeInfo.CHANNEL1.r, env.ChatTypeInfo.CHANNEL1.g, env.ChatTypeInfo.CHANNEL1.b = 0.65, 0.43, 0.21
        local rawCount = 0
        for _ in pairs(env.ChatTypeInfo) do rawCount = rawCount + 1 end
        assertEqual(rawCount, 0, "the live proxy has an empty raw table")
        local settings = ns.CaptureChatSettings()
        assertColor(settings.colors.SAY, color(0.12, 0.34, 0.56), "SAY via proxy")
        assertColor(settings.channelColors.General, color(0.65, 0.43, 0.21), "General via proxy")
        local infos = ns.GetChatTypeInfos()
        assertNotNil(infos.SAY)
        assertNotNil(infos.CHANNEL1)
    end)
end)

Test.describe("v1.3 chat settings: validation and comparison", function()
    Test.it("normalises new fields, drops invalid entries and keeps legacy presets unmanaged", function(t)
        local ns = newAddon(t, { world = { channels = { "General", "Trade" } } }).ns

        local legacyOk, _, legacy = ns.ValidateDraft(F.config())
        assertTrue(legacyOk)
        assertNil(legacy.channelOrder)
        assertNil(legacy.colors)
        assertNil(legacy.channelColors)
        assertNil(legacy.additionalColors)

        local raw = F.config()
        raw.channelOrder = { " Trade ", "", "trade", "General", 7 }
        raw.colors = {
            SAY = color(0.5, 0.25, 0.125121),
            UNKNOWN_TYPE = color(0.1, 0.1, 0.1),
            CHANNEL1 = color(0.2, 0.2, 0.2),
            BAD = color(2, 0, 0),
        }
        raw.channelColors = { [" General "] = color(0.01, 0.02, 0.03), Trade = color(0.04, 0.05, 0.06) }
        raw.additionalColors = {
            DISCORD_PLAYER_NAME = color(0.07, 0.08, 0.09),
            NOPE = color(0.1, 0.1, 0.1),
        }
        local ok, errors, normalized, warnings = ns.ValidateDraft(raw)
        assertTrue(ok, table.concat(errors or {}, "; "))
        assertListEqual(normalized.channelOrder, { "Trade", "General" })
        assertTrue(normalized.colors.SAY ~= nil and normalized.colors.UNKNOWN_TYPE == nil
            and normalized.colors.CHANNEL1 == nil and normalized.colors.BAD == nil)
        assertEqual(normalized.colors.SAY.b, 0.1251, "colour components are rounded to 4 decimals")
        assertTrue(normalized.channelColors.General ~= nil and normalized.channelColors.Trade ~= nil)
        assertColor(normalized.channelColors.General, color(0.01, 0.02, 0.03), "trimmed channel color key")
        assertTrue(normalized.additionalColors.DISCORD_PLAYER_NAME ~= nil)
        assertNil(normalized.additionalColors.NOPE)
        assertTrue(#(warnings or {}) >= 4, "invalid entries should produce warnings")
    end)

    Test.it("compares new fields strictly and detects changes for SaveConfigIfChanged", function(t)
        local h = newAddon(t, { db = F.db(F.config(), { onboardingDismissed = true }) })
        local ns = h.ns
        local legacy = F.config()
        local withSettings = F.config()
        withSettings.channelOrder = { "LocalDefense", "General", "Trade" }
        withSettings.colors = { SAY = color(0.25, 0.5, 0.75) }
        withSettings.channelColors = { General = color(0.4, 0.5, 0.6) }
        withSettings.additionalColors = { DISCORD_PLAYER_NAME = color(0.9, 0.8, 0.7) }

        assertFalse(ns.ConfigsHaveSameContent(legacy, withSettings))
        local same = copy(withSettings)
        assertTrue(ns.ConfigsHaveSameContent(withSettings, same))
        same.channelOrder = { "General", "LocalDefense", "Trade" }
        assertFalse(ns.ConfigsHaveSameContent(withSettings, same), "order matters")
        same = copy(withSettings)
        same.colors.SAY.g = 0.51
        assertFalse(ns.ConfigsHaveSameContent(withSettings, same), "color matters")
        same = copy(withSettings)
        same.channelColors.general = same.channelColors.General
        same.channelColors.General = nil
        assertTrue(ns.ConfigsHaveSameContent(withSettings, same), "channel color keys are case-insensitive")

        local saved, _, changed = ns.SaveConfigIfChanged(withSettings)
        assertTrue(changed, "adding new fields to a legacy saved preset must count as a change")
        assertNotNil(saved)
        assertEqual(saved.revision, 2)
        assertListEqual(saved.channelOrder, withSettings.channelOrder)
        local _, _, changedAgain = ns.SaveConfigIfChanged(withSettings)
        assertFalse(changedAgain, "identical content must not bump the revision")
    end)
end)

Test.describe("v1.3 chat settings: apply", function()
    Test.it("restores channel order, channel colors and text colors on replace_all", function(t)
        local h = newAddon(t)
        local ns, env = h.ns, h.env
        colorsBackToDefault(env)
        env.ChatTypeInfo.SAY.r, env.ChatTypeInfo.SAY.g, env.ChatTypeInfo.SAY.b = 0.98, 0.97, 0.96
        env.ChatTypeInfo.GUILD.r, env.ChatTypeInfo.GUILD.g, env.ChatTypeInfo.GUILD.b = 0.95, 0.94, 0.93
        env.ChatTypeInfo.PARTY.r, env.ChatTypeInfo.PARTY.g, env.ChatTypeInfo.PARTY.b = 0.33, 0.44, 0.55

        local saved = settingsConfig()
        local plan = assertNotNil(ns.GetApplyPlan(saved, { mode = "replace_all" }))
        assertTrue(plan.globalChanges.channelOrder)
        assertTrue(plan.globalChanges.anyColors)
        assertEqual(plan.globalChanges.colors, 2, "SAY and GUILD differ")
        assertEqual(plan.globalChanges.channelColors, 2, "General and LocalDefense differ")
        assertEqual(plan.globalChanges.additionalColors, 1, "discord differs")
        local effects = ns.BuildEffectsText(plan)
        assertTextContains(effects, ns.L.APPLY_GLOBAL_ORDER)
        assertTextContains(effects, string.format(ns.L.APPLY_GLOBAL_COLORS_FMT, 5))

        local result = ns.ApplyConfig(saved, { mode = "replace_all" })
        assertTrue(result.ok, result.error)
        assertEqual(result.chatSettings.channelOrderChanged, true)
        assertListEqual(channelNames(env), { "LocalDefense", "General", "Trade" })
        assertColor(env.ChatTypeInfo.SAY, color(0.25, 0.5, 0.75), "SAY")
        assertColor(env.ChatTypeInfo.GUILD, color(0.1, 0.2, 0.3), "GUILD")
        assertColor(env.ChatTypeInfo.PARTY, color(0.33, 0.44, 0.55), "PARTY must stay untouched when absent from the preset")
        -- After reordering: slot 1 = LocalDefense, slot 2 = General, slot 3 = Trade.
        assertColor(env.ChatTypeInfo.CHANNEL1, color(0.7, 0.2, 0.1), "LocalDefense channel color")
        assertColor(env.ChatTypeInfo.CHANNEL2, color(0.4, 0.5, 0.6), "General channel color")
        assertColor(env.ChatTypeInfo.CHANNEL3, color(1, 1, 1), "Trade keeps its color")
        assertColor(env.ChatAdditionalColors.DISCORD_PLAYER_NAME, color(0.9, 0.8, 0.7), "discord color")
        assertListEqual(env.ChatFrame1.channelList, { "Trade", "General" })
        local created = assertNotNil(env.ChatFrame3)
        assertEqual(env.FCF_GetChatWindowInfo(3), "TradeTab")
        assertListEqual(created.channelList, { "LocalDefense", "Trade", "General" })

        local matches, reason = ns.CurrentLayoutMatchesSaved(saved)
        assertTrue(matches, "layout should match after applying; reason=" .. tostring(reason))
        local planAfter = assertNotNil(ns.GetApplyPlan(saved, { mode = "replace_all" }))
        assertFalse(planAfter.globalChanges.any, "no global changes remain after applying")
    end)

    Test.it("also restores global settings in add_all, skipping absent channels and keeping existing tabs", function(t)
        local world = {
            channels = { "General", "Trade", "LocalDefense" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                -- Same name as the preset tab: add_all skips it and leaves it alone.
                [3] = { name = "TradeTab", shown = true, docked = 3, messages = { "SAY" }, channels = { "Trade" } },
            },
        }
        local h = newAddon(t, { world = world })
        local ns, env = h.ns, h.env
        colorsBackToDefault(env)
        local saved = settingsConfig({
            channelOrder = { "Trade", "Missing", "General" },
            colors = { SAY = color(0.25, 0.5, 0.75) },
            channelColors = { Trade = color(0.2, 0.3, 0.4), General = color(0.5, 0.6, 0.7) },
            additionalColors = { DISCORD_PLAYER_NAME = color(0.11, 0.12, 0.13) },
        })
        local plan = assertNotNil(ns.GetApplyPlan(saved, { mode = "add_all" }))
        assertTrue(#plan.tabs == 0, "existing same-name tab means nothing to add")
        assertTrue(plan.globalChanges.any, "settings changes alone still make the plan applicable")
        local effects = ns.BuildEffectsText(plan)
        assertTextContains(effects, ns.L.APPLY_GLOBAL_ORDER)
        assertTextContains(effects, string.format(ns.L.APPLY_GLOBAL_COLORS_FMT, 4))

        local beforeMessages = copy(env.ChatFrame3.messageTypeList)
        local confirmed = ns.ConfirmDraftApply(saved, "add_all", "general")
        assertNotNil(confirmed, "settings-only add_all must not be treated as a no-op")
        local dialog = assertNotNil(h:Dialog())
        assertEqual(dialog.title, string.format(ns.L.CONFIRM_APPLY_TITLE_FMT, ns.L.MODE_ADD_ALL))
        assertTextContains(dialog.body, ns.L.APPLY_GLOBAL_ORDER)
        assertTextContains(dialog.body, string.format(ns.L.APPLY_GLOBAL_COLORS_FMT, 4))
        h:ClickDialog(1)
        local result = ns.lastResult
        assertTrue(result.ok, result.error)
        assertListEqual(result.created, {})
        assertDeepEqual(env.ChatFrame3.messageTypeList, beforeMessages, "existing tab messages must not change")
        local resultDialog = assertNotNil(h:Dialog())
        assertTextContains(resultDialog.body, ns.L.RESULT_GLOBAL_ORDER)
        assertTextContains(resultDialog.body, string.format(ns.L.RESULT_GLOBAL_COLORS_FMT, 4))
        -- Current order [General, Trade, LocalDefense] + saved {Trade, Missing, General}
        -- => Trade, General, then unlisted LocalDefense.
        assertListEqual(channelNames(env), { "Trade", "General", "LocalDefense" })
        assertColor(env.ChatTypeInfo.SAY, color(0.25, 0.5, 0.75), "SAY")
        -- After reordering: slot 1 = Trade, slot 2 = General, slot 3 = LocalDefense.
        assertColor(env.ChatTypeInfo.CHANNEL1, color(0.2, 0.3, 0.4), "Trade")
        assertColor(env.ChatTypeInfo.CHANNEL2, color(0.5, 0.6, 0.7), "General")
        assertColor(env.ChatTypeInfo.CHANNEL3, color(1, 1, 1), "LocalDefense")
        assertColor(env.ChatAdditionalColors.DISCORD_PLAYER_NAME, color(0.11, 0.12, 0.13), "discord")
    end)

    Test.it("leaves order and colors untouched for legacy presets without the new fields", function(t)
        local world = {
            channels = { "General", "Trade", "LocalDefense" },
            generalMessages = { "SAY" },
            generalChannels = { "General" },
            windows = {
                [3] = { name = "TradeTab", shown = true, docked = 3, messages = { "SAY" }, channels = { "Trade" } },
            },
        }
        local h = newAddon(t, { world = world })
        local ns, env = h.ns, h.env
        colorsBackToDefault(env)
        env.ChatTypeInfo.SAY.r, env.ChatTypeInfo.SAY.g, env.ChatTypeInfo.SAY.b = 0.77, 0.66, 0.55
        local legacy = {
            revision = 3,
            updatedAt = 0,
            general = { messages = { "SAY" }, channels = { "General" } },
            tabs = {
                { name = "TradeTab", messages = { "SAY" }, channels = { "Trade" } },
            },
        }
        local matches, reason = ns.CurrentLayoutMatchesSaved(legacy)
        assertTrue(matches, "legacy presets ignore the new settings in login comparison: " .. tostring(reason))
        local plan = assertNotNil(ns.GetApplyPlan(legacy))
        assertFalse(plan.globalChanges.any)
        local effects = ns.BuildEffectsText(plan)
        assertTrue(
            not effects:find(ns.L.APPLY_GLOBAL_ORDER, 1, true),
            "legacy preview must not mention global order"
        )
        local result = ns.ApplyConfig(legacy, { mode = "replace_all" })
        assertTrue(result.ok, result.error)
        assertListEqual(channelNames(env), { "General", "Trade", "LocalDefense" })
        assertColor(env.ChatTypeInfo.SAY, color(0.77, 0.66, 0.55), "legacy apply must not touch text colors")
        local stillMatches = ns.CurrentLayoutMatchesSaved(legacy)
        assertTrue(stillMatches, "legacy preset still matches after applying")
    end)

    Test.it("login comparison only considers color entries stored in the preset", function(t)
        local h = newAddon(t)
        local ns, env = h.ns, h.env
        local saved = settingsConfig()
        local result = ns.ApplyConfig(saved, { mode = "replace_all" })
        assertTrue(result.ok, result.error)
        -- A type not stored in the preset differs from the live default; it must
        -- not count as a mismatch because applying does not promise to change it.
        env.ChatTypeInfo.PARTY.r, env.ChatTypeInfo.PARTY.g, env.ChatTypeInfo.PARTY.b = 0.12, 0.23, 0.34
        local matches, reason = ns.CurrentLayoutMatchesSaved(saved)
        assertTrue(matches, "unmanaged color entries must not trigger login mismatch: " .. tostring(reason))
    end)
end)

Test.describe("v1.3 chat settings: rollback", function()
    Test.it("rollback snapshot restores channel order and text colors", function(t)
        local h = newAddon(t)
        local ns, env = h.ns, h.env
        colorsBackToDefault(env)
        env.ChatTypeInfo.SAY.r, env.ChatTypeInfo.SAY.g, env.ChatTypeInfo.SAY.b = 0.71, 0.72, 0.73
        env.ChatTypeInfo.CHANNEL1.r, env.ChatTypeInfo.CHANNEL1.g, env.ChatTypeInfo.CHANNEL1.b = 0.61, 0.62, 0.63
        env.ChatAdditionalColors.DISCORD_PLAYER_NAME.r = 0.51

        local saved = settingsConfig()
        local plan = assertNotNil(ns.GetApplyPlan(saved))
        local snapshot = assertNotNil(ns.BuildRollbackSnapshot(plan))
        assertNotNil(snapshot.chatSettings)

        local applied = ns.ApplyChatSettings(saved)
        assertTrue(applied.any)
        assertListEqual(channelNames(env), { "LocalDefense", "General", "Trade" })
        assertColor(env.ChatTypeInfo.SAY, color(0.25, 0.5, 0.75), "SAY changed before rollback")

        local ok, err = ns.RestoreBackup(snapshot)
        assertTrue(ok, err)
        assertListEqual(channelNames(env), { "General", "Trade", "LocalDefense" })
        assertColor(env.ChatTypeInfo.SAY, color(0.71, 0.72, 0.73), "SAY restored")
        assertColor(env.ChatTypeInfo.CHANNEL1, color(0.61, 0.62, 0.63), "CHANNEL1 restored")
        assertColor(env.ChatAdditionalColors.DISCORD_PLAYER_NAME, color(0.51, 1, 1), "discord restored")
        assertEqual(env.ChatTypeInfo.PARTY.r, 1, "untouched color stays untouched")
    end)
end)
