-- BuffHelper
-- A small movable bar with one secure button per configured buff.
-- Each click casts that buff on the next eligible unit in this order:
--   player -> party/raid -> friendly player target -> nearby friendly nameplates.
-- A unit is eligible when it is in range and either has no copy of the buff
-- or has less than 75% of its duration remaining.

local ADDON_NAME, ns = ...
ns = ns or {}

local DEFAULTS = {
    point    = "CENTER",
    relPoint = "CENTER",
    x        = 0,
    y        = 180,
    scale    = 1,
    locked   = false,
    shown    = true,
    minimized = false,
    miniPoint = nil,
    miniRelPoint = nil,
    miniX = nil,
    miniY = nil,
    initialized = false,
    buffs    = nil,
    debug    = false,
}

-- Spells that can only be cast on the player.  Their group effect comes from
-- the self aura, so selecting a party member would make the secure cast fail.
local SELF_ONLY_BUFFS = {
    ["Thorns"] = true,
    ["Aspect of the Pack"] = true,
    ["Aspect of the Wild"] = true,
    ["Battle Shout"] = true,
    ["Commanding Shout"] = true,
    ["Lightning Shield"] = true,
    ["Water Shield"] = true,
    ["Inner Fire"] = true,
    ["Frost Armor"] = true,
    ["Ice Armor"] = true,
    ["Mage Armor"] = true,
    ["Demon Skin"] = true,
    ["Demon Armor"] = true,
}
local MAX_BUFFS = 10
local BUTTON_SIZE = 30
local BUTTON_GAP = 4
local FRAME_HEIGHT = 60
local REFRESH_DELAY = 0.22
local BUFF_REFRESH_RATIO = 0.75
local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

-- These are base spell names.  A button is shown only when the player knows
-- the spell, so class defaults can safely include talents/ranks the character
-- may not have yet.
local CLASS_BUFFS = {
    PRIEST = {
        "Power Word: Fortitude",
        "Divine Spirit",
        "Shadow Protection",
    },
    MAGE = {
        "Arcane Intellect",
        "Amplify Magic",
        "Dampen Magic",
    },
    DRUID = {
        "Mark of the Wild",
        "Thorns",
    },
    PALADIN = {
        "Blessing of Might",
        "Blessing of Wisdom",
        "Blessing of Kings",
        "Blessing of Salvation",
    },
    SHAMAN = {
        "Water Walking",
        "Earth Shield",
    },
    WARLOCK = {
        "Unending Breath",
        "Detect Invisibility",
    },
    HUNTER = {
        "Aspect of the Pack",
        "Aspect of the Wild",
    },
    WARRIOR = {
        "Battle Shout",
        "Commanding Shout",
    },
    ROGUE = {},
    DEATHKNIGHT = {},
}

local db
local ui = {
    frame = nil,
    buttons = {},
    candidateFrame = nil,
}
local refreshToken
local rebuildToken
local pendingRebuild = false
local eventFrame
local UpdateVisibility
local MinimizeBar
local RestoreBar

local function Print(msg)
    print("|cff66ccffBuffHelper:|r " .. tostring(msg))
end

local function IsCombat()
    return _G.InCombatLockdown and _G.InCombatLockdown()
end

local function CopyDefaults()
    for k, v in pairs(DEFAULTS) do
        if db[k] == nil then db[k] = v end
    end
    db.scale = math.max(0.65, math.min(1.6, tonumber(db.scale) or 1))
    db.x = tonumber(db.x) or 0
    db.y = tonumber(db.y) or 180
    db.shown = db.shown and true or false
    db.minimized = db.minimized and true or false
    db.locked = db.locked and true or false
    db.debug = db.debug and true or false
    if db.miniX ~= nil then db.miniX = tonumber(db.miniX) end
    if db.miniY ~= nil then db.miniY = tonumber(db.miniY) end

    if type(db.buffs) ~= "table" then db.buffs = {} end
    if not db.initialized then
        db.initialized = true
        if #db.buffs == 0 then
            local _, class = UnitClass("player")
            for _, name in ipairs(CLASS_BUFFS[class] or {}) do
                table.insert(db.buffs, name)
            end
        end
    end
end

local function ParseSpellID(value)
    if type(value) == "number" then return value end
    local text = tostring(value or "")
    local id = tonumber(string.match(text, "spell:(%d+)"))
        or tonumber(string.match(text, "|Hspell:(%d+)"))
        or tonumber(text)
    return id
end

