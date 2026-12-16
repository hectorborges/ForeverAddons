-- Modified for Forever Addons on 2026-12-15 to show Arcane Salvager and net auction estimates.
---@class DisenchantBuddy
local DisenchantBuddy = select(2, ...)

local GetItemInfo = C_Item.GetItemInfo or GetItemInfo

local L = DisenchantBuddy.L
local GetTooltipLineData = DisenchantBuddy.GetTooltipLineData

-- "Standard"/"Good" are Classic-only aliases for quality 1/2; clients that identify as
-- WOW_PROJECT_MAINLINE only define the retail names "Common"/"Uncommon" for the same values.
local QUALITY_STANDARD = Enum.ItemQuality.Standard or Enum.ItemQuality.Common
local QUALITY_GOOD = Enum.ItemQuality.Good or Enum.ItemQuality.Uncommon

-- Forever estimate: one extra dust or essence on a successful bonus roll.
-- Use the addon's material keys so this works with localized item names.
local salvagerMaterials = {}
if DisenchantBuddy.IsForever then
    for key, itemId in pairs(DisenchantBuddy.Materials) do
        if key:match("_DUST$") or key:match("_ESSENCE$") then
            salvagerMaterials[itemId] = true
        end
    end
end

local function formatAverage(value)
    if DisenchantBuddy.IsForever then
        -- Keep the denominations visible even when a small gold icon blends
        -- into the tooltip background. Round only the final copper value.
        local copper = math.floor(value + 0.5)
        local gold = math.floor(copper / 10000)
        local amount = ("%ds %02dc"):format(math.floor(copper / 100) % 100, copper % 100)
        if gold > 0 then amount = ("%dg "):format(gold) .. amount end
        return "Ø " .. HIGHLIGHT_FONT_COLOR_CODE .. amount .. "|r"
    end
    return "Ø " .. HIGHLIGHT_FONT_COLOR_CODE .. DisenchantBuddy.FormatCoin(math.floor(value + 0.5), 12) .. "|r"
end

local function addForeverValues(tooltip, itemLink, base, eligible, complete)
    if not complete then
        tooltip:AddLine("Incomplete material prices. DE value unknown.", 1, 0.75, 0.3)
        return
    end
    -- Optional, read-only integration. The material prices above remain the
    -- inputs for all Buddy totals even if the two price books disagree.
    local api = _G.SalvageDealsAPI
    local settings = api and api.Settings and api.Settings() or {}
    local cut = tonumber(settings.cut) or 0.05
    local chance = tonumber(settings.salvagerBonus) or 0.5
    local boosted = base + eligible * chance
    local useBonus = eligible > 0 and chance > 0 and settings.salvager ~= false
    local net = (useBonus and boosted or base) * (1 - cut)
    tooltip:AddDoubleLine("Base DE (gross)", formatAverage(base))
    if eligible > 0 and chance > 0 then
        tooltip:AddDoubleLine(("|cffbd99ffArcane Salvager %g%% (gross)|r"):format(chance * 100),
            formatAverage(boosted))
    end
    tooltip:AddDoubleLine(("|cff85e9ff%s net after %g%% AH|r"):format(
        useBonus and "Salvager" or "Base", cut * 100), formatAverage(net))

    -- Show an actual disagreement separately. Never substitute the price
    -- of the equipment or apply the auction cut to an already-net value.
    local model = api and api.Model
    local id = type(itemLink) == "string" and itemLink:match("item:(%d+)")
    if id and model and model.RowByKey then
        local row = model:RowByKey("buy:" .. id)
        if row and row.de and row.de.complete and row.deNet
            and math.floor(row.deNet + 0.5) ~= math.floor(net + 0.5) then
            tooltip:AddDoubleLine("|cffffc24dSalvage Deals net (check prices)|r", formatAverage(row.deNet))
        end
    end
end

---@param quality number
---@param classId number
---@param itemLevel number
---@return DisenchantResult|nil
function DisenchantBuddy.GetDisenchantResults(quality, classId, itemLevel)
    if quality == QUALITY_GOOD then
        if classId == Enum.ItemClass.Weapon then
            return DisenchantBuddy.GetMaterialsForUncommonWeapons(itemLevel)
        else
            return DisenchantBuddy.GetMaterialsForUncommonArmor(itemLevel)
        end
    elseif quality == Enum.ItemQuality.Rare then
        return DisenchantBuddy.GetMaterialsForRareItem(itemLevel)
    elseif quality == Enum.ItemQuality.Epic then
        return DisenchantBuddy.GetMaterialsForEpicItem(itemLevel)
    end
    return nil
end

---@param tooltip GameTooltip
---@param itemLink string
function DisenchantBuddy.AddDisenchantInfo(tooltip, itemLink)
    local _, _, quality, itemLevel, _, _, _, _, _, _, _, classId = GetItemInfo(itemLink)

    if quality == Enum.ItemQuality.Poor or
        quality == QUALITY_STANDARD or
        (classId ~= Enum.ItemClass.Armor and classId ~= Enum.ItemClass.Weapon) then
        return
    end

    if quality == Enum.ItemQuality.Legendary then
        tooltip:AddLine(ITEM_DISENCHANT_NOT_DISENCHANTABLE)
        tooltip:Show()
        return
    end

    local disenchantResults = DisenchantBuddy.GetDisenchantResults(quality, classId, itemLevel)

    if (not disenchantResults) then
        -- No disenchant results for this item, e.g. itemLevel too high
        return
    end

    local itemsLoaded = 0
    local totalItems = #disenchantResults
    ---@type TooltipLineData[]
    local lines = {}

    local averageValue = 0
    local eligibleValue, complete = 0, true
    for i = 1, totalItems do
        ---@type DisenchantResult
        local result = disenchantResults[i]
        local item = Item:CreateFromItemID(result.itemId)
        item:ContinueOnItemLoad(function()
            lines[i] = GetTooltipLineData(item, result)
            if (lines[i].auctionValue or 0) > 0 then
                local weightedUnit = lines[i].auctionValue * result.probability / 100
                averageValue = averageValue + weightedUnit * ((result.minQuantity + result.maxQuantity) / 2)
                if quality == QUALITY_GOOD and salvagerMaterials[result.itemId] then
                    eligibleValue = eligibleValue + weightedUnit
                end
            else
                complete = false
            end

            itemsLoaded = itemsLoaded + 1
            if itemsLoaded == totalItems then
                tooltip:AddLine(L["Disenchant results:"])
                for j = 1, totalItems do
                    local line = lines[j]
                    tooltip:AddDoubleLine(line.left, line.right)
                end

                if averageValue > 0 and DisenchantBuddy.IsSettingEnabled("ShowAveragePrice") then
                    if DisenchantBuddy.IsForever then
                        addForeverValues(tooltip, itemLink, averageValue, eligibleValue, complete)
                    else
                        tooltip:AddDoubleLine(" ", formatAverage(averageValue))
                    end
                end
                tooltip:Show()
            end
        end)
    end
end
