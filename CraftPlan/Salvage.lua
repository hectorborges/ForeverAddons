--[[----------------------------------------------------------------------------
CraftPlan - disenchanting the crafted item.

A small companion window for the item the current plan produces. It answers
three questions while the batch is being broken down:

    * how many are in the bags,
    * how many more crafts the materials the plan counts would cover,
    * what those extra crafts are worth once disenchanted, priced from the
      auction house's current listings for the materials this item really
      produces,

and it shows a fill bar for the disenchant in progress, because the cast is a
long one and the window's button is what starts it.

The cast has to be a secure action button: "Disenchant" is a protected spell, so
addon code cannot call it directly. The button is given a macro of

    /cast Disenchant
    /use <bag> <slot>

and the player's click runs it. Everything about a secure button is protected in
combat - creating it, hiding its frame, changing its attributes - so the window
simply stays out of the way until combat ends.

What a disenchant produced is learned, not guessed. The cast is the anchor, the
client's own "You receive loot:" line says exactly what came out and how much,
and a bag diff is only the fallback for a client that does not report either.
Averaged over every disenchant watched, that is what prices the extra crafts;
the count of disenchants behind the average is shown in the tooltip so the
number never pretends to be more precise than it is.

Prices are the auction house's own - this client has no price feed - but the scan
that produced them is remembered across reloads, per faction, with the time it
was taken. Missing prices are reported as missing, never guessed, and every
figure says how old the price behind it is.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Salvage = {}
ns.Salvage = Salvage

local DISENCHANT_SPELL = 13262

local WIDTH = 280
local TOP_H = 92             -- title bar and the item header
local BOTTOM_H = 90          -- cast bar, status line and the buttons
local EST_GAP = 6            -- between the header rule and the value block
local EST_HEAD = 24          -- the value block's caption line
local VALUE_ROW_HEIGHT = 18
local MAX_VALUE_ROWS = 4
local EST_TOTAL_H = 132      -- inventory, auction proceeds and wallet totals

local COLOR_RED = { 0.98, 0.42, 0.38 }
local COLOR_GREEN = { 0.42, 0.91, 0.55 }
local COLOR_AMBER = { 1.0, 0.78, 0.28 }
local COLOR_CYAN = { 0.45, 0.86, 1.0 }
local COLOR_GOLD = { 1.0, 0.84, 0.30 }
local COLOR_DIM = { 0.58, 0.58, 0.62 }
local COLOR_TEXT = { 1, 0.92, 0.78 }

local frame, itemIcon, nameText, countText, craftText, headerHit
local estimateHeader, estimateHint, valueHit
local earnedLabel, earnedText, totalLabel, totalText
local remainingLabel, remainingText, inventoryLabel, inventoryText
local activeLabel, activeText, soldLabel, soldText
local walletLabel, walletText, projectedLabel, projectedText
local valueRows = {}
local castBar, castFill, statusText, castButton

local lastCount = {}

--- Materials this session's disenchants actually produced, per source item:
--- { [sourceItemID] = { [resultItemID] = amount } }.  This is the "already
--- disenchanted" side of the value block, so it only ever goes up.
Salvage.earned = {}

local function InCombat()
    if InCombatLockdown then
        local ok, value = pcall(InCombatLockdown)
        if ok then return value and true or false end
    end
    return IsInCombat and IsInCombat() or false
end

local function Font(parent, template, point, x, y, width, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", template)
    fs:SetPoint(point, x, y)
    if width then fs:SetWidth(width) end
    if justify then fs:SetJustifyH(justify) end
    fs:SetWordWrap(false)
    return fs
end

local function SetColor(fontString, color)
    fontString:SetTextColor(color[1], color[2], color[3])
end

--[[----------------------------------------------------------------------------
Which spell is on screen?

Disenchant is 13262 on every client we have seen, but a custom server can
renumber it, so the spelled name is the second opinion everywhere.
----------------------------------------------------------------------------]]--

local function SpellName(id)
    if C_Spell and C_Spell.GetSpellName then
        local name = C_Spell.GetSpellName(id)
        if name then return name end
    end
    if GetSpellInfo then return GetSpellInfo(id) end
end

local function IsDisenchantSpell(spellID)
    if not spellID then return false end
    if spellID == DISENCHANT_SPELL then return true end
    local wanted = SpellName(DISENCHANT_SPELL)
    return wanted ~= nil and SpellName(spellID) == wanted
end

--- A cast as the client reports it, or nil. Channel forms are included because
--- a server may implement disenchanting as one.
local function PlayerCast()
    if type(_G.UnitCastingInfo) == "function" then
        local ok, name, _, _, startTime, endTime, _, _, _, spellID =
            pcall(_G.UnitCastingInfo, "player")
        if ok and type(name) == "string" then
            return { name = name, startTime = startTime, endTime = endTime,
                spellID = spellID, channel = false }
        end
    end

    if type(_G.UnitChannelInfo) == "function" then
        local ok, name, _, _, startTime, endTime, _, _, spellID =
            pcall(_G.UnitChannelInfo, "player")
        if ok and type(name) == "string" then
            return { name = name, startTime = startTime, endTime = endTime,
                spellID = spellID, channel = true }
        end
    end

    return nil
end

--- Cast times are milliseconds on this client, seconds on some builds. Anything
--- far ahead of the game clock can only be milliseconds.
local function NormalizeTime(value, reference)
    if type(value) ~= "number" then return nil end
    if value > reference + 60 then return value / 1000 end
    return value
end

function Salvage:IsDisenchantCast(name, spellID)
    if type(spellID) == "number" and IsDisenchantSpell(spellID) then return true end
    if type(name) ~= "string" then return false end
    local wanted = SpellName(DISENCHANT_SPELL) or "Disenchant"
    if wanted and name == wanted then return true end
    return name:lower():find("disenchant", 1, true) ~= nil
end

--- Fill fraction for the disenchant in progress, or nil when there is none.
function Salvage:CastProgress()
    local cast = PlayerCast()
    if not cast then return nil end
    if not self:IsDisenchantCast(cast.name, cast.spellID) then return nil end

    local now = GetTime()
    local startTime = NormalizeTime(cast.startTime, now)
    local endTime = NormalizeTime(cast.endTime, now)

    -- No usable timing: an unknown-length bar beats a stuck empty one.
    if not startTime or not endTime or endTime <= startTime then
        return { progress = 1 }
    end

    local progress = (now - startTime) / (endTime - startTime)
    if progress < 0 then progress = 0 elseif progress > 1 then progress = 1 end
    if cast.channel then progress = 1 - progress end
    return { progress = progress }
end

--[[----------------------------------------------------------------------------
Item knowledge
----------------------------------------------------------------------------]]--

function Salvage:OutputItemID()
    local recipeID = ns:SelectedRecipeID()
    local known = ns.KnownPlan and ns:KnownPlan() or nil

    if recipeID then
        local bill = ns.Bill:Build(recipeID, 1)
        if bill and bill.outputItemID then return bill.outputItemID end

        if known and known.recipeID == recipeID and known.outputItemID then
            return known.outputItemID
        end

        -- Not every schematic carries the output id, so fall back to the
        -- recipe's output link, which is what the tooltip uses.
        if C_TradeSkillUI and C_TradeSkillUI.GetRecipeItemLink then
            local ok, link = pcall(C_TradeSkillUI.GetRecipeItemLink, recipeID)
            if ok and type(link) == "string" then
                local itemID = tonumber(link:match("item:(%d+)"))
                if itemID then return itemID end
            end
        end
        return nil
    end

    -- Nothing selected this session: the remembered plan is still the plan.
    if known then return known.outputItemID end
    return nil
end

function Salvage:ItemInfo(itemID)
    if not itemID then return nil end

    local info = {}

    if GetItemInfo then
        local ok, details = pcall(function() return { GetItemInfo(itemID) } end)
        if ok and details and details[1] then
            info.name = details[1]
            info.link = details[2]
            info.quality = details[3]
            info.classID = tonumber(details[12]) or details[12]
            info.subclassID = tonumber(details[13]) or details[13]
            info.subclassName = details[7]
            info.icon = details[10]
        end
    end

    -- Instant info answers for class, subclass and icon even before the item's
    -- own data has been loaded.  It is also the reliable class source here:
    -- GetItemInfo's older field layouts can put the type string where the
    -- numeric class ID is expected.
    if C_Item and C_Item.GetItemInfoInstant then
        local ok, _, _, _, _, icon, classID, subclassID =
            pcall(C_Item.GetItemInfoInstant, itemID)
        if ok then
            info.icon = info.icon or icon
            if classID then info.classID = tonumber(classID) or classID end
            if subclassID then info.subclassID = tonumber(subclassID) or subclassID end
        end
    end

    if not info.quality and C_Item and C_Item.GetItemQualityByID then
        local ok, quality = pcall(C_Item.GetItemQualityByID, itemID)
        if ok then info.quality = quality end
    end

    if not info.name and C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end

    if not info.name and not info.classID then return nil end
    info.name = info.name or ns:ItemName(itemID)
    return info
end

--- Disenchantable means green or better, weapon or armour.
function Salvage:IsDisenchantable(info)
    if not info then return false end
    if (info.quality or 0) < 2 then return false end
    if ns.Disenchant and ns.Disenchant.IsWand and ns.Disenchant:IsWand(info) then return false end
    return info.classID == 2 or info.classID == 4
end

function Salvage:HasEnchanting()
    if self.enchanting ~= nil then return self.enchanting end

    local known = false
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    if C_SpellBook then
        for _, key in ipairs({ "IsSpellKnown", "IsSpellInSpellBook" }) do
            if type(C_SpellBook[key]) == "function" then
                local ok, value = pcall(C_SpellBook[key], DISENCHANT_SPELL, bank)
                if ok and value then known = true; break end
            end
        end
    end
    if not known and IsSpellKnown then
        local ok, value = pcall(IsSpellKnown, DISENCHANT_SPELL)
        if ok and value then known = true end
    end

    if not known then
        local wanted = SpellName(DISENCHANT_SPELL)
        if wanted then
            for index = 1, 200 do
                local spellName
                if C_SpellBook and C_SpellBook.GetSpellBookItemName and Enum and Enum.SpellBookSpellBank then
                    local ok, value = pcall(C_SpellBook.GetSpellBookItemName, index, Enum.SpellBookSpellBank.Player)
                    if ok then spellName = value end
                elseif GetSpellBookItemName then
                    local ok, value = pcall(GetSpellBookItemName, index, "spell")
                    if ok then spellName = value end
                end
                if not spellName then break end
                if spellName == wanted then
                    known = true
                    break
                end
            end
        end
    end

    self.enchanting = known
    return known
end

--[[----------------------------------------------------------------------------
Bags
----------------------------------------------------------------------------]]--

local function BagSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        local ok, value = pcall(C_Container.GetContainerNumSlots, bag)
        if ok then return value or 0 end
    elseif GetContainerNumSlots then
        local ok, value = pcall(GetContainerNumSlots, bag)
        if ok then return value or 0 end
    end
    return 0
end

local function CarriedBags()
    local equipped = NUM_BAG_SLOTS or 4
    local reagent = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag
    local bag = -1
    return function()
        bag = bag + 1
        if bag <= equipped then return bag end
        if bag == equipped + 1 and reagent and reagent > equipped then return reagent end
    end
end

local function BagItem(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local ok, value = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if ok then return value end
    elseif type(GetContainerItemInfo) == "function" then
        local ok, _, count, _, _, _, _, link = pcall(GetContainerItemInfo, bag, slot)
        local itemID = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if ok and itemID then return { itemID = itemID, stackCount = count } end
    end
    return nil
end

--- Total in bags, plus the first bag/slot holding one.
function Salvage:ScanBags(itemID)
    local total, firstBag, firstSlot = 0, nil, nil
    if not itemID then return 0 end

    for bag in CarriedBags() do
        local slots = BagSlots(bag)
        for slot = 1, slots do
            local info = BagItem(bag, slot)
            if info and info.itemID == itemID then
                total = total + (info.stackCount or 1)
                if not firstBag then
                    firstBag, firstSlot = bag, slot
                end
            end
        end
    end

    return total, firstBag, firstSlot
end

--- Every item in the bags and how many of it: the baseline for learning what a
--- disenchant actually produced.
function Salvage:BagSnapshot(targetID)
    local counts, targetBag, targetSlot = {}, nil, nil
    for bag in CarriedBags() do
        local slots = BagSlots(bag)
        for slot = 1, slots do
            local info = BagItem(bag, slot)
            if info and info.itemID then
                counts[info.itemID] = (counts[info.itemID] or 0) + (info.stackCount or 1)
                if targetID == info.itemID and not targetBag then
                    targetBag, targetSlot = bag, slot
                end
            end
        end
    end
    return counts, targetBag, targetSlot
end

--[[----------------------------------------------------------------------------
What a disenchant produced

A book per source item: how many disenchants were watched (n) and the total of
each material they made.  Kept apart from Sell's cumulative deResults, which
only needs to know *which* items appeared, because an average needs the count.
----------------------------------------------------------------------------]]--

function Salvage:Stats(sourceItemID)
    if type(sourceItemID) ~= "number" then return nil end

    local db = ns:DB()
    if type(db.deStats) ~= "table" then db.deStats = {} end

    local entry = db.deStats[sourceItemID]
    if type(entry) ~= "table" then
        entry = { n = 0, items = {} }
        db.deStats[sourceItemID] = entry
    end
    if type(entry.items) ~= "table" then entry.items = {} end
    return entry
end

--- Remove old totals that were read from unrelated self-loot before the
--- material filter existed.  This cleans saved data as well as the live view,
--- so old armour / gems / leather cannot come back through the Sell window or
--- a later average.
function Salvage:PruneLearned()
    local db = ns:DB()
    if type(db.deStats) == "table" then
        local empty = {}
        for sourceItemID, entry in pairs(db.deStats) do
            if type(entry) == "table" then
                local items = type(entry.items) == "table" and entry.items or {}
                for itemID in pairs(items) do
                    if not self:IsAllowedResult(sourceItemID, itemID) then
                        items[itemID] = nil
                    end
                end
                if next(items) == nil then empty[#empty + 1] = sourceItemID end
            else
                empty[#empty + 1] = sourceItemID
            end
        end
        for _, sourceItemID in ipairs(empty) do db.deStats[sourceItemID] = nil end
    end

    if ns.Sell and type(db.deResults) == "table" then
        local empty = {}
        for sourceItemID, list in pairs(db.deResults) do
            if type(list) ~= "table" then
                empty[#empty + 1] = sourceItemID
            else
                for itemID in pairs(list) do
                    if not self:IsAllowedResult(sourceItemID, itemID) then
                        list[itemID] = nil
                    end
                end
                if next(list) == nil then empty[#empty + 1] = sourceItemID end
            end
        end
        for _, sourceItemID in ipairs(empty) do db.deResults[sourceItemID] = nil end
    end
end

--- What earlier disenchants recorded, as a starting point.
--
-- The sell window's cumulative table knows which materials this item breaks into
-- and in what proportion, but it never recorded how many disenchants those
-- totals came from.  The busiest material is therefore taken as one per
-- disenchant: that cannot overstate a one-per-disenchant material, only
-- understate a two-per-disenchant one, and the first measured disenchant
-- replaces the guess entirely.
function Salvage:LegacyYield(sourceItemID)
    local learned = ns.Sell and ns.Sell.Learned and ns.Sell:Learned(sourceItemID) or nil
    if type(learned) ~= "table" then return nil, 0 end

    local excluded = self:ReagentSet()
    local amounts, biggest = {}, 0

    for itemID, amount in pairs(learned) do
        if type(itemID) == "number" and type(amount) == "number" and amount > 0
            and not excluded[itemID]
            and self:IsAllowedResult(sourceItemID, itemID) then
            amounts[itemID] = amount
            if amount > biggest then biggest = amount end
        end
    end
    if biggest <= 0 then return nil, 0 end

    local average = {}
    for itemID, amount in pairs(amounts) do
        average[itemID] = amount / biggest
    end
    return average, biggest
end

--- Average materials per disenchant for this source.
-- @return average(table) or nil, samples(number), provisional(boolean)
function Salvage:AverageYield(sourceItemID)
    local stats = self:Stats(sourceItemID)
    local samples = stats and tonumber(stats.n) or 0

    if samples and samples > 0 then
        local average = {}
        local allowed = ns.Disenchant and ns.Disenchant.AllowedMaterials
            and ns.Disenchant:AllowedMaterials(sourceItemID) or nil
        for itemID, total in pairs(stats.items or {}) do
            if type(itemID) == "number" and type(total) == "number" and total > 0
                and self:IsDisenchantMaterial(itemID)
                and (not allowed or allowed[itemID] == true) then
                average[itemID] = total / samples
            end
        end
        if next(average) ~= nil then return average, samples, false end
    end

    -- Nothing measured yet, so stand on what was recorded before the addon
    -- started counting.
    local average, inferred = self:LegacyYield(sourceItemID)
    if average then return average, inferred, true end
    return nil, 0, false
end

--- Records one observed disenchant.  `results` is itemID -> amount.
function Salvage:RecordDisenchant(sourceItemID, results)
    if type(sourceItemID) ~= "number" or type(results) ~= "table" then return end

    local filtered = {}
    for itemID, amount in pairs(results) do
        if type(itemID) == "number" and type(amount) == "number" and amount > 0
            and self:IsAllowedResult(sourceItemID, itemID) then
            filtered[itemID] = amount
        end
    end
    if next(filtered) == nil then return end

    local stats = self:Stats(sourceItemID)
    if not stats then return end

    -- What the batch has produced so far, in actual materials: this is the
    -- "already disenchanted" side of the two prices, and it only goes up.
    local earned = self.earned[sourceItemID]
    if not earned then
        earned = {}
        self.earned[sourceItemID] = earned
    end

    stats.n = (tonumber(stats.n) or 0) + 1
    for itemID, amount in pairs(filtered) do
        stats.items[itemID] = (stats.items[itemID] or 0) + amount
        earned[itemID] = (earned[itemID] or 0) + amount
        -- Still tell the sell window, which lists what really came out.
        if ns.Sell and ns.Sell.RecordLearned then
            ns.Sell:RecordLearned(sourceItemID, itemID, amount)
        end
    end

    self:Refresh()
end

--[[----------------------------------------------------------------------------
Loot lines

The client announces a disenchant's materials as ordinary self-loot:

    You receive loot: [Vision Dust]x2.

That is the exact answer, so it wins over the bag diff.  The format strings are
localised, so the pattern is built from the client's own LOOT_ITEM_SELF copy.
----------------------------------------------------------------------------]]--

local lootPatterns

local function LootPatterns()
    if lootPatterns then return lootPatterns end
    lootPatterns = {}

    for _, name in ipairs({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF_MULTIPLE",
        "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF" }) do
        local template = _G[name]
        if type(template) == "string" and template ~= "" then
            local pattern = template:gsub("%%[12]%$([sd])", "%%%1")
            pattern = pattern:gsub("%%s", "\1"):gsub("%%d", "\2")
            pattern = pattern:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
            pattern = pattern:gsub("\1", ".+"):gsub("\2", "(%%d+)")
            lootPatterns[#lootPatterns + 1] = "^" .. pattern .. "$"
        end
    end
    return lootPatterns
end

--- itemID, amount for a self-loot line, or nil.
function Salvage:ParseLoot(message)
    if type(message) ~= "string" then return nil end

    local matched, quantity
    for _, pattern in ipairs(LootPatterns()) do
        local match = message:match(pattern)
        if match then
            matched = true
            quantity = tonumber(match)
            break
        end
    end

    if not matched then
        -- A client without the global format string still sends a link; require
        -- both the wording and a real link so no other chat can pass.
        if not message:find("item:", 1, true) then return nil end
        if not message:find("receive loot", 1, true) then return nil end
    end

    local itemID = tonumber(message:match("item:(%d+)"))
    if not itemID then return nil end

    local tail = message:match("|h|r(.-)%.?$") or ""
    local amount = quantity or tonumber(tail:match("x(%d+)")) or 1
    return itemID, math.max(1, amount)
end

--[[----------------------------------------------------------------------------
Counting a disenchant
----------------------------------------------------------------------------]]--

--- Item IDs the plan itself consumes: crafting and collecting the post move
--- those through the bags, and the bag fallback must not read that as a
--- disenchant's yield (which is exactly how the old table filled up with the
--- recipe's own leather and gems).
function Salvage:ReagentSet()
    local set = {}
    local bill = self:PerCraftBill()
    if not bill then return set end

    for _, entry in ipairs(bill.entries or {}) do
        for _, itemID in ipairs(entry.itemIDs or {}) do
            if type(itemID) == "number" then set[itemID] = true end
        end
        if type(entry.itemID) == "number" then set[entry.itemID] = true end
    end
    return set
end

--- True only for something that can actually be disenchant loot: a known
--- enchanting material, or a trade good in the Enchanting subclass.  This is
--- deliberately narrower than "trade good": gems, leather and herbs are trade
--- goods too, and they are exactly what polluted the learned table when they
--- were looted near a disenchant.
function Salvage:IsDisenchantMaterial(itemID)
    itemID = tonumber(itemID)
    if not itemID then return false end
    if ns.Disenchant and ns.Disenchant.Materials and ns.Disenchant.Materials[itemID] then
        return true
    end
    local info = self:ItemInfo(itemID)
    return info ~= nil and info.classID == 7 and info.subclassID == 9
end

--- Material filter that also knows an item-specific result set (Green Lens is
--- one Large Radiant Shard, not the generic dust/essence bracket).
function Salvage:IsAllowedResult(sourceItemID, itemID)
    if not self:IsDisenchantMaterial(itemID) then return false end
    local allowed = ns.Disenchant and ns.Disenchant.AllowedMaterials
        and ns.Disenchant:AllowedMaterials(sourceItemID) or nil
    if not allowed then return true end
    return allowed[tonumber(itemID)] == true
end

--- What the bags gained for a pending disenchant, filtered to what one can
--- actually produce: trade goods, and never the plan's own reagents.  Both
--- filters matter — crafting the batch and collecting the post move the plan's
--- leather and gems through the bags, and reading those as a disenchant's yield
--- is what made the old learned table useless.
function Salvage:BagDiffFor(pending, after)
    local results = {}
    after = after or self:BagSnapshot()
    local excluded = self:ReagentSet()

    for itemID, count in pairs(after) do
        local before = pending.before and pending.before[itemID] or 0
        if itemID ~= pending.source and not excluded[itemID] and count > before
            and self:IsAllowedResult(pending.source, itemID) then
            results[itemID] = count - before
        end
    end
    return results
end

--- Counts the disenchant that just finished: the loot line when the client gave
--- one, the bag diff otherwise.
--
-- A pending that has produced nothing yet is kept, because the bags may simply
-- not have updated; `force` (a new cast, or a failure) drops it instead.
function Salvage:ResolveDisenchant(force)
    local pending = self.pendingDE
    if not pending then return end

    if not pending.source then
        self.pendingDE = nil
        return
    end

    -- Past the window this is some other bag change that happened to land next
    -- to the disenchant, not its result.
    if (GetTime() - (tonumber(pending.at) or 0)) > 2.5 then
        self.pendingDE = nil
        return
    end

    local after = self:BagSnapshot()
    if (after[pending.source] or 0) >= (pending.before[pending.source] or 0) then
        if force then self.pendingDE = nil end
        return -- bags have not updated yet, or a different item was disenchanted
    end
    local results = {}
    for itemID, amount in pairs(pending.loot or {}) do
        if type(itemID) == "number" and type(amount) == "number" and amount > 0
            and self:IsAllowedResult(pending.source, itemID) then
            results[itemID] = amount
        end
    end

    if next(results) == nil then
        results = self:BagDiffFor(pending, after)
    end

    if next(results) == nil and not force then
        return -- nothing has landed yet: the next bag update tries again
    end

    self.pendingDE = nil
    if next(results) == nil then return end
    self:RecordDisenchant(pending.source, results)
end

--- Stops watching the cast without recording anything.
function Salvage:DropCastWatch()
    self.preCast, self.castSource, self.loot, self.castAt = nil, nil, nil, nil
end

--- Counts a pending disenchant shortly, unless a newer one has replaced it in
--- the meantime. Used both as the fallback wait and to settle a disenchant as
--- soon as its loot line has arrived.
local function ScheduleResolve(pending, delay)
    if not (C_Timer and C_Timer.After) then return end
    C_Timer.After(delay, function()
        if Salvage.pendingDE == pending then Salvage:ResolveDisenchant() end
    end)
end

--- The cast finished: hold what it announced, then count it once the loot line
--- (which can trail the cast by a moment) and the bag update have both landed.
function Salvage:FinishCastWatch()
    local source = self.castSource
    local before, loot = self.preCast, self.loot
    self:DropCastWatch()
    if not before then return end

    -- A disenchant still waiting to be counted is finished now, so back-to-back
    -- casting cannot merge two of them.
    if self.pendingDE then self:ResolveDisenchant(true) end

    local pending = { source = source, before = before, loot = loot, at = GetTime() }
    self.pendingDE = pending

    -- Settle as soon as its own loot line (and the bag update behind it) has
    -- arrived; the long timer only makes sure a pending is never left behind.
    if next(loot or {}) ~= nil then ScheduleResolve(pending, 0.3) end
    ScheduleResolve(pending, 1)
    ScheduleResolve(pending, 2.6)
end

--[[----------------------------------------------------------------------------
The plan's own numbers
----------------------------------------------------------------------------]]--

function Salvage:RecipeID()
    local recipeID = ns:SelectedRecipeID()
    if type(recipeID) == "number" then return recipeID end

    local known = ns.KnownPlan and ns:KnownPlan() or nil
    if known and type(known.recipeID) == "number" then return known.recipeID end
    return nil
end

--- The bill for one craft: quantities are per craft, so it is what the plan's
--- counted materials are measured against.
function Salvage:PerCraftBill()
    local recipeID = self:RecipeID()
    if not recipeID then return nil end
    return ns.Bill:Build(recipeID, 1)
end

--- How many crafts the plan's counted materials cover.
-- @return crafts, bagCrafts (bags and bank only), perCraftBill
function Salvage:CraftsAvailable()
    local bill = self:PerCraftBill()
    if not bill or bill.reagentsPending or not bill.entries or #bill.entries == 0 then
        return 0, 0, bill
    end

    local crafts, bagCrafts = math.huge, math.huge
    for _, entry in ipairs(bill.entries) do
        local per = tonumber(entry.quantity) or 0
        if per > 0 then
            crafts = math.min(crafts, math.floor((tonumber(entry.effective) or 0) / per))
            bagCrafts = math.min(bagCrafts, math.floor((tonumber(entry.have) or 0) / per))
        end
    end
    if crafts == math.huge then crafts = 0 end
    if bagCrafts == math.huge then bagCrafts = 0 end
    return crafts, bagCrafts, bill
end

-- Reserve physical reagents for complete crafts. The remaining quantities
-- let us count a reagent that is also a DE result only once.
local function InventoryCrafts(bill, held)
    if bill and bill.reagentsPending then return 0, {} end
    local slots, stock, limit = {}, {}, math.huge
    for _, entry in ipairs(bill and bill.entries or {}) do
        local per = tonumber(entry.quantity) or 0
        if per > 0 then
            local available = 0
            if entry.itemID then
                local ids, seen = {}, {}
                for _, id in ipairs(entry.itemIDs or { entry.itemID }) do
                    if not seen[id] then
                        seen[id] = true
                        ids[#ids + 1] = id
                        stock[id] = held(id)
                        available = available + stock[id]
                    end
                end
                slots[#slots + 1] = { ids = ids, per = per }
            else
                available = tonumber(entry.have) or 0 -- currency
            end
            limit = math.min(limit, math.floor(available / per))
        end
    end
    if limit == math.huge or limit == 0 then return 0, stock end

    local function Reserve(crafts)
        local left, used = {}, {}
        for id, amount in pairs(stock) do left[id] = amount end
        -- Move a previous slot to an alternative if the current slot needs
        -- its reagent. A visited item cannot participate twice on one path.
        local function Take(slotIndex, wanted, visited)
            for _, id in ipairs(slots[slotIndex].ids) do
                if not visited[id] then
                    visited[id] = true
                    local take = math.min(left[id], wanted)
                    if take > 0 then
                        left[id] = left[id] - take
                    else
                        for other, allocation in ipairs(used) do
                            local occupied = allocation[id] or 0
                            if other ~= slotIndex and occupied > 0 then
                                take = Take(other, math.min(occupied, wanted), visited)
                                if take > 0 then
                                    allocation[id] = occupied - take
                                    break
                                end
                            end
                        end
                    end
                    if take > 0 then
                        used[slotIndex][id] = (used[slotIndex][id] or 0) + take
                        return take
                    end
                end
            end
            return 0
        end
        for index, slot in ipairs(slots) do
            used[index] = {}
            local need = slot.per * crafts
            while need > 0 do
                local take = Take(index, need, {})
                if take == 0 then return nil end
                need = need - take
            end
        end
        return left
    end
    local left = Reserve(limit)
    if left then return limit, left end
    local low, high = 0, limit - 1
    while low < high do
        local mid = math.ceil((low + high) / 2)
        if Reserve(mid) then low = mid else high = mid - 1 end
    end
    return low, Reserve(low)
end

function Salvage:Estimate(crafts, perCraftBill, bagItems, bags)
    local source = perCraftBill and perCraftBill.outputItemID or self:OutputItemID()
    if not source then return nil end
    local estimate, reason = ns.Disenchant:Estimate(source)
    local average, samples, provisional
    if estimate then
        average, samples, provisional = estimate.perItem, estimate.samples, estimate.provisional
    elseif reason == "item data not loaded" then
        -- Measured yields can be known even before the item metadata loads.
        average, samples, provisional = self:AverageYield(source)
    end

    bags = bags or self:BagSnapshot()
    local checkMail = not ns.CheckMail or ns:CheckMail()
    local function MailCount(id)
        return checkMail and ns.Mail and ns.Mail:Available(id) or 0
    end
    local bagged = bagItems or bags[source] or 0
    local mailed = MailCount(source)
    local held = { [source] = bagged + mailed }
    local function Held(id)
        if held[id] == nil then held[id] = (bags[id] or 0) + MailCount(id) end
        return held[id]
    end
    local physicalCrafts, unused = InventoryCrafts(perCraftBill, Held)
    local numMade = tonumber(perCraftBill and perCraftBill.numMade) or 1
    local crafted = numMade * (tonumber(crafts) or 0)
    local pending = bagged + mailed + crafted
    local physicalOutputs = (unused[source] or held[source]) + physicalCrafts * numMade

    local earned = self.earned[source] or {}
    local loose, saleIDs = {}, { [source] = true }
    local function AddHeldMaterial(id)
        saleIDs[id] = true
        if id ~= source then loose[id] = unused[id] or Held(id) end
    end
    for _, row in ipairs(estimate and estimate.rows or {}) do AddHeldMaterial(row.itemID) end
    for id in pairs(average or {}) do AddHeldMaterial(id) end
    for id in pairs(earned) do AddHeldMaterial(id) end

    local rows, ids, quotes = {}, {}, {}
    local priced, oldest = 0, 0
    local limit = ns.Price and ns.Price.FRESH_FOR or 600
    local function Quote(id)
        if not quotes[id] then
            local unit = ns.Price and ns.Price:UnitPrice(id)
            if unit and unit <= 0 then unit = nil end
            local age = unit and ns.Price.Age and ns.Price:Age(id) or 0
            quotes[id] = { unit = unit, age = age, stale = age > limit }
            ids[#ids + 1] = id
            if unit then priced = priced + 1 end
            oldest = math.max(oldest, age)
        end
        return quotes[id]
    end
    local remaining, projected = 0, 0
    local remainingMissing = pending > 0 and not average
    local inventoryMissing = physicalOutputs > 0 and not average
    for id, per in pairs(average or {}) do
        if per > 0 and (pending > 0 or physicalOutputs > 0) then
            local quote = Quote(id)
            if pending > 0 then
                local quantity = per * pending
                local total = quote.unit and quote.unit * quantity
                rows[#rows + 1] = { itemID = id, per = per, quantity = quantity,
                    unit = quote.unit, age = quote.age, stale = quote.stale, total = total }
                remaining = remaining + (total or 0)
                if not total then remainingMissing = true end
            end
            if physicalOutputs > 0 then
                projected = projected + (quote.unit or 0) * per * physicalOutputs
                if not quote.unit then inventoryMissing = true end
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.total ~= b.total then return (a.total or -1) > (b.total or -1) end
        if a.quantity ~= b.quantity then return a.quantity > b.quantity end
        return a.itemID < b.itemID
    end)
    local function ValueOf(items)
        local value, missing = 0, false
        for id, quantity in pairs(items) do
            if quantity > 0 then
                local unit = Quote(id).unit
                if unit then value = value + unit * quantity else missing = true end
            end
        end
        return value, missing
    end
    local earnedValue, earnedMissing = ValueOf(earned)
    local looseValue, looseMissing = ValueOf(loose)
    local inventory = projected + looseValue
    local cut = ns.Profit:GetCut()
    local inventoryNet = math.floor(inventory * (1 - cut) + 0.000001)
    local wallet = ns.Profit:PlayerGold()
    local sales = ns.Proceeds:Estimate(saleIDs, cut)
    local projectedGold = (wallet or 0) + inventoryNet + sales.active + sales.pending + sales.ready

    return {
        rows = rows, ids = ids, saleIDs = saleIDs, materials = #ids, priced = priced,
        remaining = remaining, remainingMissing = remainingMissing,
        earned = earnedValue, earnedMissing = earnedMissing, total = remaining + earnedValue,
        currentGold = wallet, inventoryNet = inventoryNet, cut = cut,
        sales = sales, projectedGold = projectedGold,
        inventory = inventory, inventoryMissing = inventoryMissing or looseMissing,
        physicalCrafts = physicalCrafts, physicalOutputs = physicalOutputs,
        looseValue = looseValue, looseMissing = looseMissing,
        checkMail = checkMail, billKnown = perCraftBill ~= nil,
        mailKnown = ns.Mail and ns.Mail:HasFreshRead(),
        mailPartial = ns.Mail and ns.Mail.HasCompleteRead and not ns.Mail:HasCompleteRead(),
        stale = oldest > limit, age = oldest,
        pending = pending, crafted = crafted, bagged = bagged, mailed = mailed, crafts = crafts,
        samples = samples, provisional = provisional, source = estimate and estimate.source,
    }
end

--[[----------------------------------------------------------------------------
Window
----------------------------------------------------------------------------]]--

local function SavePosition()
    local left, top = frame:GetLeft(), frame:GetTop()
    if left and top then
        ns:DB().salvagePoint = { x = left, y = top }
    end
end

local function PlaceDefault()
    local main = _G.CraftPlanFrame
    if main and main:IsShown() then
        frame:SetPoint("TOPLEFT", main, "BOTTOMLEFT", 0, -8)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 330, -140)
    end
end

local function ExpectedQuantity(value)
    if value > 0 and value < 0.001 then return "<0.001" end
    local rounded = ("%.3f"):format(value)
    return (rounded:gsub("0+$", ""):gsub("%.$", ""))
end

local function CreateValueRow(index)
    local row = CreateFrame("Frame", nil, frame)
    row:SetHeight(VALUE_ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 12, -(TOP_H + EST_HEAD + (index - 1) * VALUE_ROW_HEIGHT))
    row:SetPoint("TOPRIGHT", -12, -(TOP_H + EST_HEAD + (index - 1) * VALUE_ROW_HEIGHT))
    row:EnableMouse(true)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(0.35, 0.33, 0.30, 0)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(14, 14)
    row.icon:SetPoint("LEFT", 2, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    row.name = Font(row, "GameFontHighlightSmall", "LEFT", 22, 0, 104, "LEFT")
    row.qty = Font(row, "GameFontHighlightSmall", "RIGHT", -78, 0, 44, "RIGHT")
    row.price = Font(row, "GameFontHighlightSmall", "RIGHT", -4, 0, 72, "RIGHT")

    row:SetScript("OnEnter", function(self)
        if not self.itemID then return end

        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if GameTooltip.SetItemByID then
            pcall(GameTooltip.SetItemByID, GameTooltip, self.itemID)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Per disenchant", ("%.2f"):format(self.per or 0),
            0.75, 0.75, 0.75, 1, 1, 1)
        GameTooltip:AddDoubleLine("Still to come", ExpectedQuantity(self.quantity or 0),
            0.75, 0.75, 0.75, 1, 1, 1)
        if self.unit then
            GameTooltip:AddDoubleLine("Cheapest unit", ns:Money(self.unit),
                0.75, 0.75, 0.75, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
            GameTooltip:AddDoubleLine("Value", "~" .. ns:Money(self.total or 0),
                0.75, 0.75, 0.75, COLOR_GOLD[1], COLOR_GOLD[2], COLOR_GOLD[3])
        else
            GameTooltip:AddLine("No auction house price yet", COLOR_AMBER[1],
                COLOR_AMBER[2], COLOR_AMBER[3])
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)

    row:Hide()
    valueRows[index] = row
    return row
end

function Salvage:Create()
    if frame then return frame end
    if InCombat() then return nil end -- secure frames cannot be built in combat

    frame = CreateFrame("Frame", "CraftPlanSalvageFrame", UIParent, "ButtonFrameTemplate")
    frame:SetSize(WIDTH, TOP_H + EST_GAP + EST_HEAD + EST_TOTAL_H + BOTTOM_H)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(210)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:Hide()

    if ButtonFrameTemplate_HidePortrait then
        pcall(ButtonFrameTemplate_HidePortrait, frame)
    end
    if frame.SetTitle then
        pcall(frame.SetTitle, frame, "Craft Plan - Disenchant")
    elseif frame.TitleText then
        frame.TitleText:SetText("Craft Plan - Disenchant")
    end

    local close = ns:AddCloseButton(frame)
    -- Hidden through the addon so the combat guard applies: this frame holds a
    -- secure button, and touching it in combat is what taints the action.
    close:SetScript("OnClick", function() Salvage:Hide() end)

    local wash = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    wash:SetPoint("TOPLEFT", 7, -26)
    wash:SetPoint("BOTTOMRIGHT", -7, 7)
    wash:SetColorTexture(0.03, 0.03, 0.05, 0.45)

    local dragArea = frame.TitleContainer or frame
    dragArea:EnableMouse(true)
    dragArea:RegisterForDrag("LeftButton")
    dragArea:SetScript("OnDragStart", function() frame:StartMoving() end)
    dragArea:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
    end)

    -- Header ----------------------------------------------------------------
    local border = frame:CreateTexture(nil, "ARTWORK")
    border:SetSize(40, 40)
    border:SetPoint("TOPLEFT", 11, -28)
    border:SetColorTexture(1, 1, 1, 0.8)

    itemIcon = frame:CreateTexture(nil, "ARTWORK")
    itemIcon:SetSize(36, 36)
    itemIcon:SetPoint("CENTER", border, "CENTER", 0, 0)
    itemIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    nameText = Font(frame, "GameFontNormal", "TOPLEFT", 58, -30, 208, "LEFT")
    countText = Font(frame, "GameFontHighlight", "TOPLEFT", 58, -48, 208, "LEFT")
    craftText = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 58, -64, 208, "LEFT")

    -- Hover target for the header: where the craft count and its breakdown
    -- come from. The text itself cannot take the mouse.
    headerHit = CreateFrame("Frame", nil, frame)
    headerHit:SetPoint("TOPLEFT", 56, -28)
    headerHit:SetPoint("TOPRIGHT", -10, -28)
    headerHit:SetHeight(TOP_H - 36)
    headerHit:EnableMouse(true)
    headerHit:SetScript("OnEnter", function(self) Salvage:ShowCraftTooltip(self) end)
    headerHit:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local headerRule = frame:CreateTexture(nil, "ARTWORK")
    headerRule:SetHeight(1)
    headerRule:SetColorTexture(1, 1, 1, 0.10)
    headerRule:SetPoint("TOPLEFT", 12, -(TOP_H - 2))
    headerRule:SetPoint("TOPRIGHT", -12, -(TOP_H - 2))

    -- Value block -----------------------------------------------------------
    -- The hit area is created before the rows so each row keeps its own
    -- tooltip; this one covers the caption and the total.
    valueHit = CreateFrame("Frame", nil, frame)
    valueHit:EnableMouse(true)
    valueHit:Hide()
    valueHit:SetScript("OnEnter", function(self) Salvage:ShowValueTooltip(self) end)
    valueHit:SetScript("OnLeave", function() GameTooltip:Hide() end)

    estimateHeader = Font(frame, "GameFontNormalSmall", "TOPLEFT", 14, -(TOP_H + 10), 252, "LEFT")
    SetColor(estimateHeader, COLOR_DIM)

    estimateHint = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 14, -(TOP_H + EST_HEAD), 252, "LEFT")
    estimateHint:Hide()

    for index = 1, MAX_VALUE_ROWS do
        CreateValueRow(index)
    end

    local function SummaryLine()
        local label = Font(frame, "GameFontHighlightSmall", "TOPLEFT", 14, 0, 138, "LEFT")
        SetColor(label, COLOR_DIM)
        label:Hide()
        local value = Font(frame, "GameFontNormal", "TOPRIGHT", -14, 0, 114, "RIGHT")
        value:Hide()
        return label, value
    end
    earnedLabel, earnedText = SummaryLine()
    remainingLabel, remainingText = SummaryLine()
    totalLabel, totalText = SummaryLine()
    inventoryLabel, inventoryText = SummaryLine()
    activeLabel, activeText = SummaryLine()
    soldLabel, soldText = SummaryLine()
    walletLabel, walletText = SummaryLine()
    projectedLabel, projectedText = SummaryLine()

    -- Cast bar --------------------------------------------------------------
    -- A groove that stays put, so the window does not jump when a cast starts.
    castBar = frame:CreateTexture(nil, "ARTWORK")
    castBar:SetPoint("BOTTOMLEFT", 12, 74)
    castBar:SetPoint("BOTTOMRIGHT", -12, 74)
    castBar:SetHeight(9)
    castBar:SetColorTexture(0.10, 0.10, 0.12, 0.85)

    local castEdge = frame:CreateTexture(nil, "ARTWORK")
    castEdge:SetPoint("TOPLEFT", castBar, "TOPLEFT", 0, 1)
    castEdge:SetPoint("TOPRIGHT", castBar, "TOPRIGHT", 0, 1)
    castEdge:SetHeight(1)
    castEdge:SetColorTexture(1, 1, 1, 0.10)

    castFill = frame:CreateTexture(nil, "ARTWORK")
    castFill:SetPoint("TOPLEFT", castBar, "TOPLEFT", 1, -1)
    castFill:SetPoint("BOTTOMLEFT", castBar, "BOTTOMLEFT", 1, 1)
    castFill:SetWidth(1)
    castFill:SetColorTexture(COLOR_GREEN[1], COLOR_GREEN[2], COLOR_GREEN[3], 0.9)

    -- Anchored to the bottom (the frame's height follows its content), so it
    -- grows upwards when it wraps and never runs into the buttons.
    statusText = Font(frame, "GameFontHighlightSmall", "BOTTOMLEFT", 14, 40, WIDTH - 28, "LEFT")
    statusText:SetWordWrap(true)

    -- The cast itself. Secure, because the spell is protected.
    castButton = CreateFrame("Button", "CraftPlanDisenchantButton", frame,
        "SecureActionButtonTemplate, UIPanelButtonTemplate")
    castButton:SetSize(150, 26)
    castButton:SetPoint("BOTTOM", 0, 12)
    castButton:SetText("Disenchant")
    castButton:SetAttribute("type", "macro")
    castButton:RegisterForClicks("AnyUp", "AnyDown")

    -- Natural next step: sell what came out of it. Hidden while the sell
    -- window is switched off.
    if ns.SellUI and ns.SellUI.enabled ~= false then
        local sellButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        sellButton:SetSize(72, 26)
        sellButton:SetPoint("LEFT", castButton, "RIGHT", 6, 0)
        sellButton:SetText("Sell")
        sellButton:SetScript("OnClick", function()
            if ns.SellUI then ns.SellUI:Toggle() end
        end)

        castButton:ClearAllPoints()
        castButton:SetPoint("BOTTOM", -38, 12)
    end

    -- The cast bar is the only thing in here that needs a per-frame tick.
    frame:SetScript("OnUpdate", function() Salvage:UpdateCast() end)

    local saved = ns:DB().salvagePoint
    if saved then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
    else
        PlaceDefault()
    end

    -- Deliberately not registered in UISpecialFrames: its Escape handler hides
    -- frames directly, which is the unguarded path this frame must avoid while
    -- it holds a secure button.

    return frame
end

--[[----------------------------------------------------------------------------
Painting
----------------------------------------------------------------------------]]--

function Salvage:UpdateButton()
    if not castButton then return end
    -- Enable/Disable, SetAttribute, SetAlpha on a secure button are protected:
    -- they are only touched out of combat.
    if InCombat() then return end

    if self.casting then
        pcall(castButton.Disable, castButton)
        pcall(castButton.SetAlpha, castButton, 0.5)
        pcall(castButton.SetText, castButton, "Disenchanting")
        return
    end

    pcall(castButton.SetAlpha, castButton, 1)
    pcall(castButton.SetText, castButton, "Disenchant")
    if self.canCast then
        pcall(castButton.Enable, castButton)
    else
        pcall(castButton.Disable, castButton)
    end
end

function Salvage:SetCasting(active)
    active = active and true or false
    if self.casting == active then return end
    self.casting = active

    if castFill then castFill:SetWidth(1) end

    if active then
        self:UpdateButton()
        if statusText then
            statusText:SetText("Disenchanting...")
            SetColor(statusText, COLOR_AMBER)
        end
    else
        -- The item is gone and the count moved: repaint everything.
        self:Refresh()
    end
end

function Salvage:UpdateCast()
    if not frame or not frame:IsShown() then return end

    local cast = self:CastProgress()
    if cast then
        if not self.casting then self:SetCasting(true) end

        local width = 0
        if castBar then width = castBar:GetWidth() or 0 end
        if width < 1 then width = WIDTH - 24 end
        if castFill then
            castFill:SetWidth(math.max(1, width * (cast.progress or 0)))
        end
    elseif self.casting then
        self:SetCasting(false)
    end
end

function Salvage:ShowCraftTooltip(owner)
    local info = self.craftInfo
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")

    local itemID = info and info.itemID
    if itemID and GameTooltip.SetItemByID then
        pcall(GameTooltip.SetItemByID, GameTooltip, itemID)
    else
        GameTooltip:AddLine(info and info.name or "Craft plan item", 1, 1, 1)
    end

    if not info or not info.bill then
        GameTooltip:AddLine("Pick a recipe in your profession window.", 0.7, 0.7, 0.7)
        GameTooltip:Show()
        return
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(("Materials for %d craft%s"):format(
        info.crafts, info.crafts == 1 and "" or "s"), 1, 1, 1)

    for _, entry in ipairs(info.bill.entries) do
        local per = tonumber(entry.quantity) or 0
        if per > 0 then
            GameTooltip:AddDoubleLine(entry.name or ns:ItemName(entry.itemID),
                ("%d / %d each"):format(tonumber(entry.effective) or 0, per),
                0.75, 0.75, 0.75, 1, 1, 1)
        end
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Bags and bank alone",
        ("%d craft%s"):format(info.bagCrafts, info.bagCrafts == 1 and "" or "s"),
        0.75, 0.75, 0.75, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
    if info.crafts > info.bagCrafts then
        GameTooltip:AddDoubleLine("Counted from the mail",
            ("%d craft%s"):format(info.crafts - info.bagCrafts,
                (info.crafts - info.bagCrafts) == 1 and "" or "s"),
            0.75, 0.75, 0.75, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
    end
    GameTooltip:Show()
end

local function ValueText(value, missing)
    if missing and value == 0 then return "unknown" end
    return (missing and ">= " or "~") .. ns:Money(value)
end

local function PaintSummary(label, text, y, caption, value, missing, color, exact)
    label:ClearAllPoints()
    text:ClearAllPoints()
    label:SetPoint("TOPLEFT", 14, y)
    text:SetPoint("TOPRIGHT", -14, y)
    label:SetText(caption)
    text:SetText(exact and not missing and ns:Money(value) or ValueText(value, missing))
    SetColor(text, missing and COLOR_AMBER or color)
    label:Show()
    text:Show()
end

function Salvage:ShowValueTooltip(owner)
    local estimate = self.estimate
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")

    if not estimate then
        GameTooltip:AddLine("Disenchant value", 1, 1, 1)
        GameTooltip:AddLine("Choose a recipe to value its disenchant materials.", 0.7, 0.7, 0.7)
        GameTooltip:Show()
        return
    end

    -- What is left in the batch, and what has already come out of it.
    GameTooltip:AddLine(("%d items still to disenchant"):format(estimate.pending), 1, 1, 1)
    GameTooltip:AddDoubleLine("in your bags", tostring(estimate.bagged), 0.7, 0.7, 0.7, 1, 1, 1)
    if estimate.checkMail then
        GameTooltip:AddDoubleLine("in the mailbox", tostring(estimate.mailed), 0.7, 0.7, 0.7, 1, 1, 1)
    end
    GameTooltip:AddDoubleLine(("from %d more craft%s"):format(
        estimate.crafts, estimate.crafts == 1 and "" or "s"), tostring(estimate.crafted),
        0.7, 0.7, 0.7, 1, 1, 1)

    if estimate.provisional then
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Scale", "from earlier disenchants",
            0.75, 0.75, 0.75, COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3])
        GameTooltip:AddLine("Disenchant one to measure it exactly.", 0.7, 0.7, 0.7)
    elseif estimate.samples and estimate.samples > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Learned from",
            ("%d disenchant%s"):format(estimate.samples, estimate.samples == 1 and "" or "s"),
            0.75, 0.75, 0.75, 1, 1, 1)
    elseif estimate.source == "table" or estimate.source == "item" then
        GameTooltip:AddDoubleLine("Yield estimate",
            estimate.source == "item" and "Item-specific yield" or "Disenchant table",
            0.75, 0.75, 0.75, 1, 1, 1)
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Plan inventory at current prices", 1, 1, 1)
    GameTooltip:AddDoubleLine("Ready and craftable items", tostring(estimate.physicalOutputs),
        0.75, 0.75, 0.75, 1, 1, 1)
    GameTooltip:AddDoubleLine("Held disenchant materials",
        ValueText(estimate.looseValue, estimate.looseMissing), 0.75, 0.75, 0.75, 1, 1, 1)
    GameTooltip:AddLine("Each item counts once. Bank stock and pending purchases are excluded.",
        0.7, 0.7, 0.7, true)
    if estimate.checkMail and not estimate.mailKnown then
        GameTooltip:AddLine("Open your mailbox to include its contents.", 1, 0.78, 0.28)
    elseif estimate.checkMail and estimate.mailPartial then
        GameTooltip:AddLine("Only the mail visible in the last scan is included.", 1, 0.78, 0.28)
    end
    if not estimate.billKnown then
        GameTooltip:AddLine("Open the profession to include the recipe's reagents.", 1, 0.78, 0.28)
    end

    local sales = estimate.sales
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Projected gold for this character", 1, 1, 1)
    GameTooltip:AddDoubleLine("Spendable gold", estimate.currentGold and ns:Money(estimate.currentGold) or "unknown")
    GameTooltip:AddDoubleLine(("Inventory after %.0f%% AH cut"):format(100 * estimate.cut),
        ValueText(estimate.inventoryNet, estimate.inventoryMissing))
    GameTooltip:AddDoubleLine("Active auctions at posted prices", ns:Money(sales.active))
    GameTooltip:AddDoubleLine("Sold, awaiting delivery", ns:Money(sales.pending))
    GameTooltip:AddDoubleLine("Sale money in the mailbox", ns:Money(sales.ready))
    GameTooltip:AddDoubleLine("Auctions last checked",
        sales.auctionAt and ns:AgeText(math.max(0, time() - sales.auctionAt)) .. " ago" or "unread")
    GameTooltip:AddDoubleLine("Sale mail last checked",
        sales.mailAt and ns:AgeText(math.max(0, time() - sales.mailAt)) .. " ago" or "unread")
    GameTooltip:AddLine("Assumes all plan items sell. Open the auction house and mailbox to update the totals.",
        0.7, 0.7, 0.7, true)
    if sales.partial then
        GameTooltip:AddLine("Auction or sale-mail information is incomplete.", 1, 0.78, 0.28)
    end
    if sales.unknownDeposit then
        GameTooltip:AddLine("Deposit refunds are included when the client reports them.", 1, 0.78, 0.28)
    end

    if estimate.priced > 0 then
        if estimate.priced < estimate.materials then
            GameTooltip:AddLine(("%d of %d materials priced"):format(
                estimate.priced, estimate.materials), 0.9, 0.7, 0.3)
        end
        GameTooltip:AddLine(("Prices are the cheapest listings, %s old.%s"):format(
            ns:AgeText(estimate.age), estimate.stale and " Stale." or ""),
            0.7, 0.7, 0.7)
        GameTooltip:AddLine("Disenchant material values are before the auction house cut.", 0.7, 0.7, 0.7)
    else
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("No auction house price yet.", COLOR_AMBER[1],
            COLOR_AMBER[2], COLOR_AMBER[3])
        GameTooltip:AddLine("Open the auction house and press Prices", 0.7, 0.7, 0.7)
        GameTooltip:AddLine("on the craft panel to fill these in.", 0.7, 0.7, 0.7)
    end
    GameTooltip:Show()
end

function Salvage:Refresh()
    if not frame or not frame:IsShown() then return end

    local itemID = self:OutputItemID()
    local info = self:ItemInfo(itemID)
    local bags, bag, slot = self:BagSnapshot(itemID)
    local count = bags[itemID] or 0
    local combat = InCombat()

    self.canCast = (bag ~= nil) and not combat

    -- Header ----------------------------------------------------------------
    itemIcon:SetTexture(info and info.icon or 134400)
    nameText:SetText(info and info.name or "No craft plan item")
    if info and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[info.quality] then
        local color = ITEM_QUALITY_COLORS[info.quality]
        nameText:SetTextColor(color.r, color.g, color.b)
    else
        nameText:SetTextColor(COLOR_TEXT[1], COLOR_TEXT[2], COLOR_TEXT[3])
    end

    countText:SetText(("In bags: %d"):format(count))
    SetColor(countText, count > 0 and COLOR_TEXT or COLOR_DIM)

    local crafts, bagCrafts, perCraft = self:CraftsAvailable()
    self.craftInfo = {
        itemID = itemID,
        name = info and info.name,
        crafts = crafts,
        bagCrafts = bagCrafts,
        bill = perCraft,
    }

    if not perCraft then
        craftText:SetText("")
    elseif crafts > 0 then
        craftText:SetText(("Materials for %d more"):format(crafts))
        SetColor(craftText, COLOR_GREEN)
    else
        craftText:SetText("Not enough materials for another craft")
        SetColor(craftText, COLOR_AMBER)
    end

    --[[
    Nothing else may be touched in combat. The frame's height decides where the
    secure button sits, so the whole lower half is left exactly as it was until
    combat ends (PLAYER_REGEN_ENABLED repaints it).
    ]]--
    if combat then
        statusText:SetText("Cannot disenchant in combat.")
        SetColor(statusText, COLOR_AMBER)
        return
    end

    -- What it is worth -------------------------------------------------------
    local estimate = self:Estimate(crafts, perCraft, count, bags)
    self.estimate = estimate

    local shown = 0
    if estimate then
        if estimate.checkMail and estimate.mailKnown then
            countText:SetText(("In bags: %d   In mail: %d"):format(count, estimate.mailed))
        end
        estimateHeader:SetText(estimate.pending > 0
            and ("DISENCHANTING %d MORE"):format(estimate.pending)
            or "NO ITEMS LEFT TO DISENCHANT")

        for index, row in ipairs(estimate.rows) do
            if index > MAX_VALUE_ROWS then break end
            shown = shown + 1

            local ui = valueRows[shown]
            ui.itemID = row.itemID
            ui.per = row.per
            ui.quantity = row.quantity
            ui.unit = row.unit
            ui.total = row.total

            ui.icon:SetTexture(ns:ItemIcon(row.itemID))
            ui.name:SetText(ns:ItemName(row.itemID))
            ui.qty:SetText("x" .. ExpectedQuantity(row.quantity))

            if row.total then
                ui.price:SetText("~" .. ns:Money(row.total))
                SetColor(ui.price, row.stale and COLOR_AMBER or COLOR_CYAN)
            else
                ui.price:SetText("no price")
                SetColor(ui.price, COLOR_DIM)
            end

            ui.bg:SetColorTexture(0.35, 0.33, 0.30, shown % 2 == 0 and 0.06 or 0)
            ui:Show()
        end
    end

    for index = shown + 1, MAX_VALUE_ROWS do
        valueRows[index]:Hide()
    end

    -- Layout: everything below the value block is anchored to the bottom, so
    -- the height is simply the two fixed halves plus what the block needs.
    local estH
    if estimate then
        estH = EST_HEAD + shown * VALUE_ROW_HEIGHT + EST_TOTAL_H

        local y = -(TOP_H + EST_HEAD + shown * VALUE_ROW_HEIGHT)
        local priceColor = estimate.stale and COLOR_AMBER or COLOR_GOLD
        PaintSummary(earnedLabel, earnedText, y, "Earned so far", estimate.earned,
            estimate.earnedMissing, estimate.earned > 0 and COLOR_CYAN or COLOR_DIM)
        PaintSummary(remainingLabel, remainingText, y - 15, "Expected remaining",
            estimate.remaining, estimate.remainingMissing, priceColor)
        PaintSummary(totalLabel, totalText, y - 30,
            estimate.provisional and "Batch total (rough)" or "Expected batch total",
            estimate.total, estimate.remainingMissing or estimate.earnedMissing, priceColor)
        local inventoryTitle = estimate.checkMail and "Plan bags + mail" or "Plan bags only"
        if estimate.checkMail and not estimate.mailKnown then inventoryTitle = "Plan bags (mail unread)" end
        if estimate.checkMail and estimate.mailKnown and estimate.mailPartial then inventoryTitle = "Plan bags + visible mail" end
        PaintSummary(inventoryLabel, inventoryText, y - 47, inventoryTitle,
            estimate.inventory, estimate.inventoryMissing or not estimate.billKnown
                or (estimate.checkMail and estimate.mailPartial), priceColor)
        local sales = estimate.sales
        local netMissing = estimate.inventoryMissing or not estimate.billKnown
            or (estimate.checkMail and (not estimate.mailKnown or estimate.mailPartial))
        local activeCaption = sales.auctionAt and ("Listed at AH (%d)"):format(sales.activeQuantity) or "Listed at AH"
        PaintSummary(activeLabel, activeText, y - 63, activeCaption,
            sales.active, sales.auctionPartial, priceColor)
        PaintSummary(soldLabel, soldText, y - 78, "Sold, uncollected",
            sales.pending + sales.ready, sales.mailPartial or sales.auctionPartial, priceColor)
        PaintSummary(walletLabel, walletText, y - 93, "Current gold", estimate.currentGold or 0,
            estimate.currentGold == nil, COLOR_TEXT, true)
        local partial = netMissing or sales.partial or estimate.currentGold == nil
        PaintSummary(projectedLabel, projectedText, y - 111, partial and "Projected gold (partial)" or "Projected gold",
            estimate.projectedGold, false, partial and COLOR_AMBER or COLOR_GREEN)
        estimateHint:Hide()

        -- Price the materials while the auction house happens to be open. It
        -- is a no-op (and takes no action) when it is not.
        if ns.Price and #estimate.ids > 0 then
            ns.Price:EnsureFor(estimate.ids, estimate.saleIDs)
        end
    else
        estH = EST_HEAD + 16

        local note
        if not perCraft then
            note = "Pick a recipe in your profession window."
        elseif crafts <= 0 then
            note = "The plan has no materials for another craft."
        else
            note = "Disenchant one to learn what it makes."
        end

        estimateHeader:SetText(perCraft and "DISENCHANT VALUE" or "")
        estimateHint:ClearAllPoints()
        estimateHint:SetPoint("TOPLEFT", 14, -(TOP_H + EST_HEAD))
        estimateHint:SetText(note)
        estimateHint:Show()

        for _, widget in ipairs({ earnedLabel, earnedText, totalLabel, totalText,
            remainingLabel, remainingText, inventoryLabel, inventoryText,
            activeLabel, activeText, soldLabel, soldText, walletLabel, walletText, projectedLabel, projectedText }) do
            widget:Hide()
        end
    end

    frame:SetHeight(TOP_H + EST_GAP + estH + BOTTOM_H)

    valueHit:ClearAllPoints()
    valueHit:SetPoint("TOPLEFT", 6, -(TOP_H + EST_GAP - 2))
    valueHit:SetPoint("TOPRIGHT", -6, -(TOP_H + EST_GAP - 2))
    valueHit:SetHeight(estH + 2)
    valueHit:Show()

    -- Button and status ------------------------------------------------------
    if not bag then
        pcall(castButton.SetAttribute, castButton, "macrotext", "")
    else
        local spellName = SpellName(DISENCHANT_SPELL) or "Disenchant"
        pcall(castButton.SetAttribute, castButton, "macrotext",
            ("/cast %s\n/use %d %d"):format(spellName, bag, slot))
    end

    if self.casting then
        statusText:SetText("Disenchanting...")
        SetColor(statusText, COLOR_AMBER)
    elseif not bag then
        statusText:SetText(estimate and estimate.mailed > 0
            and "Collect a copy from the mailbox to disenchant."
            or "Craft a copy to disenchant.")
        SetColor(statusText, COLOR_DIM)
    else
        statusText:SetText("Casts Disenchant on the next one.")
        SetColor(statusText, COLOR_GREEN)
    end

    self:UpdateButton()
end

--[[----------------------------------------------------------------------------
Show / hide
----------------------------------------------------------------------------]]--

function Salvage:Show()
    if InCombat() then return end
    self:Create()
    if not frame then return end
    if not ns:DB().salvagePoint then
        PlaceDefault()
    end
    frame:Show()
    self:Refresh()
    self:UpdateCast()
end

function Salvage:Hide()
    if frame and not InCombat() then
        frame:Hide()
    end
end

function Salvage:Toggle()
    self:Create()
    if not frame then return end
    if frame:IsShown() then
        self:Hide()
    else
        self:Show()
    end
end

--- Show when a new batch of the crafted item appears in the bags.
function Salvage:MaybeShow()
    if InCombat() then return end

    -- Bag updates are frequent; a plan rebuild on every one is wasted work.
    local now = GetTime()
    if now - (self.lastCheck or 0) < 0.4 then return end
    self.lastCheck = now

    local itemID = self:OutputItemID()
    if not itemID then return end
    if not self:HasEnchanting() then return end

    local info = self:ItemInfo(itemID)
    if not self:IsDisenchantable(info) then return end

    local count = self:ScanBags(itemID)
    local previous = lastCount[itemID] or 0

    if count <= 0 then
        lastCount[itemID] = 0
        -- The inventory and earned lines remain useful after the final cast.
        if frame and frame:IsShown() then self:Refresh() end
        return
    end

    if count > previous then
        lastCount[itemID] = count
        self:Show()
    else
        -- Count went down (disenchanted or used): remember the new baseline so
        -- the next batch pops the window again.
        lastCount[itemID] = count
        if frame and frame:IsShown() then
            self:Refresh()
        end
    end
end

--[[----------------------------------------------------------------------------
Events
----------------------------------------------------------------------------]]--

local events = CreateFrame("Frame")
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD",
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "CHAT_MSG_LOOT" }) do
    pcall(events.RegisterEvent, events, event)
end

events:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
    if event == "SPELLS_CHANGED" then
        Salvage.enchanting = nil
        return
    end

    if event == "PLAYER_ENTERING_WORLD" then
        -- A reload cannot leave a cast behind.
        Salvage:DropCastWatch()
        Salvage.pendingDE = nil
        return
    end

    if event == "UNIT_SPELLCAST_START" then
        if arg1 == "player" and IsDisenchantSpell(arg3) and frame and frame:IsShown() then
            -- Whatever was still waiting to be counted is finished now, so a
            -- fast second cast cannot merge the two.
            if Salvage.pendingDE then Salvage:ResolveDisenchant(true) end
            -- Taken before the item is consumed: the diff's true baseline.
            local source = Salvage:OutputItemID()
            local before = Salvage:BagSnapshot()
            if source and (before[source] or 0) > 0 then
                Salvage.preCast, Salvage.castSource = before, source
                Salvage.loot = {}
                Salvage.castAt = GetTime()
            end
        end
        return
    end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if arg1 == "player" and IsDisenchantSpell(arg3) and Salvage.preCast then
            Salvage:FinishCastWatch()
        end
        return
    end

    if event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        if arg1 == "player" and IsDisenchantSpell(arg3) then
            -- The cast never happened; the bags must not be blamed for it.
            if Salvage.pendingDE then Salvage:ResolveDisenchant(true) end
            Salvage:DropCastWatch()
        end
        return
    end

    -- The materials, as the client announces them. This is what makes the
    -- learned yield exact instead of a guess at which bag changes were ours.
    if event == "CHAT_MSG_LOOT" then
        local pending = Salvage.pendingDE
        local anchor = (pending and pending.at) or Salvage.castAt
        if anchor and (GetTime() - anchor) <= 5 then
            local itemID, amount = Salvage:ParseLoot(arg1)
            if itemID then
                local source = (pending and pending.source) or Salvage.castSource
                local loot = (pending and pending.loot) or Salvage.loot
                if loot and source and Salvage:IsAllowedResult(source, itemID) then
                    loot[itemID] = (loot[itemID] or 0) + amount
                    -- The rest of this disenchant's lines are already queued
                    -- behind this one, so a short wait settles it before the
                    -- next cast could claim them.
                    if pending then ScheduleResolve(pending, 0.25) end
                end
            end
        end
        return
    end

    if event == "BAG_UPDATE_DELAYED" then
        -- Give the loot line a moment first, so its exact answer wins over the
        -- bag diff; a diff that shows nothing leaves the pending alone, since
        -- the bags may simply not have been updated yet.
        local pending = Salvage.pendingDE
        if pending and (GetTime() - (pending.at or 0)) > 0.45 then
            Salvage:ResolveDisenchant()
        end
        Salvage:MaybeShow()
        return
    end

    if event == "PLAYER_REGEN_ENABLED" then
        -- Combat blocked every secure-button touch; repaint now that it is over.
        if frame and frame:IsShown() then Salvage:Refresh() end
        Salvage:MaybeShow()
        return
    end
end)
