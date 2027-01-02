-- ChatTabPresets - custom configuration UI, dialogs and onboarding surfaces

local addonName, ns = ...

local L = ns.L
local UI = {}
ns.UI = UI

local COLORS = {
    bg = { 0.035, 0.043, 0.058, 0.985 },
    panel = { 0.065, 0.078, 0.100, 0.96 },
    panelAlt = { 0.090, 0.106, 0.132, 0.96 },
    row = { 0.085, 0.100, 0.125, 0.96 },
    rowHover = { 0.120, 0.135, 0.160, 0.98 },
    rowSelected = { 0.205, 0.166, 0.095, 0.98 },
    border = { 0.26, 0.24, 0.20, 1.0 },
    borderSoft = { 0.18, 0.20, 0.24, 0.9 },
    borderGold = { 0.83, 0.67, 0.36, 1.0 },
    gold = { 1.00, 0.83, 0.50 },
    goldDim = { 0.78, 0.63, 0.36 },
    text = { 0.94, 0.93, 0.90 },
    muted = { 0.67, 0.70, 0.75 },
    dim = { 0.48, 0.52, 0.58 },
    green = { 0.58, 0.88, 0.64 },
    red = { 0.96, 0.46, 0.42 },
    overlay = { 0.0, 0.0, 0.0, 0.62 },
}

local CONFIG_WIDTH = 900
local CONFIG_HEIGHT = 700
local RIGHT_PANEL_WIDTH = 626
local LEFT_PANEL_WIDTH = 212
local CONTENT_TOP = -78
local CONTENT_BOTTOM = 132
local CONTENT_HEIGHT = CONFIG_HEIGHT + CONTENT_TOP - CONTENT_BOTTOM -- 490

-- ---------------------------------------------------------------------------
-- Drawing helpers
-- ---------------------------------------------------------------------------

-- Draws a flat background + four 1px border lines without relying on
-- BackdropTemplate, which keeps the UI independent of template availability.
local function SkinBox(frame, bgColor, borderColor)
    local skin = { edges = {} }
    local bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(frame)
    bg:SetColorTexture(unpack(bgColor))
    skin.bg = bg

    local thickness = 1
    local top = frame:CreateTexture(nil, "BORDER")
    top:SetColorTexture(unpack(borderColor))
    top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    top:SetHeight(thickness)
    local bottom = frame:CreateTexture(nil, "BORDER")
    bottom:SetColorTexture(unpack(borderColor))
    bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(thickness)
    local left = frame:CreateTexture(nil, "BORDER")
    left:SetColorTexture(unpack(borderColor))
    left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    left:SetWidth(thickness)
    local right = frame:CreateTexture(nil, "BORDER")
    right:SetColorTexture(unpack(borderColor))
    right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    right:SetWidth(thickness)
    skin.edges = { top, bottom, left, right }
    return skin
end

local function SetSkinColors(skin, bgColor, borderColor)
    if not skin then
        return
    end
    if skin.bg and bgColor then
        skin.bg:SetColorTexture(unpack(bgColor))
    end
    if skin.edges and borderColor then
        for _, edge in ipairs(skin.edges) do
            edge:SetColorTexture(unpack(borderColor))
        end
    end
end

local function CreateFontString(parent, layer, font, text, color)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY", font or "GameFontHighlight")
    fs:SetText(text or "")
    if color then
        fs:SetTextColor(unpack(color))
    end
    fs:SetJustifyH("LEFT")
    return fs
end

local function AddAccentLine(frame, y, left, right, color)
    local line = frame:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(unpack(color or COLORS.gold))
    line:SetPoint("TOPLEFT", frame, "TOPLEFT", left, y)
    line:SetPoint("TOPRIGHT", frame, "TOPRIGHT", right, y)
    line:SetHeight(2)
    return line
end

