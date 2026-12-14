-- A popup in the game's dialog look; our frame, not StaticPopup (our code there
-- breaks controller nav). copyText: a link shown selected for Ctrl+C. Reload is
-- a secure /reload button: addon code can't call ReloadUI() on this client.
local FastMap = _G.GamepadFastMap

local Popup = { WIDTH = 440, BUTTON_WIDTH = 170, BUTTON_HEIGHT = 24, BUTTONS = 3, HINT_HEIGHT = 18 }
FastMap.Popup = Popup

local frame                -- the popup, built on its first show
local combatEndFrame       -- waits for the fight to end to close or show it
local hideAfterCombat      -- closed in a fight: it hides when the fight ends
local pendingOptions       -- the options of a popup asked for in a fight

local function OnCombatEnd(self)
    self:UnregisterEvent("PLAYER_REGEN_ENABLED")
    -- the close first: a popup asked for after it opens
    if hideAfterCombat then
        hideAfterCombat = false
        frame:Hide()
    end
    if pendingOptions then
        local waitingOptions = pendingOptions
        pendingOptions = nil
        Popup.Show(waitingOptions)
    end
end

local function WaitForCombatEnd()
    if not combatEndFrame then
        combatEndFrame = CreateFrame("Frame")
        combatEndFrame:SetScript("OnEvent", OnCombatEnd)
    end
    combatEndFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
end

-- Closes the popup, or in a fight once it's over.
local function HidePopup()
    if not frame then return end
    frame.editBox:ClearFocus()   -- keys back to the game now, also in a fight
    if InCombatLockdown() then
        hideAfterCombat = true
        WaitForCombatEnd()
        return
    end
    frame:Hide()
end

local function BuildPopup()
    frame = CreateFrame("Frame", "GamepadFastMapPopup", UIParent, "SecureHandlerBaseTemplate")
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:EnableMouse(true)
    frame:SetWidth(Popup.WIDTH)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -135)   -- as the game's popups
    frame.Border = CreateFrame("Frame", nil, frame, "DialogBorderTemplate")
    frame.Border:SetAllPoints()

    frame.text = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    frame.text:SetPoint("TOP", frame, "TOP", 0, -20)
    frame.text:SetWidth(Popup.WIDTH - 50)

    frame.editBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    frame.editBox:SetSize(Popup.WIDTH - 70, 24)
    frame.editBox:SetPoint("TOP", frame.text, "BOTTOM", 0, -12)
    frame.editBox:SetAutoFocus(false)
    frame.editBox:SetScript("OnEscapePressed", HidePopup)

    -- Plain buttons are protected: only their click runs the restricted
    -- owner:ClearBindings(), so A and B let go in a fight too (else A, often
    -- Jump, clicks Reload). The secure Reload is made now, out of combat.
    frame.buttons = {}
    for index = 1, Popup.BUTTONS do
        local button = CreateFrame("Button", "GamepadFastMapPopupButton" .. index, frame,
            "SecureFrameTemplate,UIPanelButtonTemplate")
        button:SetSize(Popup.BUTTON_WIDTH, Popup.BUTTON_HEIGHT)
        button:RegisterForClicks("AnyUp")
        button:SetScript("OnClick", function(self)
            local onClick = self.onClick
            HidePopup()
            if onClick then onClick() end
        end)
        -- Before the click above: A and B let go, in a fight too.
        SecureHandlerWrapScript(button, "OnClick", frame, "owner:ClearBindings()")
        frame.buttons[index] = button
    end
    frame.reloadButton = CreateFrame("Button", "GamepadFastMapPopupReload", frame,
        "SecureActionButtonTemplate,UIPanelButtonTemplate")
    frame.reloadButton:SetSize(Popup.BUTTON_WIDTH, Popup.BUTTON_HEIGHT)
    frame.reloadButton:SetAttribute("type", "macro")
    frame.reloadButton:SetAttribute("macrotext", "/reload")
    frame.reloadButton:RegisterForClicks("AnyUp", "AnyDown")
    frame.reloadButton:SetScript("PreClick", function(self)
        if self.beforeReload then pcall(self.beforeReload) end
    end)
    -- The controller hint, under the buttons.
    frame.hint = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    frame.hint:SetPoint("BOTTOM", frame, "BOTTOM", 0, 12)
    -- Closing gives the controller's buttons back (after the fight if in one).
    frame:SetScript("OnHide", function() Popup.ReleaseControllerButtons() end)
    Popup.frame = frame
end

local function IsControllerUIOn()
    return type(InputUtil) == "table" and type(InputUtil.IsGamepadUIEnabled) == "function"
        and InputUtil.IsGamepadUIEnabled() == true
end

-- A controller button's name as the game shows it, else a plain letter.
local function ControllerButtonName(key, fallback)
    local text = type(GetBindingText) == "function" and GetBindingText(key) or nil
    if type(text) ~= "string" or text == "" or text == key then return fallback end
    return text
end

local releaseAfterCombatFrame
function Popup.ReleaseControllerButtons()
    if not frame or type(ClearOverrideBindings) ~= "function" then return end
    if InCombatLockdown() then
        releaseAfterCombatFrame = releaseAfterCombatFrame or CreateFrame("Frame")
        releaseAfterCombatFrame:SetScript("OnEvent", function(self)
            self:UnregisterEvent("PLAYER_REGEN_ENABLED")
            if not frame:IsShown() then ClearOverrideBindings(frame) end
        end)
        releaseAfterCombatFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    ClearOverrideBindings(frame)
