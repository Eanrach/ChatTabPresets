-- 105_addon_v14_channel_ui_spec.lua
-- v1.4 real-UI coverage for the inline channel column and footer layout:
--   * Close sits below the apply row, at the far right; no separate channel page.
--   * The chat channel column itself shows order, text color swatches,
--     selected-tab checkboxes and draggable rows.
--   * Color swatches open ColorPickerFrame and edit draft.channelColors; Cancel
--     restores previous colors/dirty state.
--   * Dragging a channel row reorders draft.channelOrder without changing the
--     live channel order.
--   * Legacy presets show live channel values and seed colors when first edited.

local F = require("support.fixtures")

local function color(r, g, b)
    return { r = r, g = g, b = b }
end

local function assertColor(actual, expected, message)
    assertNotNil(actual, message or "color missing")
    local ar, ag, ab = actual.r, actual.g, actual.b
    if ar == nil then
        ar, ag, ab = actual[1], actual[2], actual[3]
    end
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

Test.describe("v1.4 real UI: footer and inline channel column layout", function()
    Test.it("moves Close below the apply row at the far right and keeps channels inline", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        local L = h.ns.L
        assertNil(ui.channelSettingsButton, "there must be no separate channel settings page button")
        assertNil(ui.channelView, "there must be no separate channel view frame")
        assertEqual(ui.closeButton:GetText(), L.BTN_CLOSE)

        local closePoint = rawget(ui.closeButton, "__points")
        local applyPoint = rawget(ui.applyButtons[1], "__points")
        assertEqual(closePoint[1], "BOTTOMRIGHT")
        assertEqual(closePoint[2], ui.configFrame)
        assertEqual(closePoint[3], "BOTTOMRIGHT")
        assertEqual(closePoint[4], -24)
        assertEqual(closePoint[5], 30)
        assertEqual(applyPoint[1], "BOTTOMLEFT")
        assertEqual(applyPoint[5], 64)
        assertTrue(closePoint[5] < applyPoint[5], "Close must be on the line below the apply buttons")
        assertNotNil(ui.closeX)
        assertEqual(ui.chanHint:GetText(), L.CHAN_HINT)
    end)

    Test.it("shows channel order, color swatches, checkboxes and drag wiring in the channel column", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        assertListEqual(ui.channelDisplayNames, { "Trade", "General", "LocalDefense" })
        local rows = ui.chanRows
        for i = 1, 3 do
            assertNotNil(rows[i].frame)
            assertTrue(rows[i].frame:IsShown())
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

        -- Rows are mouse-enabled frames registered for left-button drag with
        -- OnDragStart/OnDragStop scripts and a right-edge grip.
        for i = 1, 3 do
            assertTrue(rawget(rows[i].frame, "__mouseEnabled") == true)
            local drag = rawget(rows[i].frame, "__drag")
            assertTrue(type(drag) == "table" and drag[1] == "LeftButton", "row must register LeftButton drag")
            assertNotNil(rows[i].frame:GetScript("OnDragStart"))
            assertNotNil(rows[i].frame:GetScript("OnDragStop"))
        end
    end)
end)

