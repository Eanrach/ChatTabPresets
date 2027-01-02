-- 105_addon_v14_channel_ui_spec.lua
-- v1.4 real-UI coverage for the channel order/color view and footer layout:
--   * Close sits below the apply row, at the far right.
--   * The channel view lists channels in preset order with color swatches,
--     selected-tab membership checkboxes and up/down reordering.
--   * Swatches open ColorPickerFrame and edit draft.channelColors; Cancel
--     restores the previous colors/dirty state.
--   * Legacy presets display live channel values and seed channelColors when
--     first edited.

local F = require("support.fixtures")

local function color(r, g, b)
    return { r = r, g = g, b = b }
end

local function colorFromList(list)
    return { r = list[1], g = list[2], b = list[3], a = 1 }
end

local function assertColor(actual, expected, message)
    assertNotNil(actual, message or "color missing")
    local ar = actual.r
    local ag = actual.g
    local ab = actual.b
    if ar == nil then ar, ag, ab = actual[1], actual[2], actual[3] end
    assertTrue(math.abs((ar or 0) - expected.r) <= 0.0001, (message or "color") .. " r")
    assertTrue(math.abs((ag or 0) - expected.g) <= 0.0001, (message or "color") .. " g")
    assertTrue(math.abs((ab or 0) - expected.b) <= 0.0001, (message or "color") .. " b")
end

