-- FishingBar
-- A compact, movable fishing toolbar for WoW Forever (Interface 16001).
--
-- Every gear change, lure application, cast and retrieval is one click on a
-- secure action button.  Nothing is performed automatically.

local ADDON_NAME, ns = ...
ns = ns or {}
_G.FishingBar = ns

local L = {
    TITLE          = "FISHING",
    READY          = "Ready to fish",
    CASTING        = "Casting...",
    WAITING        = "Waiting for a bite",
    HOOKED         = "HOOKED - REEL IN!",
    CAUGHT         = "Nice catch!",
    NO_POLE        = "No pole",
    NO_LURE        = "No lure",
    EQUIP          = "EQUIP",
    CAST           = "CAST",
    REEL           = "REEL!",
    BEST           = "BEST",
    EQUIPPED       = "EQUIPPED",
    ACTIVE         = "ACTIVE",
    OTHER_POLES    = "Other fishing poles",
    OTHER_LURES    = "Other fishing lures",
    POLES          = "FISHING POLES",
    LURES          = "FISHING LURES",
    NONE_POLES     = "No fishing poles in your bags.",
    NONE_LURES     = "No fishing lures in your bags.",
    CLICK_EQUIP    = "Click to equip",
    CLICK_LURE     = "Click to apply to your fishing pole",
    ALREADY_EQUIPPED = "Already equipped",
    DRAG           = "Drag to move",
}

local DEFAULTS = {
    point       = "CENTER",
    relPoint    = "CENTER",
    x           = 0,
    y           = -170,
    scale       = 1,
    locked      = false,
    shown       = true,
    minimized   = false,
    miniPoint   = nil,
    miniRelPoint = nil,
    miniX       = nil,
    miniY       = nil,
    selectedPole = nil,
    poleManual  = false,
    selectedLure = nil,
    lureManual  = false,
    debug       = false,
}

local INVSLOT_MAINHAND = _G.INVSLOT_MAINHAND or 16
local INVSLOT_OFFHAND  = _G.INVSLOT_OFFHAND or 17
local NUM_BAG_SLOTS     = _G.NUM_BAG_SLOTS or 4

local FALLBACK_POLE_ICON = "Interface\\Icons\\INV_Fishingpole_02"
local FALLBACK_LURE_ICON = "Interface\\Icons\\INV_Misc_Fish_02"
local FALLBACK_CAST_ICON = "Interface\\Icons\\Trade_Fishing"

local QUALITY_COLORS = {
    [0] = { 0.62, 0.62, 0.62 },
    [1] = { 1.00, 1.00, 1.00 },
    [2] = { 0.12, 1.00, 0.12 },
    [3] = { 0.00, 0.44, 0.87 },
    [4] = { 0.64, 0.21, 0.93 },
    [5] = { 1.00, 0.50, 0.00 },
    [6] = { 0.90, 0.80, 0.50 },
    [7] = { 0.00, 0.80, 1.00 },
}

if _G.ITEM_QUALITY_COLORS then
    for i = 0, 7 do
        local c = _G.ITEM_QUALITY_COLORS[i]
        if c then QUALITY_COLORS[i] = { c.r, c.g, c.b } end
    end
end

local KNOWN_LURES = {
    [6529]  = 25,
    [6530]  = 50,
    [6532]  = 75,
    [6533]  = 100,
    [6811]  = 50,
    [7307]  = 75,
    [62673] = 100,
    [34861] = 100,
    [46006] = 100,
    [68049] = 150,
    [118391] = 200,
    [124674] = 200,
}

local KNOWN_POLES = {
    [6256]  = 0,
    [6365]  = 5,
    [6366]  = 8,
    [6367]  = 10,
    [12225] = 5,
    [19022] = 10,
    [19970] = 15,
    [25978] = 10,
}

local db
local ui = {}
local gear = {
    poles = {},
    lures = {},
    selectedPole = nil,
    selectedLure = nil,
    bestPole = nil,
    bestLure = nil,
    equippedPoleID = nil,
    equippedPole = false,
}
local world = {
    mode = "idle",
    castStart = 0,
    hookAt = 0,
    caughtAt = 0,
    lastPoll = 0,
    lastLurePoll = 0,
    lastFishingAt = nil,
    hadActiveLure = false,
    flyoutOpen = nil,
}
local debugOn = false
local pendingSecure = false
local pendingScan = false
local infoCache = {}
local bonusCache = {}
local fishingSpellName = "Fishing"
local fishingSpellID = 7620

local UpdateDisplay
local UpdateSecure
local CloseFlyouts
local ToggleFlyout
local BuildFlyout
local UpdateStatusText
local UpdateAnimations
local UpdateWorldState
local UpdateLureTimerDisplay
local UpdateVisibility
local MinimizeBar
local RestoreBar
local UpdateMiniAnimation
local CreateUI

local Print

local function IsCombatLockdownActive()
    return _G.InCombatLockdown and _G.InCombatLockdown()
end

local function Debug(msg)
    if debugOn then
        print("|cff66ccffFishingBar:|r " .. tostring(msg))
    end
end

local function CopyDefaults()
    for k, v in pairs(DEFAULTS) do
        if db[k] == nil then db[k] = v end
    end
    db.scale = math.max(0.65, math.min(1.6, tonumber(db.scale) or 1))
    db.x = tonumber(db.x) or 0
    db.y = tonumber(db.y) or -170
    db.minimized = db.minimized and true or false
    if db.miniX ~= nil then db.miniX = tonumber(db.miniX) end
    if db.miniY ~= nil then db.miniY = tonumber(db.miniY) end
end

local function GetQualityColor(quality)
    return QUALITY_COLORS[tonumber(quality) or 1] or QUALITY_COLORS[1]
end

local function FormatClock(seconds)
    seconds = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
    local m = math.floor(seconds / 60)
    local s = seconds % 60
    return string.format("%d:%02d", m, s)
end

local function GetItemIDFromLink(link)
    if type(link) == "number" then return link end
    if type(link) ~= "string" then return nil end
    local id = link:match("|Hitem:(%d+)")
    if not id then id = link:match("item:(%d+)") end
    if not id then id = link:match("^(%d+)$") end
    return tonumber(id)
end

local function GetItemInfoSafe(link)
    if not link then return nil end
    local info
    if _G.C_Item and _G.C_Item.GetItemInfo then
        info = { _G.C_Item.GetItemInfo(link) }
    elseif _G.GetItemInfo then
        info = { _G.GetItemInfo(link) }
    else
        return nil
    end
    if not info or not info[1] then return nil end

    local first = info[1]
    if type(first) == "table" then
        return first.name, first.link, first.quality, first.itemLevel,
               first.requiredLevel, first.itemType, first.itemSubType,
               first.maxStack, first.equipLoc or first.itemEquipLoc,
               first.icon or first.iconFileID, first.sellPrice
    end
    return info[1], info[2], info[3], info[4], info[5], info[6],
           info[7], info[8], info[9], info[10], info[11]
end

local function GetItemInfoInstantSafe(link)
    if not link then return nil end
    local info
    if _G.C_Item and _G.C_Item.GetItemInfoInstant then
        info = { _G.C_Item.GetItemInfoInstant(link) }
    elseif _G.GetItemInfoInstant then
        info = { _G.GetItemInfoInstant(link) }
    else
        return nil
    end
    if not info or not info[1] then return nil end

    local first = info[1]
    if type(first) == "table" then
        return first.itemID, first.itemType, first.itemSubType,
               first.itemEquipLoc or first.equipLoc, first.icon, first.classID, first.subclassID
    end
    return info[1], info[2], info[3], info[4], info[5], info[6], info[7]
end

local function GetItemCountSafe(itemID)
    if not itemID then return 0 end
    if _G.C_Item and _G.C_Item.GetItemCount then
        local ok, count = pcall(_G.C_Item.GetItemCount, itemID, false, false, false)
        if ok and count then return count end
    end
    if _G.GetItemCount then
        local ok, count = pcall(_G.GetItemCount, itemID)
        if ok and count then return count end
    end
    return 0
end

local function GetContainerItemLinkSafe(bag, slot)
    if _G.C_Container and _G.C_Container.GetContainerItemLink then
        return _G.C_Container.GetContainerItemLink(bag, slot)
    end
    if _G.GetContainerItemLink then
        return _G.GetContainerItemLink(bag, slot)
    end
end

local function GetContainerItemInfoSafe(bag, slot)
    if _G.C_Container and _G.C_Container.GetContainerItemInfo then
        local ok, info = pcall(_G.C_Container.GetContainerItemInfo, bag, slot)
        if ok then return info end
    end
end

local function GetContainerNumSlots(bag)
    if _G.C_Container and _G.C_Container.GetContainerNumSlots then
        local ok, count = pcall(_G.C_Container.GetContainerNumSlots, bag)
        if ok then return count or 0 end
    end
    if _G.GetContainerNumSlots then
        return _G.GetContainerNumSlots(bag) or 0
    end
    return 0
end

local function RequestItem(itemID)
    if not itemID then return end
    if _G.C_Item and _G.C_Item.RequestLoadItemDataByID then
        pcall(_G.C_Item.RequestLoadItemDataByID, itemID)
    end
end

local scanTooltip
local function GetScanTooltip()
    if scanTooltip then return scanTooltip end
    scanTooltip = CreateFrame("GameTooltip", "FishingBarScanTooltip", UIParent, "GameTooltipTemplate")
    scanTooltip:SetOwner(UIParent, "ANCHOR_NONE")
    scanTooltip:SetFrameStrata("TOOLTIP")
    return scanTooltip
end

