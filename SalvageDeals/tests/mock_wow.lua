--[[--------------------------------------------------------------------------
A deliberately small stand-in for the Forever client, used only by the offline
tests.  Frames are permissive objects: any method the addon calls that is not
implemented here returns the widget itself, which is enough to exercise every
code path without a renderer.
---------------------------------------------------------------------------]]--

local M = {}

_G.UISpecialFrames = {}
_G.SlashCmdList = {}
_G.UIParent = nil

local now = 1000
function GetTime() return now end
function time() return 1700000000 end
function GetRealmName() return "TestRealm" end
function UnitFactionGroup() return "Alliance" end
function IsShiftKeyDown() return false end
function GetCursorPosition() return 0, 0 end
function PlaySound() end
function hooksecurefunc() end
-- The build string saved client recipe reads are stamped with.
function GetBuildInfo() return "1.60.1", "71346", "Dec 9 2026", 16001 end

local printed = {}
function print(...)
    local parts = {}
    for index = 1, select("#", ...) do
        parts[#parts + 1] = tostring((select(index, ...)))
    end
    printed[#printed + 1] = table.concat(parts, " ")
end
M.printed = printed

-- Timers run immediately; the addon's own guards keep that from looping.
local timers = {}
_G.C_Timer = {
    After = function(_, fn)
        timers[#timers + 1] = fn
    end,
}
function M.FlushTimers(limit)
    local guard = 0
    while #timers > 0 do
        local fn = table.remove(timers, 1)
        fn()
        guard = guard + 1
        if guard > (limit or 5000) then break end
    end
end

--------------------------------------------------------------------------------
-- Widgets
--------------------------------------------------------------------------------

local Widget = {}

-- The real widget API surface the addon is allowed to call.  Anything outside
-- this list is a typo and should fail here rather than in game.
local NOOP_METHODS = {
    "SetPoint", "ClearAllPoints", "SetAllPoints", "SetSize", "SetWidth", "SetHeight",
    "SetAlpha", "SetAutoFocus", "SetClampedToScreen", "SetColorTexture", "SetFocus",
    "SetFontObject", "SetFrameLevel", "SetFrameStrata", "SetJustifyH", "SetJustifyV",
    "SetMaxLetters", "SetMovable", "SetNumeric", "SetOrientation", "SetParent", "SetScript",
    "SetScrollChild", "SetShown", "SetTexCoord", "SetTexture", "SetToplevel",
    "SetVerticalScroll", "SetWordWrap", "SetMinMaxValues", "SetValueStep",
    "SetObeyStepOnDrag", "SetThumbTexture", "SetBackdrop", "SetBackdropColor",
    "SetBackdropBorderColor", "SetVertexColor", "SetTimeVisible", "SetDrawLayer",
    "ClearFocus", "EnableMouse", "EnableMouseWheel", "RegisterEvent", "UnregisterEvent",
    "RegisterForClicks", "RegisterForDrag", "StartMoving", "StopMovingOrSizing",
    "Show", "Hide", "SetText", "SetTextColor", "HighlightText", "Insert", "SetTexture",
    "SetItem", "SetActive", "SetEnabled2", "SetHeight2", "SetWidth2", "ClampScroll",
    "ScrollTo", "PlaySound",
}
for _, name in ipairs(NOOP_METHODS) do
    if rawget(Widget, name) == nil then
        Widget[name] = function(this) return this end
    end
end

Widget.__index = function(self, key)
    local value = rawget(Widget, key)
    if value ~= nil then return value end
    return nil
end

local function NewWidget(kind, name, parent)
    local widget = setmetatable({
        kind = kind,
        name = name,
        parent = parent,
        shown = true,
        width = 100,
        height = 20,
        text = "",
        scripts = {},
        children = {},
        level = 1,
        scroll = 0,
        scrollRange = 0,
    }, Widget)
    if name then _G[name] = widget end
    if parent then
        local children = rawget(parent, "children")
        if not children then
            children = {}
            rawset(parent, "children", children)
        end
        children[#children + 1] = widget
    end
    return widget
end

local WidgetMethods = {}

function Widget:SetSize(width, height) self.width, self.height = width, height end
function Widget:SetWidth(width) self.width = width end
function Widget:SetHeight(height) self.height = height end
function Widget:GetWidth() return self.width end
function Widget:GetHeight() return self.height end
function Widget:SetText(text) self.text = tostring(text or "") end
function Widget:GetText() return self.text end
function Widget:SetShown(shown) self.shown = shown and true or false end
function Widget:IsShown() return self.shown end
function Widget:Show() self.shown = true end
function Widget:Hide() self.shown = false end
function Widget:GetLeft() return 0 end
function Widget:GetRight() return self.width or 0 end
function Widget:GetTop() return self.height or 0 end
function Widget:GetBottom() return 0 end
function Widget:GetFrameLevel() return self.level or 1 end
function Widget:SetFrameLevel(level) self.level = level end
function Widget:SetFrameStrata(strata) self.strata = strata end
function Widget:GetFrameStrata() return self.strata or "MEDIUM" end
function Widget:Raise() end
function Widget:GetEffectiveScale() return 1 end
function Widget:GetParent() return self.parent end
function Widget:SetParent(parent) self.parent = parent end
function Widget:GetVerticalScroll() return self.scroll or 0 end
function Widget:SetVerticalScroll(value) self.scroll = value end
function Widget:GetVerticalScrollRange() return self.scrollRange or 0 end
function Widget:SetScrollChild(child) self.scrollChild = child end
function Widget:GetScrollChild() return self.scrollChild end
function Widget:SetScript(name, fn) self.scripts[name] = fn end
function Widget:GetScript(name) return self.scripts[name] end
function Widget:SetFontObject() end
function Widget:SetFocus() self.hasFocus = true end
function Widget:ClearFocus() self.hasFocus = false end
function Widget:HasFocus() return rawget(self, "hasFocus") or false end
function Widget:GetFont() return nil end
function Widget:GetTexture() return self.texture end
function Widget:SetTexture(texture) self.texture = texture end
function Widget:SetColorTexture(...) self.color = { ... } end
function Widget:GetName() return self.name end
function Widget:IsMouseEnabled() return true end
function Widget:GetObjectType() return self.kind end

function Widget:GetChildren() return rawget(self, "children") or {} end

function Widget:CreateTexture() return NewWidget("Texture", nil, self) end
function Widget:CreateFontString() return NewWidget("FontString", nil, self) end
function Widget:CreateFrame(kind, name) return NewWidget(kind, name, self) end

function Widget:RegisterEvent(event)
    local events = rawget(self, "events")
    if not events then
        events = {}
        rawset(self, "events", events)
    end
    events[event] = true
end
function Widget:UnregisterEvent() end
function Widget:RegisterForClicks() end
function Widget:RegisterForDrag() end
function Widget:SetMovable() end
function Widget:SetClampedToScreen() end
function Widget:SetToplevel() end
function Widget:EnableMouse() end
function Widget:EnableMouseWheel() end
function Widget:SetAutoFocus() end
function Widget:SetMaxLetters() end
function Widget:SetNumeric() end
function Widget:SetJustifyH() end
function Widget:SetJustifyV() end
function Widget:SetWordWrap() end
function Widget:SetTextColor(...) self.textColor = { ... } end
function Widget:GetTextColor() return 1, 1, 1, 1 end
function Widget:SetAlpha() end
function Widget:SetPoint() end
function Widget:ClearAllPoints() end
function Widget:SetAllPoints() end
function Widget:StartMoving() end
function Widget:StopMovingOrSizing() end
function Widget:SetMinMaxValues() end
function Widget:SetValueStep() end
function Widget:SetObeyStepOnDrag() end
function Widget:SetOrientation() end
function Widget:SetThumbTexture() end
function Widget:SetBackdrop() end
function Widget:SetBackdropColor() end
function Widget:SetBackdropBorderColor() end
function Widget:SetTexCoord() end
function Widget:SetVertexColor() end
function Widget:GetFontString() return nil end

local function CreateFrame(kind, name, parent, template)
    local widget = NewWidget(kind, name, parent)
    widget.template = template
    return widget
end
_G.CreateFrame = CreateFrame

_G.UIParent = NewWidget("Frame", "UIParent")
_G.GameTooltip = NewWidget("GameTooltip", "GameTooltip")

--------------------------------------------------------------------------------
-- Client APIs
--------------------------------------------------------------------------------

local itemNames = {}
function M.SetItem(itemID, info)
    itemNames[itemID] = info
end

_G.SetMockItem = M.SetItem

_G.C_Item = {
    GetItemInfo = function(itemID)
        local info = itemNames[itemID]
        if not info then return nil end
        -- Mirrors the real signature: strings at 6/7, numeric classIDs at 12/13.
        return info.name, "|cffffffff" .. info.name .. "|r", info.quality, info.itemLevel,
            info.reqLevel or 1, "Armor", "Cloth", 1, nil, nil, info.sell or 0,
            info.class, info.subclass
    end,
    GetItemIconByID = function() return 134400 end,
    GetItemInfoInstant = function(itemID) return itemID, nil, nil, nil, 134400 end,
    RequestLoadItemDataByID = function() end,
}

_G.C_Container = {
    GetContainerNumSlots = function() return 0 end,
    GetContainerItemInfo = function() return nil end,
}

_G.C_Spell = {
    GetSpellName = function(spellID) return (spellID == 13262) and "Disenchant" or "Other" end,
}

_G.C_TradeSkillUI = nil

_G.Enum = {
    AuctionHouseSortOrder = { Buyout = 1, Price = 2 },
    ItemClass = { Armor = 4, Weapon = 2 },
    ItemQuality = { Good = 1, Uncommon = 2, Rare = 3, Epic = 4 },
    AuctionHouseFilter = {},
}

-- A minimal auction house: commodity results only, which is the path the price
-- book uses for crafting materials.
local commodity = {}
_G.SetMockCommodity = function(itemID, rows)
    commodity[itemID] = rows
end

_G.AuctionHouseFrame = NewWidget("Frame", "AuctionHouseFrame")
_G.AuctionHouseFrame.shown = true

local lastSearch
_G.C_AuctionHouse = {
    MakeItemKey = function(itemID) return { itemID = itemID } end,
    GetItemKeyInfo = function(key) return key and { isCommodity = true } or nil end,
    IsThrottledMessageSystemReady = function() return true end,
    SendSearchQuery = function(key)
        lastSearch = key and key.itemID
        return true
    end,
    GetNumCommoditySearchResults = function(itemID)
        return #(commodity[itemID] or {})
    end,
    GetCommoditySearchResultInfo = function(itemID, index)
        local row = commodity[itemID] and commodity[itemID][index]
        if not row then return nil end
        return { unitPrice = row[1], quantity = row[2] }
    end,
    GetNumItemSearchResults = function() return 0 end,
    GetItemSearchResultInfo = function() return nil end,
    HasFullCommoditySearchResults = function() return true end,
    HasFullItemSearchResults = function() return true end,
}
_G.LastMockSearch = function() return lastSearch end

_G.FlushMockTimers = M.FlushTimers

M.CreateFrame = CreateFrame

return M
