--[[--------------------------------------------------------------------------
Offline checks for Salvage Deals.  Runs against tests/mock_wow.lua with no
client: the maths, the catalogue and the filters are all deterministic, so a
regression shows up here instead of in game.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local passed, failed = 0, 0
local messages = {}

local function ok(condition, label, detail)
    if condition then
        passed = passed + 1
    else
        failed = failed + 1
        messages[#messages + 1] = "FAIL  " .. label .. (detail and ("  -> " .. tostring(detail)) or "")
    end
end

local function near(a, b, tolerance)
    if not a or not b then return false end
    return math.abs(a - b) <= (tolerance or 0.01)
end

local function findRecipe(itemID)
    for _, record in ipairs(ns.Catalog:Records()) do
        if record.itemID == itemID then return record end
    end
    return nil
end

local function findRow(itemID)
    for _, row in ipairs(ns.Model:Visible()) do
        if row.itemID == itemID then return row end
    end
    for _, row in ipairs(ns.Model.rows) do
        if row.itemID == itemID then return row end
    end
    return nil
end

--------------------------------------------------------------------------------
-- Boot
--------------------------------------------------------------------------------

ns:DB()
ns.Catalog:Load()

-- Distinct recipes that share an output must keep their own ingredients.
do
    local recipes = ns.Data.recipes
    ok(recipes[9950][5][1] == 12803, "Life to Earth uses Living Essence")
    ok(recipes[9947][5][1] == 12808, "Undeath to Water uses Essence of Undeath")
    ok(recipes[49969][5][3] == 11135, "Greater Mystic Wand uses Greater Mystic Essence")
    ok(recipes[6939][5][1] == 10559, "crafting the mortar uses a tube, separate from reloading")
    ok(recipes[51430][5][7] == 17012, "seasonal Bottomless Bag uses Core Leather")
end

ok(ns:Settings().minProfit == 100, "profit floor defaults to one silver", ns:Settings().minProfit)
ok(ns:Settings().minMargin == 0.10, "margin floor defaults to 10%", ns:Settings().minMargin)
ns.UI:OnLogin()
ns:DB().settings.onlyProfitable = false

--------------------------------------------------------------------------------
-- 1. Catalogue integrity
--------------------------------------------------------------------------------

local records = ns.Catalog:Records()
ok(#records > 2200, "catalogue has the whole server", #records)

local badReagent, badItem, badCount = 0, 0, 0
for _, record in ipairs(records) do
    if not record.itemID or record.itemID == 0 then badItem = badItem + 1 end
    if #record.reagents == 0 then badReagent = badReagent + 1 end
    for _, slot in ipairs(record.reagents) do
        if not slot.count or slot.count <= 0 then badCount = badCount + 1 end
        for _, id in ipairs(slot.ids) do
            if not ns:ItemName(id) then badCount = badCount + 1 end
        end
    end
end
ok(badItem == 0, "every recipe has an output item", badItem)

-- Every id must have metadata in the bundled table, not just a fallback name.
local missingMeta, missingReagentMeta = 0, 0
for _, record in ipairs(records) do
    if not ns.Data.items[record.itemID] then missingMeta = missingMeta + 1 end
    for _, slot in ipairs(record.reagents) do
        for _, id in ipairs(slot.ids) do
            if not ns.Data.items[id] then missingReagentMeta = missingReagentMeta + 1 end
        end
    end
end
ok(missingMeta == 0, "every output item has bundled metadata", missingMeta)
ok(missingReagentMeta == 0, "every reagent has bundled metadata", missingReagentMeta)
ok(badReagent == 0, "every recipe has reagents", badReagent)
ok(badCount == 0, "every reagent resolves and has a positive count", badCount)

local lens = findRecipe(10504)
ok(lens ~= nil, "Green Lens is in the catalogue")
if lens then
    ok(lens.itemID == 10504, "Green Lens output id", lens.itemID)
    ok(#lens.reagents == 5, "Green Lens reagent slots", #lens.reagents)
    ok(lens.reagents[1].ids[1] == 4304 and lens.reagents[1].count == 8,
        "Green Lens first reagent is 8 x Thick Leather")
end

local professions = ns.Catalog:ProfessionCounts()
ok((professions["Engineering"] or 0) > 100, "engineering recipes counted", professions["Engineering"])

--------------------------------------------------------------------------------
-- 1b. Recipes that are not in this client build
--------------------------------------------------------------------------------

ok(ns:Settings().inGameOnly == true, "the in-the-game filter defaults on")

local unavailable, unavailableRow = 0, nil
for _, record in ipairs(records) do
    if record.available == false then
        unavailable = unavailable + 1
        local row = ns.Model.byRecipe and ns.Model.byRecipe[record.recipeID]
        if not unavailableRow and row and row.viewEligible then unavailableRow = record end
    end
end
ok(unavailable > 0, "the catalogue knows which recipes this build does not have", unavailable)
local rawUnavailable = 0
for _, entry in pairs(ns.Data.recipes) do
    if entry[6] == 0 then rawUnavailable = rawUnavailable + 1 end
end
ok(ns.Data.availability and ns.Data.availability.unavailable == rawUnavailable,
    "the bundled count agrees", rawUnavailable)

local settings = ns:Settings()
local fake = {
    viewEligible = true, inGame = false, profession = "", quality = 2,
    flags = {}, cost = 100, profit = 1000, margin = 0.5, recipe = {},
}
settings.inGameOnly = true
ok(not ns.Model.PassesFilter(fake, settings), "an out-of-build craft is filtered when the filter is on")
settings.inGameOnly = false
ok(ns.Model.PassesFilter(fake, settings), "and is allowed when it is off")
settings.inGameOnly = true

if unavailableRow then
    local row = ns.Model.byRecipe and ns.Model.byRecipe[unavailableRow.recipeID]
    ok(row ~= nil, "the unavailable recipe still has a row behind the toggle", unavailableRow.itemID)
    if row then
        ok(row.inGame == false, "the row is marked as out of this build", row.itemID)
        ok(not ns.Model.PassesFilter(row, ns:Settings()), "and the default filters hide it")
    end
end

-- Its unique reagent is not in the scan plan while the filter is on.
local usedReagents = {}
for _, record in ipairs(records) do
    if record.available ~= false then
        for _, slot in ipairs(record.reagents) do
            for _, id in ipairs(slot.ids) do usedReagents[id] = true end
        end
    end
end
local uniqueReagent
for _, record in ipairs(records) do
    if record.available == false then
        for _, slot in ipairs(record.reagents) do
            for _, id in ipairs(slot.ids) do
                if not usedReagents[id] then uniqueReagent = uniqueReagent or id end
            end
        end
    end
end
ok(uniqueReagent ~= nil, "an out-of-build recipe has a reagent nothing in-build uses", uniqueReagent)
if uniqueReagent then
    local function InPlan(itemID)
        for _, id in ipairs(ns.Catalog:ReagentIDs()) do
            if id == itemID then return true end
        end
        return false
    end
    ok(not InPlan(uniqueReagent), "the scan plan skips reagents only out-of-build recipes need",
        uniqueReagent)
    ns:SetSetting("inGameOnly", false)
    ok(InPlan(uniqueReagent), "and prices them when the player asks to see everything", uniqueReagent)
    ns:SetSetting("inGameOnly", true)
    ok(not InPlan(uniqueReagent), "then drops them again", uniqueReagent)
end

--------------------------------------------------------------------------------
-- 1c. A client read belongs to one build
--------------------------------------------------------------------------------

local database = ns:DB()
database.client[990001] = {
    item = 10504, made = 1, prof = "Engineering", cat = "Misc",
    r = { { 4304, 8 } }, learned = true, at = time(), build = "1",
}
ns.Catalog:Build()
ok(database.client[990001] == nil, "a recipe read on an older client build is dropped")
database.client[990002] = {
    item = 10504, made = 1, prof = "Engineering", cat = "Misc",
    r = { { 4304, 3 }, { {4304}, 5 } }, learned = true, at = time(), build = ns:RecipeStamp(),
}
ns.Catalog:Build()
ok(database.client[990002] ~= nil, "a recipe read on this client build is kept")
local verifiedRow
for _, record in ipairs(ns.Catalog:Records()) do
    if record.recipeID == 990002 then verifiedRow = record end
end
ok(verifiedRow and verifiedRow.source == "client" and verifiedRow.available == true,
    "the verified row wins and is in this build")
ok(#verifiedRow.reagents == 1 and verifiedRow.reagents[1].count == 8,
    "repeated slots share one price ladder")
database.client[990002] = nil
ns.Catalog:Build()

--------------------------------------------------------------------------------
-- 1d. The client's item database is the second opinion
--------------------------------------------------------------------------------

local instant = C_Item.GetItemInfoInstant
C_Item.GetItemInfoInstant = function() return nil end
ns:InvalidateItem()
ns.Model:Rebuild()
ok(lens and ns.Model.byRecipe[lens.recipeID] and ns.Model.byRecipe[lens.recipeID].inGame == false,
    "an item the client does not know makes its craft out-of-build")
C_Item.GetItemInfoInstant = instant
ns:InvalidateItem()
ns.Model:Rebuild()
ok(lens and ns.Model.byRecipe[lens.recipeID] and ns.Model.byRecipe[lens.recipeID].inGame == true,
    "and is restored once the client knows it")

--------------------------------------------------------------------------------
-- 1e. Season of Discovery is not released on this realm
--------------------------------------------------------------------------------

ok(ns:IsSoDRealm() == false, "the test client is not a Season of Discovery realm")

local sodRecord, sodRow
for _, record in ipairs(records) do
    if record.sodOnly and record.available ~= false then
        local row = ns.Model.byRecipe and ns.Model.byRecipe[record.recipeID]
        if row and row.viewEligible then
            sodRecord, sodRow = record, row
            break
        end
    end
end
ok(sodRecord ~= nil, "the catalogue carries Season of Discovery recipes")
if sodRecord then
    ok(sodRow.inGame == false, "a SoD craft is not ranked on a Forever realm", sodRecord.itemID)
    ok(not ns.Model.PassesFilter(sodRow, ns:Settings()), "and the released filter hides it")
end

local function InPlan(itemID)
    for _, id in ipairs(ns.Catalog:ReagentIDs()) do
        if id == itemID then return true end
    end
    return false
end

-- 213369 is only a reagent of Season of Discovery recipes.
ok(not InPlan(213369), "the scan plan skips SoD-only reagents")

-- On an actual Season of Discovery realm the same recipe is released again.
C_Seasons = {
    HasActiveSeason = function() return true end,
    GetActiveSeason = function() return 2 end,
}
ns:ResetSeasonCache()
ns.Catalog:Build()
ns.Model:Rebuild()
ok(ns:IsSoDRealm() == true, "the season check follows the client")
local sodRowAgain = sodRecord and ns.Model.byRecipe[sodRecord.recipeID]
ok(sodRowAgain and sodRowAgain.inGame == true, "the SoD recipe is ranked on a SoD realm")
ok(InPlan(213369), "and its reagents are priced there")

C_Seasons = nil
ns:ResetSeasonCache()
ns.Catalog:Build()
ns.Model:Rebuild()
ok(ns:IsSoDRealm() == false, "the realm check goes back when the season is gone")
ok(not InPlan(213369), "and the SoD reagents leave the plan again")

--------------------------------------------------------------------------------
-- 2. Disenchant estimates
--------------------------------------------------------------------------------

local estimate = ns.Disenchant:Estimate(10504)
ok(estimate ~= nil, "Green Lens has a disenchant estimate")
if estimate then
    ok(estimate.source == "table", "estimate comes from the table", estimate.source)
    ok(estimate.rows[1].itemID == 11178, "Green Lens -> Large Radiant Shard", estimate.rows[1].itemID)
    ok(near(estimate.rows[1].perCast, 1), "one shard per disenchant", estimate.rows[1].perCast)
    ok(estimate.status == "corroborated", "bracket is corroborated", estimate.status)
end

-- Epic gear at 61+ is one Nexus Crystal on this server, not the published 1-2.
local epicEstimate = ns.Disenchant:Estimate(12640)
ok(epicEstimate ~= nil, "epic 61+ has an estimate")
if epicEstimate then
    ok(#epicEstimate.rows == 1, "epic 61+ has a single outcome", #epicEstimate.rows)
    ok(epicEstimate.rows[1].itemID == 20725, "epic 61+ disenchants into a Nexus Crystal",
        epicEstimate.rows[1].itemID)
    ok(near(epicEstimate.rows[1].perCast, 1), "exactly one crystal", epicEstimate.rows[1].perCast)
    ok(near(epicEstimate.perCastTotal, 1), "one crystal per cast in total", epicEstimate.perCastTotal)
end

ns:SetSetting("epicClassic", true)
local classicEstimate = ns.Disenchant:Estimate(12640)
ok(classicEstimate and near(classicEstimate.perCastTotal, 1.5), "the Classic split is available on request",
    classicEstimate and classicEstimate.perCastTotal)
ns:SetSetting("epicClassic", false)
local backToSingle = ns.Disenchant:Estimate(12640)
ok(backToSingle and near(backToSingle.perCastTotal, 1), "and can be switched back",
    backToSingle and backToSingle.perCastTotal)

-- Wands cannot be disenchanted at all on this client.
local wand = ns:Item(11288)
ok(wand ~= nil, "wand item resolves")
ok(ns.IsWand(wand), "Greater Magic Wand is recognised as a wand", wand and wand.subclassName)
ok(not ns.IsDisenchantable(wand), "a wand is not disenchantable")
local wandEstimate, wandReason = ns.Disenchant:Estimate(11288)
ok(wandEstimate == nil and type(wandReason) == "string", "no estimate for a wand", wandReason)

local staff = ns:Item(249454)
ok(not ns.IsWand(staff), "a staff is not a wand", staff and staff.subclassName)
ok(ns.IsDisenchantable(staff), "a staff is still disenchantable")

ns.Model:Rebuild()
ok(findRow(11288) == nil, "the wand has no row in the ranking")

-- Rare gear at 56-65 is exactly one Large Brilliant Shard here.
local rare = ns.Disenchant:Estimate(20479)
ok(rare ~= nil, "rare 62 has an estimate")
if rare then
    ok(#rare.rows == 1, "one outcome for a rare", #rare.rows)
    ok(rare.rows[1].itemID == 14344, "large brilliant shard", rare.rows[1].itemID)
    ok(near(rare.rows[1].perCast, 1), "exactly one shard", rare.rows[1].perCast)
    ok(near(rare.perCastTotal, 1), "one shard per cast", rare.perCastTotal)
end

ns:SetSetting("rareClassic", true)
local rareClassic = ns.Disenchant:Estimate(20479)
ok(rareClassic and near(rareClassic.perCastTotal, 1), "classic table still totals one item",
    rareClassic and rareClassic.perCastTotal)
ok(rareClassic and #rareClassic.rows == 2, "classic table has the crystal alternative",
    rareClassic and #rareClassic.rows)
ns:SetSetting("rareClassic", false)
local rareBack = ns.Disenchant:Estimate(20479)
ok(rareBack and #rareBack.rows == 1, "and switches back to the single shard", rareBack and #rareBack.rows)

-- A blue item above the table's last bracket must say so instead of guessing.
local unknownItem
for _, record in ipairs(records) do
    local item = ns:Item(record.itemID)
    if item.quality == 3 and item.classID == 4 and item.itemLevel > 70 then
        unknownItem = item
        break
    end
end
if unknownItem then
    local none, reason = ns.Disenchant:Estimate(unknownItem.id)
    ok(none == nil and type(reason) == "string", "no table for high-level rare", reason)
else
    ok(true, "no high-level rare sample in this catalogue")
end

-- Generic green armour: the bracket is chosen from quality, class and iLvl.
local green
for _, record in ipairs(records) do
    local item = ns:Item(record.itemID)
    if item.quality == 2 and item.classID == 4 and item.itemLevel >= 16 and item.itemLevel <= 20 then
        green = item
        break
    end
end
if green then
    local greenEstimate = ns.Disenchant:Estimate(green.id)
    ok(greenEstimate ~= nil, "green armour has an estimate")
    if greenEstimate then
        local hasDust = false
        for _, row in ipairs(greenEstimate.rows) do
            if row.itemID == 10940 then hasDust = true end
        end
        ok(hasDust, "green 16-20 armour includes Strange Dust")
    end
end

--------------------------------------------------------------------------------
-- 2b. The Arcane Salvager bonus
--------------------------------------------------------------------------------

-- On a green item the salvager's buff gives the material that dropped a second
-- roll: +1 dust or essence at the buff's chance.  The expected addition is the
-- material *type* chance times that chance, not a flat +0.5 per row.
local function RowFor(estimate, itemID)
    for _, row in ipairs(estimate and estimate.rows or {}) do
        if row.itemID == itemID then return row end
    end
    return nil
end

if green then
    ns:SetSetting("salvager", false)
    local plain = ns.Disenchant:Estimate(green.id)
    ns:SetSetting("salvager", true)
    local boosted = ns.Disenchant:Estimate(green.id)

    ok(plain and boosted, "a green item estimates both ways")
    ok(plain and plain.salvager == false, "without the buff it is not marked")
    ok(boosted and boosted.salvager == true, "with it on, the estimate says so")

    local plainDust, boostDust = RowFor(plain, 10940), RowFor(boosted, 10940)
    ok(plainDust and boostDust, "strange dust is in both")
    if plainDust and boostDust then
        ok(near(boostDust.perCast - plainDust.perCast, (plainDust.chance / 100) * 0.5),
            "dust gains its drop chance times the buff", boostDust.perCast - plainDust.perCast)
        ok(near(boostDust.perCast, plainDust.perCast + 0.375),
            "75% dust chance is +0.375 per disenchant", boostDust.perCast)
    end

    local plainEssence, boostEssence = RowFor(plain, 10939), RowFor(boosted, 10939)
    if plainEssence and boostEssence then
        ok(near(boostEssence.perCast - plainEssence.perCast, (plainEssence.chance / 100) * 0.5),
            "essence gains the same way", boostEssence.perCast - plainEssence.perCast)
    end

    local plainShard, boostShard = RowFor(plain, 10978), RowFor(boosted, 10978)
    if plainShard and boostShard then
        ok(near(boostShard.perCast, plainShard.perCast), "shards are unaffected",
            boostShard.perCast - plainShard.perCast)
    end

    -- The bonus is a setting, because the 50% is a community estimate.
    ns:SetSetting("salvagerBonus", 0.25)
    local quarter = ns.Disenchant:Estimate(green.id)
    local quarterDust = RowFor(quarter, 10940)
    ok(quarterDust and plainDust and near(quarterDust.perCast - plainDust.perCast,
        (plainDust.chance / 100) * 0.25), "a 25% bonus adds half as much",
        quarterDust and plainDust and (quarterDust.perCast - plainDust.perCast))
    ns:SetSetting("salvagerBonus", 0.5)

    -- Blue and purple items are unaffected.
    ns:SetSetting("salvager", false)
    local plainRare = ns.Disenchant:Estimate(20479)
    ns:SetSetting("salvager", true)
    local boostRare = ns.Disenchant:Estimate(20479)
    ok(plainRare and boostRare and near(plainRare.perCastTotal, boostRare.perCastTotal),
        "a blue item is untouched", boostRare and boostRare.perCastTotal)
    ok(boostRare and boostRare.salvager == false, "and is not marked as boosted")
end

--------------------------------------------------------------------------------
-- 3. Money and formatting
--------------------------------------------------------------------------------

ok(ns.Money(0) == "0c", "money 0", ns.Money(0))
ok(ns.Money(5) == "5c", "money copper", ns.Money(5))
ok(ns.Money(150) == "1s 50c", "money silver", ns.Money(150))
ok(ns.Money(10000) == "1g", "money gold", ns.Money(10000))
ok(ns.Money(15000) == "1g 50s", "money gold+silver", ns.Money(15000))
ok(ns.MoneySigned(15000) == "+1g 50s", "signed money", ns.MoneySigned(15000))
ok(ns.MoneySigned(-15000) == "-1g 50s", "signed loss", ns.MoneySigned(-15000))
ok(ns.Percent(1.5) == "+150%", "percent", ns.Percent(1.5))
ok(ns:Comma(1455) == "1,455", "comma", ns:Comma(1455))

-- Profit columns are shown to the silver; tooltips keep the copper.
ok(ns.MoneySilver(0) == "0c", "silver money zero", ns.MoneySilver(0))
ok(ns.MoneySilver(40) == "40c", "sub-silver stays copper", ns.MoneySilver(40))
ok(ns.MoneySilver(143) == "1s", "copper is rounded away", ns.MoneySilver(143))
ok(ns.MoneySilver(250) == "3s", "rounds to the nearest silver", ns.MoneySilver(250))
ok(ns.MoneySilver(10480) == "1g 5s", "gold and silver", ns.MoneySilver(10480))
ok(ns.MoneySilverSigned(300) == "+3s", "signed silver", ns.MoneySilverSigned(300))
ok(ns.MoneySilverSigned(-300) == "-3s", "signed silver loss", ns.MoneySilverSigned(-300))

--------------------------------------------------------------------------------
-- 4. Depth pricing
--------------------------------------------------------------------------------

ns:DB().prices[5000] = { low = 100, levels = { { price = 100, qty = 2 }, { price = 200, qty = 3 } },
                        at = time(), complete = true }
local cost = ns.Prices:Depth(5000, 3)
ok(cost == 400, "ladder cost for 3", cost)
local exact, exactFilled, _, exactThin = ns.Prices:Depth(5000, 5)
ok(exact == 800 and exactFilled == 5 and exactThin == false, "ladder covers 5 exactly", exact)
local deep, filled, _, thin = ns.Prices:Depth(5000, 10)
ok(filled == 5, "ladder reports actual coverage, excluding extrapolated units", filled)
ok(thin == true, "ladder marks a thin market")
ok(near(deep, 1800), "thin units use the deepest seen price", deep)
local noneItem = ns.Prices:Depth(999999, 3)
ok(noneItem == nil, "unknown item has no cost")

--------------------------------------------------------------------------------
-- 5. Model economics (Green Lens)
--------------------------------------------------------------------------------

-- Give every material a price so the filter tests have a populated table, then
-- pin the exact prices Green Lens is checked against.
for _, itemID in ipairs(ns.Catalog:ReagentIDs()) do
    ns:DB().prices[itemID] = { low = 100, levels = { { price = 100, qty = 1000 } }, at = time() }
end
for materialID in pairs(ns.Disenchant.Materials) do
    ns:DB().prices[materialID] = { low = 100, levels = { { price = 100, qty = 1000 } }, at = time() }
end

local prices = {
    [4304] = 500, [1529] = 100, [7909] = 200, [10286] = 1000, [8153] = 300, [11178] = 9000,
}
for itemID, unit in pairs(prices) do
    ns:DB().prices[itemID] = { low = unit, levels = { { price = unit, qty = 500 } }, at = time() }
end

ns:DB().settings.onlyProfitable = false
ns.Model:Rebuild()

local row = findRow(10504)
ok(row ~= nil, "Green Lens row exists")
if row then
    local expectedCost = 8 * 500 + 3 * 100 + 3 * 200 + 2 * 1000 + 2 * 300
    ok(row.cost == expectedCost, "material cost", row.cost)
    ok(near(row.deNet, 9000 * 0.95), "DE value after the cut", row.deNet)
    ok(near(row.profit, 9000 * 0.95 - expectedCost), "profit", row.profit)
    ok(near(row.margin, (9000 * 0.95 - expectedCost) / expectedCost, 0.001), "margin", row.margin)
    ok(row.confidence == 3, "fresh prices are high confidence", row.confidence)
    ok(row.vendorProfit ~= nil, "vendor floor computed")
end

-- Buying the item outright is ranked beside making it, on the same value and
-- its own cost: what the auction house asks for one of them.
local function findKindRow(itemID, kind)
    for _, candidate in ipairs(ns.Model:Visible()) do
        if candidate.itemID == itemID and (candidate.kind or "craft") == kind then return candidate end
    end
    for _, candidate in ipairs(ns.Model.rows) do
        if candidate.itemID == itemID and (candidate.kind or "craft") == kind then return candidate end
    end
    return nil
end
ns:DB().prices[10504] = { low = 2000, levels = { { price = 2000, qty = 50 } }, at = time() }
ns.Model:Rebuild()
local buyRow = ns.Model:RowByKey("buy:10504")
ok(buyRow ~= nil, "a priced item gets a buy row")
if buyRow then
    ok(buyRow.kind == "buy", "and it is marked as a buy", buyRow.kind)
    ok(buyRow.cost == 2000, "costing the auction price of one", buyRow.cost)
    ok(near(buyRow.deNet, 9000 * 0.95), "with the same disenchant value", buyRow.deNet)
    ok(near(buyRow.profit, 9000 * 0.95 - 2000), "and profit over that price", buyRow.profit)
    ok(near(buyRow.margin, (9000 * 0.95 - 2000) / 2000, 0.001), "margin over that price", buyRow.margin)
end
local craftRow = findKindRow(10504, "craft")
ok(craftRow ~= nil and craftRow.kind == "craft", "the craft row is still beside it")
ok(craftRow ~= nil and buyRow ~= nil and craftRow.key ~= buyRow.key, "the two rows are distinct")
ok(craftRow ~= nil and craftRow.cost ~= buyRow.cost, "with different costs", craftRow and craftRow.cost)

ns:DB().settings.showBuys = false
ns.Model:Rebuild()
ok(ns.Model:RowByKey("buy:10504") == nil, "turning buying off removes the row")
ok(findKindRow(10504, "craft") ~= nil, "and keeps the craft")
ns:DB().settings.showBuys = true
ns:DB().prices[10504] = nil
ns.Model:Rebuild()
ok(ns.Model:RowByKey("buy:10504") == nil, "an item with no price has nothing to buy")

-- Break-even, and how much of it is buyable under that ceiling.
ns:DB().prices[10504] = {
    low = 2000,
    levels = { { price = 2000, qty = 5 }, { price = 9000, qty = 5 } },
    at = time(),
}
ns.Model:Rebuild()
local ceilingBuy = ns.Model:RowByKey("buy:10504")
ok(ceilingBuy ~= nil, "the buy row is back for the ceiling checks")
if ceilingBuy then
    ok(near(ceilingBuy.breakEven, 9000 * 0.95), "break-even is the value net of the cut", ceilingBuy.breakEven)
    ok(ceilingBuy.affordUnits == 5, "only the units under break-even count", ceilingBuy.affordUnits)
    ok(ceilingBuy.affordCost == 10000, "and their cost is the cheap part of the ladder", ceilingBuy.affordCost)
    ok(near(ceilingBuy.best, ceilingBuy.profit * ceilingBuy.margin), "best is profit times margin", ceilingBuy.best)
end
local ceilingCraft = findKindRow(10504, "craft")
ok(ceilingCraft and near(ceilingCraft.breakEven, 9000 * 0.95),
    "a craft's break-even is the same value", ceilingCraft and ceilingCraft.breakEven)
ok(ceilingCraft and ceilingCraft.affordUnits == 5,
    "and it knows how much of its own item is under that price", ceilingCraft and ceilingCraft.affordUnits)

-- The stop price holds the ceiling to the margin floor the player set.
ns:DB().settings.minMargin = 0.10
ns.Model:Rebuild()
local stopped = ns.Model:RowByKey("buy:10504")
ok(stopped ~= nil, "the buy row survives a margin floor")
ok(stopped and near(stopped.stopPrice, (9000 * 0.95) / 1.10, 0.01),
    "stop price is the value divided by one plus the floor", stopped and stopped.stopPrice)
ok(stopped and stopped.affordUnits == 5, "and only the units under it count", stopped and stopped.affordUnits)
ok(stopped and stopped.marginFloor == 0.10, "the floor it used is on the row")
ns:DB().settings.minMargin = 0
ns.Model:Rebuild()

-- A buy row is an auction house flip: the recipe filters do not apply to it.
ns:DB().settings.knownOnly = true
ns.Model:Rebuild()
local buySurvives = false
for _, entry in ipairs(ns.Model:Visible()) do
    if entry.key == "buy:10504" then buySurvives = true end
end
ok(buySurvives, "a buy row survives 'Recipes I know'")
ns:DB().settings.knownOnly = false

-- The explainer names the filter that hid a row.
local filterState = {
    inGameOnly = true, profession = "", quality = 0, knownOnly = false,
    hideThin = false, search = "", onlyProfitable = false,
    minMargin = 0, minProfit = 0, maxCost = 0,
}
ns.Model:Rebuild()
local explained = findKindRow(10504, "craft")
local quiet = ns.Model.WhyExcluded(explained, filterState)
ok(#quiet == 0, "a visible row has no reasons", #quiet)
filterState.minMargin = 0.9
local loud = ns.Model.WhyExcluded(explained, filterState)
ok(#loud == 1, "a margin floor is one reason", #loud)
ok(loud[1] and loud[1]:find("margin", 1, true) ~= nil, "and it says margin", loud[1])
filterState.minMargin = 0
filterState.search = "no such thing"
local searched = ns.Model.WhyExcluded(explained, filterState)
ok(searched[1] and searched[1]:find("search", 1, true) ~= nil, "the search box is named", searched[1])
ns:DB().prices[10504] = nil
ns.Model:Rebuild()

-- A cut set to 0 must raise the DE value by exactly 5%.
ns:DB().settings.cut = 0
ns.Model:Rebuild()
local noCut = findRow(10504)
ok(noCut and near(noCut.deNet, 9000), "no auction house cut", noCut and noCut.deNet)
ns:DB().settings.cut = 0.05
ns.Model:Rebuild()

--------------------------------------------------------------------------------
-- 6. Filters
--------------------------------------------------------------------------------

ns:DB().settings.onlyProfitable = false
ns:DB().settings.minMargin = 0
ns:DB().settings.minProfit = 0
ns:DB().settings.profession = "Engineering"
ns:DB().settings.quality = 3
ns:DB().settings.search = "green lens"
ns.Model:Rebuild()
ok(#ns.Model:Visible() == 1, "filters narrow to Green Lens", #ns.Model:Visible())

ns:DB().settings.search = "lens"
ns.Model:Rebuild()
ok(#ns.Model:Visible() == 2, "search finds both lenses", #ns.Model:Visible())

ns:DB().settings.search = ""
ns:DB().settings.profession = ""
ns.Model:Rebuild()
ok(#ns.Model:Visible() > 100, "clearing search and profession restores the rares", #ns.Model:Visible())

ns:DB().settings.quality = 0
ns.Model:Rebuild()
local allVisible = #ns.Model:Visible()
ok(allVisible > 300, "clearing quality shows every priced craft", allVisible)

ns:DB().settings.onlyProfitable = true
ns.Model:Rebuild()
for _, entry in ipairs(ns.Model:Visible()) do
    if not entry.profit or entry.profit <= 0 then
        ok(false, "profitable filter let a loss through", entry.name)
        break
    end
end
ok(true, "profitable filter only shows profits")

ns:DB().settings.minProfit = 5000
ns.Model:Rebuild()
for _, entry in ipairs(ns.Model:Visible()) do
    if (entry.profit or 0) < 5000 then
        ok(false, "min profit filter", entry.name)
        break
    end
end
ok(true, "minimum profit respected")
ns:DB().settings.minProfit = 0

-- Margin floor: the default view hides thin deals.
ns:DB().settings.minMargin = 0.10
ns.Model:Rebuild()
local thin = 0
for _, entry in ipairs(ns.Model:Visible()) do
    if not entry.margin or entry.margin < 0.10 then thin = thin + 1 end
end
ok(thin == 0, "margin floor hides anything under 10%", thin)
ok(#ns.Model:Visible() > 0, "margin floor still shows the good ones", #ns.Model:Visible())

ns:DB().settings.minMargin = 0
ns.Model:Rebuild()
local thinWithout = 0
for _, entry in ipairs(ns.Model:Visible()) do
    if entry.margin and entry.margin < 0.10 then thinWithout = thinWithout + 1 end
end
ok(thinWithout > 0, "dropping the floor brings the thin deals back", thinWithout)
ok(#ns.Model:Visible() > 0, "and keeps the rest", #ns.Model:Visible())

-- Profit floor: copper-level profits are hidden by default.
ns:DB().settings.minMargin = 0
ns:DB().settings.minProfit = 100
ns.Model:Rebuild()
local underSilver = 0
for _, entry in ipairs(ns.Model:Visible()) do
    if (entry.profit or 0) < 100 then underSilver = underSilver + 1 end
end
ok(underSilver == 0, "nothing under one silver of profit is shown", underSilver)

ns:DB().settings.minProfit = 0
ns.Model:Rebuild()
local copperProfits = 0
for _, entry in ipairs(ns.Model:Visible()) do
    if entry.profit and entry.profit < 100 then copperProfits = copperProfits + 1 end
end
ok(copperProfits > 0, "dropping the floor shows copper profits again", copperProfits)

ns:DB().settings.onlyProfitable = false
ns:DB().settings.minMargin = 0
ns:DB().settings.minProfit = 0
ns.Model:Rebuild()

--------------------------------------------------------------------------------
-- 6b. Vendor view
--------------------------------------------------------------------------------

ok(ns:Settings().view == "salvage", "default view is salvage", ns:Settings().view)

ns:DB().settings.view = "vendor"
ns:DB().settings.minMargin = 0
ns:DB().settings.minProfit = 0
ns:DB().settings.onlyProfitable = false
ns:DB().settings.profession = ""
ns:DB().settings.quality = 0
ns:DB().settings.search = ""
ns.Model:Rebuild()

local vendorRows = ns.Model:Visible()
ok(#vendorRows > 100, "vendor view ranks every craftable item", #vendorRows)

local wandInVendor = false
for _, row in ipairs(vendorRows) do
    if row.itemID == 11288 then wandInVendor = true end
end
ok(wandInVendor, "a wand is ranked for vendor profit even though it cannot be disenchanted")

local lensVendor = findRow(10504)
ok(lensVendor ~= nil, "Green Lens is scored in the vendor view")
if lensVendor then
    ok(lensVendor.viewEligible, "Green Lens is vendor eligible")
    ok(lensVendor.vendorValue == lensVendor.item.vendorSell * lensVendor.made, "vendor value is per craft",
        lensVendor.vendorValue)
    ok(lensVendor.profitVendor == lensVendor.vendorValue - lensVendor.cost, "vendor profit is value minus cost",
        lensVendor.profitVendor)
    ok(lensVendor.profit == lensVendor.profitVendor, "the headline profit is the vendor one", lensVendor.profit)
    ok(lensVendor.value == lensVendor.vendorValue, "the value column shows the vendor value", lensVendor.value)
end

-- The vendor view must include things the salvage view throws away.
local salvageOnly = 0
for _, row in ipairs(ns.Model.rows) do
    if row.deEligible then salvageOnly = salvageOnly + 1 end
end
ok(salvageOnly > 0, "the vendor set still contains disenchantable items too", salvageOnly)

ns:DB().settings.view = "salvage"
ns.Model:Rebuild()
local lensSalvage = findRow(10504)
ok(lensSalvage and lensSalvage.profit == lensSalvage.profitDe, "switching back restores the disenchant profit",
    lensSalvage and lensSalvage.profit)
ok(findRow(11288) == nil, "the wand leaves the salvage view again")

--------------------------------------------------------------------------------
-- 7. Sorting
--------------------------------------------------------------------------------

ns:DB().settings.sort = "margin"
ns:DB().settings.desc = true
ns.Model:Rebuild()
local previous = math.huge
local sorted = true
for _, entry in ipairs(ns.Model:Visible()) do
    local value = entry.margin or -math.huge
    if value > previous + 1e-9 then sorted = false break end
    previous = value
end
ok(sorted, "margin sort descends")

ns:DB().settings.sort = "profit"
ns:DB().settings.desc = true
ns.Model:Rebuild()
previous = math.huge
sorted = true
for _, entry in ipairs(ns.Model:Visible()) do
    local value = entry.profit or -math.huge
    if value > previous + 1e-9 then sorted = false break end
    previous = value
end
ok(sorted, "profit sort descends")

--------------------------------------------------------------------------------
-- 8. Loot parsing (learned disenchants)
--------------------------------------------------------------------------------

local parsed = ns.Learn.ParseLoot(
    "You receive loot: |cff0070dd|Hitem:11178:0:0:0:0:0:0:0|h[Large Radiant Shard]|h|r x2.")
ok(#parsed == 1, "one loot entry parsed", #parsed)
ok(parsed[1] and parsed[1].itemID == 11178 and parsed[1].qty == 2, "shard x2 parsed")

local multi = ns.Learn.ParseLoot("You receive loot: |cffffffff|Hitem:10940:0:0:0:0:0:0:0|h[Strange Dust]|h|r x3, " ..
    "|cff0070dd|Hitem:11178:0:0:0:0:0:0:0|h[Large Radiant Shard]|h|r.")
ok(#multi == 2, "two loot entries parsed", #multi)
ok(multi[1] and multi[1].qty == 3, "dust quantity parsed", multi[1] and multi[1].qty)
ok(multi[2] and multi[2].qty == 1, "single item defaults to 1", multi[2] and multi[2].qty)

-- Measured data must beat the table.
ns:DB().measured[10504] = { casts = 2, mats = { [11178] = 2 } }
local measured = ns.Disenchant:Estimate(10504)
ok(measured and measured.source == "measured", "measured data wins", measured and measured.source)
ns:DB().measured[10504] = nil

-- ...but not when it contradicts a fixed outcome: 75 shards over 49 casts on an
-- item that always gives one is a counting error, not a discovery.
ns:DB().measured[10504] = { casts = 49, mats = { [11178] = 75 } }
local corrected = ns.Disenchant:Estimate(10504)
ok(corrected and corrected.source == "table", "deterministic table wins over impossible data",
    corrected and corrected.source)
ok(corrected and near(corrected.perCastTotal, 1), "and shows one shard", corrected and corrected.perCastTotal)
ok(corrected and type(corrected.note) == "string" and corrected.note:find("contradicted", 1, true) ~= nil,
    "and says why the measurement was ignored", corrected and corrected.note)
ns:SetSetting("epicClassic", false)

-- Two untagged casts cannot replace a variable distribution.
local spreadItem
for _, record in ipairs(records) do
    local item = ns:Item(record.itemID)
    if item.quality == 2 and item.classID == 4 then spreadItem = item break end
end
if spreadItem then
    ns:DB().measured[spreadItem.id] = { casts = 2, mats = { [10940] = 6 } }
    local spread = ns.Disenchant:Estimate(spreadItem.id)
    ok(spread and spread.source == "table", "small samples keep the variable bracket",
        spread and spread.source)
    ok(spread and spread.sampleNote and ns:Measured()[spreadItem.id].mats[10940] == 6,
        "small samples remain saved and the estimate explains their status")
    local prior = ns:DB().meta.learned or 0
    ns:DB().meta.learned = prior + 2
    ok(ns.Learn:Forget(spreadItem.id), "one item can be forgotten")
    ok(ns:DB().meta.learned == prior, "forgetting an item removes all its samples from the count")
    local afterForget = ns.Disenchant:Estimate(spreadItem.id)
    ok(afterForget and afterForget.source == "table", "forgetting restores the table",
        afterForget and afterForget.source)
end
ns:DB().measured[10504] = nil

--------------------------------------------------------------------------------
-- 9. Pruning and resets
--------------------------------------------------------------------------------

ns:DB().prices[424242] = { low = 1, levels = { { price = 1, qty = 1 } }, at = time() - 40 * 86400 }
ns.Prices:Prune()
ok(ns:DB().prices[424242] == nil, "old prices are pruned")

ok(_G.eitheror == nil, "no stray globals")

--------------------------------------------------------------------------------
-- 10. Client item data overrides the catalogue
--------------------------------------------------------------------------------

SetMockItem(10504, { name = "Green Lens", quality = 3, itemLevel = 49, class = 4,
                     subclass = 7, sell = 7770 })
ns:InvalidateItem(10504)
local clientItem = ns:Item(10504)
ok(clientItem and clientItem.loaded, "client item info is used", clientItem and clientItem.loaded)
ok(clientItem and clientItem.name == "Green Lens", "client name", clientItem and clientItem.name)
ok(clientItem and clientItem.classID == 4, "client class id from slot 12", clientItem and clientItem.classID)
ok(clientItem and clientItem.vendorSell == 7770, "client vendor price", clientItem and clientItem.vendorSell)

--------------------------------------------------------------------------------
-- 11. The scan pipeline end to end
--------------------------------------------------------------------------------

SetMockCommodity(4304, { { 90, 10 }, { 120, 40 } })
ns:DB().prices[4304] = nil
local started = ns.Prices:Enqueue({ 4304 }, "replace")
ok(started == true, "scan accepts a price request")
ok(_G.LastMockSearch() == 4304, "a search was sent for the material", _G.LastMockSearch())

-- The client answers: the driver must turn that into a price ladder.
local driver = ns.Prices.driver
local handler = driver:GetScript("OnEvent")
ok(type(handler) == "function", "the price driver has an event handler")
handler(driver, "COMMODITY_SEARCH_RESULTS_UPDATED", 4304)
FlushMockTimers()

local record = ns.Prices:Get(4304)
ok(record ~= nil, "a price was stored", record ~= nil)
if record then
    ok(record.low == 90, "lowest unit price", record.low)
    ok(#record.levels == 2, "two price levels kept", #record.levels)
    ok(ns.Prices:Depth(4304, 5) == 450, "cost walks the ladder", ns.Prices:Depth(4304, 5))
end
ok(ns.Prices:IsScanning() == false, "the scan finished")

--------------------------------------------------------------------------------
-- 11b. Item auctions are unit-priced, never divided by the stack
--------------------------------------------------------------------------------

-- The shape the live client returns for a plain item auction: 20 Ornate
-- Spyglasses on offer at 38s each.  Dividing the buyout by the quantity is
-- what made a 38s item read as 1s 90c and every recipe using one look cheap.
SetMockItemAuctions(5507, { { 3800, 20 }, { 6000, 19 } })
ns:DB().prices[5507] = nil
ok(ns.Prices:Enqueue({ 5507 }, "replace") == true, "scan accepts an item auction")
handler(driver, "ITEM_SEARCH_RESULTS_UPDATED", { itemID = 5507 })
FlushMockTimers()

local spyglass = ns.Prices:Get(5507)
ok(spyglass ~= nil, "an item auction was stored", spyglass ~= nil)
if spyglass then
    ok(spyglass.low == 3800, "the buyout is the unit price, not the stack", spyglass.low)
    ok(#spyglass.levels == 2, "both listings kept", #spyglass.levels)
    ok(ns.Prices:Depth(5507, 1) == 3800, "one unit costs one listing", ns.Prices:Depth(5507, 1))
    ok(ns.Prices:Depth(5507, 30) == 3800 * 20 + 6000 * 10, "a deep order walks both listings",
        ns.Prices:Depth(5507, 30))
end
ok(ns.Prices:IsScanning() == false, "the item scan finished")

--------------------------------------------------------------------------------
-- 12. Settings reset
--------------------------------------------------------------------------------

ns:DB().settings.sort = "margin"
ns:DB().settings.onlyProfitable = false
ns:DB().settings.cut = 0.25
ns:ResetSettings()
ok(ns:Settings().sort == "profit", "reset restores the sort", ns:Settings().sort)
ok(ns:Settings().onlyProfitable == true, "reset restores the profitable filter")
ok(math.abs(ns:Settings().cut - 0.05) < 1e-9, "reset restores the cut")

--------------------------------------------------------------------------------
-- 13. Money input parsing
--------------------------------------------------------------------------------

ok(ns.UI.ParseMoney("150") == 1500000, "plain number means gold", ns.UI.ParseMoney("150"))
ok(ns.UI.ParseMoney("1g 50s") == 15000, "gold and silver parsed", ns.UI.ParseMoney("1g 50s"))
ok(ns.UI.ParseMoney("2s 40c") == 240, "silver and copper parsed", ns.UI.ParseMoney("2s 40c"))
ok(ns.UI.ParseMoney("") == 0, "empty means zero", ns.UI.ParseMoney(""))
ok(ns.UI.ParseMoney("0") == 0, "zero parsed", ns.UI.ParseMoney("0"))

--------------------------------------------------------------------------------
-- 14. Auction house tools strip
--------------------------------------------------------------------------------

ns.AHBar:Attach()
ok(ns.AHBar.attachedTo == "auctionhouse", "strip falls back to the auction house", ns.AHBar.attachedTo)
ok(_G.SalvageDealsAHTools ~= nil, "the strip frame exists")

-- Build a fake Auctionator shopping tab with a Disenchant button in a child.
local shopping = CreateFrame("Frame", "AuctionatorShoppingFrame", UIParent)
local panel = CreateFrame("Frame", nil, shopping)
local disenchant = CreateFrame("Button", nil, panel)
disenchant:SetText("Disenchant (3)")

ns.AHBar:Attach()
ok(ns.AHBar.attachedTo == "auctionator", "strip finds Auctionator's Disenchant button", ns.AHBar.attachedTo)

local strip = _G.SalvageDealsAHTools
ok(strip ~= nil and strip:IsShown(), "strip is shown")
ok(strip and strip.salvage ~= nil and strip.undercut ~= nil, "both tool buttons exist")

local okClick = pcall(function()
    strip.salvage:GetScript("OnClick")()
    strip.undercut:GetScript("OnClick")()
end)
ok(okClick, "tool buttons click without error")

_G.AuctionatorShoppingFrame = nil
shopping:Hide()

--------------------------------------------------------------------------------
-- 15. Window smoke test
--------------------------------------------------------------------------------

ns:DB().settings.sort = "profit"
ns:DB().settings.desc = true
ns:DB().settings.onlyProfitable = false
ns.Model:Rebuild()

local okUI, errUI = pcall(function()
    ns.UI:Show()
    ns.UI:Layout()
    ns.UI:RefreshHeader()
    ns.UI:RefreshFooter()
    ns.UI:RefreshSidebar()
end)
ok(okUI, "window builds and refreshes", errUI)

local visible = ns.Model:Visible()
ok(#visible > 0, "rows available for selection", #visible)
if #visible > 0 then
    local okSelect, errSelect = pcall(function()
        ns.UI:SelectRow(visible[1])
        ns.UI:RefreshDetail()
    end)
    ok(okSelect, "selecting a row fills the detail panel", errSelect)
    ok(ns.UI.frame.detail.leftRows[1]:IsShown(), "first material line is shown")
    ok(#ns.UI.frame.detail.rightRows >= 1, "disenchant lines exist")

    local okStatus, errStatus = pcall(function()
        ns.UI:SetStatus("test status", "warn")
    end)
    ok(okStatus, "status line accepts a message", errStatus)

    -- The Arcane Salvager tick box: on by default, and it drives the setting.
    local check = ns.UI.frame.sidebar.salvagerCheck
    ok(check ~= nil, "the salvager tick box exists")
    if check then
        ok(check:GetChecked() == true, "and is ticked by default")
        ok(check.label:GetText():find("50", 1, true) ~= nil,
            "its label carries the chance", check.label:GetText())
        ns:SetSetting("salvager", false)
        ns.UI:RefreshSidebar()
        ok(check:GetChecked() == false, "unticking follows the setting")
        ns:SetSetting("salvager", true)
        ns.UI:RefreshSidebar()
        ok(check:GetChecked() == true, "and ticking it back")
    end

    -- The KIND column: every row says whether you would make it or buy it.
    ok(ns.UI.positions and ns.UI.positions.kind ~= nil, "the KIND column is laid out")
    local pooled = ns.UI.rowPool and ns.UI.rowPool[1]
    ok(pooled ~= nil and pooled.kind ~= nil, "rows carry a kind label")
    if pooled then
        local sawCraft = false
        for _, row in ipairs(ns.UI.rowPool or {}) do
            local entry = row.row
            if type(entry) == "table" and (entry.kind or "craft") == "craft"
                and row.kind:GetText() == "Craft" then
                sawCraft = true
                break
            end
        end
        ok(sawCraft, "a craft row says Craft")
    end

    -- With a priced item, its buy row is in the list and says so.
    local priced
    for _, entry in ipairs(ns.Model:Visible()) do
        if (entry.kind or "craft") == "craft" then priced = entry break end
    end
    if priced then
        ns:DB().prices[priced.itemID] = { low = 1000, levels = { { price = 1000, qty = 10 } }, at = time() }
        ns.Model:Rebuild()
        ns.UI:RefreshRows()
        local sawBuy = false
        for _, row in ipairs(ns.UI.rowPool or {}) do
            local entry = row.row
            if type(entry) == "table" and entry.kind == "buy" and row.kind:GetText() == "Buy" then
                sawBuy = true
                break
            end
        end
        ok(sawBuy, "a buy row says Buy")
        ns:DB().prices[priced.itemID] = nil
        ns.Model:Rebuild()
        ns.UI:RefreshRows()
    end

    -- The BEST column: profit times margin, scaled to the best row on screen.
    ok(ns.UI.positions and ns.UI.positions.best ~= nil, "the BEST column is laid out")
    local sawScore, sawTop = false, false
    for _, row in ipairs(ns.UI.rowPool or {}) do
        local entry = row.row
        if type(entry) == "table" and entry.best and row.best then
            local text = row.best:GetText()
            if text == "100" then sawTop = true end
            if type(text) == "string" and text:match("^%d+$") then sawScore = true end
        end
    end
    ok(sawScore, "best scores are painted")
    ok(sawTop, "the best row scores 100")

    -- The buy button: only on a buy row, offering the count that is under the
    -- stop price.
    local buyEntry
    for _, entry in ipairs(ns.Model:Visible()) do
        if entry.kind == "buy" then buyEntry = entry break end
    end
    if buyEntry then
        ns.UI:SelectRow(buyEntry)
        ns.UI:RefreshDetail()
        local button = ns.UI.frame.detail.buyItem
        ok(button ~= nil, "the detail panel has a buy button")
        ok(button:IsShown(), "shown on a buy row")
        ok(tostring(button:GetText()):find("Buy", 1, true) ~= nil, "and says Buy", button:GetText())
        local craftEntry
        for _, entry in ipairs(ns.Model:Visible()) do
            if (entry.kind or "craft") == "craft" then craftEntry = entry break end
        end
        if craftEntry then
            ns.UI:SelectRow(craftEntry)
            ns.UI:RefreshDetail()
            ok(not button:IsShown(), "hidden on a craft row")
        end
    end

    -- The selection must survive a rebuild even though rows are rebuilt.
    local picked = visible[1]
    local pickedID = picked.itemID
    ns.Model:Rebuild()
    ok(ns.UI.selectedRecipeID ~= nil, "selection is remembered by recipe")
    ok(ns.UI.selectedEntry ~= nil and ns.UI.selectedEntry.itemID == pickedID,
        "selection survives a rebuild", ns.UI.selectedEntry and ns.UI.selectedEntry.itemID)
    ok(ns.UI.selectedEntry ~= picked, "the resolved row is a fresh table")

    -- Deselecting must clear the panel without error.
    local okClear = pcall(function()
        ns.UI.selectedEntry = nil
        ns.UI:RefreshDetail()
    end)
    ok(okClear, "clearing the selection is safe")
end

local okSlash = pcall(function()
    SlashCmdList["SALVAGEDEALS"]("debug")
    SlashCmdList["SALVAGEDEALS"]("data")
    SlashCmdList["SALVAGEDEALS"]("help")
    SlashCmdList["SALVAGEDEALS"]("sort margin")
end)
ok(okSlash, "slash commands run without errors")

-- Vendor view runs through the same window path.
local okVendorUI = pcall(function()
    ns:SetSetting("view", "vendor")
    ns.Model:Rebuild()
    ns.UI:RefreshRows()
    local rows = ns.Model:Visible()
    if rows[1] then
        ns.UI:SelectRow(rows[1])
        ns.UI:RefreshDetail()
    end
    ns:SetSetting("view", "salvage")
    ns.Model:Rebuild()
    ns.UI:RefreshRows()
end)
ok(okVendorUI, "vendor view renders and details")

local okToggle = pcall(function()
    ns.UI:Toggle()
    ns.UI:Toggle()
end)
ok(okToggle, "show/hide toggles cleanly")


--------------------------------------------------------------------------------
-- 15. Buying a material: one click prices it, the next one buys it
--------------------------------------------------------------------------------

local purchaseDriver = ns.Purchase.driver
local function purchaseEvent(event, ...)
    local handler = purchaseDriver:GetScript("OnEvent")
    if handler then handler(purchaseDriver, event, ...) end
end

-- Commodity: the client quotes the quantity, the second click confirms it.
-- The guard now requires a priced selection, including an exit and every
-- other reagent. Use a fixed vendor payout to isolate the click protocol.
local function purchaseFixture(id,qty,price)
    ns.UI:SelectRow(nil)
    ns:Settings().view = "vendor"
    ns.Prices:Set(id,{low=price, complete=true,levels={{price=price,qty=qty+10}}},"scan")
    local fixture = {key="test:"..id,kind="craft",made=1,itemID=8193,
        vendorValue=10000,reagentLines={{itemID=id,count=qty}}}
    ns.Plan:Select(fixture)
    return fixture
end
local leatherDeal = purchaseFixture(4304,8,296)
ns.Purchase:ForgetAll()
_G.MockPurchases.quote, _G.MockPurchases.confirm = nil, nil
ns.Purchase:Click(4304, 8, leatherDeal)
ok(_G.MockPurchases.quote ~= nil, "the first click prices the commodity")
ok(_G.MockPurchases.quote and _G.MockPurchases.quote.quantity == 8,
    "and asks for the amount the recipe needs", _G.MockPurchases.quote and _G.MockPurchases.quote.quantity)
ok(ns.Purchase:State(4304) == "looking", "the row is red while it is priced",
    ns.Purchase:State(4304))

purchaseEvent("COMMODITY_PRICE_UPDATED", 296, 2368)
ok(ns.Purchase:State(4304) == "ready", "the quote turns the row red and ready to buy",
    ns.Purchase:State(4304))
local _, held = ns.Purchase:State(4304)
ok(held and held.quote and held.quote.total == 2368, "the quoted total is kept",
    held and held.quote and held.quote.total)
ok(ns.Purchase:Hint(4304) == "click to buy", "the row says what the next click does",
    ns.Purchase:Hint(4304))

ns.Purchase:Click(4304, 8, leatherDeal)
ok(_G.MockPurchases.confirm ~= nil, "the second click confirms the purchase")
ok(_G.MockPurchases.confirm and _G.MockPurchases.confirm.quantity == 8,
    "for the same quantity", _G.MockPurchases.confirm and _G.MockPurchases.confirm.quantity)
ok(ns.Purchase:State(4304) == "bought", "a bought row turns green", ns.Purchase:State(4304))

-- Single-item auction: the search holds the listing, the second click bids it.
SetMockItemAuctions(5507, { { 3800, 1, 9001 }, { 6000, 1, 9002 } })
SetMockAuctionInfo(9001, { quantity = 1, buyoutAmount = 3800 })
SetMockAuctionInfo(9002, { quantity = 1, buyoutAmount = 6000 })
local spyglassDeal = purchaseFixture(5507,1,3800)
ns.Purchase:ForgetAll()
_G.MockPurchases.bid = nil
ns.Purchase:Click(5507, 1, spyglassDeal)
ok(ns.Purchase:State(5507) == "looking", "an item auction starts by looking it up",
    ns.Purchase:State(5507))

purchaseEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
ok(ns.Purchase:State(5507) == "ready", "the cheapest auction is held ready",
    ns.Purchase:State(5507))
local _, itemHeld = ns.Purchase:State(5507)
ok(itemHeld and itemHeld.listing and itemHeld.listing.price == 3800,
    "and it is the cheapest one", itemHeld and itemHeld.listing and itemHeld.listing.price)

ns.Purchase:Click(5507, 1, spyglassDeal)
ok(_G.MockPurchases.bid ~= nil, "the second click places the bid")
ok(_G.MockPurchases.bid and _G.MockPurchases.bid.auctionID == 9001,
    "on the listing it held", _G.MockPurchases.bid and _G.MockPurchases.bid.auctionID)
ok(ns.Purchase:State(5507) == "bought", "and the row goes green", ns.Purchase:State(5507))

-- A lot of several items cannot be bid on blind: no guess, and the row says so.
SetMockItemAuctions(3864, { { 979, 20, 9100 } })
SetMockAuctionInfo(9100, { quantity = 20, buyoutAmount = 19580 })
ns.Purchase:ForgetAll()
_G.MockPurchases.bid = nil
ns.Purchase:Click(3864, 1, purchaseFixture(3864,1,979))
purchaseEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
FlushMockTimers()
ok(ns.Purchase:State(3864) == "lot", "a multi-item lot is offered, not bought blind",
    ns.Purchase:State(3864))
ok(_G.MockPurchases.bid == nil, "and no bid is placed for it")
ns.Purchase:ForgetAll()
ns:Settings().view = "salvage"

--------------------------------------------------------------------------------
-- 16. The detail panel shows every material, and searches both halves
--------------------------------------------------------------------------------

local tall
for _, row in ipairs(ns.Model.allRows or {}) do
    if row.reagentLines and #row.reagentLines >= 6 and row.deEligible then tall = row break end
end
ok(tall ~= nil, "a recipe with six or more materials exists")

if tall then
    ns.UI:SelectRow(tall)
    ns.UI:RefreshDetail()
    local seen = 0
    for index = 1, #tall.reagentLines do
        if ns.UI.frame.detail.leftRows[index]:IsShown() then seen = seen + 1 end
    end
    ok(seen == #tall.reagentLines, "every material line is shown",
        ("%d of %d"):format(seen, #tall.reagentLines))
    ok(ns.UI.frame.detail.leftHeader:GetText():find("more", 1, true) == nil,
        "the header no longer says (+N more)", ns.UI.frame.detail.leftHeader:GetText())
    ok(ns.UI.detailHeight and ns.UI.detailHeight > 146, "the panel grew to fit them",
        ns.UI.detailHeight)

    -- A material row is a buy button.
    local line = ns.UI.frame.detail.leftRows[1]
    ok(line.clickItem == tall.reagentLines[1].itemID, "the row knows what it buys", line.clickItem)
    ok(type(line:GetScript("OnClick")) == "function", "and takes a click")

    -- Price the entire deal before checking its first purchase.
    ns:Settings().view = "vendor"
    local oldPayout = tall.vendorValue
    tall.vendorValue = 100000
    for _, input in ipairs(tall.reagentLines) do
        ns.Prices:Set(input.itemID,{low=1,complete=true,levels={{price=1,qty=5000}}},"scan")
    end
    ns.UI:RefreshDetail()
    ns.Purchase:ForgetAll()
    local before = _G.MockPurchases.quote
    local onClick = line:GetScript("OnClick")
    if onClick then onClick(line) end
    ok(_G.MockPurchases.quote ~= before, "clicking the row prices that material")
    ns.Purchase:ForgetAll()
    tall.vendorValue = oldPayout
    ns:Settings().view = "salvage"

    -- "Search materials" includes what the craft disenchants into.
    local captured
    _G.Auctionator = { API = { v1 = { MultiSearch = function(_, names)
        captured = names
        return true
    end } } }
    ns.UI:SearchMaterials(tall)
    _G.Auctionator = nil
    ok(captured ~= nil, "the search went to Auctionator")
    local names = {}
    for _, name in ipairs(captured or {}) do names[name] = true end

    local deName
    for _, result in ipairs((tall.de and tall.de.rows) or {}) do
        deName = ns:ItemName(result.itemID)
        break
    end
    ok(deName and names[deName], "the disenchant materials are in the search", deName)
end

ns.UI:SelectRow(nil)
ns.UI:RefreshDetail()
ok(ns.UI.detailHeight == 146, "the panel shrinks back with nothing selected", ns.UI.detailHeight)


--------------------------------------------------------------------------------
-- 17. The fast scan: one browse pass prices everything
--------------------------------------------------------------------------------

local browseDriver = ns.FastScan.driver
local function browseEvent(event, payload)
    local handler = browseDriver:GetScript("OnEvent")
    if handler then handler(browseDriver, event, payload) end
end

--- Drive a browse pass: each slice answers, its pages are read, and the pass
--- moves on to the next slice until it is done.
local function runBrowsePass()
    local guard = 0
    while ns.FastScan:IsRunning() and guard < 60 do
        browseEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        FlushMockTimers()
        guard = guard + 1
    end
end

ok(ns.FastScan:Available(), "the client exposes the browse query")

-- The realm's browse rows are summaries: the price is per item and the quantity
-- is how many are on offer at it.  Both rows land below their vendor value if
-- read as lots, so the pass must take them as unit prices.
ns:DB().prices[4304] = nil
ns:DB().prices[1529] = nil
SetMockBrowse({ {
    { itemKey = { itemID = 4304 }, minPrice = 296, totalQuantity = 20 },
    { itemKey = { itemID = 1529 }, minPrice = 895, totalQuantity = 8 },
} })
ok(ns.FastScan:Start({ 4304, 1529 }) == true, "a browse pass starts")
ok(ns.FastScan:IsRunning(), "and reports that it is running")
runBrowsePass()
ok(not ns.FastScan:IsRunning(), "the pass finishes after its slices")

local leather = ns.Prices:Get(4304)
ok(leather ~= nil and leather.low == 296, "the browse price is the unit price", leather and leather.low)
ok(leather and leather.source == "browse", "and it is labelled as a browse price", leather and leather.source)
ok(leather and leather.complete == true, "a finished pass marks the price complete")
local jade = ns.Prices:Get(1529)
ok(jade ~= nil and jade.low == 895, "the second item is priced too", jade and jade.low)

-- A realm that quotes lot prices: 6000c for 20 units is above the 150c vendor
-- value, so the pass keeps the lot reading and stores 300c each.
ns:DB().prices[4304] = nil
SetMockBrowse({ {
    { itemKey = { itemID = 4304 }, buyoutAmount = 6000, quantity = 20 },
} })
ns.FastScan:Reset()
ok(ns.FastScan:Start({ 4304 }) == true, "a second pass starts")
runBrowsePass()
local lot = ns.Prices:Get(4304)
ok(lot ~= nil and lot.low == 300, "a lot price is divided by its quantity", lot and lot.low)

-- A complete pass that does not see an item means it is not listed: its old
-- price goes, and the exact scan is asked to confirm the few absent items.
ns:DB().prices[3864] = { low = 979, levels = { { price = 979, qty = 5 } }, at = time() - 60 }
ns:DB().meta.lastBrowse = nil
SetMockBrowse({ {
    { itemKey = { itemID = 4304 }, minPrice = 296, totalQuantity = 20 },
} })
ns.FastScan:Reset()
ok(ns.FastScan:Start({ 4304, 3864 }) == true, "a pass with an absent item starts")
runBrowsePass()
ok(ns.Prices:Get(3864) == nil, "an item the pass never saw loses its old price")

-- Routing: a full book is browsed, a small gap is searched item by item.
ns:DB().meta.lastBrowse = nil
ns.Prices:Cancel()
ns.Prices:Enqueue({}, "replace")
ok(ns.Prices:ScanAll(false) == true, "a full scan starts")
ok(ns.FastScan:IsRunning(), "and it browses the auction house", ns.FastScan:IsRunning())
ok(not ns.Prices:ScanAll(false) and not ns.Prices:Enqueue({4304}, "replace"),
    "a second scan cannot interfere with the browse queries")
ns.Prices:Cancel()
ok(not ns.FastScan:IsRunning(), "cancel stops the browse pass")
ok(ns.Prices:IsScanning() == false, "and the window is idle again")
ns.FastScan:Reset()

--------------------------------------------------------------------------------
-- Numerical edge cases
--------------------------------------------------------------------------------
do
    ok(ns.QualityName(0) == "Poor" and ns.QualityName(3) == "Rare", "quality is zero-based")
    local function planned(id)
        for _, itemID in ipairs(ns.Catalog:PricePlan(false)) do if id == itemID then return true end end
    end
    ns:Settings().view, ns:Settings().showBuys = "salvage", true
    ok(planned(10504), "a finished item that is not a reagent is scanned for buy rows")
    ns:Settings().showBuys = false
    ok(not planned(10504) and planned(11178), "materials still get scanned with buy rows hidden")
    ns:Settings().showBuys = true
    local levels = {}
    for i = 1, 41 do levels[i] = { price = i, qty = 1 } end
    local book = ns.Prices.BuildLadder(levels, 41, 41, 861)
    ns.Prices:Set(5000, book)
    local amount, real, _, partial = ns.Prices:Depth(5000, 41)
    ok(book.truncated and real == 40 and partial and amount == 860, "capped book marks extrapolation")
    ok(ns.Prices:Affordable(5000, 40) == 40, "expensive tail cannot inflate cheap supply")

    ns:Measured()[10504] = { casts = 4, mats = { [14344] = 4 } }
    local fixed = ns.Disenchant:Estimate(10504)
    ok(fixed.source == "table" and fixed.rows[1].itemID == 11178, "wrong shard rejected even at one per cast")
    ns:Measured()[10504] = nil

    local s = ns:Settings()
    s.view, s.sort, s.desc, s.showBuys = "salvage", "best", false, true
    s.onlyProfitable, s.minMargin, s.minProfit, s.maxCost = false, 0, 0, 0
    s.search, s.quality, s.profession, s.knownOnly, s.cut = "", 0, "", false, 0.05
    local recipes = {}
    for i = 1, 30 do
        recipes[i] = { recipeID=i, itemID=10504, made=3, profession="Engineering",
            reagents={ { ids={4304,1529}, count=2 } } }
    end
    local original = ns.Catalog.Records
    ns.Catalog.Records = function() return recipes end
    ns.Prices:Set(11178, {low=101, levels={{price=101,qty=3}}, at=time()-90000})
    ns.Prices:Set(10504, {low=90, levels={{price=90,qty=2},{price=96,qty=10}}})
    ns.Prices:Set(4304, {low=1, levels={{price=1,qty=1}}})
    ns.Prices:Set(1529, {low=200, levels={{price=200,qty=2}}})
    ns.Model:Rebuild()
    local craft, buy = ns.Model:Row(1), ns.Model:RowByKey("buy:10504")
    ok(craft.cost == 400 and craft.costComplete, "available alternative beats a short quote")
    ok(near(craft.deNet, 287.85) and near(craft.deGross, 303), "three outputs priced per craft")
    ok(near(buy.deNet, 95.95) and near(buy.deGross, 101), "buy row remains per item")
    ok(near(craft.seconds, s.craftSeconds + 3*s.deSeconds) and
        near(craft.gph, craft.profit * 0.36 / craft.seconds), "craft time counts all three disenchant casts")
    ok(near(buy.seconds, s.buySeconds + s.deSeconds), "buy time covers only one disenchant")
    ok(craft.breakEven == 287 and buy.breakEven == 95, "whole-copper ceilings round down")
    ok(craft.affordUnits == 2 and buy.affordUnits == 2, "only affordable individual items count")
    ok(craft.best < 0 and buy.best > 0, "a loss cannot win the BEST ranking")
    ok(craft.flags.old and buy.flags.old and buy.confidence < 3, "stale shard affects both routes")
    ok(ns.Model:Counts().priced == ns.Model:Counts().total, "priced count includes buy rows")
    ok(#ns.Model:Visible() == 31 and ns.Model:Visible()[31].kind == "buy", "reverse sorting remains strict on ties")
    s.view = "vendor"
    ns.Prices:Set(10504, {low=7000, levels={{price=7000,qty=2},{price=8000,qty=10}}})
    ns.Model:Rebuild()
    craft, buy = ns.Model:Row(1), ns.Model:RowByKey("buy:10504")
    ok(craft.breakEven == 3*7770 and craft.affordUnits == 2, "vendor limit is per item")
    ok(buy.vendorProfit == 770 and buy.confidence == 3, "vendor floor for a buy row ignores stale DE")
    ok(near(buy.seconds, s.buySeconds) and near(craft.seconds, s.craftSeconds),
        "vendor routes spend no time disenchanting")
    ns.Catalog.Records = original

    ns.FastScan:Reset()
    SetMockBrowse({ {
        {itemKey={itemID=4304}, minPrice=6000, totalQuantity=20},
        {itemKey={itemID=1529}, buyoutAmount=8000, quantity=2},
    } })
    ns.Prices:Set(3864, {low=10, levels={{price=10,qty=1}}}, "browse")
    ns.FastScan:Start({4304,1529,3864})
    runBrowsePass()
    ok(ns.Prices:Unit(4304) == 6000 and ns.Prices:Get(4304).units == 20,
        "summary price stays per unit even above the vendor floor, without duplicate slices")
    ok(ns.Prices:Unit(1529) == 4000, "a separate lot on the same pass keeps its own price convention")
    ok(not ns.Prices:Get(3864), "a vanished browse price is retired too")
    ns.Prices:Cancel()
    local read = C_AuctionHouse.GetCommoditySearchResultInfo
    C_AuctionHouse.GetCommoditySearchResultInfo = function(_, i)
        return {unitPrice=50, quantity=10, numOwnerItems=i==1 and 7 or 10, containsOwnerItem=true}
    end
    ns.Prices:Enqueue({4304}, "replace")
    handler(driver, "COMMODITY_SEARCH_RESULTS_UPDATED", 4304)
    FlushMockTimers()
    ok(ns.Prices:Get(4304).units == 3, "aggregate listing excludes only owned units")
    C_AuctionHouse.GetCommoditySearchResultInfo = read
    SetMockCommodity(4304, {})
    ns.Prices:Enqueue({4304}, "replace")
    handler(driver, "COMMODITY_SEARCH_RESULTS_UPDATED", 4304)
    FlushMockTimers()
    ok(not ns.Prices:Get(4304), "complete empty search retires an earlier quote")
    ok(ns.Prices:State().done == 0 and ns.Prices:State().failed == 1,
        "an unavailable item does not count as priced")
end

do
    -- Finished items can bring a price plan above the old 40-category cap.
    local original, ids, rows = ns.Item, {}, {}
    ns.Item = function(self, id)
        if id > 910000 then return {classID=4, clientSubclassID=id-910000} end
        return original(self, id)
    end
    for i = 1, 45 do
        ids[i] = 910000 + i
        rows[i] = {itemKey={itemID=ids[i]}, minPrice=i, totalQuantity=2}
    end
    SetMockBrowse({rows})
    ns.FastScan:Start(ids)
    runBrowsePass()
    ns.Item = original
    ok(MockBrowseRequests() == 45, "fast scans reach all categories in a large price plan")
    local last = ns.Prices:Get(ids[45])
    ok(last and last.complete and last.units == 2, "repeated snapshots do not inflate available units")
end

--------------------------------------------------------------------------------
-- 12. The pass is sliced, and only items a row reads wake it up
--------------------------------------------------------------------------------

do
    local settings = ns:Settings()
    settings.onlyProfitable, settings.minMargin, settings.minProfit = false, 0, 0
    ns.Model:Rebuild()
    local syncRows = #ns.Model.rows
    local syncVisible, syncPriced = #ns.Model:Visible(), ns.Model:Counts().priced

    -- Nothing is swapped in until the pass is complete: a half-built catalogue
    -- must never be visible to the window, a tooltip or Undercut Lab.
    ns.Model.rows, ns.Model.visibleRows = {}, {}
    ns.Model:RebuildAsync()
    ok(#ns.Model.rows == 0, "a sliced pass leaves the old tables in place")
    FlushMockTimers(5000)
    ok(#ns.Model.rows == syncRows and #ns.Model:Visible() == syncVisible
        and ns.Model:Counts().priced == syncPriced,
        "the sliced pass ranks exactly what the synchronous one does",
        ("%d/%d/%d vs %d/%d/%d"):format(#ns.Model.rows, #ns.Model:Visible(),
            ns.Model:Counts().priced, syncRows, syncVisible, syncPriced))

    -- A burst of requests (a dungeon streams item data in) is one pass, not one
    -- pass per event: the second and third only ask for another afterwards.
    ns.Model:RebuildAsync()
    ns.Model:RebuildAsync()
    ns.Model:RebuildAsync()
    FlushMockTimers(5000)
    ok(#ns.Model.rows == syncRows and #ns.Model:Visible() == syncVisible,
        "a burst of requests still ends with one ranked catalogue")

    local record = ns.Catalog:Records()[1]
    ok(ns.Catalog:UsesItem(record.itemID), "an output item wakes the ranking")
    ok(ns.Catalog:UsesItem(record.reagents[1].ids[1]), "a reagent wakes the ranking")
    ok(not ns.Catalog:UsesItem(999999), "an item no recipe mentions does not")
end

--------------------------------------------------------------------------------
-- 13. Companion API: per-item disenchant value uses the same price book and cut
--------------------------------------------------------------------------------

do
    local book = ns:DB().prices
    local saved = book[11178]
    ns.Prices:Set(11178, { low = 2000, levels = { { price = 2000, qty = 10 } }, at = time() })
    local api = _G.SalvageDealsAPI
    ok(api and type(api.DisenchantValue) == "function", "the API exposes an item disenchant value")
    local value, estimate, why = api.DisenchantValue(10504, 0.05)
    ok(estimate and estimate.itemID == 10504 and not why, "the estimate is returned for a disenchantable item")
    ok(value and near(value.net, 1900), "the value applies the requested AH cut", value and value.net)
    ok(value and value.complete, "a priced material makes the value complete")
    local missing = api.DisenchantValue(999999, 0.05)
    ok(missing == nil, "an unknown item returns no value")
    book[11178] = saved
end

--------------------------------------------------------------------------------
-- Report
--------------------------------------------------------------------------------

messages[#messages + 1] = ("%d passed, %d failed"):format(passed, failed)
return table.concat(messages, "\n")