local function channelNames(env)
    local out = {}
    local packed = { env.GetChannelList() }
    for i = 2, #packed, 3 do
        out[#out + 1] = packed[i]
    end
    return out
end

local function uiWorld()
    return {
        channels = { "General", "Trade", "LocalDefense" },
        generalMessages = { "SAY" },
        generalChannels = { "Trade", "General" },
        windows = {
            [3] = { name = "TradeTab", shown = true, docked = 3, messages = { "SAY" }, channels = { "Trade" } },
        },
    }
end

local function savedConfig(overrides)
    local cfg = {
        revision = 2,
        updatedAt = 0,
        general = { messages = { "SAY" }, channels = { "General" } },
        tabs = {
            { name = "TradeTab", messages = { "SAY" }, channels = { "Trade" } },
        },
        channelOrder = { "Trade", "General", "LocalDefense" },
        colors = { SAY = color(0.1, 0.2, 0.3) },
        channelColors = {
            Trade = color(0.2, 0.3, 0.4),
            General = color(0.5, 0.6, 0.7),
        },
        additionalColors = {},
    }
    for k, v in pairs(overrides or {}) do cfg[k] = v end
    return cfg
end

local function legacyConfig()
    return {
        revision = 2,
        updatedAt = 0,
        general = { messages = { "SAY" }, channels = { "General" } },
        tabs = {
            { name = "TradeTab", messages = { "SAY" }, channels = { "Trade" } },
        },
    }
end

-- Live CHANNEL<n> colors matching the uiWorld order: General=1, Trade=2, LocalDefense=3.
local function setLiveChannelColors(env)
    local values = {
        CHANNEL1 = { 0.11, 0.12, 0.13 },
        CHANNEL2 = { 0.21, 0.22, 0.23 },
        CHANNEL3 = { 0.9, 0.8, 0.7 },
    }
    for name, v in pairs(values) do
        local info = env.ChatTypeInfo[name]
        info.r, info.g, info.b = v[1], v[2], v[3]
    end
end

local function openUI(t, opts)
    opts = opts or {}
    local h = t.NewAddon({
        fakeUI = false,
        login = false,
        world = opts.world or uiWorld(),
        db = opts.db,
    })
    setLiveChannelColors(h.env)
    h.ns.UI:OpenConfig()
    assertTrue(h.ns.UI.configFrame:IsShown(), "config frame should be open")
    return h
end

Test.describe("v1.4 real UI: footer layout", function()
    Test.it("places Close below the apply row at the far right and adds the channel view button", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        local L = h.ns.L
        assertNotNil(ui.channelSettingsButton)
        assertEqual(ui.channelSettingsButton:GetText(), L.BTN_CHANNEL_SETTINGS)
        assertEqual(ui.closeButton:GetText(), L.BTN_CLOSE)

        local closePoint = rawget(ui.closeButton, "__points")
        local applyPoint = rawget(ui.applyButtons[1], "__points")
        local settingsPoint = rawget(ui.channelSettingsButton, "__points")
        assertEqual(closePoint[1], "BOTTOMRIGHT")
        assertEqual(closePoint[2], ui.configFrame)
        assertEqual(closePoint[3], "BOTTOMRIGHT")
        assertEqual(closePoint[4], -24)
        assertEqual(closePoint[5], 30)
        assertEqual(settingsPoint[1], "BOTTOMRIGHT")
        assertEqual(settingsPoint[4], -24)
        assertEqual(settingsPoint[5], 96)
        assertEqual(applyPoint[1], "BOTTOMLEFT")
        assertEqual(applyPoint[5], 64)
        assertTrue(closePoint[5] < applyPoint[5], "Close must be on the line below the apply buttons")
        assertNotNil(ui.closeX)
    end)
end)

Test.describe("v1.4 real UI: channel order and color view", function()
    Test.it("shows saved channel order, color swatches and selected-tab checks", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        local L = h.ns.L
        assertFalse(ui.channelView:IsShown())
        assertTrue(ui.editorTitle:IsShown())

        ui.channelSettingsButton:Click()
        assertEqual(ui.rightView, "channels")
        assertTrue(ui.channelView:IsShown())
        assertFalse(ui.editorTitle:IsShown())
        assertEqual(ui.channelSettingsButton:GetText(), L.BTN_BACK_TO_TABS)
        assertListEqual(ui.channelViewRowNames, { "Trade", "General", "LocalDefense" })

        local rows = ui.channelViewRows
        for i = 1, 3 do
            assertTrue(rows[i].cb:IsShown())
            assertTrue(rows[i].label:IsShown())
            assertTrue(rows[i].swatch:IsShown())
        end
        assertEqual(rows[1].label:GetText(), "1. Trade")
        assertEqual(rows[2].label:GetText(), "2. General")
        assertEqual(rows[3].label:GetText(), "3. LocalDefense")
        assertColor(rawget(rows[1].swatchTexture, "__colorTexture"), color(0.2, 0.3, 0.4), "saved Trade color")
        assertColor(rawget(rows[2].swatchTexture, "__colorTexture"), color(0.5, 0.6, 0.7), "saved General color")
        assertColor(rawget(rows[3].swatchTexture, "__colorTexture"), color(0.9, 0.8, 0.7),
            "LocalDefense falls back to its live color")

        assertFalse(rows[1].cb:GetChecked(), "General tab does not show Trade")
        assertTrue(rows[2].cb:GetChecked(), "General tab shows General")
        assertFalse(rows[3].cb:GetChecked(), "General tab does not show LocalDefense")
        assertFalse(rows[1].up:IsEnabled())
        assertTrue(rows[1].down:IsEnabled())
        assertTrue(rows[3].up:IsEnabled())
        assertFalse(rows[3].down:IsEnabled())
        assertFalse(ui.channelViewNotice:IsShown(), "complete order/colors must not show the fallback notice")
    end)

    Test.it("toggles preset-tab channels and reorders draft order without changing live order", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        local L = h.ns.L
        ui.channelSettingsButton:Click()
        local rows = ui.channelViewRows

        -- General tab membership: check then uncheck Trade.
        rows[1].cb:SetChecked(true)
        rows[1].cb:Click()
        assertTrue(h.ns.ArrayContains(ui.draft.general.channels, "Trade"))
        assertTrue(ui.dirty)
        rows[1].cb:SetChecked(false)
        rows[1].cb:Click()
        assertFalse(h.ns.ArrayContains(ui.draft.general.channels, "Trade"))

        -- Select the preset tab on the left; the view refreshes its checkboxes.
        ui.tabRows[2].button:Click()
        assertEqual(ui:GetSelectedKey(), 1)
        rows = ui.channelViewRows
        assertTrue(rows[1].cb:GetChecked(), "TradeTab shows Trade")
        assertFalse(rows[2].cb:GetChecked())
        assertFalse(rows[3].cb:GetChecked())
        rows[3].cb:SetChecked(true)
        rows[3].cb:Click()
        assertTrue(h.ns.ArrayContains(ui.draft.tabs[1].channels, "LocalDefense"))
        assertFalse(h.ns.ArrayContains(ui.draft.general.channels, "LocalDefense"),
            "editing a preset tab must not alter General")

        -- Reorder: Trade down, then Trade down again.
        rows[1].down:Click()
        assertListEqual(ui.draft.channelOrder, { "General", "Trade", "LocalDefense" })
        assertListEqual(ui.channelViewRowNames, { "General", "Trade", "LocalDefense" })
        rows[2].down:Click()
        assertListEqual(ui.draft.channelOrder, { "General", "LocalDefense", "Trade" })
        assertListEqual(ui.channelViewRowNames, { "General", "LocalDefense", "Trade" })
        assertListEqual(channelNames(h.env), { "General", "Trade", "LocalDefense" },
            "live channel order must not change while editing the draft")

        -- Back to the tab editor.
        ui.channelSettingsButton:Click()
        assertEqual(ui.rightView, "tabs")
        assertFalse(ui.channelView:IsShown())
        assertTrue(ui.editorTitle:IsShown())
        assertEqual(ui.channelSettingsButton:GetText(), L.BTN_CHANNEL_SETTINGS)
    end)

    Test.it("edits channel colors through ColorPickerFrame and restores them on Cancel", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        local L = h.ns.L
        ui.channelSettingsButton:Click()
        local rows = ui.channelViewRows
        -- General is row 2 in the saved order.
        rows[2].swatch:Click()
        local picker = h.env.ColorPickerFrame
        assertNotNil(picker.info, "swatch click should open ColorPickerFrame")
        assertTrue(picker.shown)
        assertTrue(math.abs(picker.info.r - 0.5) <= 0.0001, "picker opens with the saved General color")

        picker._r, picker._g, picker._b = 0.1111, 0.2222, 0.3333
        picker.info.swatchFunc()
        assertColor(ui.draft.channelColors.General, color(0.1111, 0.2222, 0.3333), "picked General color")
        assertTrue(ui.dirty)
        assertColor(rawget(rows[2].swatchTexture, "__colorTexture"), color(0.1111, 0.2222, 0.3333),
            "row swatch updates while picking")

        picker.info.cancelFunc()
        assertColor(ui.draft.channelColors.General, color(0.5, 0.6, 0.7), "Cancel restores the previous color")
        assertFalse(ui.dirty, "Cancel restores the previous dirty state")
        assertColor(rawget(rows[2].swatchTexture, "__colorTexture"), color(0.5, 0.6, 0.7),
            "row swatch reverts on Cancel")
    end)

    Test.it("legacy presets show live channel colors and seed order/colors on first edit", function(t)
        local h = openUI(t, { db = F.db(legacyConfig()) })
        local ui = h.ns.UI
        local L = h.ns.L
        ui.channelSettingsButton:Click()
        local rows = ui.channelViewRows
        assertListEqual(ui.channelViewRowNames, { "General", "Trade", "LocalDefense" })
        assertColor(rawget(rows[1].swatchTexture, "__colorTexture"), color(0.11, 0.12, 0.13), "live General")
        assertColor(rawget(rows[2].swatchTexture, "__colorTexture"), color(0.21, 0.22, 0.23), "live Trade")
        assertColor(rawget(rows[3].swatchTexture, "__colorTexture"), color(0.9, 0.8, 0.7), "live LocalDefense")
        assertTrue(ui.channelViewNotice:IsShown(), "legacy preset should show the fallback notice")

        rows[2].swatch:Click()
        local picker = h.env.ColorPickerFrame
        assertNotNil(picker.info)
        picker._r, picker._g, picker._b = 0.44, 0.55, 0.66
        picker.info.swatchFunc()
        assertColor(ui.draft.channelColors.Trade, color(0.44, 0.55, 0.66), "edited Trade color")
        assertColor(ui.draft.channelColors.General, color(0.11, 0.12, 0.13),
            "editing one color seeds the other live channel colors")
        assertColor(ui.draft.channelColors.LocalDefense, color(0.9, 0.8, 0.7), "seeded LocalDefense color")
        assertNil(ui.draft.channelOrder, "editing a color alone must not create channelOrder")

        rows[1].down:Click()
        assertListEqual(ui.draft.channelOrder, { "Trade", "General", "LocalDefense" })
        assertFalse(ui.channelViewNotice:IsShown(), "notice hides once both order and colors exist")
    end)
end)