end

-- The active controller's icon for a button key (an atlas), or nil.
local function ControllerIconAtlas(key)
    local iconUtility = _G.InputIconTextureSetUtility
    if type(iconUtility) ~= "table" or type(iconUtility.GetNormalActiveInputIconButtonTexture) ~= "function" then return nil end
    local succeeded, atlas = pcall(iconUtility.GetNormalActiveInputIconButtonTexture, key)
    return succeeded and type(atlas) == "string" and atlas or nil
end

-- Shows (or hides, with no key) a controller button's icon at a button's left.
local function SetButtonIcon(button, key)
    if not button.controllerIcon then
        button.controllerIcon = button:CreateTexture(nil, "OVERLAY")
        button.controllerIcon:SetSize(Popup.BUTTON_HEIGHT - 4, Popup.BUTTON_HEIGHT - 4)
        button.controllerIcon:SetPoint("LEFT", button, "LEFT", 4, 0)
    end
    local atlas = key and ControllerIconAtlas(key)
    if atlas then
        button.controllerIcon:SetAtlas(atlas)
        button.controllerIcon:Show()
    else
        button.controllerIcon:Hide()
    end
    return atlas ~= nil
end

-- A clicks the first button, B the last (override bindings: a real press lets
-- the secure Reload work). Returns the hint height, 0 when icons show.
local function TakeControllerButtons(firstButton, lastButton)
    frame.hint:SetText("")
    for _, button in ipairs(frame.buttons) do SetButtonIcon(button, nil) end
    SetButtonIcon(frame.reloadButton, nil)
    if not (IsControllerUIOn() and type(SetOverrideBindingClick) == "function") then return 0 end
    local confirmKey = GAMEPAD_FACE_BOTTOM or "PAD1"
    local backKey = GAMEPAD_FACE_RIGHT or "PAD2"
    ClearOverrideBindings(frame)
    SetOverrideBindingClick(frame, true, confirmKey, firstButton:GetName(), "LeftButton")
    local iconsShown = SetButtonIcon(firstButton, confirmKey)
    local hint = ControllerButtonName(confirmKey, "A") .. ": " .. firstButton:GetText()
    if lastButton ~= firstButton then
        SetOverrideBindingClick(frame, true, backKey, lastButton:GetName(), "LeftButton")
        iconsShown = SetButtonIcon(lastButton, backKey) and iconsShown
        hint = hint .. "      " .. ControllerButtonName(backKey, "B") .. ": " .. lastButton:GetText()
    end
    if iconsShown then return 0 end
    frame.hint:SetText(hint)   -- no icons on this client: say it in words
    return Popup.HINT_HEIGHT
end

local function LayoutPopup(options)
    frame.text:SetText(options.text or "")
    -- Centered as the game's popups; a list ("•" lines) reads better left.
    frame.text:SetJustifyH((options.text or ""):find("•", 1, true) and "LEFT" or "CENTER")
    local height = 20 + (frame.text:GetStringHeight() or 40) + 16
    frame.editBox:SetShown(options.copyText ~= nil)
    frame.editBox:SetText(options.copyText or "")
    if options.copyText then height = height + 36 end

    for _, button in ipairs(frame.buttons) do button:Hide() end
    frame.reloadButton:Hide()
    local shownButtons = {}
    local plainIndex = 0
    for _, buttonOptions in ipairs(options.buttons or { { text = CLOSE or "Close" } }) do
        local button
        if buttonOptions.reload then
            button = frame.reloadButton
            button.beforeReload = buttonOptions.beforeReload
        else
            plainIndex = plainIndex + 1
            button = frame.buttons[plainIndex]
            button.onClick = buttonOptions.onClick
        end
        button:SetText(buttonOptions.text)
        shownButtons[#shownButtons + 1] = button
    end
    -- The buttons in a centered row at the bottom, as the game's popups.
    local gap = 10
    local rowWidth = #shownButtons * Popup.BUTTON_WIDTH + (#shownButtons - 1) * gap
    for _, button in ipairs(shownButtons) do
        button:ClearAllPoints()
        button:Show()
    end
    local hintHeight = TakeControllerButtons(shownButtons[1], shownButtons[#shownButtons])
    for index, button in ipairs(shownButtons) do
        button:SetPoint("BOTTOMLEFT", frame, "BOTTOM", -rowWidth / 2 + (index - 1) * (Popup.BUTTON_WIDTH + gap), 16 + hintHeight)
    end
    frame:SetHeight(height + Popup.BUTTON_HEIGHT + 16 + hintHeight)
end

function Popup.Show(options)
    if InCombatLockdown() then
        -- A frame with a secure button can't show in combat: after the fight.
        pendingOptions = options
        WaitForCombatEnd()
        return false
    end
    hideAfterCombat = false
    if not frame then BuildPopup() end
    LayoutPopup(options)
    frame:Show()
    if options.copyText then
        frame.editBox:SetFocus()
        frame.editBox:HighlightText()
    end
    return true
end

function Popup.Hide()
    HidePopup()
end
