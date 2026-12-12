-- Run from CraftPlan with Lua 5.1: lua tests/vendor_prices.lua
--
-- CraftPlan prices the materials a vendor always sells from the vendor, not
-- from the auction book: the cost of a bill, the tooltip, and which items the
-- price scan bothers asking the auction house about.

local function eq(actual, expected, label)
    assert(actual == expected, ("%s: expected %s, got %s"):format(
        label, tostring(expected), tostring(actual)))
end

local function near(actual, expected, label)
    assert(type(actual) == "number" and math.abs(actual - expected) < 1e-9,
        ("%s: expected %s, got %s"):format(label, tostring(expected), tostring(actual)))
end

GetTime = function() return 500 end
time = function() return 1000 end
CreateFrame = function()
    return { RegisterEvent = function() end, SetScript = function() end }
end

-- Item data: threads are trade goods with a 31c vendor value; the leather is not
-- sold by any vendor and an enchanting dust is a plain material.
local ITEMS = {
    [4291] = { name = "Silken Thread", sell = 31, classID = 7 },
    [2321] = { name = "Fine Thread", sell = 25, classID = 7 },
    [4304] = { name = "Thick Leather", sell = 7, classID = 7 },
    [11083] = { name = "Soul Dust", sell = 1, classID = 7 },
}
C_Item = {
    GetItemInfo = function(itemID)
        local item = ITEMS[itemID]
        if not item then return nil end
        return item.name, "item:" .. itemID, 1, 30, 1, "Trade Goods", "", 20,
            "", 134400, item.sell, item.classID, 0
    end,
}
GetItemInfo = C_Item.GetItemInfo

local store = {}
local ns = {
    DB = function() return store end,
    Print = function() end,
    RequestRefresh = function() end,
}

assert(loadfile("Vendor.lua"))("CraftPlan", ns)
local Vendor = ns.Vendor

--------------------------------------------------------------------------------
-- Which materials a vendor prices
--------------------------------------------------------------------------------

eq(Vendor:IsMaterial(4291), true, "silken thread is a vendor material by name")
eq(Vendor:IsMaterial(4304), false, "thick leather is not one")

-- Before any vendor has been seen the classic four-to-one estimate is used.
local unit, exact = Vendor:UnitPrice(4291)
near(unit, 31 * 4, "an unknown thread is estimated from its vendor value")
eq(exact, false, "and says it is an estimate")
eq(Vendor:UnitPrice(4304), nil, "a material no vendor sells has no vendor price")

--------------------------------------------------------------------------------
-- Learning from an open merchant
--------------------------------------------------------------------------------

local shown = true
MerchantFrame = { IsVisible = function() return shown end }
local merchant = {
    { itemID = 4291, price = 125, stack = 1, available = 200 },
    { itemID = 4304, price = 250, stack = 1, available = 50 },
}
GetMerchantNumItems = function() return #merchant end
GetMerchantItemLink = function(index)
    local row = merchant[index]
    return row and ("|Hitem:%d|h[Item]|h"):format(row.itemID) or nil
end
GetMerchantItemInfo = function(index)
    local row = merchant[index]
    return "Item", 134400, row.price, row.stack, row.available, true, true, nil
end
GetMerchantItemID = function() return nil end
GetMerchantItemCostInfo = function() return 0 end
BuyMerchantItem = function() return true end

eq(Vendor:Learn(), 2, "both prices are learned")
unit, exact = Vendor:UnitPrice(4291)
near(unit, 125, "the vendor's own thread price wins")
eq(exact, true, "and is exact")
eq(Vendor:IsMaterial(4304), true, "anything a vendor is seen selling is a vendor material too")
near(select(1, Vendor:UnitPrice(4304)), 250, "and is priced from that vendor")

--------------------------------------------------------------------------------
-- The auction book no longer prices these materials
--------------------------------------------------------------------------------

assert(loadfile("Price.lua"))("CraftPlan", ns)
local Price = ns.Price
ns.Auction = {
    IsOpen = function() return true end,
    Throttled = function() return true end,
}

local now = GetTime()
Price.books[4291] = { commodity = true, levels = { { 300, 100 } }, at = now }
Price.books[11083] = { commodity = true, levels = { { 100, 100 } }, at = now }