local function ResolveSpell(value)
    local numeric = ParseSpellID(value)
    local info

    if _G.C_Spell and _G.C_Spell.GetSpellInfo then
        local ok, result = pcall(_G.C_Spell.GetSpellInfo, numeric or value)
        if ok and result then info = result end
    end

    if type(info) == "table" then
        local name = info.name
        local spellID = info.spellID or info.originalSpellID or numeric
        local icon = info.iconID or info.originalIconID
        if name and icon then return name, spellID, icon end
        if name and spellID then
            if _G.C_Spell and _G.C_Spell.GetSpellTexture then
                local ok, tex = pcall(_G.C_Spell.GetSpellTexture, spellID)
                if ok and tex then icon = tex end
            end
            return name, spellID, icon
        end
    end

    if _G.GetSpellInfo then
        local name, _, icon, _, _, _, spellID = _G.GetSpellInfo(numeric or value)
        if name then return name, spellID or numeric, icon end
    end

    return nil
end

local function IsSpellKnown(spellID)
    if not spellID then return true end
    local checked = false

    if _G.IsPlayerSpell then
        local ok, known = pcall(_G.IsPlayerSpell, spellID)
        if ok and known ~= nil then
            checked = true
            if known then return true end
        end
    end
    if _G.IsSpellKnown then
        local ok, known = pcall(_G.IsSpellKnown, spellID)
        if ok and known ~= nil then
            checked = true
            if known then return true end
        end
    end

    if checked then return false end
    return true
end

local function SpellIcon(spellID, fallback)
    if spellID then
        if _G.C_Spell and _G.C_Spell.GetSpellTexture then
            local ok, tex = pcall(_G.C_Spell.GetSpellTexture, spellID)
            if ok and tex then return tex end
        end
        if _G.GetSpellTexture then
            local ok, tex = pcall(_G.GetSpellTexture, spellID)
            if ok and tex then return tex end
        end
    end
    return fallback or FALLBACK_ICON
end

local function ReadAuraData(aura)
    if not aura then return nil, nil, nil, false end
    if _G.issecretvalue and (_G.issecretvalue(aura.name)
        or _G.issecretvalue(aura.duration)
        or _G.issecretvalue(aura.expirationTime)) then
        return nil, nil, nil, true
    end
    return aura.name, aura.duration, aura.expirationTime, false
end

local function GetAura(unit, index)
    -- Current clients expose C_UnitAuras; Classic fallbacks expose UnitAura or
    -- UnitBuff.  Try each in turn instead of assuming one API exists.
    if _G.C_UnitAuras and _G.C_UnitAuras.GetAuraDataByIndex then
        local ok, aura = pcall(_G.C_UnitAuras.GetAuraDataByIndex, unit, index, "HELPFUL")
        if ok then
            return ReadAuraData(aura)
        end
    end

    if _G.C_UnitAuras and _G.C_UnitAuras.GetBuffDataByIndex then
        local ok, aura = pcall(_G.C_UnitAuras.GetBuffDataByIndex, unit, index)
        if ok then
            return ReadAuraData(aura)
        end
    end

    if _G.UnitBuff then
        local result = { pcall(_G.UnitBuff, unit, index, "HELPFUL") }
        if result[1] then
            local name = result[2]
            local duration, expirationTime = result[6], result[7]
            if _G.issecretvalue and (_G.issecretvalue(name)
                or _G.issecretvalue(duration)
                or _G.issecretvalue(expirationTime)) then
                return nil, nil, nil, true
            end
            return name, duration, expirationTime, false
        end
    end

    if _G.UnitAura then
        -- Current clients' UnitAura returns the 6-value UnpackAuraData order
        -- (name, icon, applications, dispelName, duration, expirationTime).
        -- Older Classic clients return 7 values and include rank as the
        -- second value.  Detect the two layouts by the number of returns.
        local result = { pcall(_G.UnitAura, unit, index, "HELPFUL") }
        if result[1] then
            local name = result[2]
            local duration, expirationTime
            if #result >= 8 then
                duration, expirationTime = result[7], result[8]
            else
                duration, expirationTime = result[6], result[7]
            end
            if _G.issecretvalue and (_G.issecretvalue(name)
                or _G.issecretvalue(duration)
                or _G.issecretvalue(expirationTime)) then
                return nil, nil, nil, true
            end
            return name, duration, expirationTime, false
        end
    end

    return nil, nil, nil, true
end

