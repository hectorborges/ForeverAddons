-- Run from CraftPlan with Lua 5.1: lua tests/salvage_value.lua
local function eq(actual, expected, label)
    assert(actual == expected, ("%s: expected %s, got %s"):format(
        label, tostring(expected), tostring(actual)))
end

function CreateFrame() return { RegisterEvent = function() end, SetScript = function() end } end
local bags, mail, prices = {}, {}, {}
local database, source = {}, 10504
local checkMail = true
local ns = {
    DB = function() return database end,
    -- This file exercises the valuation maths, not the Arcane Salvager buff, so
    -- the published table is used as-is here; tests/salvager_bonus.lua covers
    -- the buff itself.
    Salvager = function() return false end,
    SalvagerBonus = function() return 0.5 end,
    CheckMail = function() return checkMail end,
    KnownPlan = function() return { outputItemID = source } end,
    SelectedRecipeID = function() end,
    Mail = {
        Available = function(_, id) return mail[id] or 0 end,
        HasFreshRead = function() return true end,
    },
    Price = { UnitPrice = function(_, id) return prices[id] end },
}
function GetItemInfo(id)
    if id == 10504 then return "Green Lens", "item:10504", 2, 49, 1, "Armor", "", 1, "", 1, 0, 4, 0 end
    if id == 501 then return "Rare weapon", "item:501", 3, 35, 1, "Weapon", "", 1, "", 1, 0, 2, 0 end
    if id == 502 then return "Green armor", "item:502", 2, 11, 1, "Armor", "", 1, "", 1, 0, 4, 0 end
end
assert(loadfile("Disenchant.lua"))("CraftPlan", ns)
assert(loadfile("Salvage.lua"))("CraftPlan", ns)
local de = ns.Salvage
-- A separate reagent bag is carried stock. Intervening bank container IDs are
-- not carried, even when the client assigns the reagent bag a higher ID.
NUM_BAG_SLOTS, Enum = 4, { BagIndex = { ReagentBag = 9 } }
C_Container = {
    GetContainerNumSlots = function() return 1 end,
    GetContainerItemInfo = function(bag)
        if bag == 6 or bag == 9 then return { itemID = 11178, stackCount = 3 } end
    end,
}
eq(de:BagSnapshot()[11178], 3, "physical inventory includes only carried containers")
local carried, bagID = de:ScanBags(11178)
eq(carried, 3, "carried stack count")
eq(bagID, 9, "location of carried stack")
de.BagSnapshot = function() return bags end
local function estimate(planCrafts, bill)
    return assert(de:Estimate(planCrafts, bill, bags[source] or 0))
end

