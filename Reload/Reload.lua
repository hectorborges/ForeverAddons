-- Reload
-- A tiny, movable refresh icon. Left-click reloads the UI; right-drag moves it.

local ADDON_NAME, ns = ...

local DEFAULTS = {
    point    = "CENTER",
    relPoint = "CENTER",
    x        = 0,
    y        = 160,
    locked   = false,
    shown    = true,
}

local db
local button

local function Print(msg)
    print("|cff66ccffReload:|r " .. tostring(msg))
end

local function IsCombat()
    return _G.InCombatLockdown and _G.InCombatLockdown()
end

local function CopyDefaults()
    for key, value in pairs(DEFAULTS) do
        if db[key] == nil then db[key] = value end
    end
    db.x = tonumber(db.x) or 0
    db.y = tonumber(db.y) or 160
    db.locked = db.locked and true or false
    db.shown = db.shown and true or false
end

local function SavePosition()
    local point, _, relPoint, x, y = button:GetPoint(1)
    if point then
        db.point, db.relPoint, db.x, db.y = point, relPoint, x, y
    end
end

local function RestorePosition()
    button:ClearAllPoints()
    local ok = pcall(button.SetPoint, button, db.point or "CENTER", UIParent,
        db.relPoint or "CENTER", db.x or 0, db.y or 160)
    if not ok then
        button:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
    end
end

local function CreateButton()
    local b = CreateFrame("Button", "ReloadIconButton", UIParent, "SecureActionButtonTemplate")
    b:SetSize(22, 22)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(60)
    b:SetClampedToScreen(true)
    b:SetMovable(true)
    b:EnableMouse(true)
    b:RegisterForClicks("LeftButtonDown", "LeftButtonUp")
    b:RegisterForDrag("RightButton")

    -- Secure macro action: /reload is run by the secure action button, not by
    -- an insecure Lua call.
    b:SetAttribute("type", "macro")
    b:SetAttribute("macrotext", "/reload")

    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints(b)
    b.bg:SetColorTexture(0.012, 0.018, 0.028, 0.96)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 3, -3)
    b.icon:SetPoint("BOTTOMRIGHT", -3, 3)
    b.icon:SetTexture("Interface\\Buttons\\UI-RefreshButton")

    b.border = CreateFrame("Frame", nil, b, "BackdropTemplate")
    b.border:SetPoint("TOPLEFT", b, "TOPLEFT", -1, 1)
    b.border:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 1, -1)
    b.border:SetBackdrop({
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    b.border:SetBackdropBorderColor(0.25, 0.55, 0.8, 1)
    b.border:EnableMouse(false)

    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:GetHighlightTexture():SetAlpha(0.35)

    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Reload", 0.65, 0.82, 0.95)
        GameTooltip:AddLine("Left-click: reload the UI.", 0.8, 0.85, 0.9)
        if IsCombat() then
            GameTooltip:AddLine("Moving is unavailable in combat.", 0.8, 0.8, 0.5)
        else
            GameTooltip:AddLine("Right-drag: move this icon.", 0.55, 0.62, 0.7)
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    b:SetScript("OnDragStart", function(self)
        if db.locked then return end
        if IsCombat() then
            Print("Cannot move a secure icon in combat.")
            return
        end
        self:StartMoving()
    end)
    b:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SavePosition()
    end)

    return b
end

local function Show()
    if IsCombat() then
        Print("Cannot show or hide a secure icon in combat.")
        return
    end
    db.shown = true
    button:Show()
end

local function Hide()
    if IsCombat() then
        Print("Cannot show or hide a secure icon in combat.")
        return
    end
    db.shown = false
    button:Hide()
end

local function Toggle()
    if db.shown then Hide() else Show() end
end

local function ResetPosition()
    if IsCombat() then
        Print("Cannot move a secure icon in combat.")
        return
    end
    db.point, db.relPoint, db.x, db.y = "CENTER", "CENTER", 0, 160
    RestorePosition()
end

local function HandleSlash(msg)
    if not db or not button then return end
    msg = string.lower((msg or ""):match("^%s*(.-)%s*$"))
    local cmd = msg:match("^(%S*)")

    if cmd == "" then
        Toggle()
    elseif cmd == "show" then
        Show()
    elseif cmd == "hide" then
        Hide()
    elseif cmd == "reset" then
        ResetPosition()
    elseif cmd == "lock" then
        db.locked = true
        Print("Icon locked.")
    elseif cmd == "unlock" then
        db.locked = false
        Print("Icon unlocked. Right-drag to move it.")
    elseif cmd == "help" then
        Print("/reloadicon - show or hide")
        Print("/reloadicon show | hide")
        Print("/reloadicon reset")
        Print("/reloadicon lock | unlock")
    else
        Print("Unknown command. Use /reloadicon help")
    end
end

SLASH_RELOADICON1 = "/reloadicon"
SLASH_RELOADICON2 = "/rlicon"
SlashCmdList["RELOADICON"] = HandleSlash

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, arg1)
    if event ~= "ADDON_LOADED" or arg1 ~= ADDON_NAME then return end

    ReloadDB = ReloadDB or {}
    db = ReloadDB
    CopyDefaults()

    button = CreateButton()
    RestorePosition()
    if db.shown then button:Show() else button:Hide() end

    self:UnregisterEvent("ADDON_LOADED")
end)