local function SafeAddSpecialFrame(name)
    if type(UISpecialFrames) == "table" then
        if not ns.ArrayContains(UISpecialFrames, name) then
            UISpecialFrames[#UISpecialFrames + 1] = name
        end
    end
end

-- Rough line-count estimation for dialog auto-sizing. Fonts in WoW are not
-- measurable before layout in every client build, so this uses conservative
-- character widths instead. Chinese characters count as two units.
-- Shows a two-line tooltip. disabledBody is used when the button is disabled
-- (e.g. "Apply selected" while the General row is highlighted).
local function AttachTooltip(button, title, body, disabledBody)
    button:SetScript("OnEnter", function(self)
        if not GameTooltip then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        local titleText = type(title) == "function" and title() or title
        local bodyText = type(body) == "function" and body() or body
        if disabledBody and type(self.IsEnabled) == "function" and not self:IsEnabled() then
            bodyText = disabledBody
        end
        GameTooltip:AddLine(tostring(titleText or ""), 1.0, 0.82, 0.50, true)
        GameTooltip:AddLine(tostring(bodyText or ""), 1.0, 1.0, 1.0, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
end

local function EstimateDialogHeight(body, width)
    local usable = math.max(160, width - 48)
    local charsPerUnit = 6.4
    local maxUnits = math.max(20, math.floor(usable / charsPerUnit))
    local lines = 0
    local text = tostring(body or "") .. "\n"
    for line in text:gmatch("(.-)\n") do
        local units = 0
        for char in line:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            if #char >= 3 then
                units = units + 2
            else
                units = units + 1
            end
        end
        lines = lines + math.max(1, math.ceil(units / maxUnits))
    end
    return 60 + lines * 20 + 88
end

function UI:EstimateDialogHeight(body, width)
    return EstimateDialogHeight(body, width)
end

-- Color helpers for the channel settings view. Preset colors use the same
-- 4-decimal rounding as Core validation.
local function clampColorComponent(value)
    if type(value) ~= "number" then
        return 1
    end
    if value < 0 then
        return 0
    end
    if value > 1 then
        return 1
    end
    return math.floor(value * 10000 + 0.5) / 10000
end

local function normalizedColor(r, g, b)
    return {
        r = clampColorComponent(r),
        g = clampColorComponent(g),
        b = clampColorComponent(b),
    }
end

-- ---------------------------------------------------------------------------
-- Escape handling
-- ---------------------------------------------------------------------------
-- EnableKeyboard / SetPropagateKeyboardInput are protected in combat. We own
-- the keyboard only out of combat, for whichever of our two frames is topmost,
-- and always leave it propagating normally for every key except the Escape
-- that we handle. UISpecialFrames remains registered as a fallback for combat
-- and for clients where keyboard capture is unavailable.

function UI:GetEscapeKeyboardOwner()
    if self.dialogFrame and self.dialogFrame:IsShown() then
        return self.dialogFrame
    end
    if self.configFrame and self.configFrame:IsShown() then
        return self.configFrame
    end
    return nil
end

function UI:UpdateEscapeCapture(resetPropagation)
    if ns.InCombatLockdown() then
        return
    end
    local desired = self:GetEscapeKeyboardOwner()
    local previous = self.keyboardOwner
    if previous and previous ~= desired then
        -- Do not reset propagation on the old owner here: this can run while
        -- its OnKeyDown is still handling the current Escape (we just opened a
        -- confirmation), and that key must stay consumed. Re-enabling the frame
        -- later always sets propagation back to true below.
        if type(previous.EnableKeyboard) == "function" then
            pcall(previous.EnableKeyboard, previous, false)
        end
    end
    self.keyboardOwner = desired
    if desired then
        if desired ~= previous and type(desired.EnableKeyboard) == "function" then
            pcall(desired.EnableKeyboard, desired, true)
        end
        if resetPropagation ~= false and type(desired.SetPropagateKeyboardInput) == "function" then
            pcall(desired.SetPropagateKeyboardInput, desired, true)
        end
    end
end

-- One Escape press is routed once even when both an EditBox callback and the
-- owning frame's OnKeyDown see the same key event. A real key press always has
-- a later timestamp than the previous one.
function UI:HandleEscapeKey()
    local now = ns.MonoNow()
    if self.lastEscapeHandledAt == now then
        return true
    end
    self.lastEscapeHandledAt = now
    if self.dialogFrame and self.dialogFrame:IsShown() then
        self.dialogFrame:Hide()
        return true
    end
    if self.configFrame and self.configFrame:IsShown() then
        self:RequestCloseConfig()
        return true
    end
    return false
end

function UI:OnEscapeKeyDown(key)
    local owner = self.keyboardOwner
    if key ~= "ESCAPE" then
        if not ns.InCombatLockdown() and owner
            and type(owner.SetPropagateKeyboardInput) == "function" then
            pcall(owner.SetPropagateKeyboardInput, owner, true)
        end
        return
    end
    if ns.InCombatLockdown() then
        -- Protected: let the built-in Escape path / UISpecialFrames handle it.
        return
    end
    if owner and type(owner.SetPropagateKeyboardInput) == "function" then
        pcall(owner.SetPropagateKeyboardInput, owner, false)
    end
    self:HandleEscapeKey()
    -- The "do not propagate" choice applies when this handler returns, so
    -- restore normal propagation for future keys on the next tick.
    local function restore()
        if not ns.InCombatLockdown() then
            self:UpdateEscapeCapture(true)
        end
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0, restore)
    else
        restore()
    end
end

-- ---------------------------------------------------------------------------
-- Config frame construction
-- ---------------------------------------------------------------------------

function UI:CreateConfigFrame()
    if self.configFrame then
        return
    end

    local frame = CreateFrame("Frame", "ChatTabPresetsConfigFrame", UIParent)
    self.configFrame = frame
    frame:SetSize(CONFIG_WIDTH, CONFIG_HEIGHT)
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 10)
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:Hide()

    SkinBox(frame, COLORS.bg, COLORS.border)
    AddAccentLine(frame, 0, 0, 0, COLORS.borderGold)

    -- Drag handle over the title area.
    local drag = CreateFrame("Frame", nil, frame)
    drag:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    drag:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -44, 0)
    drag:SetHeight(62)
    drag:EnableMouse(true)
    drag:RegisterForDrag("LeftButton")
    drag:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    drag:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
    end)
    self.dragHandle = drag

    local title = CreateFontString(frame, "OVERLAY", "GameFontNormalLarge", L.WINDOW_TITLE, COLORS.gold)
    title:SetPoint("TOPLEFT", 24, -16)
    title:SetWidth(780)
    title:SetHeight(26)
    local subtitle = CreateFontString(frame, "OVERLAY", "GameFontHighlightSmall", L.WINDOW_SUBTITLE, COLORS.muted)
    subtitle:SetPoint("TOPLEFT", 24, -44)
    subtitle:SetWidth(860)
    subtitle:SetHeight(18)

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -8)
    close:SetScript("OnClick", function()
        UI:RequestCloseConfig()
    end)
    self.closeX = close

    -- Left panel: preset tab list.
    local left = CreateFrame("Frame", nil, frame)
    left:SetPoint("TOPLEFT", frame, "TOPLEFT", 24, CONTENT_TOP)
    left:SetSize(LEFT_PANEL_WIDTH, CONTENT_HEIGHT)
    SkinBox(left, COLORS.panel, COLORS.borderSoft)
    self.leftPanel = left

    local listHeader = CreateFontString(left, "OVERLAY", "GameFontNormalSmall", L.TAB_LIST_HEADER, COLORS.gold)
    listHeader:SetPoint("TOPLEFT", 12, -11)
    listHeader:SetWidth(180)
    listHeader:SetHeight(16)

    local rowsContainer = CreateFrame("Frame", nil, left)
    rowsContainer:SetPoint("TOPLEFT", left, "TOPLEFT", 12, -34)
    rowsContainer:SetSize(188, CONTENT_HEIGHT - 34 - 48)
    self.tabRowsContainer = rowsContainer
    self.tabRows = {}

    local addButton = CreateFrame("Button", nil, left, "UIPanelButtonTemplate")
    addButton:SetPoint("BOTTOMLEFT", left, "BOTTOMLEFT", 10, 10)
    addButton:SetSize(192, 24)
    addButton:SetText(L.TAB_ADD)
    addButton:SetScript("OnClick", function()
        UI:OnAddTab()
    end)
    self.addTabButton = addButton

    -- Right panel: editor.
    local right = CreateFrame("Frame", nil, frame)
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", 14, 0)
    right:SetSize(RIGHT_PANEL_WIDTH, CONTENT_HEIGHT)
    SkinBox(right, COLORS.panel, COLORS.borderSoft)
    self.rightPanel = right

    local editorTitle = CreateFontString(right, "OVERLAY", "GameFontNormal", "", COLORS.text)
    editorTitle:SetPoint("TOPLEFT", 16, -11)
    editorTitle:SetWidth(340)
    editorTitle:SetHeight(22)
    self.editorTitle = editorTitle

    -- Up / down / delete buttons for a selected custom tab.
    local function smallButton(text, rightOffset, callback)
        local b = CreateFrame("Button", nil, right, "UIPanelButtonTemplate")
        b:SetSize(58, 22)
        b:SetPoint("TOPRIGHT", right, "TOPRIGHT", -rightOffset, -9)
        b:SetText(text)
        b:SetScript("OnClick", callback)
        return b
    end
    self.deleteTabButton = smallButton(L.BTN_DELETE_TAB, 12, function()
        UI:OnDeleteTab()
    end)
    self.deleteTabButton:SetWidth(86)
    self.moveDownButton = smallButton(L.BTN_DOWN, 106, function()
        UI:OnMoveTab(1)
    end)
    self.moveUpButton = smallButton(L.BTN_UP, 172, function()
        UI:OnMoveTab(-1)
    end)

    local nameLabel = CreateFontString(right, "OVERLAY", "GameFontNormalSmall", L.NAME_LABEL, COLORS.gold)
    nameLabel:SetPoint("TOPLEFT", 16, -37)
    nameLabel:SetWidth(360)
    nameLabel:SetHeight(16)
    self.nameLabel = nameLabel

    local nameBox = CreateFrame("EditBox", nil, right)
    nameBox:SetPoint("TOPLEFT", 16, -55)
    nameBox:SetSize(360, 26)
    nameBox:SetAutoFocus(false)
    nameBox:SetMaxLetters(64)
    nameBox:SetFontObject(GameFontHighlight)
    nameBox:SetTextColor(unpack(COLORS.text))
    nameBox:SetTextInsets(8, 8, 4, 4)
    nameBox:SetText("")
    SkinBox(nameBox, COLORS.panelAlt, COLORS.borderSoft)
    nameBox:SetScript("OnTextChanged", function(edit, userInput)
        if UI.updatingEditor or not userInput then
            return
        end
        UI:OnNameChanged(edit:GetText())
    end)
    nameBox:SetScript("OnEnterPressed", function(edit)
        edit:ClearFocus()
    end)
    nameBox:SetScript("OnEscapePressed", function(edit)
        edit:ClearFocus()
        if not ns.InCombatLockdown() then
            UI:HandleEscapeKey()
        end
    end)
    self.nameBox = nameBox

    local nameHint = CreateFontString(right, "OVERLAY", "GameFontNormalSmall", L.NAME_HINT, COLORS.dim)
    nameHint:SetPoint("TOPLEFT", 388, -55)
    nameHint:SetWidth(222)
    nameHint:SetHeight(38)
    nameHint:SetWordWrap(true)
    self.nameHint = nameHint

    local generalNote = CreateFontString(right, "OVERLAY", "GameFontHighlightSmall", L.NAME_GENERAL_NOTE, COLORS.muted)
    generalNote:SetPoint("TOPLEFT", 16, -37)
    generalNote:SetWidth(594)
    generalNote:SetHeight(32)
    generalNote:SetWordWrap(true)
    self.generalNote = generalNote

    local msgHeader = CreateFontString(right, "OVERLAY", "GameFontNormalSmall", L.MSG_HEADER, COLORS.gold)
    msgHeader:SetWidth(320)
    msgHeader:SetHeight(16)
    self.msgHeader = msgHeader
    local msgHint = CreateFontString(right, "OVERLAY", "GameFontNormalSmall", L.MSG_HINT, COLORS.dim)
    msgHint:SetWidth(320)
    msgHint:SetHeight(16)
    self.msgHint = msgHint
    local chanHeader = CreateFontString(right, "OVERLAY", "GameFontNormalSmall", L.CHAN_HEADER, COLORS.gold)
    chanHeader:SetWidth(260)
    chanHeader:SetHeight(16)
    self.chanHeader = chanHeader
    local chanHint = CreateFontString(right, "OVERLAY", "GameFontNormalSmall", L.CHAN_HINT, COLORS.dim)
    chanHint:SetWidth(260)
    chanHint:SetHeight(16)
    self.chanHint = chanHint

    local msgScroll = CreateFrame("ScrollFrame", "ChatTabPresetsMsgScroll", right, "UIPanelScrollFrameTemplate")
    local msgContent = CreateFrame("Frame", nil, msgScroll)
    msgContent:SetSize(300, 20)
    msgScroll:SetScrollChild(msgContent)
    self.msgScroll = msgScroll
    self.msgContent = msgContent

    local chanScroll = CreateFrame("ScrollFrame", "ChatTabPresetsChanScroll", right, "UIPanelScrollFrameTemplate")
    local chanContent = CreateFrame("Frame", nil, chanScroll)
    chanContent:SetSize(260, 20)
    chanScroll:SetScrollChild(chanContent)
    self.chanScroll = chanScroll
    self.chanContent = chanContent

    self.noChannelsText = CreateFontString(chanContent, "OVERLAY", "GameFontHighlightSmall", L.NO_CHANNELS, COLORS.muted)
    self.noChannelsText:SetPoint("TOPLEFT", 0, -2)
    self.noChannelsText:SetWidth(250)
    self.noChannelsText:SetHeight(70)
    self.noChannelsText:SetJustifyH("LEFT")
    self.noChannelsText:SetWordWrap(true)
    self.noChannelsText:Hide()

    self.msgRows = {}
    self.chanRows = {}

    -- Floating row preview + per-frame update driver for live channel drag
    -- sorting. The proxy follows the cursor while the underlying list reorders.
    local dragDriver = CreateFrame("Frame", nil, frame)
    dragDriver:SetPoint("TOPLEFT", frame, "TOPLEFT")
    dragDriver:SetSize(1, 1)
    dragDriver:Hide()
    dragDriver:SetScript("OnUpdate", function(_, elapsed)
        UI:OnChannelDragUpdate(elapsed)
    end)
    self.channelDragDriver = dragDriver

    local dragProxy = CreateFrame("Frame", nil, UIParent)
    dragProxy:SetSize(260, 20)
    dragProxy:SetFrameStrata("DIALOG")
    dragProxy:EnableMouse(false)
    dragProxy:Hide()
    SkinBox(dragProxy, COLORS.rowHover, COLORS.borderGold)
    local proxyLabel = CreateFontString(dragProxy, "OVERLAY", "GameFontHighlightSmall")
    proxyLabel:SetPoint("LEFT", dragProxy, "LEFT", 22, 0)
    proxyLabel:SetJustifyH("LEFT")
    proxyLabel:SetWordWrap(false)
    proxyLabel:SetMaxLines(1)
    proxyLabel:SetWidth(162)
    proxyLabel:SetHeight(18)
    proxyLabel:SetTextColor(unpack(COLORS.gold))
    local proxySwatch = dragProxy:CreateTexture(nil, "ARTWORK")
    proxySwatch:SetSize(22, 18)
    proxySwatch:SetPoint("TOPLEFT", dragProxy, "TOPLEFT", 186, -1)
    for line = 1, 3 do
        local grip = dragProxy:CreateTexture(nil, "ARTWORK")
        grip:SetSize(16, 1)
        grip:SetPoint("TOPRIGHT", dragProxy, "TOPRIGHT", -6, -5 - (line - 1) * 4)
        grip:SetColorTexture(unpack(COLORS.dim))
    end
    self.channelDragProxy = {
        frame = dragProxy,
        label = proxyLabel,
        swatchTexture = proxySwatch,
    }

    -- Footer: status, read/save actions, and the four apply buttons.
    local status = CreateFontString(frame, "OVERLAY", "GameFontHighlightSmall", "", COLORS.muted)
    status:SetPoint("BOTTOMLEFT", 24, 10)
    status:SetWidth(760)
    status:SetHeight(42)
    status:SetJustifyH("LEFT")
    status:SetJustifyV("BOTTOM")
    status:SetWordWrap(true)
    self.statusText = status

    local function footerButton(text, width, x, y, callback, anchor)
        local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        b:SetSize(width, 26)
        if anchor == "right" then
            b:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", x, y)
        else
            b:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, y)
        end
        b:SetText(text)
        b:SetScript("OnClick", callback)
        return b
    end

    -- Row 1: read + save + discard.
    self.readAllButton = footerButton(L.BTN_READ_ALL, 162, 24, 96, function()
        UI:OnReadAll()
    end)
    AttachTooltip(self.readAllButton, L.TT_READ_ALL_TITLE, L.TT_READ_ALL_BODY)

    self.readSelectedButton = footerButton(L.BTN_READ_SELECTED, 180, 194, 96, function()
        UI:OnReadSelected()
    end)
    AttachTooltip(self.readSelectedButton, L.TT_READ_SELECTED_TITLE, L.TT_READ_SELECTED_BODY)

    self.saveButton = footerButton(L.BTN_SAVE, 112, 382, 96, function()
        UI:OnSave()
    end)
    self.discardButton = footerButton(L.BTN_DISCARD, 96, 502, 96, function()
        UI:OnDiscard()
    end)

    -- Row 3: Close sits below the apply row, at the far right.
    self.closeButton = footerButton(L.BTN_CLOSE, 84, -24, 30, function()
        UI:RequestCloseConfig()
    end, "right")

    -- Row 2: the four apply modes.
    self.applyGroupLabel = CreateFontString(frame, "OVERLAY", "GameFontNormalSmall", L.APPLY_GROUP_LABEL, COLORS.gold)
    self.applyGroupLabel:SetPoint("BOTTOMLEFT", 24, 71)
    self.applyGroupLabel:SetWidth(112)
    self.applyGroupLabel:SetHeight(16)

    self.applyButtons = {}
    self.applyButtonByMode = {}
    self.applyModes = { "replace_all", "add_all", "replace_selected", "add_selected" }
    local applyButtonSpecs = {
        { mode = "replace_all", text = L.BTN_APPLY_ALL_REPLACE, tipTitle = L.TT_APPLY_ALL_REPLACE_TITLE, tipBody = L.TT_APPLY_ALL_REPLACE_BODY },
        { mode = "add_all", text = L.BTN_APPLY_ALL_ADD, tipTitle = L.TT_APPLY_ALL_ADD_TITLE, tipBody = L.TT_APPLY_ALL_ADD_BODY },
        { mode = "replace_selected", text = L.BTN_APPLY_SELECTED_REPLACE, tipTitle = L.TT_APPLY_SELECTED_REPLACE_TITLE, tipBody = L.TT_APPLY_SELECTED_REPLACE_BODY },
        { mode = "add_selected", text = L.BTN_APPLY_SELECTED_ADD, tipTitle = L.TT_APPLY_SELECTED_ADD_TITLE, tipBody = L.TT_APPLY_SELECTED_ADD_BODY },
    }
    for index, spec in ipairs(applyButtonSpecs) do
        local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        button:SetSize(178, 26)
        button:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 138 + (index - 1) * 186, 64)
        button:SetText(spec.text)
        button:SetScript("OnClick", function()
            UI:OnApplyMode(spec.mode)
        end)
        AttachTooltip(button, spec.tipTitle, spec.tipBody, L.TT_APPLY_SELECTED_DISABLED)
        self.applyButtons[index] = button
        self.applyButtonByMode[spec.mode] = button
    end

    frame:SetScript("OnHide", function()
        UI:UpdateEscapeCapture()
        if UI.allowHide then
            return
        end
        if UI.closeConfirmPending then
            -- Escape/UISpecialFrames hid the window while a close confirmation
            -- is pending; keep the draft and bring the window back behind it.
            UI:ReopenConfigAfterEscape()
            return
        end
        if UI:ShouldConfirmClose() then
            UI:ShowCloseConfirm()
            UI:ReopenConfigAfterEscape()
            return
        end
        UI:OnConfigHidden()
    end)
    frame:SetScript("OnShow", function()
        UI:UpdateEscapeCapture()
    end)
    frame:SetScript("OnKeyDown", function(_, key)
        UI:OnEscapeKeyDown(key)
    end)

    SafeAddSpecialFrame("ChatTabPresetsConfigFrame")
    -- Register the dialog overlay name now too, so Escape works even before
    -- the first dialog is lazily created.
    SafeAddSpecialFrame("ChatTabPresetsDialogFrame")