-- True when the buff is present and still above 75% of its full duration.
local function HasStrongBuff(unit, buffName)
    for index = 1, 40 do
        local name, duration, expirationTime, unknown = GetAura(unit, index)
        if unknown then return true end
        if not name then return false end
        if name == buffName then
            if _G.issecretvalue and (_G.issecretvalue(duration) or _G.issecretvalue(expirationTime)) then
                return true
            end
            if not duration or duration <= 0 or not expirationTime or expirationTime <= 0 then
                return true
            end
            local remaining = expirationTime - GetTime()
            return remaining >= (duration * BUFF_REFRESH_RATIO)
        end
    end
    return false
end

local function InBuffRange(unit, buffName, spellID)
    if UnitIsUnit(unit, "player") then return true end

    if (_G.UnitInRange and (unit:match("^party") or unit:match("^raid"))) then
        local ok, inRange = pcall(_G.UnitInRange, unit)
        if ok and not (_G.issecretvalue and _G.issecretvalue(inRange)) and inRange == false then
            return false
        end
    end

    if _G.IsSpellInRange then
        local ok, inRange = pcall(_G.IsSpellInRange, buffName, unit)
        if not ok and spellID then
            ok, inRange = pcall(_G.IsSpellInRange, spellID, unit)
        end
        if ok and not (_G.issecretvalue and _G.issecretvalue(inRange)) and inRange == 0 then
            return false
        end
    end

    return true
end

local function IsEligible(unit, buffName, spellID)
    if not UnitExists(unit) then return false end
    local isSelf = UnitIsUnit(unit, "player")
    if not UnitIsPlayer(unit) then return false end
    -- UnitIsFriend("player", "player") is not guaranteed on every client.
    -- Never let that check reject the player himself.
    if not isSelf and not UnitIsFriend("player", unit) then return false end
    if UnitIsDeadOrGhost and UnitIsDeadOrGhost(unit) then return false end
    if UnitIsConnected and not UnitIsConnected(unit) then return false end
    if SELF_ONLY_BUFFS[buffName] and not isSelf then return false end

    if not isSelf then
        if UnitCanAssist and not UnitCanAssist("player", unit) then return false end
        if not InBuffRange(unit, buffName, spellID) then return false end
    end

    if HasStrongBuff(unit, buffName) then return false end
    return true
end

