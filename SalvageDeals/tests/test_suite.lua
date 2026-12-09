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
    r = { { 4304, 8 } }, learned = true, at = time(), build = ns:RecipeStamp(),
}
ns.Catalog:Build()
ok(database.client[990002] ~= nil, "a recipe read on this client build is kept")
local verifiedRow
for _, record in ipairs(ns.Catalog:Records()) do
    if record.recipeID == 990002 then verifiedRow = record end
end
ok(verifiedRow and verifiedRow.source == "client" and verifiedRow.available == true,
    "the verified row wins and is in this build")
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
ok(filled == 10, "ladder reports how much it covered", filled)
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

-- A bracket with a real spread still trusts measurement.
local spreadItem
for _, record in ipairs(records) do
    local item = ns:Item(record.itemID)
    if item.quality == 2 and item.classID == 4 then spreadItem = item break end
end
if spreadItem then
    ns:DB().measured[spreadItem.id] = { casts = 2, mats = { [10940] = 6 } }
    local spread = ns.Disenchant:Estimate(spreadItem.id)
    ok(spread and spread.source == "measured", "measured wins on a variable bracket",
        spread and spread.source)
    ok(spread and near(spread.rows[1].perCast, 3), "and keeps the measured average",
        spread and spread.rows[1].perCast)
    ok(ns.Learn:Forget(spreadItem.id), "one item can be forgotten")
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
-- Report
--------------------------------------------------------------------------------

messages[#messages + 1] = ("%d passed, %d failed"):format(passed, failed)
return table.concat(messages, "\n")
