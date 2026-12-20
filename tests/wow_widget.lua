-- tests/wow_widget.lua
-- Minimal headless widget layer used by the WoW chat mock.
-- Only the bits needed for chat-window logic and simple addon UI are modelled:
-- visibility, text, fonts, scripts, event registration, buttons, textures and
-- scroll frames. Unimplemented widget methods are lenient no-ops so UI-only
-- code paths can execute without a real client (unknown calls are logged in
-- world.state.unknownWidgetCalls for debugging).
--
-- This file is loaded by tests/wow_mock.lua via require("wow_widget").

local W = {}

local methods = {}
W.methods = methods

local function m(name, fn)
    methods[name] = fn
end

-- ---------------------------------------------------------------------------
-- Geometry / parenting
-- ---------------------------------------------------------------------------
m("GetName", function(self) return rawget(self, "__name") end)
m("GetDebugName", function(self) return rawget(self, "__name") or "nil" end)
m("GetObjectType", function(self) return rawget(self, "__kind") or "Frame" end)
m("GetParent", function(self) return rawget(self, "__parent") end)
m("SetParent", function(self, parent)
    if type(parent) == "string" then
        parent = self.__world.env[parent] or self.__world.state.namedWidgets[parent]
    end
    rawset(self, "__parent", parent)
end)
m("GetID", function(self) return rawget(self, "__id") end)
m("SetID", function(self, id) rawset(self, "__id", id) end)
m("GetFrameLevel", function(self) return rawget(self, "__frameLevel") or 1 end)
m("SetFrameLevel", function(self, n) rawset(self, "__frameLevel", n) end)
m("GetFrameStrata", function(self) return rawget(self, "__strata") or "MEDIUM" end)
m("SetFrameStrata", function(self, s) rawset(self, "__strata", s) end)
m("SetWidth", function(self, w) rawset(self, "__width", w) end)
m("SetHeight", function(self, h) rawset(self, "__height", h) end)
m("SetSize", function(self, w, h) rawset(self, "__width", w); rawset(self, "__height", h) end)
m("GetWidth", function(self) return rawget(self, "__width") or 0 end)
m("GetHeight", function(self) return rawget(self, "__height") or 0 end)
m("GetSize", function(self) return rawget(self, "__width") or 0, rawget(self, "__height") or 0 end)
m("SetPoint", function(self, ...) rawset(self, "__points", { ... }); return self end)
m("ClearAllPoints", function(self) rawset(self, "__points", nil) end)
m("SetAllPoints", function(self, ...) rawset(self, "__allPoints", true) end)
m("SetMinResize", function() end)
m("SetMaxResize", function() end)
m("SetResizeBounds", function() end)
m("SetMovable", function(self, v) rawset(self, "__movable", v) end)
m("SetResizable", function(self, v) rawset(self, "__resizable", v) end)
m("SetClampedToScreen", function() end)
m("SetClampRectInsets", function() end)
m("SetHitRectInsets", function() end)
m("EnableMouse", function(self, v) rawset(self, "__mouseEnabled", v) end)
m("EnableMouseWheel", function(self, v) rawset(self, "__mouseWheel", v) end)
-- Retail marks both calls protected in combat. The mock raises on them there
-- so addon code that forgets to stand aside fails loudly in tests.
m("EnableKeyboard", function(self, enabled)
    local w = rawget(self, "__world")
    if w and w.state.combat then
        error("EnableKeyboard is protected in combat")
    end
    rawset(self, "__keyboardEnabled", enabled == true)
    if w then
        w.state.keyboardFrames[self] = enabled == true or nil
    end
end)
m("SetPropagateKeyboardInput", function(self, propagate)
    local w = rawget(self, "__world")
    if w and w.state.combat then
        error("SetPropagateKeyboardInput is protected in combat")
    end
    rawset(self, "__propagateKeyboardInput", propagate == true)
end)
m("GetPropagateKeyboardInput", function(self)
    local value = rawget(self, "__propagateKeyboardInput")
    return value == nil or value == true
end)
m("SetToplevel", function() end)
m("SetUserPlaced", function(self, v) rawset(self, "__userPlaced", v) end)
m("SetDontSavePosition", function() end)
m("SetScale", function(self, s) rawset(self, "__scale", s) end)
m("GetScale", function(self) return rawget(self, "__scale") or 1 end)
m("SetIgnoreParentAlpha", function() end)
m("SetIgnoreParentScale", function() end)
m("Raise", function() end)
m("Lower", function() end)
m("SetFixedFrameStrata", function() end)
m("SetFixedFrameLevel", function() end)
m("GetChildren", function(self)
    local out = {}
    for i, child in ipairs(rawget(self, "__children") or {}) do out[i] = child end
    return unpack(out)
end)
m("GetNumChildren", function(self) return #(rawget(self, "__children") or {}) end)

-- ---------------------------------------------------------------------------
-- Visibility / alpha
-- ---------------------------------------------------------------------------
-- Like WoW, OnShow/OnHide only fire on an actual visibility transition.
m("Show", function(self)
    local was = rawget(self, "__shown")
    rawset(self, "__shown", true)
    if was ~= true then self.__world:InvokeScript(self, "OnShow") end
end)
m("Hide", function(self)
    local was = rawget(self, "__shown")
    rawset(self, "__shown", false)
    if was == true then self.__world:InvokeScript(self, "OnHide") end
end)
m("SetShown", function(self, shown)
    if shown then self:Show() else self:Hide() end
end)
m("IsShown", function(self) return rawget(self, "__shown") == true end)
m("IsVisible", function(self)
    if rawget(self, "__shown") ~= true then return false end
    local p = rawget(self, "__parent")
    while p do
        if rawget(p, "__shown") == false then return false end
        p = rawget(p, "__parent")
    end
    return true
end)
m("SetAlpha", function(self, a) rawset(self, "__alpha", a) end)
m("GetAlpha", function(self) return rawget(self, "__alpha") or 1 end)

-- ---------------------------------------------------------------------------
-- Text / font (also valid on FontString objects)
-- ---------------------------------------------------------------------------
m("SetText", function(self, text) rawset(self, "__text", text == nil and "" or text) end)
m("GetText", function(self) return rawget(self, "__text") or "" end)
m("SetFormattedText", function(self, fmt, ...)
    rawset(self, "__text", string.format(tostring(fmt), ...))
end)
m("SetFont", function(self, font, size, flags)
    rawset(self, "__font", { font or "Fonts\\FRIZQT__.TTF", size or 14, flags or "" })
end)
m("GetFont", function(self)
    local f = rawget(self, "__font") or { "Fonts\\FRIZQT__.TTF", 14, "" }
    return f[1], f[2], f[3]
end)
m("SetFontObject", function(self, obj) rawset(self, "__fontObject", obj) end)
m("GetFontObject", function(self) return rawget(self, "__fontObject") end)
m("SetTextColor", function(self, r, g, b, a) rawset(self, "__textColor", { r, g, b, a }) end)
m("GetTextColor", function(self)
    local c = rawget(self, "__textColor") or { 1, 1, 1, 1 }
    return unpack(c)
end)
m("SetShadowOffset", function() end)
m("SetShadowColor", function() end)
m("SetDrawLayer", function() end)
m("SetJustifyH", function(self, v) rawset(self, "__justifyH", v) end)
m("SetJustifyV", function(self, v) rawset(self, "__justifyV", v) end)
m("GetJustifyH", function(self) return rawget(self, "__justifyH") or "LEFT" end)
m("SetWordWrap", function(self, v) rawset(self, "__wordWrap", v) end)
m("SetNonSpaceWrap", function() end)
m("SetIndentedWordWrap", function() end)
m("SetMaxLines", function(self, n) rawset(self, "__maxLines", n) end)
m("GetMaxLines", function(self) return rawget(self, "__maxLines") or 0 end)
m("SetSpacing", function(self, n) rawset(self, "__spacing", n) end)
m("SetTextInsets", function() end)
m("SetTextScale", function() end)
m("SetTextToFit", function() end)
m("SetAutoFocus", function(self, v) rawset(self, "__autoFocus", v) end)
m("SetMaxLetters", function(self, n) rawset(self, "__maxLetters", n) end)
m("GetMaxLetters", function(self) return rawget(self, "__maxLetters") or 0 end)
m("SetMultiLine", function(self, v) rawset(self, "__multiLine", v) end)
m("SetCountInvisibleLetters", function() end)
m("SetAltArrowKeyMode", function() end)
m("SetNumber", function(self, n) rawset(self, "__text", tostring(n)) end)
m("SetNumeric", function(self, n) rawset(self, "__text", tostring(n)) end)
m("Clear", function(self) rawset(self, "__text", "") end)

-- EditBox methods
m("SetFocus", function(self)
    local w = self.__world
    w.state.focusedEditBox = self
    w:InvokeScript(self, "OnEditFocusGained")
end)
m("ClearFocus", function(self)
    local w = self.__world
    if w.state.focusedEditBox == self then w.state.focusedEditBox = nil end
    w:InvokeScript(self, "OnEditFocusLost")
end)
m("HasFocus", function(self) return self.__world.state.focusedEditBox == self end)
m("HighlightText", function(self) end)
m("SetCursorPosition", function(self, pos) rawset(self, "__cursor", pos) end)
m("GetCursorPosition", function(self) return rawget(self, "__cursor") or 0 end)
m("Insert", function(self, text)
    local cur = rawget(self, "__text") or ""
    rawset(self, "__text", cur .. tostring(text or ""))
end)
m("SetHistoryLines", function() end)
m("AddHistoryLine", function() end)
m("ClearHistory", function() end)
m("SetTextToFit", function() end)

-- ---------------------------------------------------------------------------
-- Scripts / events
-- ---------------------------------------------------------------------------
m("SetScript", function(self, name, fn)
    local scripts = rawget(self, "__scripts")
    if not scripts then
        scripts = {}
        rawset(self, "__scripts", scripts)
    end
    scripts[name] = fn
end)
m("GetScript", function(self, name)
    return (rawget(self, "__scripts") or {})[name]
end)
m("HookScript", function(self, name, fn)
    local scripts = rawget(self, "__scripts") or {}
    rawset(self, "__scripts", scripts)
    local existing = scripts[name]
    if existing then
        scripts[name] = function(...)
            existing(...)
            return fn(...)
        end
    else
        scripts[name] = fn
    end
end)
m("RegisterEvent", function(self, event)
    self.__world:RegisterEventFor(self, event)
    return true
end)
m("UnregisterEvent", function(self, event)
    self.__world:UnregisterEventFor(self, event)
    return true
end)
m("UnregisterAllEvents", function(self)
    local set = rawget(self, "__events")
    if set then
        local names = {}
        for ev in pairs(set) do names[#names + 1] = ev end
        for _, ev in ipairs(names) do self.__world:UnregisterEventFor(self, ev) end
    end
end)
m("IsEventRegistered", function(self, event)
    local set = rawget(self, "__events")
    return set ~= nil and set[event] == true
end)
m("RegisterUnitEvent", function(self, event) self:RegisterEvent(event) end)
m("RegisterForClicks", function(self, ...) rawset(self, "__clicks", { ... }) end)
m("RegisterForDrag", function(self, ...) rawset(self, "__drag", { ... }) end)
m("SetAttribute", function(self, k, v) rawset(self, "__attributes", rawget(self, "__attributes") or {})[k] = v end)
m("GetAttribute", function(self, k)
    local a = rawget(self, "__attributes")
    return a and a[k] or nil
end)

-- ---------------------------------------------------------------------------
-- Buttons / checkbuttons / sliders / scroll frames
-- ---------------------------------------------------------------------------
m("Enable", function(self) rawset(self, "__enabled", true) end)
m("Disable", function(self) rawset(self, "__enabled", false) end)
m("SetEnabled", function(self, v) rawset(self, "__enabled", v == true) end)
m("IsEnabled", function(self) return rawget(self, "__enabled") ~= false end)
m("Click", function(self, button, down)
    -- Like a real WoW button: a disabled button does not fire OnClick.
    if rawget(self, "__enabled") == false then return end
    self.__world:InvokeScript(self, "OnClick", button or "LeftButton", down or false)
end)
m("SetNormalTexture", function(self, t) rawset(self, "__normalTexture", t) end)
m("SetHighlightTexture", function(self, t) rawset(self, "__highlightTexture", t) end)
m("SetPushedTexture", function(self, t) rawset(self, "__pushedTexture", t) end)
m("SetDisabledTexture", function(self, t) rawset(self, "__disabledTexture", t) end)
local function textureGetter(field, kind)
    return function(self)
        local t = rawget(self, field)
        if type(t) == "table" then return t end
        t = W.New(self.__world, kind or "Texture", nil, self)
        rawset(self, field, t)
        return t
    end
end
m("GetNormalTexture", textureGetter("__normalTexture"))
m("GetHighlightTexture", textureGetter("__highlightTexture"))
m("GetPushedTexture", textureGetter("__pushedTexture"))
m("GetDisabledTexture", textureGetter("__disabledTexture"))
m("LockHighlight", function(self) rawset(self, "__highlightLocked", true) end)
m("UnlockHighlight", function(self) rawset(self, "__highlightLocked", false) end)
m("SetButtonState", function(self, state) rawset(self, "__buttonState", state) end)
m("GetButtonState", function(self) return rawget(self, "__buttonState") or "NORMAL" end)
m("SetNormalFontObject", function() end)
m("SetDisabledFontObject", function() end)
m("SetHighlightFontObject", function() end)
m("SetMotionScriptsWhileDisabled", function() end)
m("SetChecked", function(self, v) rawset(self, "__checked", v == true) end)
m("GetChecked", function(self) return rawget(self, "__checked") == true end)
m("SetLabel", function(self, text) rawset(self, "__text", tostring(text or "")) end)
m("GetLabel", function(self) return rawget(self, "__text") or "" end)
m("SetFontString", function(self, fs) rawset(self, "__fontString", fs) end)
m("SetMinMaxValues", function(self, lo, hi) rawset(self, "__min", lo); rawset(self, "__max", hi) end)
m("GetMinMaxValues", function(self) return rawget(self, "__min") or 0, rawget(self, "__max") or 100 end)
m("SetValue", function(self, v) rawset(self, "__value", v) end)
m("GetValue", function(self) return rawget(self, "__value") or 0 end)
m("SetValueStep", function(self, v) rawset(self, "__valueStep", v) end)
m("GetValueStep", function(self) return rawget(self, "__valueStep") or 1 end)
m("SetObeyStepOnDrag", function() end)
m("SetOrientation", function(self, v) rawset(self, "__orientation", v) end)
m("SetThumbTexture", function() end)
m("SetStepsPerPage", function() end)
m("SetScrollChild", function(self, child) rawset(self, "__scrollChild", child) end)
m("GetScrollChild", function(self) return rawget(self, "__scrollChild") end)
m("SetVerticalScroll", function(self, v) rawset(self, "__verticalScroll", v) end)
m("GetVerticalScroll", function(self) return rawget(self, "__verticalScroll") or 0 end)
m("SetHorizontalScroll", function(self, v) rawset(self, "__horizontalScroll", v) end)
m("GetHorizontalScroll", function(self) return rawget(self, "__horizontalScroll") or 0 end)
m("UpdateScrollChildRect", function() end)
m("GetVerticalScrollRange", function(self) return rawget(self, "__scrollRange") or 0 end)
m("GetHorizontalScrollRange", function(self) return rawget(self, "__hScrollRange") or 0 end)
m("SetDefaultText", function(self, t) rawset(self, "__defaultText", t) end)
m("GetDefaultText", function(self) return rawget(self, "__defaultText") end)
m("AddItem", function(self, item)
    local items = rawget(self, "__items") or {}
    rawset(self, "__items", items)
    items[#items + 1] = item
end)
m("ClearItems", function(self) rawset(self, "__items", {}) end)
m("SetSelected", function(self, i) rawset(self, "__selected", i) end)
m("SetSelectedValue", function(self, i) rawset(self, "__selected", i) end)
m("GetSelected", function(self) return rawget(self, "__selected") end)
m("GetSelectedValue", function(self) return rawget(self, "__selected") end)
m("GetValue", function(self) return rawget(self, "__value") or 0 end)
m("SetMaxVisibleItems", function() end)
m("SetHyperlinksEnabled", function() end)
m("SetTexCoord", function(self, ...) rawset(self, "__texCoord", { ... }) end)
m("SetTexture", function(self, tex) rawset(self, "__texture", tex) end)
m("GetTexture", function(self) return rawget(self, "__texture") end)
m("SetAtlas", function(self, atlas) rawset(self, "__atlas", atlas) end)
m("SetColorTexture", function(self, r, g, b, a) rawset(self, "__colorTexture", { r, g, b, a }) end)
m("SetVertexColor", function(self, r, g, b, a) rawset(self, "__vertexColor", { r, g, b, a }) end)
m("GetVertexColor", function(self)
    local c = rawget(self, "__vertexColor") or { 1, 1, 1, 1 }
    return unpack(c)
end)
m("SetBlendMode", function(self, v) rawset(self, "__blendMode", v) end)
m("SetDesaturated", function() end)
m("SetRotation", function() end)
m("SetGradient", function() end)
m("SetGradientAlpha", function() end)
m("SetMask", function() end)
m("SetTextureSliceMargins", function() end)
m("SetTextureSliceMode", function() end)
m("SetHorizTile", function() end)
m("SetVertTile", function() end)
m("SetSnapToPixelGrid", function() end)
m("SetTexelSnappingBias", function() end)
m("SetBackdrop", function(self, b) rawset(self, "__backdrop", b) end)
m("SetBackdropColor", function(self, ...) rawset(self, "__backdropColor", { ... }) end)
m("SetBackdropBorderColor", function(self, ...) rawset(self, "__backdropBorderColor", { ... }) end)
m("SetBackdropBorderColor", function(self, ...) rawset(self, "__backdropBorderColor", { ... }) end)
m("GetBackdrop", function(self) return rawget(self, "__backdrop") or {} end)
m("SetTitle", function(self, t) rawset(self, "__title", t) end)
m("SetTitleText", function(self, t) rawset(self, "__title", t) end)
m("SetTextToFit", function() end)

-- ---------------------------------------------------------------------------
-- Factory + metatable
-- ---------------------------------------------------------------------------
local meta = {}
W.meta = meta

meta.__index = function(self, key)
    if type(key) == "string" and key:sub(1, 2) == "__" then return nil end
    local fn = methods[key]
    if fn then return fn end
    -- Chat frames are strict: a missing data field must read as nil, never as a
    -- callable no-op. (isDocked, privateMessageList, ... are truthiness-tested.)
    if rawget(self, "__strictWidget") then return nil end
    local world = rawget(self, "__world")
    -- Lenient fallback only for WoW-style method names (PascalCase). Lowercase
    -- and is*/has* data fields stay nil so `if frame.someFlag then` is honest.
    if world and world.opts.lenientWidgets ~= false and type(key) == "string" and key:match("^[A-Z]") then
        local count = world.state.unknownWidgetCalls
        count[key] = (count[key] or 0) + 1
        local function noop() return nil end
        return noop
    end
    return nil
end

local function newRaw(world, objectType, name, parent)
    return setmetatable({
        __world = world,
        __kind = objectType or "Frame",
        __name = name,
        __parent = parent,
        __shown = true,
        __scripts = {},
        __events = {},
        __children = {},
        __font = { "Fonts\\FRIZQT__.TTF", 14, "" },
        __text = "",
        __alpha = 1,
        __enabled = true,
        __checked = false,
        __value = 0,
    }, meta)
end

-- Creates a widget and registers it by name (if any) just like WoW XML frames.
function W.New(world, objectType, name, parent, template)
    if type(parent) == "string" then
        parent = (world.env and world.env[parent]) or world.state.namedWidgets[parent]
    end
    local widget = newRaw(world, objectType, name, parent)
    rawset(widget, "__template", template)
    if name and name ~= "" then
        world.state.namedWidgets[name] = widget
        if world.env then world.env[name] = widget end
    end
    if parent and type(parent) == "table" and rawget(parent, "__children") then
        local children = rawget(parent, "__children")
        children[#children + 1] = widget
    end
    return widget
end

-- Adds a named/texture child region created through CreateTexture/CreateFontString.
local function createChild(self, objectType, name, template)
    local world = self.__world
    local child = newRaw(world, objectType, name, self)
    rawset(child, "__template", template)
    if name and name ~= "" then
        world.state.namedWidgets[name] = child
        if world.env then world.env[name] = child end
    end
    local children = rawget(self, "__children")
    children[#children + 1] = child
    return child
end

m("CreateTexture", function(self, name, template) return createChild(self, "Texture", name, template) end)
m("CreateFontString", function(self, name, layer, template) return createChild(self, "FontString", name, template) end)
m("CreateMaskTexture", function(self, name) return createChild(self, "MaskTexture", name) end)
m("CreateLine", function(self, name) return createChild(self, "Line", name) end)
m("CreateAnimationGroup", function(self)
    local group = createChild(self, "AnimationGroup")
    return group
end)
m("CreateAnimation", function(self, kind) return createChild(self, kind or "Animation") end)

return W