-- Two units per craft. The plan also counts incoming or banked stock for two
-- more crafts. Only physical stock belongs in the inventory valuation.
local a, b, shard = 11, 22, 11178
local bill = { outputItemID = source, numMade = 2, entries = {
    { itemID = a, itemIDs = { a }, quantity = 3 },
    { itemID = b, itemIDs = { b }, quantity = 2 },
} }
bags = { [source] = 2, [a] = 8, [b] = 1, [shard] = 5, [999] = 100 }
mail = { [source] = 1, [a] = 2, [b] = 3, [shard] = 4 }
prices = { [shard] = 100, [a] = 10, [b] = 20, [999] = 5000 }
local wallet = 10000
GetMoney = function() return wallet end
assert(loadfile("Profit.lua"))("CraftPlan", ns)
local proceeds = {active=0, pending=0, ready=0, activeQuantity=0, pendingQuantity=0, readyQuantity=0}
ns.Proceeds = { Estimate = function(_, ids, cut)
    assert(ids[source] and not ids[999], "track only this recipe and its products")
    eq(cut, 0.05, "configured auction cut")
    return proceeds
end }
local v = estimate(4, bill)
eq(v.pending, 11, "ready bag and mail items plus planned crafts")
eq(v.remaining, 1100, "value still to disenchant")
eq(v.inventory, 1600, "seven projected shards and nine held shards, excess reagents excluded")
eq(#v.ids, 1, "no prices requested for excess crafting reagents or unrelated items")
eq(v.earned, 0, "preexisting shards do not count as earnings")
bags[source], bags[shard] = 1, 6
de:RecordDisenchant(source, { [shard] = 1 })
v = estimate(4, bill)
eq(v.earned, 100, "earned from one watched cast")
eq(v.remaining, 1000, "remaining shrinks")
eq(v.total, 1100, "earned plus remaining")
eq(v.inventory, 1600, "cast converts one item to one physical shard")
bags[shard] = 2
eq(estimate(4, bill).inventory, 1200, "selling four shards lowers holdings")
-- Four held shards have been posted at 100c each. They change containers
-- and eventually become spendable money. The 5% fee applies just once.
proceeds.active, proceeds.activeQuantity = 380, 4
eq(estimate(4,bill).projectedGold, 11520, "wallet plus held inventory and posted shards")
proceeds.active, proceeds.pending = 0, 380
eq(estimate(4,bill).projectedGold, 11520, "sold, awaiting payment")
proceeds.pending, proceeds.ready = 0, 380
eq(estimate(4,bill).projectedGold, 11520, "invoice ready to collect")
proceeds.ready, wallet = 0, 10380
eq(estimate(4,bill).projectedGold, 11520, "collected gold counted once")
-- Collecting the mailbox simply changes the location of the inventory.
for id, n in pairs(mail) do bags[id] = (bags[id] or 0) + n end
mail = {}
eq(estimate(4, bill).inventory, 1200, "mail transfer counts each item once")

-- A material can be both a reagent and a DE result. Only its unconsumed
-- quantity is held stock; only complete crafts contribute an expected yield.
bags, mail = { [shard] = 5, [a] = 3 }, { [shard] = 1 }
bill = { outputItemID = source, numMade = 1, entries = {
    { itemID = shard, itemIDs = { shard }, quantity = 2 },
    { itemID = a, itemIDs = { a }, quantity = 3 },
} }
eq(estimate(1, bill).inventory, 500, "one projected and four leftover shards")
checkMail = false
eq(estimate(1, bill).inventory, 400, "bags only when mail counting is disabled")
checkMail = true

-- Green Lens: seven full sets of ingredients distributed between bags/mail.
-- Crafting one moves its estimated shard from the reagent side to the gear side.
bill = { outputItemID = 10504, numMade = 1, entries = {
    { itemID = 4304, quantity = 8 }, { itemID = 1529, quantity = 3 },
    { itemID = 7909, quantity = 3 }, { itemID = 8153, quantity = 2 },
    { itemID = 10286, quantity = 2 },
} }
bags = { [1529] = 17, [7909] = 21, [8153] = 7, [10286] = 7, [4304] = 40 }
mail = { [1529] = 4, [8153] = 7, [10286] = 7, [4304] = 19 }
v = estimate(7, bill)
eq(v.physicalCrafts, 7, "seven complete Green Lens reagent sets")
eq(v.inventory, 700, "uncrafted set valued at one shard per lens")
for _, entry in ipairs(bill.entries) do bags[entry.itemID] = bags[entry.itemID] - entry.quantity end
bags[10504] = 1
v = estimate(6, bill)
eq(v.physicalCrafts, 6, "six full sets left")
eq(v.inventory, 700, "one lens plus six uncrafted sets has the same value")

-- Overlapping choices in a recipe must use the exclusive alternative first
-- if a later slot needs the shared item.
bags, mail = { [a] = 1, [b] = 1 }, {}
bill = { outputItemID = 10504, numMade = 1, entries = {
    { itemID = a, itemIDs = { a, b }, quantity = 1 },
    { itemID = 33, itemIDs = { 33, a }, quantity = 1 },
} }
eq(estimate(1, bill).inventory, 100, "two overlapping slots can use two distinct units")

-- Ordinary items use the published table before the first measured cast.
source = 501
bags, mail, prices = {}, { [501] = 2, [11138] = 3 }, { [11138] = 25 }
v = estimate(0, { outputItemID = source, numMade = 1, entries = {} })
eq(v.remaining, 50, "mail-only rare items before the first cast")
eq(v.inventory, 125, "mail-only items and their already-owned yield")
mail[501], prices[11138] = nil, nil
v = estimate(0, { outputItemID = source, numMade = 1, entries = {} })
eq(v.inventoryMissing, true, "unpriced stock is identified")

-- Measured yield can cover only one of the two possible outcomes. Already
-- owned material of the second type still belongs in the plan inventory.
source = 502
database.deStats[source] = { n = 1, items = { [10940] = 2 } }
bags, mail, prices = { [source] = 1 }, { [10938] = 3 }, { [10940] = 10, [10938] = 100 }
v = estimate(0, { outputItemID = source, numMade = 1, entries = {} })
eq(v.remaining, 20, "one remaining item's measured yield")
eq(v.inventory, 320, "actual held possible outcome absent from measured casts")

eq(ns.Disenchant:Find(3, 7, 35), nil, "rare trade goods have no generic DE output")
eq(ns.Disenchant:Find(4, 0, 60), nil, "epic consumables have no generic DE output")

-- Once the last copy has been disenchanted the panel stays visible. Nearby
-- self-loot from some other disenchant must not inflate this recipe's earnings.
source, bags = 10504, { [10504] = 1, [11178] = 2 }
function GetTime() return 1 end
de.pendingDE = { source = source, before = { [10504] = 1, [11178] = 1 },
    loot = { [11178] = 1 }, at = 1 }
de:ResolveDisenchant(true)
eq(de.earned[source][11178], 1, "watching a different item does not earn for this plan")
de.pendingDE = { source = source, before = { [10504] = 2, [11178] = 1 },
    loot = { [11178] = 1 }, at = 1 }
de:ResolveDisenchant()
de:ResolveDisenchant()
eq(de.earned[source][11178], 2, "one consumed copy records once")

C_SpellBook = { IsSpellInSpellBook = function(id, bank) return id == 13262 and bank == 1 end }
Enum.SpellBookSpellBank = { Player = 1 }
eq(de:HasEnchanting(), true, "modern spellbook only")

-- Exercise the same Show/Refresh/MaybeShow path as /cp de and a final bag
-- update. The WoW renderer is stubbed; labels and amounts come from the addon.
local widgets, methods = {}, {}
for name in ("ClearAllPoints Disable Enable EnableMouse RegisterForClicks RegisterForDrag " ..
    "SetAllPoints SetAlpha SetAttribute SetClampedToScreen SetColorTexture SetFrameLevel " ..
    "SetFrameStrata SetHeight SetJustifyH SetMovable SetScript SetSize SetTexCoord SetTextColor " ..
    "SetTexture SetWidth SetWordWrap"):gmatch("%S+") do methods[name] = function() end end
local function widget()
    local w = setmetatable({}, { __index = methods })
    widgets[#widgets + 1] = w
    return w
end
methods.CreateTexture, methods.CreateFontString = widget, widget
function methods:Show() self.shown = true end
function methods:Hide() self.shown = false end
function methods:IsShown() return self.shown end
function methods:SetText(value) self.text = value end
function methods:SetPoint(anchor, _, y) self.anchor, self.y = anchor, y end
function CreateFrame() return widget() end
ns.AddCloseButton, ns.ItemIcon = widget, function() return 1 end
function ns:ItemName(id) return "item" .. id end
function ns:Money(copper) return tostring(copper) end
ns.Price.EnsureFor = function() end
local function summaryAmount(caption)
    for _, label in ipairs(widgets) do
        if label.shown and label.text == caption then
            for _, value in ipairs(widgets) do
                if value.shown and value.anchor == "TOPRIGHT" and value.y == label.y then return value.text end
            end
        end
    end
end
bags, mail, prices = {}, { [11178] = 4 }, { [11178] = 100 }
C_Container.GetContainerItemInfo = function() end
de.PerCraftBill = function() return { outputItemID = source, numMade = 1, entries = {} } end
de:Show()
eq(summaryAmount("Plan bags + mail"), "~400", "mail-only inventory appears in the open panel")
eq(summaryAmount("Projected gold"), "~10760", "projected net gold displayed in panel")
eq(summaryAmount("Current gold"), "10380", "wallet displayed in panel")
de:MaybeShow()
eq(de:Create():IsShown(), true, "inventory remains visible with zero bag copies")
eq(summaryAmount("Expected remaining"), "~0", "no remaining crafts after the final cast")
eq(summaryAmount("Earned so far"), "~200", "session earnings remain visible")
source, bags, mail = 502, { [502] = 1 }, {}
database.deStats[502] = nil
de:Refresh()
local fractional
for _, w in ipairs(widgets) do if w.text == "x0.3" then fractional = true end end
eq(fractional, true, "remaining quantity displays the expected fraction of an essence")
-- A friend may use a non-English client with only the namespaced spell API.
GetSpellInfo = nil
C_Spell = { GetSpellName = function(id) if id == 13262 then return "Desencantar" end end }
eq(de:IsDisenchantCast("Desencantar"), true, "localized cast with no numeric ID")
local macro
function methods:SetAttribute(key, value) if key == "macrotext" then macro = value end end
de.BagSnapshot = function() return bags, 0, 1 end
de:Refresh()
eq(macro, "/cast Desencantar\n/use 0 1", "secure action uses the client's spell name")
LOOT_ITEM_SELF = "Has recibido %s."
LOOT_ITEM_SELF_MULTIPLE = "Has recibido %2$d unidades de %1$s."
local id, n = de:ParseLoot("Has recibido 3 unidades de |cff00ff00|Hitem:11178|h[Fragmento]|h|r.")
eq(id,11178,"localized loot ID")
eq(n,3,"localized stack before item link")
print("Salvage valuation and localization checks passed")