local function AddCandidate(list, seen, unit)
    if not unit or not UnitExists(unit) then return end
    local guid = UnitGUID and UnitGUID(unit) or unit
    if _G.issecretvalue and _G.issecretvalue(guid) then guid = unit end
    if not guid or seen[guid] then return end
    seen[guid] = true
    list[#list + 1] = unit
end

local function BuildCandidates()
    local list, seen = {}, {}

    AddCandidate(list, seen, "player")

    if _G.IsInRaid and _G.IsInRaid() then
        local count = _G.GetNumGroupMembers and _G.GetNumGroupMembers() or 0
        for index = 1, count do
            AddCandidate(list, seen, "raid" .. index)
        end
    elseif (_G.IsInGroup and _G.IsInGroup())
        or (_G.GetNumSubgroupMembers and _G.GetNumSubgroupMembers() > 0) then
        local count = _G.GetNumSubgroupMembers and _G.GetNumSubgroupMembers() or 0
        for index = 1, count do
            AddCandidate(list, seen, "party" .. index)
        end
    end

    -- A friendly target is useful for a player standing just outside the
    -- party (or a random friendly player you deliberately selected).
    AddCandidate(list, seen, "target")

    -- Nearby friendly players.  Nameplates are the only general way an addon
    -- can enumerate nearby players; hidden friendly nameplates are not visible.
    if _G.C_NamePlate and _G.C_NamePlate.GetNamePlates then
        local ok, plates = pcall(_G.C_NamePlate.GetNamePlates)
        if ok and plates then
            for _, plate in ipairs(plates) do
                AddCandidate(list, seen, plate.namePlateUnitToken)
            end
        end
    else
        for index = 1, 40 do
            AddCandidate(list, seen, "nameplate" .. index)
        end
    end

    return list
end

local function FindNextTarget(buffName, spellID, candidates)
    for _, unit in ipairs(candidates) do
        if IsEligible(unit, buffName, spellID) then
            return unit
        end
    end
end

local function MakeBorder(parent)
    local border = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    border:SetPoint("TOPLEFT", parent, "TOPLEFT", -1, 1)
    border:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 1, -1)
    border:SetBackdrop({
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    border:SetBackdropBorderColor(0.22, 0.48, 0.68, 1)
    border:EnableMouse(false)
    return border
end

local function SetBorderColor(border, r, g, b, a)
    if border and border.SetBackdropBorderColor then
        border:SetBackdropBorderColor(r, g, b, a or 1)
    end
end

local function UpdateButtonTooltip(button)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText(button.buffName or "Buff", 1, 1, 1)

    if button.nextUnit then
        local targetName = UnitName(button.nextUnit)
        if not targetName or (_G.issecretvalue and _G.issecretvalue(targetName)) then
            targetName = button.nextUnit
        end
        GameTooltip:AddLine("Next: " .. tostring(targetName), 0.3, 0.9, 1)
        if IsCombat() then
            GameTooltip:AddLine("Target updates resume after combat.", 0.8, 0.8, 0.5)
        end
    else
        GameTooltip:AddLine("No eligible target in range.", 0.8, 0.8, 0.8)
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Left-click: cast on the next target.", 0.7, 0.75, 0.8)
    GameTooltip:AddLine("Refresh when below 75% duration.", 0.55, 0.62, 0.7)
    GameTooltip:Show()
end

local function CreateBuffButton(name, spellID, icon)
    local button = CreateFrame("Button", nil, ui.frame, "SecureActionButtonTemplate")
    button:SetSize(BUTTON_SIZE, BUTTON_SIZE)
    button:SetFrameLevel(100)
    button:EnableMouse(true)
    if button.SetMouseClickEnabled then button:SetMouseClickEnabled(true) end
    -- Register both phases: the secure-action handler casts on mouse-down or
    -- mouse-up depending on the ActionButtonUseKeyDown CVar.
    button:RegisterForClicks("LeftButtonDown", "LeftButtonUp")
    button:SetAttribute("type", "spell")
    button:SetAttribute("spell", name)
    button:SetAttribute("unit", "player")

    button.buffName = name
    button.spellID = spellID
    button.nextUnit = nil

    button.bg = button:CreateTexture(nil, "BACKGROUND")
    button.bg:SetAllPoints(button)
    button.bg:SetColorTexture(0.015, 0.02, 0.03, 0.98)

    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("TOPLEFT", 2, -2)
    button.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    button.icon:SetTexture(SpellIcon(spellID, icon))

    button.border = MakeBorder(button)

    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    button:GetHighlightTexture():SetAlpha(0.28)

    button:SetScript("OnEnter", function(self)
        UpdateButtonTooltip(self)
    end)
    button:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    return button
end

local function UpdateMiniIcon(button)
    if not ui.mini or not ui.mini.icon then return end
    local texture
    if button and button.icon and button.icon.GetTexture then
        texture = button.icon:GetTexture()
    end
    ui.mini.icon:SetTexture(texture or FALLBACK_ICON)
end

local function UpdateLayout()
    if not ui.frame or IsCombat() then return end

    local visible = {}
    for _, name in ipairs(db.buffs) do
        local button = ui.buttons[name]
        if button then
            if IsSpellKnown(button.spellID) then
                button:Show()
                visible[#visible + 1] = button
            else
                button:Hide()
            end
        end
    end

    if #visible == 0 then
        ui.empty:Show()
        UpdateMiniIcon(nil)
        ui.frame:SetWidth(190)
        ui.frame:SetHeight(FRAME_HEIGHT)
        return
    end

    ui.empty:Hide()
    UpdateMiniIcon(visible[1])
    local x = 8
    for _, button in ipairs(visible) do
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", x, -24)
        x = x + BUTTON_SIZE + BUTTON_GAP
    end

    ui.frame:SetWidth(math.max(150, x + 2))
    ui.frame:SetHeight(FRAME_HEIGHT)
end

local function Refresh()
    if not ui.frame then return end

    local candidates = BuildCandidates()
    for _, button in pairs(ui.buttons) do
        if button:IsShown() then
            local nextUnit = FindNextTarget(button.buffName, button.spellID, candidates)
            button.nextUnit = nextUnit
            button:SetAlpha(nextUnit and 1 or 0.45)

            if not IsCombat() then
                if nextUnit then
                    button:SetAttribute("type", "spell")
                    button:SetAttribute("spell", button.buffName)
                    button:SetAttribute("unit", nextUnit)
                else
                    button:SetAttribute("type", nil)
                    button:SetAttribute("unit", "none")
                end
            end
        end
    end
end

local function QueueRefresh(delay)
    if not _G.C_Timer or not _G.C_Timer.After then
        Refresh()
        return
    end
    local token = {}
    refreshToken = token
    _G.C_Timer.After(delay or REFRESH_DELAY, function()
        if refreshToken ~= token then return end
        refreshToken = nil
        Refresh()
    end)
end

local function Rebuild()
    if not ui.frame then return end
    if IsCombat() then
        pendingRebuild = true
        return
    end
    pendingRebuild = false

    local valid = {}
    for _, name in ipairs(db.buffs) do
        local resolvedName, spellID, icon = ResolveSpell(name)
        if resolvedName then
            local button = ui.buttons[name]
            if not button then
                button = CreateBuffButton(resolvedName, spellID, icon)
                ui.buttons[name] = button
            end
            button.buffName = resolvedName
            button.spellID = spellID
            button.icon:SetTexture(SpellIcon(spellID, icon))
            valid[name] = true
        end
    end

    for name, button in pairs(ui.buttons) do
        if not valid[name] then
            button:Hide()
        end
    end

    UpdateLayout()
    QueueRefresh(0.05)
end

local function QueueRebuild(delay)
    if not _G.C_Timer or not _G.C_Timer.After then
        Rebuild()
        return
    end
    local token = {}
    rebuildToken = token
    _G.C_Timer.After(delay or 0.05, function()
        if rebuildToken ~= token then return end
        rebuildToken = nil
        Rebuild()
    end)
end

local function SavePosition()
    if not ui.frame then return end
    local point, _, relPoint, x, y = ui.frame:GetPoint(1)
    if point then
        db.point, db.relPoint, db.x, db.y = point, relPoint, x, y
    end
end

local function RestorePosition()
    if not ui.frame then return end
    ui.frame:ClearAllPoints()
    local ok = pcall(ui.frame.SetPoint, ui.frame, db.point or "CENTER", UIParent,
        db.relPoint or "CENTER", db.x or 0, db.y or 180)
    if not ok then
        ui.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 180)
    end
end

local function SaveMiniPosition()
    if not ui.mini then return end
    local point, _, relPoint, x, y = ui.mini:GetPoint(1)
    if point then
        db.miniPoint, db.miniRelPoint, db.miniX, db.miniY = point, relPoint, x, y
    end
end

local function RestoreMiniPosition()
    local mini = ui.mini
    if not mini then return end
    mini:ClearAllPoints()

    if db.miniPoint then
        local ok = pcall(mini.SetPoint, mini, db.miniPoint, UIParent,
            db.miniRelPoint or db.miniPoint, db.miniX or 0, db.miniY or 0)
        if ok then return end
    end

    local x, y
    if ui.frame then x, y = ui.frame:GetCenter() end
    if x and y then
        mini:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
    else
        mini:SetPoint("CENTER", UIParent, "CENTER", 0, 180)
    end
end

function UpdateVisibility()
    if not ui.frame or not ui.mini then return end
    if IsCombat() then return end

    if not db.shown then
        ui.frame:Hide()
        ui.mini:Hide()
        return
    end

    if db.minimized then
        ui.frame:Hide()
        ui.mini:Show()
    else
        ui.mini:Hide()
        ui.frame:Show()
    end
end

function MinimizeBar()
    if IsCombat() then
        Print("Cannot minimize secure buttons in combat.")
        return
    end
    db.shown = true
    db.minimized = true

    -- First minimization appears where the bar was.  Once the tiny button
    -- has been dragged, its own saved position is kept.
    if not db.miniPoint then
        local x, y = ui.frame:GetCenter()
        if x and y then
            ui.mini:ClearAllPoints()
            ui.mini:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
        end
    end
    UpdateVisibility()
end

function RestoreBar()
    if IsCombat() then
        Print("Cannot open secure buttons in combat.")
        return
    end
    db.shown = true
    db.minimized = false
    UpdateVisibility()
end

local function CreateMiniButton()
    local button = CreateFrame("Button", "BuffHelperMiniButton", UIParent)
    button:SetSize(22, 22)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(60)
    button:SetClampedToScreen(true)
    button:SetMovable(true)
    button:EnableMouse(true)
    button:RegisterForDrag("LeftButton")
    -- A normal button should only open on release; registering down would
    -- trigger OnClick before a drag can start.
    button:RegisterForClicks("LeftButtonUp")
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    button:GetHighlightTexture():SetAlpha(0.35)

    button.bg = button:CreateTexture(nil, "BACKGROUND")
    button.bg:SetAllPoints(button)
    button.bg:SetColorTexture(0.012, 0.018, 0.028, 0.96)

    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("TOPLEFT", 3, -3)
    button.icon:SetPoint("BOTTOMRIGHT", -3, 3)
    button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    button.icon:SetTexture(FALLBACK_ICON)

    button.border = MakeBorder(button)
    SetBorderColor(button.border, 0.3, 0.55, 0.75, 1)

    button.suppressClick = false
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("BuffHelper", 0.65, 0.82, 0.95)
        GameTooltip:AddLine("Click to open the buff bar.", 0.8, 0.85, 0.9)
        GameTooltip:AddLine("Drag to move this tiny button.", 0.55, 0.62, 0.7)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    button:SetScript("OnDragStart", function(self)
        self.suppressClick = true
        self:StartMoving()
    end)
    button:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveMiniPosition()
        C_Timer.After(0.18, function()
            self.suppressClick = false
        end)
    end)
    button:SetScript("OnClick", function(self)
        if self.suppressClick then return end
        if IsCombat() then
            Print("Cannot open secure buttons in combat.")
            return
        end
        RestoreBar()
    end)

    return button
end

local function CreateUI()
    if ui.frame then return end

    local frame = CreateFrame("Frame", "BuffHelperFrame", UIParent, "BackdropTemplate")
    frame:SetSize(150, FRAME_HEIGHT)
    frame:SetFrameStrata("MEDIUM")
    frame:SetFrameLevel(50)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(false)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    frame:SetBackdropColor(0.015, 0.02, 0.03, 0.95)
    frame:SetBackdropBorderColor(0.18, 0.38, 0.55, 1)

    frame.header = CreateFrame("Frame", nil, frame)
    frame.header:SetPoint("TOPLEFT", 6, -4)
    frame.header:SetPoint("TOPRIGHT", -34, -4)
    frame.header:SetHeight(14)
    frame.header:EnableMouse(true)
    frame.header:RegisterForDrag("LeftButton")
    frame.header:SetScript("OnDragStart", function()
        if db.locked or IsCombat() then return end
        frame:StartMoving()
    end)
    frame.header:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    frame.title = frame.header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    frame.title:SetPoint("LEFT", 0, 0)
    frame.title:SetText("BUFF HELPER")
    frame.title:SetTextColor(0.65, 0.82, 0.95)

    frame.close = CreateFrame("Button", nil, frame)
    frame.close:SetSize(12, 12)
    frame.close:SetPoint("TOPRIGHT", -5, -4)
    frame.close.text = frame.close:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    frame.close.text:SetPoint("CENTER")
    frame.close.text:SetText("x")
    frame.close.text:SetTextColor(0.5, 0.56, 0.62)
    frame.close:SetScript("OnEnter", function(self)
        self.text:SetTextColor(1, 0.4, 0.35)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Hide BuffHelper", 1, 1, 1)
        GameTooltip:Show()
    end)
    frame.close:SetScript("OnLeave", function(self)
        self.text:SetTextColor(0.5, 0.56, 0.62)
        GameTooltip:Hide()
    end)
    frame.close:SetScript("OnClick", function()
        if IsCombat() then
            Print("Cannot hide secure buttons in combat.")
            return
        end
        db.shown = false
        UpdateVisibility()
    end)

    frame.min = CreateFrame("Button", nil, frame)
    frame.min:SetSize(12, 12)
    frame.min:SetPoint("TOPRIGHT", -18, -4)
    frame.min.text = frame.min:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    frame.min.text:SetPoint("CENTER", 0, 1)
    frame.min.text:SetText("-")
    frame.min.text:SetTextColor(0.5, 0.56, 0.62)
    frame.min:SetScript("OnEnter", function(self)
        self.text:SetTextColor(0.3, 0.8, 1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Minimize BuffHelper", 1, 1, 1)
        GameTooltip:AddLine("Turns the bar into a tiny draggable button.", 0.75, 0.8, 0.85, true)
        GameTooltip:Show()
    end)
    frame.min:SetScript("OnLeave", function(self)
        self.text:SetTextColor(0.5, 0.56, 0.62)
        GameTooltip:Hide()
    end)
    frame.min:SetScript("OnClick", function()
        MinimizeBar()
    end)

    frame.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.empty:SetWidth(170)
    frame.empty:SetPoint("CENTER", frame, "CENTER", 0, -8)
    frame.empty:SetText("No known buffs.\nUse /bh add <spell>.")
    frame.empty:SetJustifyH("CENTER")
    frame.empty:Hide()

    ui.frame = frame
    ui.empty = frame.empty
    ui.mini = CreateMiniButton()

    frame:SetScript("OnShow", function()
        if db then QueueRefresh(0.05) end
    end)

    frame:SetScale(db.scale or 1)
    RestorePosition()
    RestoreMiniPosition()
    UpdateVisibility()
end

local function AddBuff(value, silent)
    local name = ResolveSpell(value)
    if not name then
        if not silent then Print("Unknown spell: " .. tostring(value)) end
        return false
    end
    for _, existing in ipairs(db.buffs) do
        if existing == name then
            if not silent then Print(name .. " is already configured.") end
            return false
        end
    end
    if #db.buffs >= MAX_BUFFS then
        if not silent then Print("Maximum of " .. MAX_BUFFS .. " buffs.") end
        return false
    end
    table.insert(db.buffs, name)
    if not silent then Print("Added " .. name .. ".") end
    QueueRebuild()
    return true
end

local function RemoveBuff(value)
    local target = tostring(value or ""):lower()
    for index, existing in ipairs(db.buffs) do
        if existing:lower() == target then
            table.remove(db.buffs, index)
            Print("Removed " .. existing .. ".")
            if not IsCombat() and ui.buttons[existing] then
                ui.buttons[existing]:Hide()
            end
            QueueRebuild()
            return true
        end
    end
    Print("Not configured: " .. tostring(value))
    return false
end

local function ResetBuffs()
    db.buffs = {}
    local _, class = UnitClass("player")
    for _, name in ipairs(CLASS_BUFFS[class] or {}) do
        table.insert(db.buffs, name)
    end
    Print("Buffs reset for " .. tostring(class) .. ".")
    QueueRebuild()
end

local function ResetPosition()
    db.point, db.relPoint, db.x, db.y = "CENTER", "CENTER", 0, 180
    db.scale = 1
    db.miniPoint, db.miniRelPoint, db.miniX, db.miniY = nil, nil, nil, nil
    if ui.frame then
        ui.frame:SetScale(1)
        RestorePosition()
    end
    if ui.mini then
        RestoreMiniPosition()
    end
end

local function PrintList()
    Print("Configured buffs:")
    for _, name in ipairs(db.buffs) do
        local resolved, spellID = ResolveSpell(name)
        local known = resolved and IsSpellKnown(spellID)
        Print("  " .. tostring(name) .. (known and " [known]" or " [not known]"))
    end
end

local function DebugCandidates()
    local candidates = BuildCandidates()
    Print("Candidates: " .. table.concat(candidates, ", "))
    for _, name in ipairs(db.buffs) do
        local resolved, spellID = ResolveSpell(name)
        if resolved then
            local nextUnit = FindNextTarget(resolved, spellID, candidates)
            Print("  " .. resolved .. " -> " .. tostring(nextUnit or "none"))
        end
    end
    Print("  player checks: isPlayer=" .. tostring(UnitIsPlayer("player"))
        .. " friendSelf=" .. tostring(UnitIsFriend("player", "player"))
        .. " dead=" .. tostring(UnitIsDeadOrGhost and UnitIsDeadOrGhost("player"))
        .. " connected=" .. tostring(UnitIsConnected and UnitIsConnected("player")))
    for _, name in ipairs(db.buffs) do
        local resolved = ResolveSpell(name)
        if resolved then
            Print("  " .. tostring(resolved)
                .. " selfStrong=" .. tostring(HasStrongBuff("player", resolved))
                .. " eligible=" .. tostring(IsEligible("player", resolved)))
        end
    end
    for name, button in pairs(ui.buttons) do
        local mouse = button.IsMouseEnabled and button:IsMouseEnabled()
        local click = button.IsMouseClickEnabled and button:IsMouseClickEnabled()
        local forbidden = button.IsForbidden and button:IsForbidden()
        local level = button.GetFrameLevel and button:GetFrameLevel()
        Print("  button " .. tostring(name)
            .. " shown=" .. tostring(button:IsShown())
            .. " type=" .. tostring(button:GetAttribute("type"))
            .. " spell=" .. tostring(button:GetAttribute("spell"))
            .. " unit=" .. tostring(button:GetAttribute("unit"))
            .. " mouse=" .. tostring(mouse)
            .. " click=" .. tostring(click)
            .. " forbidden=" .. tostring(forbidden)
            .. " level=" .. tostring(level)
            .. " onClick=" .. tostring(button:GetScript("OnClick") ~= nil))
    end
end

local function HandleSlash(msg)
    if not db then return end
    msg = (msg or ""):match("^%s*(.-)%s*$")
    local cmd, rest = msg:match("^(%S*)%s*(.*)$")
    cmd = cmd:lower()
    rest = (rest or ""):match("^%s*(.-)%s*$")

    if cmd == "" then
        if IsCombat() then
            Print("Cannot toggle secure buttons in combat.")
            return
        end
        db.shown = not db.shown
        UpdateVisibility()
    elseif cmd == "show" or cmd == "expand" or cmd == "restore" then
        RestoreBar()
    elseif cmd == "hide" then
        if IsCombat() then return end
        db.shown = false
        UpdateVisibility()
    elseif cmd == "minimize" or cmd == "mini" then
        MinimizeBar()
    elseif cmd == "lock" then
        db.locked = true
        Print("Locked.")
    elseif cmd == "unlock" then
        db.locked = false
        Print("Unlocked. Drag the title bar.")
    elseif cmd == "add" then
        AddBuff(rest)
    elseif cmd == "remove" then
        RemoveBuff(rest)
    elseif cmd == "list" then
        PrintList()
    elseif cmd == "reset" then
        if IsCombat() then
            Print("Cannot reset in combat.")
        else
            db.minimized = false
            ResetBuffs()
            ResetPosition()
            UpdateVisibility()
        end
    elseif cmd == "scale" then
        local value = tonumber(rest)
        if not value then
            Print("Usage: /bh scale 0.65-1.60")
        elseif IsCombat() then
            Print("Cannot scale secure buttons in combat.")
        else
            value = math.max(0.65, math.min(1.6, value))
            db.scale = value
            ui.frame:SetScale(value)
            Print(("Scale set to %.2f"):format(value))
        end
    elseif cmd == "debug" then
        db.debug = not db.debug
        Print("Debug " .. (db.debug and "on" or "off"))
        if db.debug then DebugCandidates() end
    elseif cmd == "help" then
        Print("/bh - show or hide")
        Print("/bh show | hide | minimize | expand | lock | unlock")
        Print("/bh add <spell name or shift-click spell>")
        Print("/bh remove <spell name>")
        Print("/bh list")
        Print("/bh reset")
        Print("/bh scale 0.65-1.60")
        Print("/bh debug")
    else
        Print("Unknown command. Use /bh help")
    end
end

SLASH_BUFFHELPER1 = "/buffhelper"
SLASH_BUFFHELPER2 = "/bh"
SlashCmdList["BUFFHELPER"] = HandleSlash

local function RegisterEvents()
    if not eventFrame then return end
    local events = {
        "PLAYER_ENTERING_WORLD",
        "GROUP_ROSTER_UPDATE",
        "PLAYER_REGEN_ENABLED",
        "UNIT_AURA",
        "UNIT_CONNECTION",
        "UNIT_FLAGS",
        "PLAYER_TARGET_CHANGED",
        "NAME_PLATE_UNIT_ADDED",
        "NAME_PLATE_UNIT_REMOVED",
        "SPELLS_CHANGED",
        "PLAYER_LEVEL_UP",
        "PLAYER_TALENT_UPDATE",
        "CHARACTER_POINTS_CHANGED",
        "UNIT_SPELLCAST_SUCCEEDED",
        "UNIT_SPELLCAST_FAILED",
    }
    for _, event in ipairs(events) do
        pcall(eventFrame.RegisterEvent, eventFrame, event)
    end
end

local function OnEvent(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        BuffHelperDB = BuffHelperDB or {}
        db = BuffHelperDB
        CopyDefaults()
        CreateUI()
        RegisterEvents()
        Rebuild()
        eventFrame:UnregisterEvent("ADDON_LOADED")
        return
    end

    if not db or not ui.frame then return end

    if event == "PLAYER_REGEN_ENABLED" then
        if pendingRebuild then
            Rebuild()
        end
        Refresh()
    elseif event == "GROUP_ROSTER_UPDATE"
        or event == "PLAYER_ENTERING_WORLD"
        or event == "PLAYER_TARGET_CHANGED"
        or event == "NAME_PLATE_UNIT_ADDED"
        or event == "NAME_PLATE_UNIT_REMOVED"
        or event == "UNIT_CONNECTION"
        or event == "UNIT_FLAGS" then
        QueueRefresh(0.15)
    elseif event == "UNIT_AURA" then
        QueueRefresh(0.15)
    elseif event == "SPELLS_CHANGED"
        or event == "PLAYER_LEVEL_UP"
        or event == "PLAYER_TALENT_UPDATE"
        or event == "CHARACTER_POINTS_CHANGED" then
        QueueRebuild(0.1)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        QueueRefresh(0.35)
    elseif event == "UNIT_SPELLCAST_FAILED" then
        QueueRefresh(0.8)
    end
end

eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:SetScript("OnEvent", OnEvent)
