-- The hitch: on the controller UI each released map pin runs OnMouseLeave, and
-- each quest pin's leave rebuilds the whole quest log (20 pins: 100-300 ms).
-- The rebuild only clears the highlight of the quest left (calloutQuestID).
local FastMap = _G.GamepadFastMap

local QuestPinLeave = {
    LEAVE = "MapCanvas.QuestPin.OnLeave",
}
FastMap.QuestPinLeave = QuestPinLeave

local running = false
local stoppedListening = false   -- the quest log was unhooked this session
local hookedRebuild = false

local function GameEventRegistry()
    local eventRegistry = _G.EventRegistry
    if type(eventRegistry) == "table" and type(eventRegistry.RegisterCallback) == "function"
        and type(eventRegistry.UnregisterCallback) == "function" then
        return eventRegistry
    end
end

-- The quest the cursor is on (a map pin or the quest log's own icon), or nil.
-- The game sets it before a pin's enter message, clears it before its leave.
local function HoveredQuestID()
    local manager = _G.POIButtonHighlightManager
    if type(manager) == "table" and type(manager.GetQuestID) == "function" then return manager:GetQuestID() end
end

-- The quest log still highlights a quest the cursor left: hide that highlight.
-- Run at each leave and after each rebuild the game does (a secure post-hook).
function QuestPinLeave.HideStaleHighlight()
    if not running then return end
    local questLog = _G.QuestScrollFrame
    local highlightedQuestID = questLog and questLog.calloutQuestID
    if highlightedQuestID == nil or highlightedQuestID == HoveredQuestID() then return end
    local titleButtons = questLog.titleFramePool
    if type(titleButtons) ~= "table" or type(titleButtons.EnumerateActive) ~= "function" then return end
    for button in titleButtons:EnumerateActive() do
        if button.questID == highlightedQuestID and button.HighlightTexture then button.HighlightTexture:Hide() end
    end
end

function QuestPinLeave.Start()
    if running then return true end
    local eventRegistry = GameEventRegistry()
    local questLog = _G.QuestScrollFrame
    if not (eventRegistry and type(questLog) == "table") then return false end
    if questLog.IsForbidden and questLog:IsForbidden() then return false end
    running = true
    -- Once, never put back: re-registered from addon code, the rebuild taints
    -- and the map's close (B) gets SetPreferredGamepadInteractTarget() blocked.
    if not stoppedListening then
        eventRegistry:UnregisterCallback(QuestPinLeave.LEAVE, questLog)
        stoppedListening = true
    end
    eventRegistry:RegisterCallback(QuestPinLeave.LEAVE, QuestPinLeave.HideStaleHighlight, QuestPinLeave)
    if not hookedRebuild and type(_G.QuestLogQuests_Update) == "function" then
        hooksecurefunc("QuestLogQuests_Update", QuestPinLeave.HideStaleHighlight)
        hookedRebuild = true
    end
    return true
end

-- Stops hiding highlights. The quest log listens again after the next reload.
function QuestPinLeave.Stop()
    if not running then return end
    running = false
    local eventRegistry = GameEventRegistry()
    if eventRegistry then eventRegistry:UnregisterCallback(QuestPinLeave.LEAVE, QuestPinLeave) end
end

function QuestPinLeave.IsRunning() return running end
-- True when the game's own leave handling only comes back with a reload.
function QuestPinLeave.NeedsReload() return stoppedListening and not running end