Test.describe("v1.4 real UI: channel column editing", function()
    Test.it("toggles selected-tab channels and drag-reorders draft order without changing live order", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI

        -- General tab membership: check then uncheck Trade.
        local rows = ui.chanRows
        rows[1].cb:SetChecked(true)
        rows[1].cb:Click()
        assertTrue(h.ns.ArrayContains(ui.draft.general.channels, "Trade"))
        assertTrue(ui.dirty)
        rows[1].cb:SetChecked(false)
        rows[1].cb:Click()
        assertFalse(h.ns.ArrayContains(ui.draft.general.channels, "Trade"))

        -- Select the preset tab on the left; the column refreshes its checkboxes.
        ui.tabRows[2].button:Click()
        assertEqual(ui:GetSelectedKey(), 1)
        rows = ui.chanRows
        assertTrue(rows[1].cb:GetChecked(), "TradeTab shows Trade")
        assertFalse(rows[2].cb:GetChecked())
        assertFalse(rows[3].cb:GetChecked())
        rows[3].cb:SetChecked(true)
        rows[3].cb:Click()
        assertTrue(h.ns.ArrayContains(ui.draft.tabs[1].channels, "LocalDefense"))
        assertFalse(h.ns.ArrayContains(ui.draft.general.channels, "LocalDefense"),
            "editing a preset tab must not alter General")

        -- Live drag: a floating row preview follows the cursor and the list
        -- reorders during the drag (not only on release).
        local cursorY = 100
        ui.GetChannelDragCursor = function() return 100, cursorY end

        local draggedFrame = ui.chanRows[1].frame
        h.world:InvokeScript(draggedFrame, "OnDragStart")
        assertNotNil(ui.channelDrag, "drag start should record the dragged channel")
        assertEqual(ui.channelDrag.name, "Trade")
        assertTrue(ui.channelDragProxy.frame:IsShown(), "drag proxy should be shown while dragging")
        assertEqual(ui.channelDragProxy.label:GetText(), "1. Trade")
        assertColor(rawget(ui.channelDragProxy.swatchTexture, "__colorTexture"), color(0.2, 0.3, 0.4),
            "proxy swatch mirrors the dragged channel")
        assertTrue(ui.channelDragDriver:IsShown(), "drag update driver should run")
        assertNotNil(ui.channelDragDriver:GetScript("OnUpdate"))
        assertTrue(rawget(ui.chanRows[1].frame, "__alpha") == 0.35, "the dragged row placeholder dims")

        -- Small movement (below threshold) keeps the order stable.
        cursorY = 96
        ui:OnChannelDragUpdate(0)
        assertListEqual(ui.draft.channelOrder, { "Trade", "General", "LocalDefense" })

        -- Moving the pointer down by more than half a row height swaps the
        -- dragged channel down immediately, while the button is still held.
        cursorY = 75
        ui:OnChannelDragUpdate(0)
        assertListEqual(ui.draft.channelOrder, { "General", "Trade", "LocalDefense" })
        assertListEqual(ui.channelDisplayNames, { "General", "Trade", "LocalDefense" })
        assertEqual(ui.channelDrag.index, 2)
        assertTrue(rawget(ui.chanRows[2].frame, "__alpha") == 0.35, "placeholder follows the dragged channel")
        assertTrue(ui.channelDragProxy.frame:IsShown(), "proxy stays visible during live sorting")
        assertTrue(rawget(ui.channelDragProxy.frame, "__points") ~= nil, "proxy position follows cursor updates")

        -- Same cursor position again must not oscillate.
        ui:OnChannelDragUpdate(0)
        assertListEqual(ui.draft.channelOrder, { "General", "Trade", "LocalDefense" })

        -- Move one more row down.
        cursorY = 55
        ui:OnChannelDragUpdate(0)
        assertListEqual(ui.draft.channelOrder, { "General", "LocalDefense", "Trade" })
        assertListEqual(ui.channelDisplayNames, { "General", "LocalDefense", "Trade" })
        h.world:InvokeScript(draggedFrame, "OnDragStop")
        assertNil(ui.channelDrag, "drag stop clears the drag state")
        assertFalse(ui.channelDragProxy.frame:IsShown(), "proxy hides on release")
        assertFalse(ui.channelDragDriver:IsShown(), "update driver stops on release")
        for i = 1, 3 do
            assertEqual(rawget(ui.chanRows[i].frame, "__alpha"), 1, "placeholder alpha restores")
        end

        -- Drag Trade back up from row 3 to row 1.
        local secondFrame = ui.chanRows[3].frame
        cursorY = 55
        h.world:InvokeScript(secondFrame, "OnDragStart")
        assertEqual(ui.channelDrag.name, "Trade")
        assertEqual(ui.channelDragProxy.label:GetText(), "3. Trade")
        cursorY = 75
        ui:OnChannelDragUpdate(0)
        assertListEqual(ui.draft.channelOrder, { "General", "Trade", "LocalDefense" })
        cursorY = 95
        ui:OnChannelDragUpdate(0)
        assertListEqual(ui.draft.channelOrder, { "Trade", "General", "LocalDefense" })
        h.world:InvokeScript(secondFrame, "OnDragStop")
        assertNil(ui.channelDrag)
        assertListEqual(ui.draft.channelOrder, { "Trade", "General", "LocalDefense" })
        assertEqual(ui.chanRows[1].label:GetText(), "1. Trade")
        assertEqual(ui.chanRows[3].label:GetText(), "3. LocalDefense")
        assertListEqual(channelNames(h.env), { "General", "Trade", "LocalDefense" },
            "live channel order must not change while editing the draft")
    end)

    Test.it("edits channel colors through ColorPickerFrame and restores them on Cancel", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        local rows = ui.chanRows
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

    Test.it("legacy presets show live channel colors in the column and seed values on first edit", function(t)
        local h = openUI(t, { db = F.db(legacyConfig()) })
        local ui = h.ns.UI
        local rows = ui.chanRows
        assertListEqual(ui.channelDisplayNames, { "General", "Trade", "LocalDefense" })
        assertColor(rawget(rows[1].swatchTexture, "__colorTexture"), color(0.11, 0.12, 0.13), "live General")
        assertColor(rawget(rows[2].swatchTexture, "__colorTexture"), color(0.21, 0.22, 0.23), "live Trade")
        assertColor(rawget(rows[3].swatchTexture, "__colorTexture"), color(0.9, 0.8, 0.7), "live LocalDefense")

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

        -- Dragging the first row down initializes channelOrder for the legacy preset.
        local cursorY = 100
        ui.GetChannelDragCursor = function() return 100, cursorY end
        local draggedFrame = ui.chanRows[1].frame
        h.world:InvokeScript(draggedFrame, "OnDragStart")
        cursorY = 75
        ui:OnChannelDragUpdate(0)
        h.world:InvokeScript(draggedFrame, "OnDragStop")
        assertListEqual(ui.draft.channelOrder, { "Trade", "General", "LocalDefense" })
        assertListEqual(channelNames(h.env), { "General", "Trade", "LocalDefense" })
    end)

    Test.it("does not report unsaved changes when a click or drag ends at the original order", function(t)
        local h = openUI(t, { db = F.db(savedConfig()) })
        local ui = h.ns.UI
        local cursorY = 100
        ui.GetChannelDragCursor = function() return 100, cursorY end

        -- Click-like drag with no movement must not mark the draft dirty.
        local draggedFrame = ui.chanRows[1].frame
        h.world:InvokeScript(draggedFrame, "OnDragStart")
        assertFalse(ui.dirty, "starting a drag alone must not dirty the draft")
        ui:OnChannelDragUpdate(0)
        h.world:InvokeScript(draggedFrame, "OnDragStop")
        assertFalse(ui.dirty, "no movement must not dirty the draft")
        assertFalse(ui:ShouldConfirmClose(), "closing must not prompt after an inactive drag")
        assertListEqual(ui.draft.channelOrder, { "Trade", "General", "LocalDefense" })

        -- Drag down one row (dirty during the drag), then drag back up to the
        -- original position before releasing: dirty must be restored on stop.
        draggedFrame = ui.chanRows[1].frame
        h.world:InvokeScript(draggedFrame, "OnDragStart")
        assertFalse(ui.dirty)
        cursorY = 75
        ui:OnChannelDragUpdate(0)
        assertListEqual(ui.draft.channelOrder, { "General", "Trade", "LocalDefense" })
        assertTrue(ui.dirty, "live reorder marks the draft dirty while dragging")
        cursorY = 100
        ui:OnChannelDragUpdate(0)
        assertListEqual(ui.draft.channelOrder, { "Trade", "General", "LocalDefense" })
        h.world:InvokeScript(draggedFrame, "OnDragStop")
        assertFalse(ui.dirty, "returning to the original order restores the previous dirty state")
        assertFalse(ui:ShouldConfirmClose(), "closing must not prompt when the final order is unchanged")
        assertListEqual(ui.draft.channelOrder, { "Trade", "General", "LocalDefense" })
        assertFalse(ui.channelDragProxy.frame:IsShown())
        assertFalse(ui.channelDragDriver:IsShown())
    end)
end)
