-- tests/support/fake_ui.lua
-- Headless replacement for ns.UI. Records dialogs/messages and lets a test
-- press the buttons a real user would press.
--
-- Matches the real UI.lua contract used by Main.lua:
--   ShowDialog(spec)                  spec = { title, body, buttons = {{text, primary, onClick}}, onClose }
--   ShowMessage(title, body, onAck)   single OK button; onAck runs when pressed
--   OpenConfig(opts) / HideConfig()
--
-- Button-click semantics mirror the real frame: ShowDialog replaces an open
-- dialog WITHOUT firing its onClose; pressing a button closes the dialog
-- WITHOUT firing onClose; closing via the X/Escape fires spec.onClose.

local FakeUI = {}
FakeUI.__index = FakeUI

function FakeUI.new(harness)
    return setmetatable({
        harness = harness,
        dialogs = {},          -- every ShowDialog call, in order
        active = nil,          -- currently open dialog entry (or nil)
        messages = {},         -- every ShowMessage call, in order
        openConfigCalls = 0,
        openConfigArgs = {},
        hideConfigCalls = 0,
        configOpen = false,
    }, FakeUI)
end

function FakeUI:ShowDialog(spec)
    spec = spec or {}
    -- Like the real UI: replacing an open dialog must not trigger its onClose.
    if self.active then
        self.active.open = false
        self.active = nil
    end
    local entry = {
        index = #self.dialogs + 1,
        open = true,
        title = spec.title or "",
        body = spec.body or "",
        spec = spec,
        buttons = {},
        onClose = spec.onClose,
        isMessage = spec.__isMessage == true,
    }
    for i, b in ipairs(spec.buttons or {}) do
        entry.buttons[i] = {
            text = b.text or "",
            primary = b.primary == true,
            onClick = b.onClick,
        }
    end
    self.dialogs[#self.dialogs + 1] = entry
    self.active = entry
    return entry
end

function FakeUI:ShowMessage(title, body, onAck, opts)
    opts = opts or {}
    self.messages[#self.messages + 1] = {
        index = #self.messages + 1,
        title = title,
        body = body,
        onAck = onAck,
        opts = opts,
    }
    return self:ShowDialog({
        title = title,
        body = body,
        buttons = {
            { text = opts.buttonText or "OK", primary = true, onClick = onAck },
        },
        __isMessage = true,
    })
end

function FakeUI:OpenConfig(opts)
    self.openConfigCalls = self.openConfigCalls + 1
    self.openConfigArgs[self.openConfigCalls] = opts
    self.configOpen = true
end

function FakeUI:HideConfig()
    self.hideConfigCalls = self.hideConfigCalls + 1
    self.configOpen = false
end

-- Returns the currently open dialog entry (or nil).
function FakeUI:GetOpenDialog()
    return self.active
end

-- Presses button `index` of the open dialog. The dialog is closed first and
-- onClose is NOT called (real behaviour: the button handler clears dialogSpec
-- before hiding the overlay).
function FakeUI:ClickButton(index)
    local entry = self.active
    if not entry then return false end
    local button = entry.buttons[index]
    if not button then return false end
    entry.open = false
    self.active = nil
    if type(button.onClick) == "function" then
        button.onClick()
    end
    return true
end

-- Presses the button whose label equals `text` (first match).
function FakeUI:ClickButtonByText(text)
    local entry = self.active
    if not entry then return false end
    for i, b in ipairs(entry.buttons) do
        if b.text == text then return self:ClickButton(i) end
    end
    return false
end

-- Closes the open dialog like the X button / Escape: fires spec.onClose.
function FakeUI:CloseActive()
    local entry = self.active
    if not entry then return false end
    entry.open = false
    self.active = nil
    if type(entry.onClose) == "function" then entry.onClose() end
    return true
end

-- Returns the last dialog entry with the given title (open or closed).
function FakeUI:FindDialogByTitle(title)
    for i = #self.dialogs, 1, -1 do
        if self.dialogs[i].title == title then return self.dialogs[i] end
    end
    return nil
end

function FakeUI:CountDialogsByTitle(title)
    local n = 0
    for _, d in ipairs(self.dialogs) do
        if d.title == title then n = n + 1 end
    end
    return n
end

function FakeUI:GetLastMessage()
    return self.messages[#self.messages]
end

return FakeUI