local function GetTooltipLines(link)
    local tooltip = GetScanTooltip()
    tooltip:ClearLines()
    local ok = pcall(tooltip.SetHyperlink, tooltip, link)
    if not ok then return {} end

    local lines = {}
    local count = 0
    if tooltip.NumLines then
        local okNum, num = pcall(tooltip.NumLines, tooltip)
        if okNum then count = tonumber(num) or 0 end
    end
    if count <= 0 then count = 30 end

    for i = 1, count do
        local fs = _G["FishingBarScanTooltipTextLeft" .. i]
        if fs then
            local text = fs:GetText()
            if text and text ~= "" then
                lines[#lines + 1] = text
            end
        end
    end
    return lines
end

local function GetFishingBonus(link, fallback)
    local id = GetItemIDFromLink(link)
    if id and bonusCache[id] ~= nil then
        return bonusCache[id]
    end

    local best = 0
    local lines = GetTooltipLines(link)
    local loweredName = string.lower(fishingSpellName or "Fishing")
    for _, text in ipairs(lines) do
        local lower = string.lower(text)
        local isFishingLine = string.find(lower, loweredName, 1, true)
            or string.find(lower, "fishing", 1, true)
            or string.find(lower, "angeln", 1, true)
            or string.find(lower, "peche", 1, true)
            or string.find(lower, "pesca", 1, true)
        if isFishingLine
            and not string.find(lower, "requires", 1, true)
            and not string.find(lower, "required", 1, true)
            and not string.find(lower, "level", 1, true) then
            for number in text:gmatch("%d+") do
                local n = tonumber(number)
                if n and n > best and n <= 500 then
                    best = n
                end
            end
        end
    end

    if best == 0 and _G.GetItemStats then
        local ok, stats = pcall(_G.GetItemStats, link)
        if ok and type(stats) == "table" then
            for stat, value in pairs(stats) do
                if type(stat) == "string"
                    and string.find(string.upper(stat), "FISH", 1, true)
                    and type(value) == "number"
                    and value > best
                    and value <= 500 then
                    best = value
                end
            end
        end
    end

    if fallback and fallback > best then best = fallback end
    if id and best > 0 then bonusCache[id] = best end
    return best
end

local function GetItemRecord(itemID, link)
    if not itemID then return nil end
    if infoCache[itemID] then return infoCache[itemID] end

    link = link or ("item:" .. tostring(itemID))
    local name, itemLink, quality, itemLevel, requiredLevel,
          itemType, itemSubType, maxStack, equipLoc, icon =
          GetItemInfoSafe(link)

    if not name and _G.C_Item and _G.C_Item.GetItemNameByID then
        name = _G.C_Item.GetItemNameByID(itemID)
    end
    if not icon and _G.C_Item and _G.C_Item.GetItemIconByID then
        icon = _G.C_Item.GetItemIconByID(itemID)
    end
    if not quality and _G.C_Item and _G.C_Item.GetItemQualityByID then
        quality = _G.C_Item.GetItemQualityByID(itemID)
    end

    if not equipLoc or not itemSubType then
        local instantID, instantType, instantSubType, instantEquip, instantIcon =
            GetItemInfoInstantSafe(link)
        itemID = itemID or instantID
        itemType = itemType or instantType
        itemSubType = itemSubType or instantSubType
        equipLoc = equipLoc or instantEquip
        icon = icon or instantIcon
    end

    local generatedName = false
    if not name then
        RequestItem(itemID)
        if not icon then return nil end
        name = "Item " .. tostring(itemID)
        generatedName = true
    end

    local record = {
        id = itemID,
        link = itemLink or link,
        name = name,
        quality = tonumber(quality) or 1,
        itemLevel = tonumber(itemLevel) or 0,
        itemType = itemType,
        subType = itemSubType,
        equipLoc = equipLoc,
        icon = icon,
    }
    if not generatedName then infoCache[itemID] = record end
    return record
end

local function IsFishingPoleRecord(record)
    if not record then return false end
    local equip = record.equipLoc
    local lowerName = string.lower(record.name or "")
    local lowerSub = string.lower(record.subType or "")
    local lowerIcon = string.lower(tostring(record.icon or ""))

    if equip == "INVTYPE_FISHINGPOLE" or equip == "INVTYPE_FISHINGTOOL" then return true end
    if lowerSub == "fishing pole" or string.find(lowerSub, "fishing", 1, true) then return true end
    if string.find(lowerName, "fishing pole", 1, true)
        or string.find(lowerName, "fishing rod", 1, true) then
        return true
    end
    if string.find(lowerIcon, "fishingpole", 1, true) then return true end
    if KNOWN_POLES[record.id] ~= nil then return true end
    if equip == "INVTYPE_2HWEAPON" and string.find(lowerName, "fishing", 1, true) then
        return true
    end
    return false
end

local function IsLureRecord(record, bonus)
    if not record or IsFishingPoleRecord(record) then return false end
    if KNOWN_LURES[record.id] ~= nil then return true end
    if (bonus or 0) <= 0 then return false end

    local lower = string.lower(record.name or "")
    return string.find(lower, "lure", 1, true)
        or string.find(lower, "bauble", 1, true)
        or string.find(lower, "nightcrawler", 1, true)
        or string.find(lower, "attractor", 1, true)
        or string.find(lower, "worm", 1, true)
        or string.find(lower, "bait", 1, true)
        or string.find(lower, "chum", 1, true)
        or string.find(lower, "hook", 1, true)
        or string.find(lower, "lens", 1, true)
end

-- Avoid scanning every tooltip in the bags on each bag update.  Only items
-- whose name/id could plausibly be a lure are tooltip-parsed.
local function CouldBeLure(record)
    if not record or IsFishingPoleRecord(record) then return false end
    if KNOWN_LURES[record.id] ~= nil then return true end
    local lower = string.lower(record.name or "")
    return string.find(lower, "lure", 1, true)
        or string.find(lower, "bauble", 1, true)
        or string.find(lower, "nightcrawler", 1, true)
        or string.find(lower, "attractor", 1, true)
        or string.find(lower, "worm", 1, true)
        or string.find(lower, "bait", 1, true)
        or string.find(lower, "chum", 1, true)
        or string.find(lower, "hook", 1, true)
        or string.find(lower, "lens", 1, true)
end

local function FindInList(list, id)
    if not id then return nil end
    for _, entry in ipairs(list) do
        if entry.id == id then return entry end
    end
    return nil
end

local function SortPoles(a, b)
    if a.bonus ~= b.bonus then return a.bonus > b.bonus end
    if a.quality ~= b.quality then return a.quality > b.quality end
    if a.itemLevel ~= b.itemLevel then return a.itemLevel > b.itemLevel end
    return tostring(a.name) < tostring(b.name)
end

local function SortLures(a, b)
    if a.bonus ~= b.bonus then return a.bonus > b.bonus end
    if (a.count or 0) ~= (b.count or 0) then return (a.count or 0) > (b.count or 0) end
    return tostring(a.name) < tostring(b.name)
end

function ScanGear()
    if not db then return end
    if InCombatLockdown and InCombatLockdown() then
        pendingScan = true
        return
    end

    local poleByID = {}
    local lureByID = {}

    local function AddPole(record, bag, slot, equipped)
        if not record then return end
        local bonus = GetFishingBonus("item:" .. record.id, KNOWN_POLES[record.id] or 0)
        local existing = poleByID[record.id]
        if not existing then
            existing = {
                id = record.id,
                link = record.link,
                name = record.name,
                quality = record.quality,
                itemLevel = record.itemLevel,
                icon = record.icon,
                bonus = bonus,
                count = 1,
                isPole = true,
                bag = bag,
                slot = slot,
                equipped = equipped and true or false,
            }
            poleByID[record.id] = existing
        end
        existing.bonus = math.max(existing.bonus or 0, bonus)
        if equipped then
            existing.equipped = true
            existing.bag = nil
            existing.slot = nil
            existing.count = 1
        elseif not existing.equipped and bag and not existing.bag then
            existing.bag = bag
            existing.slot = slot
            existing.count = 1
        end
    end

    local function AddLure(record, bonus, bag, slot)
        if not record then return end
        local existing = lureByID[record.id]
        if not existing then
            existing = {
                id = record.id,
                link = record.link,
                name = record.name,
                quality = record.quality,
                itemLevel = record.itemLevel,
                icon = record.icon,
                bonus = bonus or 0,
                count = 0,
                isLure = true,
                bag = bag,
                slot = slot,
            }
            lureByID[record.id] = existing
        end
        existing.bonus = math.max(existing.bonus or 0, bonus or 0)
        if bag and not existing.bag then
            existing.bag = bag
            existing.slot = slot
        end
        existing.count = GetItemCountSafe(record.id)
    end

    for _, slot in ipairs({ INVSLOT_MAINHAND, INVSLOT_OFFHAND }) do
        local link = _G.GetInventoryItemLink and _G.GetInventoryItemLink("player", slot)
        local id = GetItemIDFromLink(link)
        if id then
            local record = GetItemRecord(id, link)
            if record and IsFishingPoleRecord(record) then
                AddPole(record, nil, nil, true)
            end
        end
    end

    local maxBag = math.max(NUM_BAG_SLOTS or 4, 5)
    for bag = 0, maxBag do
        local slots = GetContainerNumSlots(bag)
        for slot = 1, slots do
            local info = GetContainerItemInfoSafe(bag, slot)
            local link = info and (info.hyperlink or info.itemLink) or GetContainerItemLinkSafe(bag, slot)
            local id = GetItemIDFromLink(link)
            if id then
                local record = GetItemRecord(id, link)
                if record then
                    if IsFishingPoleRecord(record) then
                        AddPole(record, bag, slot, false)
                    elseif CouldBeLure(record) then
                        local bonus = GetFishingBonus(link, KNOWN_LURES[id] or 0)
                        if IsLureRecord(record, bonus) then
                            AddLure(record, bonus, bag, slot)
                        end
                    end
                end
            end
        end
    end

    local poles = {}
    for _, entry in pairs(poleByID) do poles[#poles + 1] = entry end
    table.sort(poles, SortPoles)

    local lures = {}
    for _, entry in pairs(lureByID) do lures[#lures + 1] = entry end
    table.sort(lures, SortLures)

    gear.poles = poles
    gear.lures = lures
    gear.bestPole = poles[1]
    gear.bestLure = lures[1]

    local mainHandID = _G.GetInventoryItemID and _G.GetInventoryItemID("player", INVSLOT_MAINHAND)
    gear.equippedPoleID = mainHandID
    gear.equippedPole = false
    if mainHandID then
        local rec = GetItemRecord(mainHandID)
        gear.equippedPole = rec and IsFishingPoleRecord(rec) or false
    end
    for _, entry in ipairs(poles) do
        entry.equipped = (mainHandID and entry.id == mainHandID) and true or false
        if entry.equipped then gear.equippedPole = true end
    end
    if not gear.equippedPole and mainHandID and FindInList(poles, mainHandID) then
        gear.equippedPole = true
    end

    if not db.poleManual or not FindInList(poles, db.selectedPole) then
        db.selectedPole = gear.bestPole and gear.bestPole.id or nil
        db.poleManual = false
    end
    if not db.lureManual or not FindInList(lures, db.selectedLure) then
        db.selectedLure = gear.bestLure and gear.bestLure.id or nil
        db.lureManual = false
    end

    gear.selectedPole = FindInList(poles, db.selectedPole)
    gear.selectedLure = FindInList(lures, db.selectedLure)
    if not gear.selectedPole and gear.bestPole then
        gear.selectedPole = gear.bestPole
        db.selectedPole = gear.bestPole.id
    end
    if not gear.selectedLure and gear.bestLure then
        gear.selectedLure = gear.bestLure
        db.selectedLure = gear.bestLure.id
    end

    Debug(string.format("Scan: %d pole(s), %d lure(s)", #poles, #lures))
    if ui.frame then
        UpdateDisplay()
        UpdateSecure()
    end
end

function QueueScan(delay)
    if not db then return end
    if InCombatLockdown and InCombatLockdown() then
        pendingScan = true
        return
    end
    if ns.scanTimer then
        ns.scanTimer:Cancel()
        ns.scanTimer = nil
    end
    ns.scanTimer = C_Timer.After(delay or 0.35, function()
        ns.scanTimer = nil
        ScanGear()
    end)
end

local function IsFishingSpell(name, spellID)
    if spellID and (spellID == fishingSpellID or spellID == 131474) then
        return true
    end
    if name and fishingSpellName and name == fishingSpellName then
        return true
    end
    if name and string.find(string.lower(name), "fishing", 1, true) then
        return true
    end
    return false
end

local function GetChannelInfo()
    if not _G.UnitChannelInfo then return nil, nil end
    local info = { _G.UnitChannelInfo("player") }
    if not info[1] then return nil, nil end
    if type(info[1]) == "table" then
        return info[1].name, info[1].spellID
    end
    return info[1], info[8]
end

local function IsChannelingFishing()
    local name, spellID = GetChannelInfo()
    return IsFishingSpell(name, spellID)
end

local function GetLureRemaining()
    if not _G.GetWeaponEnchantInfo then return nil end
    local ok, hasMain, expiration = pcall(_G.GetWeaponEnchantInfo)
    if not ok or not hasMain or not expiration or expiration <= 0 then
        return nil
    end
    local seconds = tonumber(expiration) or 0
    if seconds > 1000 then
        seconds = seconds / 1000
    end
    if seconds <= 0 then return nil end
    return seconds
end

local function GetCastMode()
    if gear.equippedPole then
        return "cast"
    end
    if gear.selectedPole and gear.selectedPole.bag then
        return "equip"
    end
    return "none"
end

local function ClearSecure(button)
    if not button then return end
    button:SetAttribute("type", nil)
    button:SetAttribute("item", nil)
    button:SetAttribute("spell", nil)
    button:SetAttribute("macro", nil)
    button:SetAttribute("macrotext", nil)
    button:SetAttribute("target-slot", nil)
end

local CAST_MACRO =
    "/run local i=InteractUnit or C_PlayerInteractionManager.InteractUnit; " ..
    "if UnitExists(\"fishing bobber\") then i(\"fishing bobber\") " ..
    "else if CastSpellByID then CastSpellByID(7620) else CastSpellByName(\"Fishing\") end end"

local function ApplyItemAction(button, entry, targetSlot)
    if not button then return end
    if not entry or not entry.bag then
        ClearSecure(button)
        return
    end
    button:SetAttribute("type", "item")
    button:SetAttribute("item", "item:" .. tostring(entry.id))
    if targetSlot then
        button:SetAttribute("target-slot", targetSlot)
    else
        button:SetAttribute("target-slot", nil)
    end
end

function UpdateSecure()
    if not ui.frame then return end
    if InCombatLockdown and InCombatLockdown() then
        pendingSecure = true
        return
    end
    pendingSecure = false

    if gear.selectedPole and gear.selectedPole.bag and not gear.selectedPole.equipped then
        ApplyItemAction(ui.poleButton, gear.selectedPole, nil)
    else
        ClearSecure(ui.poleButton)
    end

    if gear.selectedLure and gear.selectedLure.bag and (gear.selectedLure.count or 0) > 0 then
        ApplyItemAction(ui.lureButton, gear.selectedLure, INVSLOT_MAINHAND)
    else
        ClearSecure(ui.lureButton)
    end

    local mode = GetCastMode()
    ClearSecure(ui.castButton)
    if mode == "cast" then
        ui.castButton:SetAttribute("type", "macro")
        ui.castButton:SetAttribute("macrotext", CAST_MACRO)
        ui.castButton:SetAttribute("macro", nil)
        ui.castButton:SetAttribute("target-slot", nil)
    elseif mode == "equip" then
        ui.castButton:SetAttribute("type", "item")
        ui.castButton:SetAttribute("item", "item:" .. tostring(gear.selectedPole.id))
        ui.castButton:SetAttribute("target-slot", nil)
    end
end

function SetMode(mode)
    if world.mode == mode then return end
    world.mode = mode
    if mode == "idle" then
        world.castStart = 0
        if ns.hookWatcher then ns.hookWatcher:Stop() end
    elseif mode == "casting" then
        world.castStart = world.castStart > 0 and world.castStart or GetTime()
    elseif mode == "waiting" then
        if world.castStart <= 0 then world.castStart = GetTime() end
    elseif mode == "caught" then
        world.caughtAt = GetTime()
    end
    if ui.frame then UpdateDisplay() end
end

local WHITE = "Interface\\Buttons\\WHITE8X8"

local function SetBorderColor(border, r, g, b, a)
    if border and border.SetBackdropBorderColor then
        border:SetBackdropBorderColor(r or 0.3, g or 0.3, b or 0.3, a or 1)
    end
end

local function SetTruncatedText(fontString, text, maxWidth)
    text = tostring(text or "")
    fontString:SetText(text)
    if not maxWidth or maxWidth <= 0 or not fontString.GetStringWidth then return end
    if fontString:GetStringWidth() <= maxWidth then return end

    local low, high = 1, #text
    while low < high do
        local mid = math.floor((low + high + 1) / 2)
        fontString:SetText(text:sub(1, mid) .. "...")
        if fontString:GetStringWidth() <= maxWidth then
            low = mid
        else
            high = mid - 1
        end
    end
    fontString:SetText(text:sub(1, low) .. "...")
end

local function SetIcon(button, path, alpha)
    if not button or not button.icon then return end
    button.icon:SetTexture(path or FALLBACK_POLE_ICON)
    button.icon:SetAlpha(alpha or 1)
end

local function SetButtonBorder(button, quality)
    if not button or not button.border then return end
    local c = GetQualityColor(quality)
    SetBorderColor(button.border, c[1], c[2], c[3], 1)
end

local function MakeBorder(parent, padding)
    local border = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    border:SetPoint("TOPLEFT", parent, "TOPLEFT", -(padding or 1), (padding or 1))
    border:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", (padding or 1), -(padding or 1))
    border:SetBackdrop({ edgeFile = WHITE, edgeSize = 1 })
    border:EnableMouse(false)
    return border
end

local function CreateSlotButton(parent, name, size)
    local b = CreateFrame("Button", name, parent, "SecureActionButtonTemplate")
    b:SetSize(size, size)
    b:RegisterForClicks("LeftButtonUp")
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:GetHighlightTexture():SetAlpha(0.35)

    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(b)
    bg:SetColorTexture(0.02, 0.025, 0.035, 0.98)
    b.bg = bg

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 3, -3)
    b.icon:SetPoint("BOTTOMRIGHT", -3, 3)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.icon:SetTexture(FALLBACK_POLE_ICON)

    b.border = MakeBorder(b, 1)
    SetBorderColor(b.border, 0.25, 0.30, 0.36, 1)

    b.labelBG = b:CreateTexture(nil, "OVERLAY")
    b.labelBG:SetPoint("BOTTOMLEFT", 2, 2)
    b.labelBG:SetPoint("BOTTOMRIGHT", -2, 2)
    b.labelBG:SetHeight(12)
    b.labelBG:SetColorTexture(0, 0, 0, 0.62)

    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.label:SetPoint("BOTTOMLEFT", 4, 3)
    b.label:SetJustifyH("LEFT")
    b.label:SetTextColor(0.85, 0.88, 0.92)
    b.label:SetShadowOffset(1, -1)

    b.score = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.score:SetPoint("BOTTOMRIGHT", -4, 3)
    b.score:SetJustifyH("RIGHT")
    b.score:SetTextColor(1.0, 0.82, 0.25)
    b.score:SetShadowOffset(1, -1)

    b.badge = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.badge:SetPoint("TOPLEFT", 3, -2)
    b.badge:SetTextColor(1.0, 0.82, 0.25)
    b.badge:SetShadowOffset(1, -1)
    b.badge:Hide()

    b.dot = b:CreateTexture(nil, "OVERLAY")
    b.dot:SetSize(6, 6)
    b.dot:SetPoint("TOPRIGHT", -3, -3)
    b.dot:SetColorTexture(0.1, 1.0, 0.25, 1)
    b.dot:SetShown(false)

    return b
end

local function CreateArrowButton(parent, kind, tooltipText)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(14, 22)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:GetHighlightTexture():SetAlpha(0.25)

    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.label:SetPoint("CENTER", 0, 0)
    b.label:SetText(">")
    b.label:SetTextColor(0.72, 0.78, 0.85)

    b:SetScript("OnEnter", function(self)
        self.label:SetTextColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(tooltipText, 1, 1, 1)
        GameTooltip:AddLine("Open the list", 0.7, 0.75, 0.8)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        self.label:SetTextColor(0.72, 0.78, 0.85)
        GameTooltip:Hide()
    end)
    b:SetScript("OnClick", function()
        ToggleFlyout(kind)
    end)
    return b
end

local function CreateCastButton(parent)
    local b = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
    b:SetSize(56, 56)
    b:RegisterForClicks("LeftButtonUp")
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:GetHighlightTexture():SetAlpha(0.35)

    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(b)
    bg:SetColorTexture(0.015, 0.02, 0.03, 0.98)
    b.bg = bg

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 3, -3)
    b.icon:SetPoint("BOTTOMRIGHT", -3, 15)
    b.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
    b.icon:SetTexture(FALLBACK_CAST_ICON)

    b.labelBG = b:CreateTexture(nil, "OVERLAY")
    b.labelBG:SetPoint("BOTTOMLEFT", 1, 1)
    b.labelBG:SetPoint("BOTTOMRIGHT", -1, 1)
    b.labelBG:SetHeight(14)
    b.labelBG:SetColorTexture(0, 0, 0, 0.70)

    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.label:SetPoint("BOTTOM", 0, 4)
    b.label:SetText("CAST")
    b.label:SetTextColor(0.92, 0.95, 1)
    b.label:SetShadowOffset(1, -1)

    b.border = MakeBorder(b, 1)
    SetBorderColor(b.border, 0.2, 0.3, 0.4, 1)

    b.hint = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.hint:SetPoint("TOP", 0, -5)
    b.hint:SetTextColor(1, 0.82, 0.25)
    b.hint:SetText("")
    b.hint:SetShadowOffset(1, -1)

    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local mode = GetCastMode()
        if mode == "cast" then
            GameTooltip:SetText(world.mode == "hooked" and "Reel in!" or "Cast / Reel", 1, 1, 1)
            GameTooltip:AddLine("Click to cast. Click again while the bobber is out to reel in.", 0.8, 0.85, 0.9, true)
        elseif mode == "equip" then
            GameTooltip:SetText("Equip fishing pole", 1, 1, 1)
            GameTooltip:AddLine("Click to equip your selected fishing pole.", 0.8, 0.85, 0.9, true)
        else
            GameTooltip:SetText("No fishing pole", 1, 0.6, 0.4)
            GameTooltip:AddLine("Buy or find a fishing pole, then click the pole slot.", 0.8, 0.85, 0.9, true)
        end
        if self.itemLink then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(self.itemLink, 0.3, 0.8, 1)
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    return b
end

local function CreateStatusFrame(parent)
    local s = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    s:SetPoint("BOTTOMLEFT", 8, 8)
    s:SetSize(208, 26)
    s:SetBackdrop({
        bgFile = WHITE,
        edgeFile = WHITE,
        edgeSize = 1,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    s:SetBackdropColor(0.01, 0.015, 0.025, 0.88)
    s:SetBackdropBorderColor(0.12, 0.16, 0.22, 1)

    s.water = s:CreateTexture(nil, "ARTWORK")
    s.water:SetPoint("BOTTOMLEFT", 32, 6)
    s.water:SetSize(142, 1)
    s.water:SetColorTexture(0.15, 0.45, 0.65, 0.45)

    s.water2 = s:CreateTexture(nil, "ARTWORK")
    s.water2:SetPoint("BOTTOMLEFT", 32, 4)
    s.water2:SetSize(128, 1)
    s.water2:SetColorTexture(0.10, 0.30, 0.48, 0.25)

    s.float = CreateFrame("Frame", nil, s)
    s.float:SetSize(18, 18)
    s.float:SetPoint("BOTTOMLEFT", 8, 7)

    s.float.line = s.float:CreateTexture(nil, "ARTWORK")
    s.float.line:SetPoint("BOTTOM", 0, 4)
    s.float.line:SetSize(1, 8)
    s.float.line:SetColorTexture(0.75, 0.82, 0.9, 0.8)

    s.float.top = s.float:CreateTexture(nil, "ARTWORK")
    s.float.top:SetPoint("BOTTOM", 0, 12)
    s.float.top:SetSize(4, 5)
    s.float.top:SetColorTexture(0.95, 0.18, 0.12, 1)

    s.float.bottom = s.float:CreateTexture(nil, "ARTWORK")
    s.float.bottom:SetPoint("BOTTOM", 0, 8)
    s.float.bottom:SetSize(5, 4)
    s.float.bottom:SetColorTexture(0.95, 0.95, 0.92, 1)

    s.ripples = {}
    for i = 1, 3 do
        local r = s:CreateTexture(nil, "ARTWORK")
        r:SetPoint("CENTER", s.float, "CENTER", 0, -5)
        r:SetSize(12, 2)
        r:SetColorTexture(0.25, 0.75, 1.0, 0.0)
        s.ripples[i] = r
    end

    s.fish = s:CreateTexture(nil, "ARTWORK")
    s.fish:SetSize(18, 18)
    s.fish:SetPoint("LEFT", 6, 0)
    s.fish:SetTexture("Interface\\Icons\\INV_Misc_Fish_02")
    s.fish:SetTexCoord(0.06, 0.94, 0.06, 0.94)
    s.fish:Hide()

    s.text = s:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    s.text:SetPoint("LEFT", 30, 1)
    s.text:SetWidth(128)
    s.text:SetJustifyH("LEFT")
    s.text:SetText(L.READY)
    s.text:SetTextColor(0.82, 0.88, 0.94)
    s.text:SetShadowOffset(1, -1)

    s.timer = s:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    s.timer:SetPoint("RIGHT", -5, 1)
    s.timer:SetWidth(42)
    s.timer:SetJustifyH("RIGHT")
    s.timer:SetText("READY")
    s.timer:SetTextColor(0.55, 0.62, 0.70)
    s.timer:SetShadowOffset(1, -1)

    return s
end

local function CreateMainFrame()
    local f = CreateFrame("Frame", "FishingBarFrame", UIParent, "BackdropTemplate")
    f:SetSize(224, 112)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel(50)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScale(db.scale or 1)

    f:SetBackdrop({
        bgFile = WHITE,
        edgeFile = WHITE,
        edgeSize = 1,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    f:SetBackdropColor(0.012, 0.018, 0.028, 0.94)
    f:SetBackdropBorderColor(0.18, 0.25, 0.34, 1)

    f.glow = f:CreateTexture(nil, "BORDER")
    f.glow:SetAllPoints(f)
    f.glow:SetColorTexture(0.2, 0.65, 1.0, 0.0)
    f.glow:SetBlendMode("ADD")

    local topLine = f:CreateTexture(nil, "ARTWORK")
    topLine:SetPoint("TOPLEFT", 1, -1)
    topLine:SetPoint("TOPRIGHT", -1, -1)
    topLine:SetHeight(1)
    topLine:SetColorTexture(0.35, 0.55, 0.72, 0.35)

    f.header = CreateFrame("Frame", nil, f)
    f.header:SetPoint("TOPLEFT", 0, 0)
    f.header:SetPoint("TOPRIGHT", 0, 0)
    f.header:SetHeight(18)
    f.header:EnableMouse(true)
    f.header:RegisterForDrag("LeftButton")

    f.title = f.header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.title:SetPoint("LEFT", 9, 0)
    f.title:SetText(L.TITLE)
    f.title:SetTextColor(0.68, 0.82, 0.95)
    f.title:SetShadowOffset(1, -1)

    f.subtitle = f.header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.subtitle:SetPoint("LEFT", f.title, "RIGHT", 6, 0)
    f.subtitle:SetText("FOREVER")
    f.subtitle:SetTextColor(0.35, 0.45, 0.55)

    f.hide = CreateFrame("Button", nil, f.header)
    f.hide:SetSize(12, 12)
    f.hide:SetPoint("TOPRIGHT", -4, -3)
    f.hide.text = f.hide:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.hide.text:SetPoint("CENTER")
    f.hide.text:SetText("x")
    f.hide.text:SetTextColor(0.50, 0.56, 0.62)
    f.hide:SetScript("OnEnter", function(self)
        self.text:SetTextColor(1, 0.4, 0.35)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Hide FishingBar", 1, 1, 1)
        GameTooltip:AddLine("Use /fishbar to show it again.", 0.75, 0.8, 0.85)
        GameTooltip:Show()
    end)
    f.hide:SetScript("OnLeave", function(self)
        self.text:SetTextColor(0.50, 0.56, 0.62)
        GameTooltip:Hide()
    end)
    f.hide:SetScript("OnClick", function()
        if IsCombatLockdownActive() then
            Print("Cannot hide secure buttons in combat.")
            return
        end
        db.shown = false
        UpdateVisibility()
    end)

    f.min = CreateFrame("Button", nil, f.header)
    f.min:SetSize(12, 12)
    f.min:SetPoint("TOPRIGHT", -18, -3)
    f.min.text = f.min:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.min.text:SetPoint("CENTER", 0, 1)
    f.min.text:SetText("-")
    f.min.text:SetTextColor(0.50, 0.56, 0.62)
    f.min:SetScript("OnEnter", function(self)
        self.text:SetTextColor(0.3, 0.8, 1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Minimize FishingBar", 1, 1, 1)
        GameTooltip:AddLine("Turns the toolbar into a tiny draggable fishing button.", 0.75, 0.8, 0.85, true)
        GameTooltip:Show()
    end)
    f.min:SetScript("OnLeave", function(self)
        self.text:SetTextColor(0.50, 0.56, 0.62)
        GameTooltip:Hide()
    end)
    f.min:SetScript("OnClick", function()
        MinimizeBar()
    end)

    local function StartDrag()
        if db.locked then return end
        f:StartMoving()
    end
    local function StopDrag()
        f:StopMovingOrSizing()
        local point, _, relPoint, x, y = f:GetPoint(1)
        if point then
            db.point, db.relPoint, db.x, db.y = point, relPoint, x, y
        end
    end
    f.header:SetScript("OnDragStart", StartDrag)
    f.header:SetScript("OnDragStop", StopDrag)
    f:SetScript("OnDragStart", StartDrag)
    f:SetScript("OnDragStop", StopDrag)

    f.header:SetScript("OnEnter", function()
        GameTooltip:SetOwner(f.header, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.TITLE, 0.68, 0.82, 0.95)
        GameTooltip:AddLine(db.locked and "Toolbar locked. /fishbar unlock to move." or L.DRAG, 0.75, 0.8, 0.85)
        GameTooltip:Show()
    end)
    f.header:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    f.poleButton = CreateSlotButton(f, "FishingBarPoleButton", 46)
    f.poleButton:SetPoint("TOPLEFT", 10, -26)
    f.poleArrow = CreateArrowButton(f, "pole", L.OTHER_POLES)
    f.poleArrow:SetPoint("TOPLEFT", f.poleButton, "TOPRIGHT", -1, -13)

    f.castButton = CreateCastButton(f)
    f.castButton:SetPoint("TOPLEFT", 78, -21)

    f.lureButton = CreateSlotButton(f, "FishingBarLureButton", 46)
    f.lureButton:SetPoint("TOPLEFT", 142, -26)
    f.lureArrow = CreateArrowButton(f, "lure", L.OTHER_LURES)
    f.lureArrow:SetPoint("TOPLEFT", f.lureButton, "TOPRIGHT", -1, -13)

    f.status = CreateStatusFrame(f)

    f:SetScript("OnShow", function()
        if ui.catcher then ui.catcher:Hide() end
    end)
    f:SetScript("OnHide", function()
        CloseFlyouts()
    end)

    return f
end

local function PositionFlyout(f, anchor)
    f:ClearAllPoints()
    local screenHeight = UIParent:GetHeight() or 768
    local top = anchor.GetTop and anchor:GetTop() or 0
    local height = f:GetHeight() or 240
    local above = (top + height + 12) < screenHeight
    if above then
        f:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", -12, 4)
        f.above = true
    else
        f:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -12, -4)
        f.above = false
    end
end

local function GetFlyoutRow(f, index)
    local row = f.rows[index]
    if row then return row end

    row = CreateFrame("Button", nil, f.content, "SecureActionButtonTemplate")
    row:SetSize(f:GetWidth() - 24, 30)
    row:RegisterForClicks("LeftButtonUp")
    row:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    row:GetHighlightTexture():SetAlpha(0.22)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(24, 24)
    row.icon:SetPoint("LEFT", 3, 0)
    row.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
    row.icon:SetTexture(FALLBACK_POLE_ICON)

    row.border = CreateFrame("Frame", nil, row, "BackdropTemplate")
    row.border:SetPoint("TOPLEFT", row.icon, "TOPLEFT", -1, 1)
    row.border:SetPoint("BOTTOMRIGHT", row.icon, "BOTTOMRIGHT", 1, -1)
    row.border:SetBackdrop({ edgeFile = WHITE, edgeSize = 1 })
    row.border:EnableMouse(false)
    SetBorderColor(row.border, 0.25, 0.3, 0.36, 1)

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 7, 6)
    row.name:SetWidth(f:GetWidth() - 124)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.name:SetTextColor(1, 1, 1)
    row.name:SetShadowOffset(1, -1)

    row.sub = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.sub:SetPoint("LEFT", row.icon, "RIGHT", 7, -7)
    row.sub:SetWidth(f:GetWidth() - 124)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetTextColor(0.55, 0.62, 0.70)

    row.right = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    row.right:SetPoint("RIGHT", -5, 0)
    row.right:SetWidth(52)
    row.right:SetJustifyH("RIGHT")
    row.right:SetTextColor(1, 0.82, 0.25)
    row.right:SetShadowOffset(1, -1)

    row:SetScript("OnEnter", function(self)
        if not self.entry then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(self.entry.link or ("item:" .. self.entry.id))
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(f.kind == "pole" and L.CLICK_EQUIP or L.CLICK_LURE, 0.3, 0.8, 1)
        if self.entry.equipped then
            GameTooltip:AddLine(L.ALREADY_EQUIPPED, 0.2, 1, 0.3)
        end
        if f.kind == "pole" and self.entry == gear.bestPole then
            GameTooltip:AddLine("Recommended: highest fishing bonus", 1, 0.82, 0.25)
        end
        if f.kind == "lure" and self.entry == gear.bestLure then
            GameTooltip:AddLine("Recommended: highest fishing bonus", 1, 0.82, 0.25)
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    f.rows[index] = row
    return row
end

function BuildFlyout(kind)
    local f = ui.flyouts and ui.flyouts[kind]
    if not f then return end

    local entries = (kind == "pole") and gear.poles or gear.lures
    local best = (kind == "pole") and gear.bestPole or gear.bestLure
    local selected = (kind == "pole") and gear.selectedPole or gear.selectedLure

    local visible = math.min(#entries, 9)
    local height = 28 + math.max(1, visible) * 31 + 8
    f:SetHeight(height)
    f.scroll:SetHeight(height - 34)
    f.content:SetWidth(f:GetWidth() - 24)
    f.content:SetHeight(math.max(1, #entries) * 31)
    f.title:SetText(kind == "pole" and L.POLES or L.LURES)
    f.bestButton.text:SetText("Best")

    if #entries == 0 then
        f.empty:SetText(kind == "pole" and L.NONE_POLES or L.NONE_LURES)
        f.empty:Show()
    else
        f.empty:Hide()
    end

    for i = 1, #entries do
        local entry = entries[i]
        local row = GetFlyoutRow(f, i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", f.content, "TOPLEFT", 0, -((i - 1) * 31))
        row:SetWidth(f:GetWidth() - 24)
        row:Show()
        row.entry = entry
        row.name:SetWidth(f:GetWidth() - 124)
        row.sub:SetWidth(f:GetWidth() - 124)
        SetTruncatedText(row.name, entry.name, f:GetWidth() - 124)

        local q = GetQualityColor(entry.quality)
        row.name:SetTextColor(q[1], q[2], q[3])
        row.icon:SetTexture(entry.icon or (kind == "pole" and FALLBACK_POLE_ICON or FALLBACK_LURE_ICON))
        SetButtonBorder(row, entry.quality)
        if entry == selected then
            SetBorderColor(row.border, 1, 0.82, 0.25, 1)
        end

        if kind == "pole" then
            row.sub:SetText(entry.equipped and L.EQUIPPED or (entry.bonus > 0 and ("+" .. entry.bonus .. " Fishing") or "Fishing pole"))
            row.sub:SetTextColor(entry.equipped and 0.2 or 0.55, entry.equipped and 1 or 0.62, entry.equipped and 0.3 or 0.70)
            row.right:SetText(entry.bonus > 0 and ("+" .. entry.bonus) or "")
            row.right:SetTextColor(entry == best and 1 or 0.75, entry == best and 0.82 or 0.78, entry == best and 0.25 or 0.82)
        else
            row.sub:SetText(entry.bonus > 0 and ("+" .. entry.bonus .. " Fishing") or "Fishing lure")
            row.sub:SetTextColor(0.55, 0.62, 0.70)
            row.right:SetText("x" .. tostring(entry.count or 0))
            row.right:SetTextColor(entry == best and 1 or 0.75, entry == best and 0.82 or 0.78, entry == best and 0.25 or 0.82)
        end

        if entry.bag and ((kind == "lure" and (entry.count or 0) > 0) or (kind == "pole" and not entry.equipped)) then
            ApplyItemAction(row, entry, kind == "lure" and INVSLOT_MAINHAND or nil)
        else
            ClearSecure(row)
        end

        row:SetScript("OnClick", function(self)
            if not self.entry then return end
            if kind == "pole" then
                db.selectedPole = self.entry.id
                db.poleManual = true
            else
                db.selectedLure = self.entry.id
                db.lureManual = true
            end
            CloseFlyouts()
            if ui.frame then
                UpdateDisplay()
                UpdateSecure()
            end
            QueueScan(0.25)
        end)
    end

    for i = #entries + 1, #f.rows do
        f.rows[i]:Hide()
    end

    f.bestButton:SetScript("OnClick", function()
        if kind == "pole" then
            db.poleManual = false
            db.selectedPole = gear.bestPole and gear.bestPole.id or nil
        else
            db.lureManual = false
            db.selectedLure = gear.bestLure and gear.bestLure.id or nil
        end
        CloseFlyouts()
        if ui.frame then
            UpdateDisplay()
            UpdateSecure()
        end
    end)

    if #entries > 9 then
        f.scrollHint:SetText(("Scroll for %d more"):format(#entries - 9))
        f.scrollHint:Show()
    else
        f.scrollHint:Hide()
    end

    f.scroll:SetVerticalScroll(0)
    PositionFlyout(f, kind == "pole" and ui.poleArrow or ui.lureArrow)
end

local function CreateFlyout(kind)
    local f = CreateFrame("Frame", "FishingBar" .. kind .. "Flyout", UIParent, "BackdropTemplate")
    f:SetSize(232, 200)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(100)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetBackdrop({
        bgFile = WHITE,
        edgeFile = WHITE,
        edgeSize = 1,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    f:SetBackdropColor(0.01, 0.015, 0.025, 0.98)
    f:SetBackdropBorderColor(0.25, 0.35, 0.46, 1)
    f:Hide()
    f.kind = kind

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.title:SetPoint("TOPLEFT", 8, -8)
    f.title:SetText(kind == "pole" and L.POLES or L.LURES)
    f.title:SetTextColor(0.65, 0.8, 0.95)

    f.bestButton = CreateFrame("Button", nil, f)
    f.bestButton:SetSize(34, 14)
    f.bestButton:SetPoint("TOPRIGHT", -22, -6)
    f.bestButton.text = f.bestButton:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.bestButton.text:SetPoint("CENTER")
    f.bestButton.text:SetText("Best")
    f.bestButton.text:SetTextColor(1, 0.82, 0.25)
    f.bestButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    f.bestButton:GetHighlightTexture():SetAlpha(0.2)
    f.bestButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Use the recommended item", 1, 1, 1)
        GameTooltip:AddLine("Switches back to the highest fishing bonus.", 0.75, 0.8, 0.85)
        GameTooltip:Show()
    end)
    f.bestButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f.close = CreateFrame("Button", nil, f)
    f.close:SetSize(14, 14)
    f.close:SetPoint("TOPRIGHT", -5, -5)
    f.close.text = f.close:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.close.text:SetPoint("CENTER")
    f.close.text:SetText("x")
    f.close.text:SetTextColor(0.55, 0.6, 0.66)
    f.close:SetScript("OnClick", function() CloseFlyouts() end)
    f.close:SetScript("OnEnter", function(self)
        self.text:SetTextColor(1, 0.4, 0.35)
    end)
    f.close:SetScript("OnLeave", function(self)
        self.text:SetTextColor(0.55, 0.6, 0.66)
    end)

    f.scroll = CreateFrame("ScrollFrame", nil, f)
    f.scroll:SetPoint("TOPLEFT", 8, -22)
    f.scroll:SetPoint("BOTTOMRIGHT", -8, 8)
    f.scroll:EnableMouseWheel(true)
    f.scroll:SetScript("OnMouseWheel", function(self, delta)
        local current = self:GetVerticalScroll() or 0
        local child = self:GetScrollChild()
        local maxScroll = math.max(0, (child and child:GetHeight() or 0) - self:GetHeight())
        self:SetVerticalScroll(math.max(0, math.min(maxScroll, current - (delta * 31))))
    end)

    f.content = CreateFrame("Frame", nil, f.scroll)
    f.content:SetSize(208, 30)
    f.scroll:SetScrollChild(f.content)
    f.rows = {}

    f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.empty:SetPoint("TOPLEFT", 4, -40)
    f.empty:SetWidth(208)
    f.empty:SetJustifyH("LEFT")
    f.empty:SetTextColor(0.55, 0.6, 0.66)
    f.empty:Hide()

    f.scrollHint = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.scrollHint:SetPoint("BOTTOMRIGHT", -8, 2)
    f.scrollHint:SetTextColor(0.45, 0.5, 0.56)
    f.scrollHint:Hide()

    f:SetScript("OnHide", function()
        if world.flyoutOpen == f then
            world.flyoutOpen = nil
        end
        if ui.catcher then ui.catcher:Hide() end
        if ui.poleArrow then ui.poleArrow.label:SetText(">") end
        if ui.lureArrow then ui.lureArrow.label:SetText(">") end
    end)

    return f
end

function CloseFlyouts()
    if ui.flyouts then
        for _, f in pairs(ui.flyouts) do
            if f:IsShown() then f:Hide() end
        end
    end
    world.flyoutOpen = nil
    if ui.catcher then ui.catcher:Hide() end
    if ui.poleArrow then ui.poleArrow.label:SetText(">") end
    if ui.lureArrow then ui.lureArrow.label:SetText(">") end
end

function ToggleFlyout(kind)
    if InCombatLockdown and InCombatLockdown() then
        print("|cffff7f50FishingBar:|r gear lists are locked in combat.")
        return
    end
    local f = ui.flyouts and ui.flyouts[kind]
    if not f then return end
    if world.flyoutOpen == f and f:IsShown() then
        CloseFlyouts()
        return
    end
    CloseFlyouts()
    BuildFlyout(kind)
    f:Show()
    f:Raise()
    world.flyoutOpen = f
    if ui.catcher then ui.catcher:Show() end
    local arrow = kind == "pole" and ui.poleArrow or ui.lureArrow
    if arrow then arrow.label:SetText(f.above and "^" or "v") end
end

local function SetupSlotTooltip(button, kind)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local entry = self.entry
        if entry and (entry.id or 0) > 0 then
            GameTooltip:SetHyperlink(entry.link or ("item:" .. tostring(entry.id)))
            GameTooltip:AddLine(" ")
            if kind == "pole" then
                if entry.equipped then
                    GameTooltip:AddLine(L.ALREADY_EQUIPPED, 0.2, 1, 0.3)
                elseif entry.bag then
                    GameTooltip:AddLine(L.CLICK_EQUIP, 0.3, 0.8, 1)
                end
                if entry == gear.bestPole then
                    GameTooltip:AddLine("Best fishing pole in your bags", 1, 0.82, 0.25)
                end
            else
                GameTooltip:AddLine(L.CLICK_LURE, 0.3, 0.8, 1)
                if (entry.count or 0) > 0 then
                    GameTooltip:AddLine("In bags: " .. tostring(entry.count), 0.75, 0.8, 0.85)
                end
                if entry == gear.bestLure then
                    GameTooltip:AddLine("Best fishing lure in your bags", 1, 0.82, 0.25)
                end
                local remaining = GetLureRemaining()
                if remaining then
                    GameTooltip:AddLine("Active lure: " .. FormatClock(remaining) .. " remaining", 0.2, 1, 0.3)
                end
            end
        else
            if kind == "pole" then
                GameTooltip:SetText("No fishing pole", 1, 0.6, 0.4)
                GameTooltip:AddLine("Equip or buy a fishing pole, then click this slot.", 0.8, 0.85, 0.9, true)
            else
                local remaining = GetLureRemaining()
                if remaining then
                    GameTooltip:SetText("Active lure", 0.2, 1, 0.3)
                    GameTooltip:AddLine(FormatClock(remaining) .. " remaining", 0.8, 0.85, 0.9)
                else
                    GameTooltip:SetText("No fishing lure", 1, 0.6, 0.4)
                end
                GameTooltip:AddLine("Lures are optional. Click the arrow to see lures in your bags.", 0.8, 0.85, 0.9, true)
            end
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

function UpdateStatusText()
    if not ui.frame then return end
    local mode = world.mode
    local text, timer, r, g, b
    if mode == "casting" then
        text, timer = L.CASTING, FormatClock(GetTime() - (world.castStart or GetTime()))
        r, g, b = 0.65, 0.82, 1.0
    elseif mode == "waiting" then
        text, timer = L.WAITING, FormatClock(GetTime() - (world.castStart or GetTime()))
        r, g, b = 0.65, 0.82, 1.0
    elseif mode == "hooked" then
        text, timer = L.HOOKED, "NOW"
        r, g, b = 1.0, 0.32, 0.12
    elseif mode == "caught" then
        text, timer = L.CAUGHT, "CAUGHT"
        r, g, b = 0.25, 1.0, 0.35
    else
        text = (GetCastMode() == "none") and "Equip a fishing pole" or L.READY
        timer = "READY"
        r, g, b = 0.82, 0.88, 0.94
    end
    ui.status.text:SetText(text)
    ui.status.text:SetTextColor(r, g, b)
    ui.status.timer:SetText(timer)
    if mode == "hooked" then
        ui.status.timer:SetTextColor(1, 0.45, 0.2)
    elseif mode == "caught" then
        ui.status.timer:SetTextColor(0.3, 1, 0.4)
    else
        ui.status.timer:SetTextColor(0.55, 0.62, 0.70)
    end
    if mode == "hooked" then
        ui.status:SetBackdropBorderColor(0.9, 0.25, 0.1, 1)
        ui.status:SetBackdropColor(0.16, 0.035, 0.02, 0.92)
    elseif mode == "caught" then
        ui.status:SetBackdropBorderColor(0.2, 0.8, 0.3, 1)
        ui.status:SetBackdropColor(0.02, 0.10, 0.04, 0.92)
    elseif mode == "waiting" or mode == "casting" then
        ui.status:SetBackdropBorderColor(0.2, 0.45, 0.65, 1)
        ui.status:SetBackdropColor(0.01, 0.02, 0.03, 0.9)
    else
        ui.status:SetBackdropBorderColor(0.12, 0.16, 0.22, 1)
        ui.status:SetBackdropColor(0.01, 0.015, 0.025, 0.88)
    end
end

function UpdateDisplay()
    if not ui.frame then return end
    local pole = gear.selectedPole or gear.bestPole
    local lure = gear.selectedLure or gear.bestLure
    local remaining = GetLureRemaining()
    world.hadActiveLure = remaining ~= nil

    ui.poleButton.entry = pole
    if pole then
        SetIcon(ui.poleButton, pole.icon or FALLBACK_POLE_ICON, 1)
        SetButtonBorder(ui.poleButton, pole.quality)
        ui.poleButton.dot:SetShown(pole.equipped)
        ui.poleButton.badge:SetShown(pole == gear.bestPole and not pole.equipped)
        ui.poleButton.badge:SetText(L.BEST)
        if pole.equipped then
            ui.poleButton.label:SetText(L.EQUIPPED)
            ui.poleButton.label:SetTextColor(0.2, 1, 0.3)
            ui.poleButton.score:SetText("")
        elseif pole == gear.bestPole then
            ui.poleButton.label:SetText(L.BEST)
            ui.poleButton.label:SetTextColor(1, 0.82, 0.25)
            ui.poleButton.score:SetText(pole.bonus > 0 and ("+" .. pole.bonus) or "")
        else
            ui.poleButton.label:SetText("POLE")
            ui.poleButton.label:SetTextColor(0.8, 0.86, 0.92)
            ui.poleButton.score:SetText(pole.bonus > 0 and ("+" .. pole.bonus) or "")
        end
    else
        ui.poleButton.entry = nil
        SetIcon(ui.poleButton, FALLBACK_POLE_ICON, 0.28)
        SetBorderColor(ui.poleButton.border, 0.2, 0.22, 0.25, 1)
        ui.poleButton.dot:Hide()
        ui.poleButton.badge:Hide()
        ui.poleButton.label:SetText(L.NO_POLE)
        ui.poleButton.label:SetTextColor(0.55, 0.58, 0.62)
        ui.poleButton.score:SetText("")
    end

    ui.lureButton.entry = lure
    if lure then
        SetIcon(ui.lureButton, lure.icon or FALLBACK_LURE_ICON, 1)
        SetButtonBorder(ui.lureButton, lure.quality)
        ui.lureButton.label:SetText("LURE")
        ui.lureButton.label:SetTextColor(0.8, 0.86, 0.92)
        ui.lureButton.badge:SetShown(lure == gear.bestLure and not remaining)
        ui.lureButton.badge:SetText(L.BEST)
        if remaining then
            ui.lureButton.score:SetText(FormatClock(remaining))
            ui.lureButton.dot:Show()
            SetBorderColor(ui.lureButton.border, 0.2, 1.0, 0.35, 1)
        else
            ui.lureButton.score:SetText("x" .. tostring(lure.count or 0))
            ui.lureButton.dot:Hide()
        end
    elseif remaining then
        ui.lureButton.entry = nil
        SetIcon(ui.lureButton, FALLBACK_LURE_ICON, 0.9)
        SetBorderColor(ui.lureButton.border, 0.2, 1.0, 0.35, 1)
        ui.lureButton.dot:Show()
        ui.lureButton.badge:Hide()
        ui.lureButton.label:SetText(L.ACTIVE)
        ui.lureButton.label:SetTextColor(0.2, 1, 0.3)
        ui.lureButton.score:SetText(FormatClock(remaining))
    else
        ui.lureButton.entry = nil
        SetIcon(ui.lureButton, FALLBACK_LURE_ICON, 0.28)
        SetBorderColor(ui.lureButton.border, 0.2, 0.22, 0.25, 1)
        ui.lureButton.dot:Hide()
        ui.lureButton.badge:Hide()
        ui.lureButton.label:SetText(L.NO_LURE)
        ui.lureButton.label:SetTextColor(0.55, 0.58, 0.62)
        ui.lureButton.score:SetText("")
    end

    local castMode = GetCastMode()
    local label, icon, alpha
    if castMode == "cast" then
        if world.mode == "hooked" then
            label = L.REEL
        elseif world.mode == "waiting" or world.mode == "casting" then
            label = "REEL"
        else
            label = L.CAST
        end
        icon, alpha = FALLBACK_CAST_ICON, 1
        ui.castButton.itemLink = nil
    elseif castMode == "equip" then
        label = L.EQUIP
        icon = pole and pole.icon or FALLBACK_POLE_ICON
        alpha = 1
        ui.castButton.itemLink = pole and pole.link or nil
    else
        label = "NO POLE"
        icon, alpha = FALLBACK_POLE_ICON, 0.3
        ui.castButton.itemLink = nil
    end
    ui.castButton.icon:SetTexture(icon)
    ui.castButton.icon:SetAlpha(alpha)
    ui.castButton.label:SetText(label)
    ui.castButton:SetAlpha(castMode == "none" and 0.7 or 1)
    if world.mode == "hooked" then
        ui.castButton.label:SetTextColor(1, 0.35, 0.18)
    elseif world.mode == "waiting" or world.mode == "casting" then
        ui.castButton.label:SetTextColor(0.65, 0.85, 1)
    elseif world.mode == "caught" then
        ui.castButton.label:SetTextColor(0.3, 1, 0.4)
    else
        ui.castButton.label:SetTextColor(0.92, 0.95, 1)
    end
    ui.castButton.hint:SetText("")

    UpdateStatusText()

    if world.mode == "hooked" or world.mode == "caught" then
        ui.status.fish:Show()
        ui.status.float:Hide()
    else
        ui.status.fish:Hide()
        ui.status.float:Show()
    end

    UpdateSecure()
end

function UpdateLureTimerDisplay()
    if not ui.frame then return end
    local remaining = GetLureRemaining()
    if remaining then
        world.hadActiveLure = true
        ui.lureButton.score:SetText(FormatClock(remaining))
        ui.lureButton.dot:Show()
        SetBorderColor(ui.lureButton.border, 0.2, 1.0, 0.35, 1)
    elseif world.hadActiveLure then
        world.hadActiveLure = false
        UpdateDisplay()
    end
end

function UpdateAnimations(now)
    if not ui.frame then return end
    if ui.mini and ui.mini:IsShown() then UpdateMiniAnimation(now) end
    if not ui.frame:IsShown() then return end
    local mode = world.mode
    local pulse = 0.5 + 0.5 * math.sin(now * 4.2)
    local fastPulse = 0.5 + 0.5 * math.sin(now * 9.0)

    if mode == "waiting" then
        local bob = math.sin(now * 2.6) * 2.0
        ui.status.float:ClearAllPoints()
        ui.status.float:SetPoint("BOTTOMLEFT", ui.status, "BOTTOMLEFT", 8, 7 + bob)
        ui.status.float:Show()
        for i = 1, 3 do
            local r = ui.status.ripples[i]
            local phase = (now * 0.7 + (i - 1) * 0.31) % 1
            r:SetWidth(8 + phase * 30)
            r:SetHeight(2)
            r:SetAlpha((1 - phase) * 0.35)
        end
        local dots = string.rep(".", 1 + (math.floor(now * 1.6) % 3))
        ui.status.text:SetText(L.WAITING .. dots)
        SetBorderColor(ui.castButton.border, 0.2, 0.6 + pulse * 0.25, 1.0, 0.75)
        ui.frame.glow:SetColorTexture(0.15, 0.55, 1.0, 0.025 + pulse * 0.02)
        ui.frame:SetBackdropBorderColor(0.18, 0.40 + pulse * 0.12, 0.60, 1)
    elseif mode == "casting" then
        ui.status.float:Show()
        for i = 1, 3 do
            ui.status.ripples[i]:SetAlpha(0)
        end
        local dots = string.rep(".", 1 + (math.floor(now * 2.2) % 3))
        ui.status.text:SetText(L.CASTING .. dots)
        SetBorderColor(ui.castButton.border, 0.2, 0.6 + pulse * 0.25, 1.0, 0.75)
        ui.frame.glow:SetColorTexture(0.15, 0.55, 1.0, 0.02 + pulse * 0.02)
        ui.frame:SetBackdropBorderColor(0.18, 0.40 + pulse * 0.12, 0.60, 1)
    elseif mode == "hooked" then
        local shake = math.sin(now * 28) * 2.0
        local hop = math.abs(math.sin(now * 13)) * 3.0
        ui.status.fish:ClearAllPoints()
        ui.status.fish:SetPoint("LEFT", ui.status, "LEFT", 7 + shake, hop)
        ui.status.fish:SetScale(1.0 + fastPulse * 0.16)
        ui.status.fish:Show()
        ui.status.float:Hide()
        ui.status.text:SetText(L.HOOKED)
        for i = 1, 3 do ui.status.ripples[i]:SetAlpha(0) end
        SetBorderColor(ui.castButton.border, 1.0, 0.3 + fastPulse * 0.3, 0.08, 0.8 + fastPulse * 0.2)
        ui.frame.glow:SetColorTexture(1.0, 0.12, 0.02, 0.05 + fastPulse * 0.06)
        ui.frame:SetBackdropBorderColor(0.9, 0.22 + fastPulse * 0.25, 0.08, 1)
    elseif mode == "caught" then
        local hop = math.abs(math.sin(now * 10)) * 4.0
        ui.status.fish:ClearAllPoints()
        ui.status.fish:SetPoint("LEFT", ui.status, "LEFT", 9, hop)
        ui.status.fish:SetScale(1.0 + pulse * 0.08)
        ui.status.fish:Show()
        ui.status.float:Hide()
        ui.status.text:SetText(L.CAUGHT)
        for i = 1, 3 do ui.status.ripples[i]:SetAlpha(0) end
        SetBorderColor(ui.castButton.border, 0.2, 1.0, 0.35, 1)
        ui.frame.glow:SetColorTexture(0.15, 1.0, 0.25, 0.025 + pulse * 0.03)
        ui.frame:SetBackdropBorderColor(0.2, 0.8, 0.3, 1)
    else
        ui.status.float:ClearAllPoints()
        ui.status.float:SetPoint("BOTTOMLEFT", ui.status, "BOTTOMLEFT", 8, 7)
        ui.status.float:Show()
        for i = 1, 3 do ui.status.ripples[i]:SetAlpha(0) end
        ui.frame.glow:SetColorTexture(0.2, 0.65, 1.0, 0.0)
        ui.frame:SetBackdropBorderColor(0.18, 0.25, 0.34, 1)
        SetBorderColor(ui.castButton.border, 0.2, 0.3, 0.4, 1)
    end
end

function UpdateWorldState(now)
    if not db then return end
    local bobber = _G.UnitExists and _G.UnitExists("fishing bobber")
    local channel = IsChannelingFishing()

    if bobber then
        if world.mode == "idle" then
            if world.castStart <= 0 then world.castStart = now end
            world.lastFishingAt = now
            if ns.hookWatcher and not ns.hookWatcher.active then ns.hookWatcher:Start() end
            SetMode("waiting")
        elseif world.mode == "casting" then
            world.lastFishingAt = now
            if ns.hookWatcher and not ns.hookWatcher.active then ns.hookWatcher:Start() end
            SetMode("waiting")
        end
    elseif channel then
        if world.mode == "idle" then
            world.castStart = now
            world.lastFishingAt = now
            SetMode("casting")
            if ns.hookWatcher then ns.hookWatcher:Start() end
        end
    else
        if world.mode == "casting" or world.mode == "waiting" then
            SetMode("idle")
            if ns.hookWatcher then ns.hookWatcher:Stop() end
        end
    end

    if world.mode == "caught" and (now - (world.caughtAt or now)) > 1.5 then
        SetMode("idle")
    end

    if ns.hookWatcher then
        ns.hookWatcher:Update(now)
    end
end

local function CreateCatcher()
    local c = CreateFrame("Button", "FishingBarClickCatcher", UIParent)
    c:SetAllPoints(UIParent)
    c:SetFrameStrata("LOW")
    c:SetFrameLevel(10)
    c:EnableMouse(true)
    c:SetScript("OnMouseDown", function()
        CloseFlyouts()
    end)
    c:Hide()
    return c
end

local function RestorePosition()
    local f = ui.frame
    if not f then return end
    f:ClearAllPoints()
    local ok = pcall(f.SetPoint, f, db.point or "CENTER", UIParent,
        db.relPoint or "CENTER", db.x or 0, db.y or -170)
    if not ok then
        f:SetPoint("CENTER", UIParent, "CENTER", 0, -170)
    end
end

local function CreateMiniButton()
    local b = CreateFrame("Button", "FishingBarMiniButton", UIParent)
    b:SetSize(22, 22)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(60)
    b:SetClampedToScreen(true)
    b:SetMovable(true)
    b:EnableMouse(true)
    b:RegisterForDrag("LeftButton")
    b:RegisterForClicks("LeftButtonUp")
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:GetHighlightTexture():SetAlpha(0.35)

    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints(b)
    b.bg:SetColorTexture(0.012, 0.018, 0.028, 0.96)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 3, -3)
    b.icon:SetPoint("BOTTOMRIGHT", -3, 3)
    b.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
    b.icon:SetTexture(FALLBACK_CAST_ICON)

    b.glow = b:CreateTexture(nil, "BORDER")
    b.glow:SetAllPoints(b)
    b.glow:SetColorTexture(0.2, 0.6, 1.0, 0.0)
    b.glow:SetBlendMode("ADD")

    b.border = MakeBorder(b, 1)
    SetBorderColor(b.border, 0.3, 0.5, 0.65, 1)

    b.suppressClick = false
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("FishingBar", 0.68, 0.82, 0.95)
        GameTooltip:AddLine("Click to open the toolbar.", 0.8, 0.85, 0.9)
        GameTooltip:AddLine("Drag to move this tiny button.", 0.55, 0.62, 0.7)
        if world.mode == "hooked" then
            GameTooltip:AddLine("Fish hooked! Open the bar and reel in.", 1, 0.35, 0.2)
        end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    b:SetScript("OnDragStart", function(self)
        self.suppressClick = true
        self:StartMoving()
    end)
    b:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint(1)
        if point then
            db.miniPoint, db.miniRelPoint, db.miniX, db.miniY = point, relPoint, x, y
        end
        C_Timer.After(0.18, function()
            self.suppressClick = false
        end)
    end)
    b:SetScript("OnClick", function(self)
        if self.suppressClick then return end
        RestoreBar()
    end)

    return b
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
    if ui.frame then
        x, y = ui.frame:GetCenter()
    end
    if x and y then
        mini:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
    else
        mini:SetPoint("CENTER", UIParent, "CENTER", 0, -170)
    end
end

function UpdateVisibility()
    if not ui.frame or not ui.mini then return end
    if IsCombatLockdownActive() then return end
    if not db.shown then
        ui.frame:Hide()
        ui.mini:Hide()
        CloseFlyouts()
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
    if not ui.frame or not ui.mini then return end
    if IsCombatLockdownActive() then
        if ui.frame and ui.frame.IsShown and ui.frame:IsShown() then
            Print("Cannot minimize secure buttons in combat.")
        end
        return
    end
    db.shown = true
    db.minimized = true

    -- First minimization appears where the toolbar was.  Once the tiny
    -- button has been dragged, its own saved position is kept.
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
    if IsCombatLockdownActive() then
        Print("Cannot open secure buttons in combat.")
        return
    end
    db.shown = true
    db.minimized = false
    UpdateVisibility()
end

function UpdateMiniAnimation(now)
    if not ui.mini or not ui.mini:IsShown() then return end
    local mode = world.mode
    local pulse = 0.5 + 0.5 * math.sin(now * 5.0)

    if mode == "hooked" then
        SetBorderColor(ui.mini.border, 1.0, 0.28, 0.08, 1)
        ui.mini.glow:SetColorTexture(1.0, 0.10, 0.02, 0.18 + pulse * 0.24)
        ui.mini.icon:SetVertexColor(1.0, 0.55, 0.35)
        ui.mini:SetScale(1.06 + pulse * 0.05)
    elseif mode == "waiting" or mode == "casting" then
        SetBorderColor(ui.mini.border, 0.25, 0.60 + pulse * 0.20, 1.0, 1)
        ui.mini.glow:SetColorTexture(0.15, 0.55, 1.0, 0.04 + pulse * 0.06)
        ui.mini.icon:SetVertexColor(1, 1, 1)
        ui.mini:SetScale(1)
    elseif mode == "caught" then
        SetBorderColor(ui.mini.border, 0.2, 1.0, 0.35, 1)
        ui.mini.glow:SetColorTexture(0.15, 1.0, 0.25, 0.06 + pulse * 0.08)
        ui.mini.icon:SetVertexColor(1, 1, 1)
        ui.mini:SetScale(1.02)
    else
        SetBorderColor(ui.mini.border, 0.3, 0.5, 0.65, 1)
        ui.mini.glow:SetColorTexture(0.2, 0.6, 1.0, 0.0)
        ui.mini.icon:SetVertexColor(1, 1, 1)
        ui.mini:SetScale(1)
    end
end

function CreateUI()
    if ui.frame then return end
    ui.frame = CreateMainFrame()
    ui.poleButton = ui.frame.poleButton
    ui.lureButton = ui.frame.lureButton
    ui.castButton = ui.frame.castButton
    ui.status = ui.frame.status
    ui.poleArrow = ui.frame.poleArrow
    ui.lureArrow = ui.frame.lureArrow
    ui.catcher = CreateCatcher()
    ui.mini = CreateMiniButton()
    ui.flyouts = {
        pole = CreateFlyout("pole"),
        lure = CreateFlyout("lure"),
    }

    SetupSlotTooltip(ui.poleButton, "pole")
    SetupSlotTooltip(ui.lureButton, "lure")

    ui.poleButton:HookScript("OnMouseDown", function() CloseFlyouts() end)
    ui.lureButton:HookScript("OnMouseDown", function() CloseFlyouts() end)
    ui.castButton:HookScript("OnMouseDown", function() CloseFlyouts() end)

    ui.frame:SetScale(db.scale or 1)
    RestorePosition()
    RestoreMiniPosition()
    UpdateVisibility()
end

-- Hook detection ----------------------------------------------------------
-- The client does not expose a direct "fish hooked" event.  This watcher
-- combines the two signals that are available to addons:
--   * a downward bobber movement (world position or the FishingBobber frame)
--   * the known "Fishing Hooked" sound cue
-- It is only a visual prompt; the player still clicks to reel in.
local HookWatcher = {
    active = false,
    hooked = false,
    started = 0,
    lastSample = 0,
    lastAnim = 0,
    baselineZ = nil,
    baselineYScreen = nil,
    baselineSamples = 0,
    animState = {},
    soundHooked = false,
    cooldownUntil = 0,
}

local function ScanAnimationObject(obj, watcher, depth)
    if not obj or depth > 2 then return end
    if obj.GetAnimationGroups then
        local packed = { pcall(obj.GetAnimationGroups, obj) }
        if packed[1] then
            local groups = packed[2]
            if type(groups) == "table" and #packed == 2 then
                for _, group in ipairs(groups) do
                    local name = ""
                    if group.GetName then
                        local okName, groupName = pcall(group.GetName, group)
                        if okName and groupName then name = tostring(groupName) end
                    end
                    local playing = false
                    if group.IsPlaying then
                        local okPlay, isPlaying = pcall(group.IsPlaying, group)
                        playing = okPlay and isPlaying and true or false
                    end
                    local key = tostring(obj) .. ":" .. name
                    local previous = watcher.animState[key]
                    local lower = string.lower(name)
                    if playing and not previous and (
                        string.find(lower, "splash", 1, true)
                        or string.find(lower, "bite", 1, true)
                        or string.find(lower, "hook", 1, true)
                        or string.find(lower, "catch", 1, true)
                    ) then
                        watcher:Trigger("bobber animation")
                    end
                    watcher.animState[key] = playing
                end
            end
        end
    end

    if obj.GetChildren then
        local packed = { pcall(obj.GetChildren, obj) }
        if packed[1] then
            local first = packed[2]
            if type(first) == "table" and #packed == 2 then
                for _, child in ipairs(first) do
                    ScanAnimationObject(child, watcher, depth + 1)
                end
            else
                for i = 2, #packed do
                    ScanAnimationObject(packed[i], watcher, depth + 1)
                end
            end
        end
    end
    if obj.GetRegions then
        local packed = { pcall(obj.GetRegions, obj) }
        if packed[1] then
            local first = packed[2]
            if type(first) == "table" and #packed == 2 then
                for _, region in ipairs(first) do
                    ScanAnimationObject(region, watcher, depth + 1)
                end
            else
                for i = 2, #packed do
                    ScanAnimationObject(packed[i], watcher, depth + 1)
                end
            end
        end
    end
end

function HookWatcher:InstallSoundHook()
    if self.soundHooked then return end
    self.soundHooked = true

    local function CheckSound(id)
        if not self.active or self.hooked then return end
        if type(id) == "number" and id == 3355 then
            self:Trigger("hooked sound")
        end
    end

    local ok = pcall(hooksecurefunc, "PlaySound", CheckSound)
    if not ok and _G.C_Sound and _G.C_Sound.PlaySound then
        pcall(hooksecurefunc, _G.C_Sound, "PlaySound", CheckSound)
    end

    pcall(hooksecurefunc, "PlaySoundFile", function(file)
        if not self.active or self.hooked or type(file) ~= "string" then return end
        local lower = string.lower(file)
        if string.find(lower, "fishing", 1, true)
            and (string.find(lower, "hook", 1, true)
                or string.find(lower, "bite", 1, true)
                or string.find(lower, "splash", 1, true)) then
            self:Trigger("hooked sound file")
        end
    end)
end

function HookWatcher:Start()
    if self.active then return end
    self.active = true
    self.hooked = false
    self.started = GetTime()
    self.lastSample = 0
    self.lastAnim = 0
    self.baselineZ = nil
    self.baselineYScreen = nil
    self.baselineSamples = 0
    self.animState = {}
    self.cooldownUntil = 0
    self:InstallSoundHook()
    Debug("Hook watcher armed")
end

function HookWatcher:Stop()
    self.active = false
    self.hooked = false
    self.baselineZ = nil
    self.baselineYScreen = nil
    self.baselineSamples = 0
    self.animState = {}
end

function HookWatcher:Trigger(source)
    if not self.active or self.hooked then return end
    if world.mode ~= "waiting" then return end
    if GetTime() < (self.cooldownUntil or 0) then return end

    self.hooked = true
    self.source = source
    world.hookAt = GetTime()
    SetMode("hooked")
    Debug("Hook prompt via " .. tostring(source))

    C_Timer.After(4.6, function()
        if world.mode == "hooked" and (GetTime() - (world.hookAt or 0)) >= 4.4 then
            self.active = false
            self.hooked = false
            self.cooldownUntil = GetTime() + 2
            if _G.UnitExists and _G.UnitExists("fishing bobber") then
                SetMode("waiting")
            else
                SetMode("idle")
            end
        end
    end)
end

function HookWatcher:Update(now)
    if not self.active or self.hooked then return end
    if world.mode ~= "waiting" then return end
    if (now - self.started) < 1.5 then return end
    if (now - self.lastSample) < 0.08 then return end
    self.lastSample = now

    -- World position: a hooked bobber is pulled below the surface.
    if _G.UnitPosition then
        local ok, x, y, z = pcall(_G.UnitPosition, "fishing bobber")
        if ok and z and z ~= 0 and z == z then
            if not self.baselineZ then
                self.baselineZ = z
                self.baselineSamples = 1
            elseif self.baselineSamples < 20 then
                self.baselineZ = self.baselineZ + (z - self.baselineZ) * 0.15
                self.baselineSamples = self.baselineSamples + 1
            else
                local delta = z - self.baselineZ
                if delta < -0.10 then
                    self:Trigger("bobber dip")
                else
                    self.baselineZ = self.baselineZ + (z - self.baselineZ) * 0.004
                end
            end
        end
    end

    -- The 3D bobber frame's screen position can also dip on a bite.
    local bobberFrame = _G.FishingBobber
    if bobberFrame and bobberFrame.IsShown and bobberFrame:IsShown() and bobberFrame.GetCenter then
        local ok, _, screenY = pcall(bobberFrame.GetCenter, bobberFrame)
        if ok and screenY then
            if not self.baselineYScreen then
                self.baselineYScreen = screenY
            else
                local delta = screenY - self.baselineYScreen
                if delta < -4 then
                    self:Trigger("bobber screen dip")
                else
                    self.baselineYScreen = self.baselineYScreen + delta * 0.01
                end
            end
        end
    end

    -- Some clients expose the bobber's model animations.  Trigger on a new
    -- splash/bite/hook animation after the line has settled.
    if (now - (self.lastAnim or 0)) > 0.20 then
        self.lastAnim = now
        if bobberFrame then
            ScanAnimationObject(bobberFrame, self, 0)
        end
    end
end

ns.hookWatcher = HookWatcher

-- Events ------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("PLAYER_LEAVING_WORLD")
eventFrame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
eventFrame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
eventFrame:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
eventFrame:RegisterEvent("UNIT_SPELLCAST_FAILED")
eventFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
eventFrame:RegisterEvent("UNIT_INVENTORY_CHANGED")
eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
eventFrame:RegisterEvent("PLAYER_DEAD")
eventFrame:RegisterEvent("PLAYER_STARTED_MOVING")
pcall(eventFrame.RegisterEvent, eventFrame, "UNIT_SPELLCAST_CHANNEL_UPDATE")
pcall(eventFrame.RegisterEvent, eventFrame, "LOOT_READY")

local function OnFishingChannelStart()
    world.castStart = GetTime()
    world.lastFishingAt = world.castStart
    SetMode("casting")
    ns.hookWatcher:Start()
end

local function OnFishingChannelStop()
    if world.mode ~= "caught" then
        SetMode("idle")
    end
    ns.hookWatcher:Stop()
    QueueScan(0.45)
end

local function OnLootEvent()
    local now = GetTime()
    local recent = world.lastFishingAt and (now - world.lastFishingAt < 30)
    if not recent then return end
    local isFishing = true
    if _G.IsFishingLoot then
        local ok, result = pcall(_G.IsFishingLoot)
        if ok and result ~= nil then isFishing = result and true or false end
    end
    if not isFishing then return end

    SetMode("caught")
    world.caughtAt = now
    ns.hookWatcher:Stop()
    QueueScan(0.35)
    C_Timer.After(1.6, function()
        if world.mode == "caught" and (GetTime() - (world.caughtAt or 0)) >= 1.5 then
            SetMode("idle")
        end
    end)
end

eventFrame:SetScript("OnEvent", function(self, event, arg1, arg2, arg3)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        FishingBarDB = FishingBarDB or {}
        db = FishingBarDB
        CopyDefaults()
        debugOn = db.debug and true or false
        CreateUI()
        ScanGear()
        self:UnregisterEvent("ADDON_LOADED")
        return
    end

    if not db then return end

    if event == "PLAYER_LOGIN" then
        if ui.frame then
            UpdateDisplay()
            QueueScan(0.6)
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        world.mode = "idle"
        world.castStart = 0
        world.lastFishingAt = nil
        world.caughtAt = 0
        ns.hookWatcher:Stop()
        CloseFlyouts()
        QueueScan(0.6)
        if ui.frame then UpdateDisplay() end
    elseif event == "PLAYER_LEAVING_WORLD" then
        CloseFlyouts()
        ns.hookWatcher:Stop()
    elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
        if arg1 and arg1 ~= "player" then return end
        if IsFishingSpell(nil, arg3) then
            OnFishingChannelStart()
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        if arg1 and arg1 ~= "player" then return end
        if IsFishingSpell(nil, arg3)
            or world.mode == "casting"
            or world.mode == "waiting"
            or world.mode == "hooked" then
            OnFishingChannelStop()
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_UPDATE" then
        if arg1 and arg1 ~= "player" then return end
        if IsFishingSpell(nil, arg3) and world.mode == "idle" then
            OnFishingChannelStart()
        end
    elseif event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED" then
        if arg1 and arg1 ~= "player" then return end
        if IsFishingSpell(nil, arg3) or world.mode == "casting" or world.mode == "waiting" then
            SetMode("idle")
            ns.hookWatcher:Stop()
        end
    elseif event == "LOOT_OPENED" or event == "LOOT_READY" then
        OnLootEvent()
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        QueueScan(0.20)
    elseif event == "BAG_UPDATE_DELAYED" then
        QueueScan(0.40)
    elseif event == "UNIT_INVENTORY_CHANGED" then
        if not arg1 or arg1 == "player" then
            QueueScan(0.35)
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        CloseFlyouts()
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingSecure then UpdateSecure() end
        if pendingScan then
            pendingScan = false
            ScanGear()
        end
    elseif event == "PLAYER_DEAD" then
        SetMode("idle")
        ns.hookWatcher:Stop()
    elseif event == "PLAYER_STARTED_MOVING" then
        -- Let the poll decide; moving does not always cancel fishing.
    end
end)

local function OnUpdate(self, elapsed)
    local now = GetTime()
    if now - (world.lastPoll or 0) >= 0.15 then
        world.lastPoll = now
        UpdateWorldState(now)
        if world.mode == "waiting" or world.mode == "casting" then
            ui.status.timer:SetText(FormatClock(now - (world.castStart or now)))
        end
        if now - (world.lastLurePoll or 0) >= 0.5 then
            world.lastLurePoll = now
            UpdateLureTimerDisplay()
        end
    end
    UpdateAnimations(now)
end

-- Slash commands -----------------------------------------------------------
function Print(msg)
    print("|cff66ccffFishingBar:|r " .. tostring(msg))
end

local function ResetPosition()
    if IsCombatLockdownActive() then
        Print("Cannot reset secure buttons in combat.")
        return
    end
    db.point = "CENTER"
    db.relPoint = "CENTER"
    db.x = 0
    db.y = -170
    db.scale = 1
    db.miniPoint = nil
    db.miniRelPoint = nil
    db.miniX = nil
    db.miniY = nil
    if ui.frame then
        ui.frame:SetScale(1)
        RestorePosition()
    end
    if ui.mini then
        RestoreMiniPosition()
    end
end

local function ShowHelp()
    Print("commands:")
    Print("  /fishbar - show or hide")
    Print("  /fishbar show | hide")
    Print("  /fishbar minimize | expand")
    Print("  /fishbar lock | unlock")
    Print("  /fishbar reset - center and reset scale")
    Print("  /fishbar scale 1.0")
    Print("  /fishbar scan - rescan bags")
    Print("  /fishbar debug - toggle debug messages")
    Print("  /fishbar testhook - preview the hooked animation")
end

local function HandleSlash(msg)
    if not db then return end
    msg = string.lower((msg or ""):match("^%s*(.-)%s*$"))
    local cmd, rest = msg:match("^(%S*)%s*(.*)$")

    if cmd == "" then
        if IsCombatLockdownActive() then
            Print("Cannot toggle secure buttons in combat.")
            return
        end
        db.shown = not db.shown
        UpdateVisibility()
    elseif cmd == "show" then
        RestoreBar()
    elseif cmd == "hide" then
        if IsCombatLockdownActive() then
            Print("Cannot hide secure buttons in combat.")
            return
        end
        db.shown = false
        UpdateVisibility()
    elseif cmd == "minimize" or cmd == "mini" then
        MinimizeBar()
    elseif cmd == "expand" or cmd == "restore" then
        RestoreBar()
    elseif cmd == "lock" then
        db.locked = true
        Print("Toolbar locked.")
    elseif cmd == "unlock" then
        db.locked = false
        Print("Toolbar unlocked. Drag the title bar to move it.")
    elseif cmd == "reset" then
        db.minimized = false
        ResetPosition()
        UpdateVisibility()
        Print("Position reset.")
    elseif cmd == "scale" then
        local value = tonumber(rest)
        if value and IsCombatLockdownActive() then
            Print("Cannot scale secure buttons in combat.")
        elseif value then
            value = math.max(0.65, math.min(1.6, value))
            db.scale = value
            ui.frame:SetScale(value)
            Print(("Scale set to %.2f"):format(value))
        else
            Print("Usage: /fishbar scale 0.65-1.60")
        end
    elseif cmd == "scan" then
        ScanGear()
        Print("Bags rescanned.")
    elseif cmd == "debug" then
        db.debug = not db.debug
        debugOn = db.debug and true or false
        Print("Debug " .. (debugOn and "on" or "off"))
    elseif cmd == "testhook" then
        world.mode = "waiting"
        world.castStart = GetTime()
        ns.hookWatcher.active = true
        ns.hookWatcher.hooked = false
        ns.hookWatcher.cooldownUntil = 0
        ns.hookWatcher:Trigger("test")
    elseif cmd == "help" then
        ShowHelp()
    else
        ShowHelp()
    end
end

SLASH_FISHINGBAR1 = "/fishbar"
SLASH_FISHINGBAR2 = "/fbar"
SlashCmdList["FISHINGBAR"] = HandleSlash

-- Set up the fishing spell name used by tooltip matching and channel checks.
do
    local spellInfo
    if _G.C_Spell and _G.C_Spell.GetSpellInfo then
        local ok, info = pcall(_G.C_Spell.GetSpellInfo, 7620)
        if ok then spellInfo = info end
    end
    if type(spellInfo) == "table" and spellInfo.name then
        fishingSpellName = spellInfo.name
    elseif type(spellInfo) == "string" then
        fishingSpellName = spellInfo
    elseif _G.GetSpellInfo then
        local name = _G.GetSpellInfo(7620)
        if name then fishingSpellName = name end
    end
end

-- The UI's OnUpdate is installed after the frame exists.
local originalCreateUI = CreateUI
CreateUI = function()
    originalCreateUI()
    if ui.frame and ui.frame.fishingBarUpdateHooked ~= true then
        ui.frame.fishingBarUpdateHooked = true
        ui.frame:SetScript("OnUpdate", OnUpdate)
    end
    if ui.mini and ui.mini.fishingBarUpdateHooked ~= true then
        ui.mini.fishingBarUpdateHooked = true
        ui.mini:SetScript("OnUpdate", OnUpdate)
    end
end





