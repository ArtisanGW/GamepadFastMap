-- GamepadFastMap against a fake game: the game's event registry, its quest log
-- and the Settings API. From GamepadFastMap:  luajit tests/run.lua
-- tests/run_both.sh runs them on LuaJIT and on elune (the game's Lua 5.1).
-- GFM_TEST="part of a name" runs only the tests whose name holds it.
local failed, passed = 0, 0
local only = os.getenv("GFM_TEST")
local function test(name, testBody)
    if only and not name:find(only, 1, true) then return end
    local ok, err = xpcall(testBody, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. "\n" .. err) end
end
local function expectEqual(actual, expected, message)
    if actual ~= expected then error((message or "") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2) end
end

local ENTER, LEAVE = "MapCanvas.QuestPin.OnEnter", "MapCanvas.QuestPin.OnLeave"
local QUESTS = 20

-- The game's event registry as it behaves (CallbackRegistry.lua, forever branch):
-- one callback per owner and event, called as func(owner, ...); one removed while
-- the event runs is skipped if not reached yet. callbackOrder: "game first" or
-- "addon first", the order the quest log and the addon hear an event in.
-- writesForQuestLog counts registrations of the quest log's callbacks after load:
-- each one would run the quest log's code as addon code (tainted).
local function newEventRegistry(callbackOrder)
    local registry = { callbacks = {}, writesForQuestLog = 0 }
    function registry:RegisterCallback(event, func, owner)
        if owner == _G.QuestScrollFrame and self.loaded then self.writesForQuestLog = self.writesForQuestLog + 1 end
        self.callbacks[event] = self.callbacks[event] or {}
        self.callbacks[event][owner] = func
    end
    function registry:UnregisterCallback(event, owner)
        if self.callbacks[event] then self.callbacks[event][owner] = nil end
    end
    function registry:TriggerEvent(event, ...)
        local callbacks = self.callbacks[event] or {}
        local owners = {}
        for owner in pairs(callbacks) do owners[#owners + 1] = owner end
        table.sort(owners, function(first, second)
            local firstIsGame = first == _G.QuestScrollFrame
            local secondIsGame = second == _G.QuestScrollFrame
            if callbackOrder == "addon first" then return secondIsGame and not firstIsGame end
            return firstIsGame and not secondIsGame
        end)
        for _, owner in ipairs(owners) do
            local func = callbacks[owner]   -- read when reached: removed ones are skipped
            if func then func(owner, ...) end
        end
    end
    return registry
end

local game
local function boot(options)
    options = options or {}
    game = { rebuilds = 0, frames = {}, popups = {} }
    _G.EventRegistry = newEventRegistry(options.order)
    -- The quest log as the game makes it (QuestMapFrame.lua:1247-1270), with one
    -- title button per quest whose highlight shows the quest under the cursor (:1954).
    local questLog = { buttons = {} }
    for questID = 1, QUESTS do questLog.buttons[questID] = { questID = questID, HighlightTexture = {
        shown = false, Hide = function(self) self.shown = false end } } end
    questLog.titleFramePool = { EnumerateActive = function()
        local i = 0
        return function() i = i + 1; return questLog.buttons[i] end
    end }
    function questLog:IsForbidden() return false end
    _G.QuestLogQuests_Update = function()
        game.rebuilds = game.rebuilds + 1
        for _, button in ipairs(questLog.buttons) do button.HighlightTexture.shown = questLog.calloutQuestID == button.questID end
    end
    function questLog:OnMapCanvasPinEnter(_, questID) self.calloutQuestID = questID; _G.QuestLogQuests_Update() end
    function questLog:OnMapCanvasPinLeave() self.calloutQuestID = nil; _G.QuestLogQuests_Update() end
    _G.QuestScrollFrame = questLog
    _G.EventRegistry:RegisterCallback(ENTER, questLog.OnMapCanvasPinEnter, questLog)
    _G.EventRegistry:RegisterCallback(LEAVE, questLog.OnMapCanvasPinLeave, questLog)
    _G.EventRegistry.loaded = true
    -- The game's "cursor on a quest" (POIButtonHighlightManager.lua).
    _G.POIButtonHighlightManager = { GetQuestID = function(self) return self.questID end }
    _G.hooksecurefunc = function(name, hook)
        local original = _G[name]
        _G[name] = function(...) original(...); hook(...) end
    end
    _G.InCombatLockdown = function() return false end

    _G.GamepadFastMapDB = options.saved
    _G.SlashCmdList = {}
    _G.CreateFrame = function()
        local frame = { events = {} }
        function frame:RegisterEvent(event) self.events[event] = true end
        function frame:UnregisterEvent(event) self.events[event] = nil end
        function frame:SetScript(_, script) self.script = script end
        game.frames[#game.frames + 1] = frame
        return frame
    end
    game.settingChanged = {}
    _G.Settings = {
        VarType = { Boolean = "boolean" },
        RegisterVerticalLayoutCategory = function(name)
            return { name = name, GetID = function() return name end }, { AddInitializer = function() end }
        end,
        RegisterAddOnSetting = function(_, variableName, key, table)
            return { variableName = variableName, key = key, table = table }
        end,
        SetOnValueChangedCallback = function(variableName, callback) game.settingChanged[variableName] = callback end,
        CreateCheckbox = function() return {} end,
        -- SettingsGroup.lua: the page goes under its system's row
        RegisterVerticalLayoutSubcategory = function(row, name)
            local category, layout = Settings.RegisterVerticalLayoutCategory(name)
            category.row = row
            return category, layout
        end,
        RegisterInitializer = function() end,
        RegisterAddOnCategory = function() end,
    }
    _G.C_AddOns = { DoesAddOnExist = function() return true end }

    _G.ArtisanSettingsGroups = nil
    _G.CreateSettingsButtonInitializer = function(name, buttonText, buttonClick) return { name = name, buttonText = buttonText, buttonClick = buttonClick } end
    local namespace = {}
    for _, file in ipairs({ "Code/SettingsGroup.lua", "Code/GamepadFastMap.lua", "Code/QuestPinLeave.lua", "Code/Popup.lua", "Code/RelatedAddons.lua" }) do
        assert(loadfile(file))("GamepadFastMap", namespace)
    end
    _G.GamepadFastMap.Popup = { Show = function(popup) game.popups[#game.popups + 1] = popup end }
    game.fire = function(event, ...)
        for _, frame in ipairs(game.frames) do if frame.events[event] and frame.script then frame.script(frame, event, ...) end end
    end
    game.fire("ADDON_LOADED", "GamepadFastMap")
    game.fire("PLAYER_LOGIN")
end

-- A quest pin, as QuestDataProvider.lua:279-290: the highlight manager first, then the message.
local function enterPin(questID)
    _G.POIButtonHighlightManager.questID = questID
    _G.EventRegistry:TriggerEvent(ENTER, {}, questID)
end
local function leavePin()
    _G.POIButtonHighlightManager.questID = nil
    _G.EventRegistry:TriggerEvent(LEAVE)
end
-- The map lets go of its quest pins: each one's leave (Blizzard_MapCanvas.lua:409-412).
local function releasePins(count) for _ = 1, count do leavePin() end end
local function highlighted(questID) return _G.QuestScrollFrame.buttons[questID].HighlightTexture.shown end

local function rebuildsDuring(action)
    local before = game.rebuilds
    action()
    return game.rebuilds - before
end

test("without the addon: one rebuild per released quest pin", function()
    boot({ saved = { enabled = false } })
    expectEqual(rebuildsDuring(function() releasePins(20) end), 20, "rebuilds")
end)

test("map opens or closes: no rebuild for its released quest pins", function()
    boot()
    expectEqual(rebuildsDuring(function() releasePins(20) end), 0, "rebuilds")
end)

for _, order in ipairs({ "game first", "addon first" }) do
    test("cursor leaves a quest pin (" .. order .. "): its highlight goes, with no rebuild", function()
        boot({ order = order })
        enterPin(4)
        expectEqual(highlighted(4), true, "highlight on the hovered quest")
        expectEqual(rebuildsDuring(function() leavePin() end), 0, "rebuilds")
        expectEqual(highlighted(4), false, "highlight gone")
    end)

    test("map closes on a hovered quest pin (" .. order .. "): no rebuild, highlight gone", function()
        boot({ order = order })
        enterPin(4)
        expectEqual(rebuildsDuring(function() releasePins(20) end), 0, "rebuilds")
        expectEqual(highlighted(4), false, "highlight gone")
    end)
end

test("the game rebuilds the quest log later: the left quest stays unhighlighted", function()
    boot()
    enterPin(4)
    leavePin()
    _G.QuestLogQuests_Update()   -- QUEST_LOG_UPDATE and the like
    expectEqual(highlighted(4), false, "still gone")
end)

test("a rebuild while the cursor is on a pin keeps its highlight", function()
    boot()
    enterPin(4)
    _G.QuestLogQuests_Update()
    expectEqual(highlighted(4), true, "highlight kept")
    enterPin(7)
    expectEqual(highlighted(7), true, "the next pin's highlight")
    expectEqual(highlighted(4), false, "the last one's gone")
end)

test("never writes the quest log's own callback into the game's registry", function()
    boot()
    enterPin(4); releasePins(20); enterPin(5); leavePin()
    _G.GamepadFastMapDB.enabled = false
    game.settingChanged.GamepadFastMap_enabled()
    _G.GamepadFastMapDB.enabled = true
    game.settingChanged.GamepadFastMap_enabled()
    expectEqual(_G.EventRegistry.writesForQuestLog, 0, "registrations for the quest log")
end)

test("turned off: a reload is offered to give the quest log its updates back", function()
    boot()
    _G.GamepadFastMapDB.enabled = false
    game.settingChanged.GamepadFastMap_enabled()
    expectEqual(#game.popups, 1, "popups")
    expectEqual(game.popups[1].buttons[1].reload, true, "first button reloads")
    enterPin(4); leavePin()
    expectEqual(highlighted(4), true, "highlight no longer hidden by the addon")
end)

test("off from the start: nothing touched, no popup", function()
    boot({ saved = { enabled = false } })
    expectEqual(#game.popups, 0, "popups")
    enterPin(4)
    expectEqual(rebuildsDuring(function() leavePin() end), 1, "the game's own rebuild")
end)

test("no quest log: nothing breaks, the fix waits off", function()
    boot({ saved = { enabled = false } })
    _G.QuestScrollFrame = nil
    expectEqual(_G.GamepadFastMap.QuestPinLeave.Start(), false, "started")
end)

test("saved keys the addon doesn't use are dropped", function()
    boot({ saved = { enabled = true, old = 1 } })
    expectEqual(_G.GamepadFastMapDB.old, nil, "old key")
    expectEqual(_G.GamepadFastMapDB.enabled, true, "enabled")
end)

-- The game's frames as far as the popup needs them. A frame with a secure child is
-- protected (API ScriptRegion:IsProtected), and in a fight the game blocks addon code
-- that shows, hides or places a protected frame, or sets or clears override bindings:
-- the call does nothing (ADDON_ACTION_BLOCKED). blocked lists those calls.
-- withController: the controller UI is on, so A and B are bound to the popup's buttons.
local function loadPopupInFakeGame(withController)
    local widgets = { inCombat = false, blocked = {}, frames = {}, bindings = {}, reloads = 0 }
    local function isProtected(frame)
        if frame.secure then return true end
        for _, child in ipairs(frame.children) do
            if isProtected(child) then return true end
        end
        return false
    end
    local function allowed(frame, method)
        if widgets.inCombat and isProtected(frame) then
            widgets.blocked[#widgets.blocked + 1] = method
            return false
        end
        return true
    end
    local function allowedOutOfFight(method)
        if widgets.inCombat then
            widgets.blocked[#widgets.blocked + 1] = method
            return false
        end
        return true
    end
    -- key -> { owner = the frame that set it, buttonName = the button it clicks }
    local function clearBindings(owner)
        for key, binding in pairs(widgets.bindings) do
            if binding.owner == owner then widgets.bindings[key] = nil end
        end
    end
    local methods = {}
    -- secure: explicitly protected, made from a Secure... template.
    local function newWidget(parent, secure)
        local widget = setmetatable({ shown = true, children = {}, scripts = {}, events = {}, attributes = {}, secure = secure },
            { __index = methods })
        if parent then parent.children[#parent.children + 1] = widget end
        widgets.frames[#widgets.frames + 1] = widget
        return widget
    end
    function methods:Show() if allowed(self, "Show") then self.shown = true end end
    function methods:Hide()
        if not allowed(self, "Hide") or not self.shown then return end
        self.shown = false
        if self.scripts.OnHide then self.scripts.OnHide(self) end
    end
    function methods:SetShown(shown) if shown then self:Show() else self:Hide() end end
    function methods:IsShown() return self.shown end
    for _, method in ipairs({ "SetPoint", "ClearAllPoints", "SetSize", "SetWidth", "SetHeight", "SetAllPoints" }) do
        methods[method] = function(self) allowed(self, method) end
    end
    function methods:SetScript(name, handler) self.scripts[name] = handler end
    function methods:GetName() return self.name end
    function methods:SetAttribute(name, value) self.attributes[name] = value end
    function methods:RegisterEvent(event) self.events[event] = true end
    function methods:UnregisterEvent(event) self.events[event] = nil end
    function methods:SetText(text) self.text = text end
    function methods:GetText() return self.text end
    function methods:SetFocus() self.focused = true end
    function methods:ClearFocus() self.focused = false end
    function methods:CreateFontString() return newWidget(self) end
    function methods:CreateTexture() return newWidget(self) end
    -- any other widget method does nothing (fields such as controllerIcon stay nil)
    setmetatable(methods, { __index = function(_, key)
        if key:match("^%u") then return function() end end
    end })

    _G.UIParent = newWidget()
    _G.CreateFrame = function(_, name, parent, template)
        local widget = newWidget(parent, template ~= nil and template:find("Secure", 1, true) ~= nil)
        if name then
            widget.name = name
            _G[name] = widget
        end
        return widget
    end
    _G.InCombatLockdown = function() return widgets.inCombat end
    _G.SetOverrideBindingClick = function(owner, _, key, buttonName)
        if allowedOutOfFight("SetOverrideBindingClick") then widgets.bindings[key] = { owner = owner, buttonName = buttonName } end
    end
    _G.ClearOverrideBindings = function(owner)
        if allowedOutOfFight("ClearOverrideBindings") then clearBindings(owner) end
    end
    -- The game's secure wraps (SecureHandlers.lua:267-290 and 602, forever branch): the
    -- snippet runs before the frame's own click, in a fight only on a protected frame,
    -- and there its owner (the header) clears its bindings, in a fight too.
    _G.SecureHandlerWrapScript = function(frame, script, header, preBody)
        assert(not widgets.inCombat, "SecureHandlerWrapScript in a fight")
        assert(header.secure, "Header frame must be explicitly protected")
        local ownScript = frame.scripts[script]
        frame.scripts[script] = function(self, ...)
            if not widgets.inCombat or self.secure then
                local snippet = assert(loadstring(preBody))
                setfenv(snippet, { owner = { ClearBindings = function() clearBindings(header) end } })
                if snippet() == false then return end
            end
            if ownScript then ownScript(self, ...) end
        end
    end
    _G.GAMEPAD_FACE_BOTTOM, _G.GAMEPAD_FACE_RIGHT = "PAD1", "PAD2"
    _G.InputUtil = withController and { IsGamepadUIEnabled = function() return true end } or nil
    _G.GamepadFastMap = {}
    assert(loadfile("Code/Popup.lua"))("GamepadFastMap", {})
    widgets.Popup = _G.GamepadFastMap.Popup
    -- A click by the player; the secure Reload's own click runs its /reload macro.
    function widgets.click(button)
        if button.scripts.PreClick then button.scripts.PreClick(button, "LeftButton", false) end
        if button.scripts.OnClick then
            button.scripts.OnClick(button, "LeftButton", false)
        elseif button.attributes.macrotext == "/reload" then
            widgets.reloads = widgets.reloads + 1
        end
    end
    -- A controller button pressed: it clicks the button bound to it, if any.
    function widgets.press(key)
        local binding = widgets.bindings[key]
        if binding then widgets.click(_G[binding.buttonName]) end
    end
    function widgets.endFight()
        widgets.inCombat = false
        for _, frame in ipairs(widgets.frames) do
            if frame.events.PLAYER_REGEN_ENABLED then frame.scripts.OnEvent(frame, "PLAYER_REGEN_ENABLED") end
        end
    end
    return widgets
end

local RELOAD_LATER = { text = "x", copyText = "https://example", buttons = { { text = "Reload", reload = true }, { text = "Later" } } }

test("popup closed in a fight: nothing blocked, it closes when the fight ends", function()
    local widgets = loadPopupInFakeGame()
    widgets.Popup.Show(RELOAD_LATER)
    local popup = widgets.Popup.frame
    expectEqual(popup.reloadButton.shown, true, "reload shown")
    widgets.inCombat = true
    local later = popup.buttons[1]
    later.scripts.OnClick(later)
    expectEqual(#widgets.blocked, 0, "blocked calls in the fight (" .. table.concat(widgets.blocked, ", ") .. ")")
    expectEqual(popup.editBox.focused, false, "the copy line lets the keys go")
    widgets.endFight()
    expectEqual(#widgets.blocked, 0, "blocked calls after the fight")
    expectEqual(popup.shown, false, "closed after the fight")
end)

test("popup closed with Escape in a fight, another asked for: closed, then the new one opens", function()
    local widgets = loadPopupInFakeGame()
    widgets.Popup.Show(RELOAD_LATER)
    local popup = widgets.Popup.frame
    widgets.inCombat = true
    popup.editBox.scripts.OnEscapePressed(popup.editBox)
    widgets.Popup.Show({ text = "second", buttons = { { text = "Close" } } })
    widgets.endFight()
    expectEqual(#widgets.blocked, 0, "blocked calls (" .. table.concat(widgets.blocked, ", ") .. ")")
    expectEqual(popup.shown, true, "the second popup is open")
    expectEqual(popup.buttons[1].text, "Close", "and shows its button")
end)

test("popup closed out of a fight: it closes at once", function()
    local widgets = loadPopupInFakeGame()
    widgets.Popup.Show(RELOAD_LATER)
    widgets.Popup.Hide()
    expectEqual(widgets.Popup.frame.shown, false, "closed")
end)

test("popup open with the controller: A clicks Reload", function()
    local widgets = loadPopupInFakeGame(true)
    widgets.Popup.Show(RELOAD_LATER)
    widgets.press("PAD1")
    expectEqual(widgets.reloads, 1, "reloads")
end)

test("popup closed with B in a fight: A no longer clicks Reload", function()
    local widgets = loadPopupInFakeGame(true)
    widgets.Popup.Show(RELOAD_LATER)
    widgets.inCombat = true
    widgets.press("PAD2")
    widgets.press("PAD1")
    expectEqual(widgets.reloads, 0, "reloads")
    expectEqual(#widgets.blocked, 0, "blocked calls (" .. table.concat(widgets.blocked, ", ") .. ")")
    widgets.endFight()
    expectEqual(widgets.Popup.frame.shown, false, "closed after the fight")
    expectEqual(#widgets.blocked, 0, "blocked calls after the fight")
end)

test("popup closed with the mouse in a fight: A no longer clicks Reload", function()
    local widgets = loadPopupInFakeGame(true)
    widgets.Popup.Show(RELOAD_LATER)
    widgets.inCombat = true
    widgets.click(widgets.Popup.frame.buttons[1])
    widgets.press("PAD1")
    expectEqual(widgets.reloads, 0, "reloads")
end)

test("popup closed, then another opened: A clicks the new one's button", function()
    local widgets = loadPopupInFakeGame(true)
    widgets.Popup.Show({ text = "first", buttons = { { text = "Next", onClick = function()
        widgets.Popup.Show(RELOAD_LATER)
    end } } })
    widgets.press("PAD1")
    widgets.press("PAD1")
    expectEqual(widgets.reloads, 1, "reloads")
end)

test("the development tools' saved results are kept", function()
    local watch, pinClose = { summary = "watch" }, { rounds = 30 }
    boot({ saved = { enabled = true, debugWatch = watch, debugPinClose = pinClose } })
    expectEqual(_G.GamepadFastMapDB.debugWatch, watch, "debugWatch")
    expectEqual(_G.GamepadFastMapDB.debugPinClose, pinClose, "debugPinClose")
end)

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