near(select(1, Price:CostFor(4291, 10)), 1250, "ten threads cost the vendor price, not 3000")
none, partial = Price:CostFor(4291, 10)
eq(partial, false, "and the shortfall is not marked partial")

near(select(1, Price:CostFor(11083, 2)), 200, "an auction-priced material still uses the book")

-- The price scan leaves vendor materials alone.
eq(Price:NeedsScan({ 4291 }), false, "a vendor-priced material needs no auction scan")
-- Stale now: the book above was written "now" for the cost checks.
Price.books[11083].at = GetTime() - (Price.FRESH_FOR + 60)
eq(Price:NeedsScan({ 11083 }), true, "an auction material does, when stale")
Price:Scan({ 4291, 11083 })
eq(#Price.queue, 1, "the scan queues only the auction material")
eq(Price.queue[1], 11083, "which is the dust")

-- Modern merchant records quote a price for stackCount items.
GetMerchantItemInfo = nil
C_MerchantFrame = { GetItemInfo = function(index)
    return { name="Thread", price=25, stackCount=5, numAvailable=-1,
        isPurchasable=true, hasExtendedCost=index == 2 }
end }
eq(Vendor:Learn(), 1, "only a gold-only bundle can set a price")
eq(Vendor:UnitPrice(4291), 5, "unit price from a modern bundle")
eq(Price:CostFor(4291, 7), 50, "checkout includes the second bundle")
eq(Price:CostFor(4291, 7, true), 2100, "an auction purchase uses its own auction book")
assert(loadfile("Market.lua"))("CraftPlan", ns)
assert(loadfile("Profit.lua"))("CraftPlan", ns)
function ns:ItemName(id) return tostring(id) end
ns.Bill = { Build = function(_, id, n)
    return { recipeID=id, crafts=n, outputItemID=11083, outputCount=n, entries={
        { itemID=4291, quantity=7*n, missing=7*n } } }
end }
local bill = ns.Bill:Build(1, 1)
Price.books[11083].at = GetTime()
local analysis = ns.Profit:Analyze(bill)
eq(analysis.fullCost, 35, "only consumed units contribute to replacement cost")
eq(analysis.cashCost, 50, "profit panel pays whole bundles")
eq(ns.Market:Analyze(bill).cost, 50, "market panel agrees")
local held, heldCost = ns.Market:TimingRows(nil, {entries={{itemID=4291,quantity=7,missing=0}}})
eq(heldCost, 50, "timing prices held goods from the same merchant bundles")
eq(held[1].skipHistory, true, "a merchant price has no auction timing effect")
local mixed, mixedCost = ns.Market:TimingRows(nil, {entries={{itemID=11083,itemIDs={11083,4291},quantity=4}}})
eq(mixedCost, 25, "timing accounts for all alternatives")
eq(mixed[1].skipHistory, true, "a mixed slot has no single-item history")
eq(assert(ns.Profit:BestCrafts(bill, 8, nil, false, 75)).crafts, 2, "vendor stock supports the budget")
eq(Price:NeedsScan({4291}, {[4291]=true}), false, "recent auction price still fresh")
Price.books[4291] = nil
eq(Price:NeedsScan({4291}, {[4291]=true}), true, "a vendor item sold as output still needs a sale price")
eq(ns.Profit:Analyze(bill).sellProfit, 60, "a vendor input needs no auction quote")
store.vendor[4291].stock = 5
eq(ns.Profit:Analyze(bill, true).sellProfit, nil, "limited stock cannot cover a seven-unit purchase")
eq(ns.Profit:BestCrafts(bill, 8, nil, false, 1000), nil, "limited stock caps achievable crafts")
store.vendor[4291].stock = 0
Price.books[4291] = { commodity=true, levels={{30, 7}}, at=GetTime() }
eq(ns.Profit:Analyze(bill).cashCost, 210, "out-of-stock supplies fall back to auction prices")
store.vendor[4291] = 25
eq(ns.Profit:Analyze(bill).vendorEstimate, true, "legacy merchant price needs its bundle verified")
print("vendor_prices.lua: all assertions passed")