end

-- One checkbox row in the editor's scroll content.
function UI:EnsureCheckRow(pool, index, content, kind, contentWidth)
    local row = pool[index]
    if row then
        return row
    end
    local cb = CreateFrame("CheckButton", nil, content)
    cb:SetSize(20, 20)
    cb:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
    cb:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
    cb:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
    cb:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
    cb:SetHitRectInsets(0, -(contentWidth - 22), 0, 0)

    local label = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetMaxLines(1)
    label:SetWidth(contentWidth - 26)
    label:SetTextColor(unpack(COLORS.text))

    cb.rowKind = kind
    cb.rowValue = nil
    cb:SetScript("OnClick", function(button)
        local value = button.rowValue
        if value == nil then
            return
        end
        local checked = button:GetChecked() and true or false
        if button.rowKind == "msg" then
            UI:SetMessageSelected(value, checked)
        else
            UI:SetChannelSelected(value, checked)
        end
    end)

    row = { button = cb, label = label, kind = kind }
    pool[index] = row
    return row
end

function UI:CreateCheckRowTooltip(row)
    local cb = row.button
    cb:SetScript("OnEnter", function(button)
        if not button.rowValue or not GameTooltip then
            return
        end
        if button.rowKind == "chan" then
            GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
            GameTooltip:AddLine(tostring(button.rowTooltipText or button.rowValue), 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    cb:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
end

-- ---------------------------------------------------------------------------
-- Channel column: inline color swatches and drag ordering
-- ---------------------------------------------------------------------------

local function findColorIgnoreCase(map, name)
    if type(map) ~= "table" or type(name) ~= "string" then
        return nil
    end
    local direct = map[name]
    if direct ~= nil then
        return direct
    end
    local lower = ns.Lower(name)
    for key, value in pairs(map) do
        if type(key) == "string" and ns.Lower(key) == lower then
            return value
        end
    end
    return nil
end

-- One channel row in the tab editor: checkbox for the selected preset tab,
-- color swatch, and a draggable row body with a grip at the right edge.
function UI:EnsureChannelRow(index)
    local row = self.chanRows[index]
    if row then
        return row
    end
    local content = self.chanContent
    local rowFrame = CreateFrame("Frame", nil, content)
    rowFrame:SetSize(260, 20)
    rowFrame:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -((index - 1) * 20))
    rowFrame:EnableMouse(true)
    rowFrame:RegisterForDrag("LeftButton")

    -- Three small grip lines at the right edge indicate the row is draggable.
    for line = 1, 3 do
        local grip = rowFrame:CreateTexture(nil, "ARTWORK")
        grip:SetSize(16, 1)
        grip:SetPoint("TOPRIGHT", rowFrame, "TOPRIGHT", -6, -5 - (line - 1) * 4)
        grip:SetColorTexture(unpack(COLORS.dim))
    end

    local cb = CreateFrame("CheckButton", nil, rowFrame)
    cb:SetSize(20, 20)
    cb:SetPoint("LEFT", rowFrame, "LEFT", 0, 0)
    cb:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
    cb:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
    cb:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
    cb:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")

    local label = CreateFontString(rowFrame, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetMaxLines(1)
    label:SetWidth(162)
    label:SetHeight(18)
    label:SetTextColor(unpack(COLORS.text))

    local swatch = CreateFrame("Button", nil, rowFrame)
    swatch:SetSize(22, 18)
    swatch:SetPoint("TOPRIGHT", rowFrame, "TOPRIGHT", -52, -1)
    SkinBox(swatch, COLORS.panelAlt, COLORS.border)
    local swatchTexture = swatch:CreateTexture(nil, "ARTWORK")
    swatchTexture:SetPoint("TOPLEFT", swatch, "TOPLEFT", 1, -1)
    swatchTexture:SetPoint("BOTTOMRIGHT", swatch, "BOTTOMRIGHT", -1, 1)

    row = {
        frame = rowFrame,
        cb = cb,
        label = label,
        swatch = swatch,
        swatchTexture = swatchTexture,
        index = index,
        name = nil,
        labelText = "",
    }
    cb:SetScript("OnClick", function(button)
        local name = row.name
        if not name then
            return
        end
        UI:SetChannelSelected(name, button:GetChecked() and true or false)
        UI:RefreshChannelColumn()
    end)
    swatch:SetScript("OnClick", function()
        if row.name then
            UI:OnChannelColorClick(row.name)
        end
    end)
    swatch:SetScript("OnEnter", function(button)
        if not GameTooltip or not row.name then
            return
        end
        GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
        GameTooltip:AddLine(row.labelText ~= "" and row.labelText or row.name, 1, 1, 1, true)
        GameTooltip:AddLine(L.CHANNEL_COLOR_TOOLTIP, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    swatch:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
    rowFrame:SetScript("OnDragStart", function()
        UI:OnChannelDragStart(row)
    end)
    rowFrame:SetScript("OnDragStop", function()
        UI:OnChannelDragStop(row)
    end)
    self.chanRows[index] = row
    return row
end

function UI:RefreshChannelColumn(resetScroll)
    if not self.draft then
        return
    end
    local spec = self:GetSelectedSpec()
    if not spec then
        return
    end
    local entries = self:BuildChannelEntries(spec)
    local currentColors = ns.GetCurrentChannelColors()
    self.channelDisplayNames = {}
    for index, entry in ipairs(entries) do
        local row = self:EnsureChannelRow(index)
        row.name = entry.name
        row.index = index
        local suffix = ""
        if entry.disabled then
            suffix = L.CHANNEL_UNAVAILABLE_SUFFIX
        elseif entry.missing then
            suffix = L.CHANNEL_UNJOINED_SUFFIX
        end
        row.labelText = entry.label .. suffix
        row.label:SetText(string.format("%d. %s", index, row.labelText))
        row.cb:SetChecked(ns.ArrayContains(spec.channels or {}, entry.name))
        local color = findColorIgnoreCase(self.draft.channelColors, entry.name)
            or findColorIgnoreCase(currentColors, entry.name)
        local r, g, b = 1, 1, 1
        if type(color) == "table" then
            r = clampColorComponent(color.r)
            g = clampColorComponent(color.g)
            b = clampColorComponent(color.b)
        end
        row.color = { r = r, g = g, b = b }
        row.swatchTexture:SetColorTexture(r, g, b, 1)
        if self.channelDrag and self.channelDrag.name == entry.name then
            row.frame:SetAlpha(0.35)
        else
            row.frame:SetAlpha(1)
        end
        row.frame:Show()
        row.cb:Show()
        row.label:Show()
        row.swatch:Show()
        self.channelDisplayNames[index] = entry.name
    end
    for index = #entries + 1, #self.chanRows do
        local row = self.chanRows[index]
        row.frame:Hide()
        row.frame:SetAlpha(1)
        row.cb:Hide()
        row.label:Hide()
        row.swatch:Hide()
    end
    if #entries == 0 then
        self.noChannelsText:Show()
        self.chanContent:SetHeight(86)
    else
        self.noChannelsText:Hide()
        self.chanContent:SetHeight(math.max(24, #entries * 20 + 4))
    end
    if resetScroll then
        self.chanScroll:SetVerticalScroll(0)
    end
end

-- Ensure a legacy preset has a complete color snapshot before the first edit.
local function ensureChannelColorSnapshot(draft)
    if type(draft.channelColors) ~= "table" or next(draft.channelColors) == nil then
        local live = ns.GetCurrentChannelColors()
        draft.channelColors = ns.DeepCopy(live or {})
    end
    return draft.channelColors
end

function UI:SetChannelColor(channelName, r, g, b)
    if not self.draft or type(channelName) ~= "string" then
        return
    end
    local color = normalizedColor(r, g, b)
    local existingDraft = findColorIgnoreCase(self.draft.channelColors, channelName)
    local liveColor = findColorIgnoreCase(ns.GetCurrentChannelColors(), channelName)
    local baseline = existingDraft or liveColor
    local function near(a, b)
        -- ColorPickerFrame can round-trip a color with tiny float drift; treat
        -- differences below half an 8-bit color step as unchanged so simply
        -- opening/closing a swatch does not mark the draft dirty.
        return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= 0.002
    end
    if baseline and near(baseline.r, color.r) and near(baseline.g, color.g) and near(baseline.b, color.b) then
        return
    end
    local colors = ensureChannelColorSnapshot(self.draft)
    local existingKey = channelName
    local lower = ns.Lower(channelName)
    for key in pairs(colors) do
        if type(key) == "string" and ns.Lower(key) == lower then
            existingKey = key
            break
        end
    end
    colors[existingKey] = color
    self:MarkDirty()
    self:RefreshChannelColumn()
end

function UI:OnChannelColorClick(channelName)
    if not self.draft or type(channelName) ~= "string" then
        return
    end
    if type(ColorPickerFrame) ~= "table" or type(ColorPickerFrame.SetupColorPickerAndShow) ~= "function" then
        return
    end
    local current = findColorIgnoreCase(self.draft.channelColors, channelName)
        or findColorIgnoreCase(ns.GetCurrentChannelColors(), channelName)
        or { r = 1, g = 1, b = 1 }
    local original = normalizedColor(current.r, current.g, current.b)
    local beforeColors = type(self.draft.channelColors) == "table" and ns.DeepCopy(self.draft.channelColors) or nil
    local beforeDirty = self.dirty
    local beforeStatus = self.transientStatus
    local changed = false
    local info = { r = original.r, g = original.g, b = original.b }
    info.swatchFunc = function()
        changed = true
        local r, g, b = original.r, original.g, original.b
        if type(ColorPickerFrame.GetColorRGB) == "function" then
            local ok, cr, cg, cb = pcall(ColorPickerFrame.GetColorRGB, ColorPickerFrame)
            if ok then
                r = cr or r
                g = cg or g
                b = cb or b
            end
        end
        if UI.draft then
            UI:SetChannelColor(channelName, r, g, b)
        end
    end
    info.cancelFunc = function()
        if changed and UI.draft then
            UI.draft.channelColors = beforeColors
            UI.dirty = beforeDirty
            UI.transientStatus = beforeStatus
            UI:RefreshTabsList()
            UI:RefreshFooter()
            UI:RefreshChannelColumn()
        end
        changed = false
    end
    pcall(ColorPickerFrame.SetupColorPickerAndShow, ColorPickerFrame, info)
end

function UI:GetChannelDragCursor()
    if type(InputUtil) == "table" and type(InputUtil.GetCursorPosition) == "function" then
        local ok, x, y = pcall(InputUtil.GetCursorPosition, UIParent)
        if ok and type(x) == "number" and type(y) == "number" then
            return x, y
        end
    end
    if type(GetCursorPosition) == "function" then
        local ok, x, y = pcall(GetCursorPosition)
        if ok and type(x) == "number" and type(y) == "number" then
            return x, y
        end
    end
    return nil, nil
end

function UI:OnChannelDragStart(row)
    if not self.draft or type(row) ~= "table" or not row.name then
        return
    end
    local cursorX, cursorY = self:GetChannelDragCursor()
    self.channelDrag = {
        name = row.name,
        index = row.index,
        initialIndex = row.index,
        initialOrder = ns.DeepCopy(self.channelDisplayNames or {}),
        orderBefore = type(self.draft.channelOrder) == "table" and ns.DeepCopy(self.draft.channelOrder) or nil,
        dirtyBefore = self.dirty,
        statusBefore = self.transientStatus,
        startCursorY = cursorY,
        offsetX = 24,
        offsetY = 10,
    }
    local proxy = self.channelDragProxy
    if proxy then
        proxy.label:SetText(row.label:GetText())
        local c = row.color or { r = 1, g = 1, b = 1 }
        proxy.swatchTexture:SetColorTexture(c.r, c.g, c.b, 1)
        if type(cursorX) == "number" and type(cursorY) == "number" then
            proxy.frame:ClearAllPoints()
            proxy.frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cursorX - 24, cursorY + 10)
        end
        proxy.frame:Show()
    end
    if self.channelDragDriver then
        self.channelDragDriver:Show()
    end
    self:RefreshChannelColumn()
end

-- Runs every frame while a channel row is being dragged. The floating preview
-- follows the cursor immediately. Reordering is based only on the cursor's
-- vertical delta since drag start, in row-height steps (half-row threshold):
-- moving the pointer up/down by about one row height moves the dragged channel
-- one position, using the same OnUpdate pattern as the official Chat Settings
-- channel list but without depending on absolute screen/frame coordinates.
function UI:OnChannelDragUpdate(elapsed)
    local drag = self.channelDrag
    if not drag or not self.draft then
        self:StopChannelDrag()
        return
    end
    if type(IsMouseButtonDown) == "function" then
        local ok, down = pcall(IsMouseButtonDown)
        if ok and down == false then
            self:OnChannelDragStop(nil)
            return
        end
    end
    local cursorX, cursorY = self:GetChannelDragCursor()
    local proxy = self.channelDragProxy
    if proxy and type(cursorX) == "number" and type(cursorY) == "number" then
        proxy.frame:ClearAllPoints()
        proxy.frame:SetPoint(
            "TOPLEFT", UIParent, "BOTTOMLEFT",
            cursorX - (drag.offsetX or 24),
            cursorY + (drag.offsetY or 10)
        )
    end
    if type(cursorY) ~= "number" or type(drag.startCursorY) ~= "number" then
        return
    end
    local names = self.channelDisplayNames or {}
    local count = #names
    if count < 2 then
        return
    end
    local rowHeight = 20
    local row = self.chanRows[drag.index] or self.chanRows[1]
    if row and row.frame and type(row.frame.GetHeight) == "function" then
        local ok, h = pcall(row.frame.GetHeight, row.frame)
        if ok and type(h) == "number" and h > 0 then
            rowHeight = h
        end
    end
    local deltaY = cursorY - drag.startCursorY
    local offset = 0
    if deltaY > 0 then
        offset = -math.floor((deltaY + rowHeight * 0.5) / rowHeight)
    elseif deltaY < 0 then
        offset = math.floor((-deltaY + rowHeight * 0.5) / rowHeight)
    end
    local targetIndex = drag.initialIndex + offset
    if targetIndex < 1 then
        targetIndex = 1
    elseif targetIndex > count then
        targetIndex = count
    end
    if targetIndex ~= drag.index then
        drag.index = targetIndex
        self:MoveChannelRow(drag.name, targetIndex)
    end
end

function UI:StopChannelDrag()
    self.channelDrag = nil
    if self.channelDragDriver then
        self.channelDragDriver:Hide()
    end
    if self.channelDragProxy then
        self.channelDragProxy.frame:Hide()
    end
end

-- explicitTarget is optional and exists for headless tests. When the drag ends
-- without a net order change (including a simple click or dragging a row away
-- and back), the previous channelOrder/colors/dirty state are restored so the
-- close prompt does not appear for an unchanged draft.
function UI:OnChannelDragStop(row, explicitTarget)
    local drag = self.channelDrag
    if not drag or not self.draft then
        self:StopChannelDrag()
        self:RefreshChannelColumn()
        return
    end
    if type(explicitTarget) == "number" then
        self:MoveChannelRow(drag.name, explicitTarget)
    end
    local finalOrder = self.channelDisplayNames or {}
    local same = #finalOrder == #(drag.initialOrder or {})
    if same then
        for i = 1, #finalOrder do
            if finalOrder[i] ~= drag.initialOrder[i] then
                same = false
                break
            end
        end
    end
    if same then
        if drag.orderBefore then
            self.draft.channelOrder = ns.DeepCopy(drag.orderBefore)
        else
            self.draft.channelOrder = nil
        end
        self.dirty = drag.dirtyBefore
        self.transientStatus = drag.statusBefore
    end
    self:StopChannelDrag()
    self:RefreshChannelColumn()
    if same then
        self:RefreshTabsList()
        self:RefreshFooter()
    end
end

function UI:MoveChannelRow(channelName, targetIndex)
    if not self.draft or type(channelName) ~= "string" or type(targetIndex) ~= "number" then
        return
    end
    local names = ns.DeepCopy(self.channelDisplayNames or {})
    local fromIndex
    for i, name in ipairs(names) do
        if name == channelName then
            fromIndex = i
            break
        end
    end
    if not fromIndex then
        return
    end
    table.remove(names, fromIndex)
    if targetIndex < 1 then
        targetIndex = 1
    end
    if targetIndex > #names + 1 then
        targetIndex = #names + 1
    end
    table.insert(names, targetIndex, channelName)
    local changed = false
    for i = 1, #names do
        if names[i] ~= self.channelDisplayNames[i] then
            changed = true
            break
        end
    end
    if not changed then
        return
    end
    self.draft.channelOrder = names
    self:MarkDirty()
    self:RefreshChannelColumn()
end

-- ---------------------------------------------------------------------------
-- Draft state helpers
-- ---------------------------------------------------------------------------

function UI:GetSelectedKey()
    if self.selected == nil or not self.draft then
        return "general"
    end
    if self.selected ~= "general" and not self.draft.tabs[self.selected] then
        return "general"
    end
    return self.selected
end

function UI:GetSelectedSpec()
    if not self.draft then
        return nil
    end
    local key = self:GetSelectedKey()
    if key == "general" then
        return self.draft.general
    end
    return self.draft.tabs[key]
end

function UI:MarkDirty()
    self.dirty = true
    self.transientStatus = nil
    self:RefreshTabsList()
    self:RefreshFooter()
end

function UI:UpdateRowStyle(row, selected, hovered)
    if selected then
        SetSkinColors(row.skin, COLORS.rowSelected, COLORS.borderGold)
    elseif hovered then
        SetSkinColors(row.skin, COLORS.rowHover, COLORS.border)
    else
        SetSkinColors(row.skin, COLORS.row, COLORS.borderSoft)
    end
    if row.nameText then
        row.nameText:SetTextColor(unpack(selected and COLORS.gold or COLORS.text))
    end
end

function UI:EnsureTabRow(index)
    local row = self.tabRows[index]
    if row then
        return row
    end
    local container = self.tabRowsContainer
    local button = CreateFrame("Button", nil, container)
    button:SetSize(188, 40)
    button:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -((index - 1) * 44))
    row = { button = button, index = index }
    row.skin = SkinBox(button, COLORS.row, COLORS.borderSoft)
    row.nameText = CreateFontString(button, "OVERLAY", "GameFontHighlightSmall", "", COLORS.text)
    row.nameText:SetPoint("TOPLEFT", 10, -5)
    row.nameText:SetWidth(168)
    row.nameText:SetHeight(17)
    row.nameText:SetWordWrap(false)
    row.nameText:SetMaxLines(1)
    row.summaryText = CreateFontString(button, "OVERLAY", "GameFontNormalSmall", "", COLORS.muted)
    row.summaryText:SetPoint("TOPLEFT", 10, -22)
    row.summaryText:SetWidth(168)
    row.summaryText:SetHeight(14)
    row.summaryText:SetWordWrap(false)
    row.summaryText:SetMaxLines(1)

    button:SetScript("OnClick", function()
        UI:OnSelect(row.key)
    end)
    button:SetScript("OnEnter", function()
        if row.key ~= UI:GetSelectedKey() then
            UI:UpdateRowStyle(row, false, true)
        end
    end)
    button:SetScript("OnLeave", function()
        UI:UpdateRowStyle(row, row.key == UI:GetSelectedKey(), false)
    end)

    self.tabRows[index] = row
    return row
end

function UI:RefreshTabsList()
    if not self.draft or not self.configFrame then
        return
    end
    local selectedKey = self:GetSelectedKey()
    local total = 1 + #self.draft.tabs
    for i = 1, total do
        local row = self:EnsureTabRow(i)
        local key, name, summary
        if i == 1 then
            key = "general"
            name = L.TAB_GENERAL_TITLE
            summary = string.format(L.TAB_ROW_SUMMARY_FMT, #(self.draft.general.messages or {}), #(self.draft.general.channels or {}))
        else
            key = i - 1
            local tab = self.draft.tabs[key]
            name = tab.name
            if name == nil or name == "" then
                name = string.format(L.TAB_NEW_NAME .. " %d", key)
            end
            summary = string.format(L.TAB_ROW_SUMMARY_FMT, #(tab.messages or {}), #(tab.channels or {}))
        end
        row.key = key
        row.nameText:SetText(name)
        row.summaryText:SetText(summary)
        row.button:Show()
        UI:UpdateRowStyle(row, key == selectedKey, false)
    end
    for i = total + 1, #self.tabRows do
        self.tabRows[i].button:Hide()
    end
    self:RefreshFooter()
end

function UI:PositionEditorColumns(isGeneral)
    local colsTop = isGeneral and -72 or -100
    local scrollTop = colsTop - 40
    local scrollHeight = CONTENT_HEIGHT - (-scrollTop) - 12

    local msgHeader, msgHint = self.msgHeader, self.msgHint
    local chanHeader, chanHint = self.chanHeader, self.chanHint
    for _, fs in ipairs({ msgHeader, msgHint, chanHeader, chanHint }) do
        fs:ClearAllPoints()
    end
    msgHeader:SetPoint("TOPLEFT", self.rightPanel, "TOPLEFT", 16, colsTop)
    msgHint:SetPoint("TOPLEFT", self.rightPanel, "TOPLEFT", 16, colsTop - 18)
    msgHeader:SetWidth(300)
    msgHint:SetWidth(300)
    chanHeader:SetPoint("TOPLEFT", self.rightPanel, "TOPLEFT", 326, colsTop)
    chanHint:SetPoint("TOPLEFT", self.rightPanel, "TOPLEFT", 326, colsTop - 18)
    chanHeader:SetWidth(280)
    chanHint:SetWidth(280)

    self.msgScroll:ClearAllPoints()
    self.msgScroll:SetPoint("TOPLEFT", self.rightPanel, "TOPLEFT", 16, scrollTop)
    self.msgScroll:SetSize(300, scrollHeight)
    self.chanScroll:ClearAllPoints()
    self.chanScroll:SetPoint("TOPLEFT", self.rightPanel, "TOPLEFT", 326, scrollTop)
    self.chanScroll:SetSize(280, scrollHeight)
end

function UI:BuildChannelEntries(spec)
    local entries, seen = {}, {}
    local liveByName = {}
    for _, entry in ipairs(ns.GetChannelListEntries()) do
        liveByName[ns.Lower(entry.name)] = entry
    end
    local function add(name)
        if type(name) ~= "string" then
            return
        end
        local trimmed = ns.Trim(name)
        local key = ns.Lower(trimmed)
        if key == "" or seen[key] then
            return
        end
        seen[key] = true
        local live = liveByName[key]
        entries[#entries + 1] = {
            name = live and live.name or trimmed,
            label = ns.ResolveChannelName(trimmed),
            disabled = live and live.disabled == true or false,
            missing = live == nil,
        }
    end
    if self.draft and type(self.draft.channelOrder) == "table" then
        for _, name in ipairs(self.draft.channelOrder) do
            add(name)
        end
    end
    for _, entry in ipairs(ns.GetChannelListEntries()) do
        add(entry.name)
    end
    for _, selected in ipairs(spec.channels or {}) do
        add(selected)
    end
    return entries
end

function UI:RefreshEditor(resetScroll)
    if not self.draft or not self.configFrame then
        return
    end
    local key = self:GetSelectedKey()
    local isGeneral = key == "general"
    local spec = self:GetSelectedSpec()
    if not spec then
        return
    end

    self.updatingEditor = true
    if isGeneral then
        self.editorTitle:SetText(L.EDITOR_GENERAL_TITLE)
        self.nameLabel:Hide()
        self.nameBox:Hide()
        self.nameHint:Hide()
        self.generalNote:Show()
        self.moveUpButton:Hide()
        self.moveDownButton:Hide()
        self.deleteTabButton:Hide()
    else
        self.editorTitle:SetText(string.format(L.EDITOR_TITLE_FMT, spec.name ~= "" and spec.name or L.TAB_NEW_NAME))
        self.nameLabel:Show()
        self.nameBox:Show()
        self.nameHint:Show()
        self.generalNote:Hide()
        self.moveUpButton:Show()
        self.moveDownButton:Show()
        self.deleteTabButton:Show()
        self.moveUpButton:SetEnabled(key > 1)
        self.moveDownButton:SetEnabled(key < #self.draft.tabs)
        self.nameBox:SetText(spec.name or "")
    end
    self.updatingEditor = false

    self:PositionEditorColumns(isGeneral)

    -- Message groups.
    local groups = ns.GetAvailableMessageGroups()
    local contentWidth = 284
    for i, group in ipairs(groups) do
        local row = self:EnsureCheckRow(self.msgRows, i, self.msgContent, "msg", contentWidth)
        local button = row.button
        button.rowKind = "msg"
        button.rowValue = group
        button.rowTooltipText = ns.GetGroupLabel(group)
        row.label:SetText(ns.GetGroupLabel(group))
        button:SetPoint("TOPLEFT", self.msgContent, "TOPLEFT", 0, -((i - 1) * 20))
        button:SetChecked(ns.ArrayContains(spec.messages or {}, group))
        button:Show()
    end
    for i = #groups + 1, #self.msgRows do
        self.msgRows[i].button:Hide()
    end
    self.msgContent:SetHeight(math.max(24, #groups * 20 + 4))

    -- Chat channels: checkbox + color swatch + drag ordering in one column.
    self:RefreshChannelColumn(resetScroll)

    if resetScroll then
        self.msgScroll:SetVerticalScroll(0)
    end
    self:RefreshFooter()
end

function UI:RefreshFooter()
    if not self.statusText then
        return
    end
    local text, color
    local db = ns.EnsureDB()
    local saved = db.config
    if self.transientStatus then
        text = self.transientStatus
        color = COLORS.gold
    elseif self.dirty then
        text = L.STATUS_DIRTY
        color = COLORS.gold
    elseif type(saved) ~= "table" then
        text = L.STATUS_NO_CONFIG
        color = COLORS.muted
    else
        local state = ns.GetCharacterState(false)
        local revision = tonumber(saved.revision) or 0
        local applied = state and tonumber(state.appliedRevision)
        if applied and applied == revision then
            text = L.STATUS_SAVED_APPLIED_FMT
            color = COLORS.green
        elseif applied then
            text = L.STATUS_SAVED_OUTDATED_FMT
            color = COLORS.gold
        else
            text = L.STATUS_SAVED_NOT_APPLIED_FMT
            color = COLORS.muted
        end
    end
    self.statusText:SetText(text)
    self.statusText:SetTextColor(unpack(color or COLORS.muted))
    self:UpdateApplyButtons()
end

-- "Apply selected" buttons only work when a preset tab (not the General row)
-- is highlighted on the left.
function UI:UpdateApplyButtons()
    if not self.applyButtons then
        return
    end
    local key = self:GetSelectedKey()
    local isPreset = self.draft ~= nil and type(key) == "number" and self.draft.tabs[key] ~= nil
    for index, button in ipairs(self.applyButtons) do
        if index >= 3 then
            button:SetEnabled(isPreset)
        end
    end
end

function UI:RefreshAll(resetScroll)
    if not self.configFrame or not self.draft then
        return
    end
    self:RefreshTabsList()
    self:RefreshEditor(resetScroll)
    self:RefreshFooter()
end

function UI:OnConfigHidden()
    self:StopChannelDrag()
    self.draft = nil
    self.dirty = false
    self.selected = "general"
    self.transientStatus = nil
    self.updatingEditor = false
    self.closeConfirmPending = false
    self.allowHide = false
    if self.nameBox then
        self.nameBox:ClearFocus()
    end
    self:UpdateEscapeCapture()
end

-- True only when there are unsaved edits that would be lost by closing.
function UI:ShouldConfirmClose()
    return self.draft ~= nil and self.dirty == true
end

-- Programmatic close used when applying and by tests. Never asks for
-- confirmation; the caller is intentionally discarding the draft.
function UI:ForceHideConfig()
    if self.configFrame then
        self.allowHide = true
        self.configFrame:Hide()
        self.allowHide = false
    end
    self:OnConfigHidden()
end

-- After Escape/UISpecialFrames hides the frame, bring it back behind the close
-- confirmation (or close-cancel) dialog without firing OnHide again.
function UI:ReopenConfigAfterEscape()
    local function reopen()
        if self.draft and self.configFrame and not self.configFrame:IsShown() then
            self.configFrame:Show()
            self.configFrame:Raise()
        end
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(0, reopen)
    else
        reopen()
    end
end

-- "Save preset / Don't save and close / Cancel" dialog for unsaved changes.
function UI:ShowCloseConfirm()
    if self.closeConfirmPending then
        return
    end
    self.closeConfirmPending = true

    local function cancel()
        self.closeConfirmPending = false
        if self.draft and self.configFrame and not self.configFrame:IsShown() then
            self.configFrame:Show()
            self.configFrame:Raise()
        end
    end
    local function save()
        self.closeConfirmPending = false
        if self.draft and self.configFrame and not self.configFrame:IsShown() then
            self.configFrame:Show()
            self.configFrame:Raise()
        end
        self:OnSave()
    end
    local function discard()
        self.closeConfirmPending = false
        self:ForceHideConfig()
    end

    ns.UI:ShowDialog({
        title = L.CLOSE_CONFIRM_TITLE,
        body = L.CLOSE_CONFIRM_BODY,
        width = 610,
        height = 340,
        buttons = {
            { text = L.BTN_SAVE, primary = true, onClick = save },
            { text = L.BTN_DISCARD_CLOSE, onClick = discard },
            { text = L.BTN_CANCEL, onClick = cancel },
        },
        onClose = cancel,
    })
    if self.configFrame and not self.configFrame:IsShown() then
        self:ReopenConfigAfterEscape()
    end
end

-- Close button / X handler. Only asks when there are unsaved changes.
function UI:RequestCloseConfig()
    if not self.configFrame then
        return
    end
    if self:ShouldConfirmClose() then
        self:ShowCloseConfirm()
    else
        self:ForceHideConfig()
    end
end

-- ---------------------------------------------------------------------------
-- Config actions
-- ---------------------------------------------------------------------------

function UI:OpenConfig(opts)
    opts = opts or {}
    self:CreateConfigFrame()
    local wasShown = self.configFrame:IsShown()

    if opts.draft then
        self.draft = ns.DeepCopy(opts.draft)
        self.dirty = opts.dirty ~= false
        self.transientStatus = opts.status
        self.selected = "general"
    elseif not wasShown or not self.draft then
        local saved = ns.GetValidSavedConfig()
        if saved then
            self.draft = ns.DeepCopy(saved)
            self.dirty = false
        else
            self.draft = ns.CreateInitialDraft()
            self.dirty = false
        end
        self.transientStatus = nil
        self.selected = "general"
    end

    self:RefreshAll(true)
    self.configFrame:Show()
    self.configFrame:Raise()
end

-- Programmatic hide (used by RequestApply). This intentionally bypasses the
-- unsaved-changes confirmation; user-initiated closes go through
-- RequestCloseConfig instead.
function UI:HideConfig()
    self:ForceHideConfig()
end

function UI:OnSelect(key)
    if not self.draft then
        return
    end
    if key ~= "general" and not self.draft.tabs[key] then
        key = "general"
    end
    if self.selected == key then
        return
    end
    if self.nameBox then
        self.nameBox:ClearFocus()
    end
    self.selected = key
    self.transientStatus = nil
    self:RefreshTabsList()
    self:RefreshEditor(true)
end

function UI:OnAddTab()
    if not self.draft then
        return
    end
    local maxNew = ns.GetMaxNewTabs()
    if #self.draft.tabs >= maxNew then
        ns.UI:ShowMessage(
            L.TAB_LIMIT_TITLE,
            string.format(L.TAB_LIMIT_BODY_FMT, maxNew, #self.draft.tabs)
        )
        return
    end
    local used = {}
    for _, tab in ipairs(self.draft.tabs) do
        used[ns.Lower(tab.name or "")] = true
    end
    local name = ns.MakeUniqueTabName(L.TAB_NEW_NAME, used)
    local insertAt = #self.draft.tabs + 1
    if type(self.selected) == "number" then
        insertAt = self.selected + 1
    end
    table.insert(self.draft.tabs, insertAt, { name = name, messages = {}, channels = {} })
    self.selected = insertAt
    self.dirty = true
    self.transientStatus = nil
    self:RefreshAll(true)
end

function UI:OnDeleteTab()
    if not self.draft or type(self.selected) ~= "number" then
        return
    end
    local index = self.selected
    if not self.draft.tabs[index] then
        return
    end
    table.remove(self.draft.tabs, index)
    if #self.draft.tabs == 0 then
        self.selected = "general"
    else
        self.selected = math.min(index, #self.draft.tabs)
    end
    self.dirty = true
    self.transientStatus = nil
    self:RefreshAll(true)
end

function UI:OnMoveTab(delta)
    if not self.draft or type(self.selected) ~= "number" then
        return
    end
    local from = self.selected
    local to = from + delta
    if to < 1 or to > #self.draft.tabs then
        return
    end
    self.draft.tabs[from], self.draft.tabs[to] = self.draft.tabs[to], self.draft.tabs[from]
    self.selected = to
    self.dirty = true
    self.transientStatus = nil
    self:RefreshAll(true)
end

function UI:OnNameChanged(text)
    if not self.draft or type(self.selected) ~= "number" then
        return
    end
    local tab = self.draft.tabs[self.selected]
    if not tab then
        return
    end
    if tab.name == text then
        return
    end
    tab.name = text
    self.dirty = true
    self.transientStatus = nil
    self:RefreshTabsList()
    self:RefreshFooter()
    self.editorTitle:SetText(string.format(L.EDITOR_TITLE_FMT, text ~= "" and text or L.TAB_NEW_NAME))
end

function UI:SetMessageSelected(group, selected)
    local spec = self:GetSelectedSpec()
    if not spec or not self.draft then
        return
    end
    ns.ToggleArray(spec.messages, group, selected ~= false)
    self:MarkDirty()
end

function UI:SetChannelSelected(channel, selected)
    local spec = self:GetSelectedSpec()
    if not spec or not self.draft then
        return
    end
    ns.ToggleArray(spec.channels, channel, selected ~= false)
    self:MarkDirty()
end

function UI:FormatReadAllStatus(result)
    local parts = { L.READ_ALL_PREFIX }
    if result.updated and #result.updated > 0 then
        local names = ns.TruncateUTF8(table.concat(result.updated, L.LIST_SEPARATOR), 64)
        if #names < #table.concat(result.updated, L.LIST_SEPARATOR) then
            names = names .. "…"
        end
        parts[#parts + 1] = string.format(L.READ_ALL_UPDATED_NAMES_FMT, #result.updated, names)
    end
    if result.added and #result.added > 0 then
        local names = ns.TruncateUTF8(table.concat(result.added, L.LIST_SEPARATOR), 64)
        if #names < #table.concat(result.added, L.LIST_SEPARATOR) then
            names = names .. "…"
        end
        parts[#parts + 1] = string.format(L.READ_ALL_ADDED_NAMES_FMT, #result.added, names)
    end
    local skipped = result.skippedProtectedCount or 0
    if skipped > 0 then
        parts[#parts + 1] = string.format(L.READ_ALL_SKIPPED_FMT, skipped)
    end
    if result.skippedLimit and #result.skippedLimit > 0 then
        parts[#parts + 1] = string.format(L.READ_ALL_LIMIT_FMT, #result.skippedLimit)
    end
    return table.concat(parts, L.LIST_SEPARATOR) .. L.READ_PENDING_SAVE_SUFFIX
end

function UI:FormatReadSelectedStatus(result)
    if result.generalUpdated then
        return L.READ_SELECTED_GENERAL
    end
    if result.updated and #result.updated > 0 then
        return string.format(L.READ_SELECTED_UPDATED_FMT, result.selectedName or result.updated[1])
    end
    if result.added and #result.added > 0 then
        return string.format(L.READ_SELECTED_ADDED_FMT, result.selectedName or result.added[1])
    end
    return L.READ_ALL_PREFIX .. L.READ_PENDING_SAVE_SUFFIX
end

-- Read every preset-eligible tab of this character and merge by name into the
-- current draft. Existing unmatched presets are preserved; nothing is saved.
function UI:OnReadAll()
    if not self.draft then
        return
    end
    local result, err = ns.MergeAllCurrentTabs(self.draft)
    if not result then
        ns.UI:ShowMessage(L.READ_FAILED_TITLE, string.format(L.READ_FAILED_BODY, err or "?"))
        return
    end
    self.dirty = true
    self.transientStatus = self:FormatReadAllStatus(result)
    -- Show a preset that actually received fresh data. Keeping General (the
    -- default on open) or an unrelated preset selected made a successful
    -- read-all look as if only one tab had been read. If the user already had
    -- an updated/new preset selected, keep it where it is.
    local target = result.targetKey or "general"
    local previous = self.selected
    if type(previous) == "number" and self.draft.tabs[previous]
        and result.affectedKeys and result.affectedKeys[previous] then
        target = previous
    end
    if target ~= "general" and not self.draft.tabs[target] then
        target = "general"
    end
    self.selected = target
    self:RefreshAll(true)
end

-- Read only the currently selected in-game chat tab and merge it into the
-- current draft. Same-name preset is updated in place; a new name is appended;
-- no other preset is removed. Built-in/record tabs are rejected with a message.
function UI:OnReadSelected()
    if not self.draft then
        return
    end
    local result, err = ns.MergeSelectedCurrentTab(self.draft)
    if not result then
        ns.UI:ShowMessage(L.READ_FAILED_TITLE, string.format(L.READ_FAILED_BODY, err or "?"))
        return
    end
    self.dirty = true
    self.transientStatus = self:FormatReadSelectedStatus(result)
    if result.targetKey ~= nil then
        self.selected = result.targetKey
    end
    if self.selected ~= "general" and not self.draft.tabs[self.selected] then
        self.selected = "general"
    end
    self:RefreshAll(true)
end

-- Backwards-compatible alias for callers of v1.0; now performs the merge-based
-- "read all" instead of replacing the whole draft.
function UI:OnExtract()
    self:OnReadAll()
end

-- One of the four apply buttons. The current draft is validated, previewed and
-- confirmed in Main.ConfirmDraftApply; saving happens only after confirmation.
function UI:OnApplyMode(mode)
    if not self.draft then
        return
    end
    local key = self:GetSelectedKey()
    if ns.IsSelectedMode and ns.IsSelectedMode(mode) and type(key) ~= "number" then
        ns.UI:ShowMessage(L.CANNOT_APPLY_TITLE, L.ERR_NO_PRESET_SELECTED)
        return
    end
    ns.ConfirmDraftApply(self.draft, mode, key, {})
end

function UI:OnDiscard()
    local saved = ns.GetValidSavedConfig()
    if saved then
        self.draft = ns.DeepCopy(saved)
        self.transientStatus = L.STATUS_DISCARDED
    else
        self.draft = ns.CreateInitialDraft()
        self.transientStatus = L.STATUS_INITIAL_RESET
    end
    self.dirty = false
    self.selected = "general"
    if self.nameBox then
        self.nameBox:ClearFocus()
    end
    self:RefreshAll(true)
end

function UI:OnSave()
    if not self.draft then
        return
    end
    local ok, errors = ns.ValidateDraft(self.draft)
    if not ok then
        self:ShowMessage(L.SAVE_FAILED_TITLE, string.format(L.SAVE_FAILED_BODY, table.concat(errors or { "?" }, "\n")))
        return
    end
    local saved, saveErrors = ns.SaveConfig(self.draft)
    if not saved then
        self:ShowMessage(L.SAVE_FAILED_TITLE, string.format(L.SAVE_FAILED_BODY, table.concat(saveErrors or { "?" }, "\n")))
        return
    end

    -- A queued apply belongs to the previous revision. Saving a new preset
    -- cancels it so an old layout can never land after combat ends.
    if ns.pendingApply then
        ns.pendingApply = nil
    end

    local selected = self:GetSelectedKey()
    self.draft = ns.DeepCopy(saved)
    self.selected = selected
    if self.selected ~= "general" and not self.draft.tabs[self.selected] then
        self.selected = "general"
    end
    self.dirty = false
    self.transientStatus = nil
    self:RefreshAll(false)
    ns.Println(L.CHAT_SAVED_FMT)

    ns.AskApplyAfterSave(saved, {
        intro = L.ASK_AFTER_SAVE_INTRO_FMT,
        source = "config-save",
        onLater = function()
            if UI.configFrame and UI.configFrame:IsShown() then
                UI.transientStatus = nil
                UI:RefreshAll(false)
            end
        end,
    })
end

-- ---------------------------------------------------------------------------
-- Dialog overlay
-- ---------------------------------------------------------------------------

function UI:CreateDialogFrame()
    if self.dialogFrame then
        return
    end

    local overlay = CreateFrame("Frame", "ChatTabPresetsDialogFrame", UIParent)
    self.dialogFrame = overlay
    overlay:SetAllPoints(UIParent)
    overlay:SetFrameStrata("DIALOG")
    overlay:SetToplevel(true)
    overlay:EnableMouse(true)
    overlay:Hide()

    local dim = overlay:CreateTexture(nil, "BACKGROUND")
    dim:SetAllPoints(overlay)
    dim:SetColorTexture(unpack(COLORS.overlay))

    local box = CreateFrame("Frame", nil, overlay)
    self.dialogBox = box
    box:SetPoint("CENTER", overlay, "CENTER", 0, 30)
    box:SetSize(600, 360)
    SkinBox(box, COLORS.bg, COLORS.borderGold)
    AddAccentLine(box, 0, 0, 0, COLORS.borderGold)

    local title = CreateFontString(box, "OVERLAY", "GameFontNormalLarge", "", COLORS.gold)
    title:SetPoint("TOPLEFT", 24, -18)
    title:SetHeight(26)
    self.dialogTitle = title

    local close = CreateFrame("Button", nil, box, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", box, "TOPRIGHT", -8, -8)
    close:SetScript("OnClick", function()
        if overlay:IsShown() then
            overlay:Hide()
        end
    end)
    self.dialogClose = close

    local body = CreateFontString(box, "OVERLAY", "GameFontHighlight", "", COLORS.text)
    body:SetJustifyH("LEFT")
    body:SetJustifyV("TOP")
    body:SetWordWrap(true)
    body:SetSpacing(3)
    self.dialogBody = body

    local buttons = {}
    for i = 1, 4 do
        local b = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
        b:SetSize(140, 26)
        b:Hide()
        buttons[i] = b
    end
    self.dialogButtons = buttons

    overlay:SetScript("OnHide", function()
        UI:UpdateEscapeCapture()
        local spec = self.dialogSpec
        if spec then
            self.dialogSpec = nil
            if type(spec.onClose) == "function" then
                spec.onClose()
            end
        end
        UI:UpdateEscapeCapture()
    end)
    overlay:SetScript("OnShow", function()
        UI:UpdateEscapeCapture()
    end)
    overlay:SetScript("OnKeyDown", function(_, key)
        UI:OnEscapeKeyDown(key)
    end)

    SafeAddSpecialFrame("ChatTabPresetsDialogFrame")
end

function UI:ShowDialog(spec)
    self:CreateDialogFrame()
    local overlay = self.dialogFrame
    local box = self.dialogBox
    if self.nameBox then
        self.nameBox:ClearFocus()
    end

    -- Replace any dialog that is already open without firing its onClose.
    if overlay:IsShown() then
        self.dialogSpec = nil
        overlay:Hide()
    end

    local width = spec.width or 600
    local height = math.max(spec.height or 0, EstimateDialogHeight(spec.body, width))
    height = math.max(260, math.min(height, 660))

    box:SetSize(width, height)
    self.dialogTitle:SetText(spec.title or "")
    self.dialogTitle:SetWidth(width - 76)
    self.dialogTitle:SetWordWrap(false)
    self.dialogTitle:SetMaxLines(1)

    self.dialogBody:ClearAllPoints()
    self.dialogBody:SetPoint("TOPLEFT", box, "TOPLEFT", 24, -56)
    self.dialogBody:SetWidth(width - 48)
    self.dialogBody:SetHeight(height - 56 - 76)
    self.dialogBody:SetText(spec.body or "")

    local buttons = spec.buttons or {}
    local count = math.min(#buttons, #self.dialogButtons)
    for i = 1, #self.dialogButtons do
        self.dialogButtons[i]:Hide()
    end
    for i = 1, count do
        local data = buttons[i]
        local b = self.dialogButtons[i]
        b:SetSize(140, 26)
        b:SetText(data.text or L.BTN_OK)
        b:Show()
        b:SetScript("OnClick", function()
            if self.dialogSpec ~= spec then
                return
            end
            self.dialogSpec = nil
            overlay:Hide()
            if type(data.onClick) == "function" then
                data.onClick()
            end
        end)
    end
    -- Lay buttons out right-to-left; buttons[1] ends up as the leftmost of the
    -- group, which reads naturally as the primary action first.
    local x = -24
    for i = count, 1, -1 do
        local b = self.dialogButtons[i]
        local buttonWidth = 140
        b:ClearAllPoints()
        b:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", x, 22)
        x = x - buttonWidth - 8
    end

    self.dialogSpec = spec
    overlay:Show()
    overlay:Raise()
end

function UI:ShowMessage(title, body, onAck, opts)
    opts = opts or {}
    self:ShowDialog({
        title = title,
        body = body,
        width = opts.width or 610,
        height = opts.height,
        buttons = {
            {
                text = opts.buttonText or L.BTN_OK,
                primary = true,
                onClick = onAck,
            },
        },
    })
end

function UI:CloseDialog()
    if self.dialogFrame then
        self.dialogSpec = nil
        self.dialogFrame:Hide()
    end
end

function UI:HideDialog()
    self:CloseDialog()
end

-- Legacy-compatible entry point used only if something calls early.
function UI:Init()
    self:CreateConfigFrame()
    self:CreateDialogFrame()
end
