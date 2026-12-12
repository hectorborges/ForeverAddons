-- Run from CraftPlan with Lua 5.1: lua tests/vendor_buy.lua
--
-- Buying a reagent from an open vendor: what the click prepares, what the
-- confirmation spends, and when the click falls through to the auction house.

local function eq(actual, expected, label)
    assert(actual == expected, ("%s: expected %s, got %s"):format(
        label, tostring(expected), tostring(actual)))
end

local prints = {}
local now = 100
GetTime = function() return now end
CreateFrame = function()
    return { RegisterEvent = function() end, SetScript = function() end }
end

local store = {}
local ns = {
    DB = function() return store end,
    Print = function(_, text) prints[#prints + 1] = tostring(text) end,
    RequestRefresh = function() end,
    Money = function(_, copper) return tostring(copper) .. "c" end,
    ItemName = function(_, id) return "item " .. tostring(id) end,
}

--[[ A vendor: a thread (one at a time), a dye sold in fives with a short shelf,
-- and a token item that cannot be bought with gold. ]]--
local thread, dye, token = 4291, 2321, 7777
local merchant = {
    { itemID = 2321, price = 25, stack = 5, available = 12 },
    { itemID = token, price = 500, stack = 1, available = 5, extended = 3 },
    { itemID = thread, price = 125, stack = 1, available = 200 },
}
local shown = true
local bought = {}

MerchantFrame = { IsVisible = function() return shown end }
GetMerchantNumItems = function() return #merchant end
GetMerchantItemLink = function(index)
    local row = merchant[index]
    return row and ("|cffffffff|Hitem:%d:0:0:0:0:0:0:0|h[Item]|h|r"):format(row.itemID) or nil
end
GetMerchantItemInfo = function(index)
    local row = merchant[index]
    if not row then return nil end
    return "Item", 134400, row.price, row.stack, row.available, true, true,
        row.extended and { money = 0 } or nil, row.extended
end
GetMerchantItemCostInfo = function(index)
    local row = merchant[index]
    return (row and row.extended) and 1 or 0
end
GetMerchantItemMaxStack = function() return 50 end
BuyMerchantItem = function(index, count)
    bought[#bought + 1] = { index = index, count = count }
    return true
end

assert(loadfile("Vendor.lua"))("CraftPlan", ns)
local V = ns.Vendor

--------------------------------------------------------------------------------
-- Finding the item on the vendor
--------------------------------------------------------------------------------

eq(V:Available(), true, "vendor APIs and an open window")
eq(V:Index(thread), 3, "the thread is on the third row")
eq(V:Index(999999), nil, "an item the vendor does not sell has no row")

shown = false
eq(V:Available(), false, "a closed window is not a shop")
eq(V:Click(thread, 1), false, "and a click falls through to the auction house")
shown = true

--------------------------------------------------------------------------------
-- Preparing a purchase
--------------------------------------------------------------------------------

prints = {}
eq(V:Click(thread, 3), true, "clicking a reagent the vendor sells prepares it")
local pending = V:Pending()
eq(pending and pending.units, 3, "for the amount that is short")
eq(pending and pending.totalPrice, 375, "at the vendor's price")
eq(pending and pending.index, 3, "from the thread's row")

-- A vendor selling in fives cannot sell three.
eq(V:Click(dye, 7), true, "a stack-sold reagent is prepared")
pending = V:Pending()
eq(pending and pending.units, 10, "rounded up to whole vendor stacks")
eq(pending and pending.unitPrice, 5, "25 copper buys a bundle of five")
eq(pending and pending.totalPrice, 50, "two bundles cost 50 copper")

-- ...and the shelf still has to cover it.
eq(V:Click(dye, 40), true, "a big order is capped by the shelf")
pending = V:Pending()
eq(pending and pending.units, 10, "to the whole stacks left in stock")
merchant[1].available = 0
eq(V:Confirm(), false, "sold out before confirmation")
eq(V:Click(dye, 5), false, "zero stock is not unlimited")
merchant[1].available = 12
V:Click(dye, 5)
merchant[1].price = 26
eq(V:Confirm(), false, "a changed price requires a new quote")
merchant[1].price = 25
V:Click(dye, 5)
merchant[1].itemID = 999
eq(V:Confirm(), false, "do not substitute another item in the same slot")
merchant[1].itemID = dye
eq(#bought, 0, "no stale purchase sent")

eq(V:Click(token, 1), false, "a token purchase is not a gold purchase")
eq(V:Click(999999, 1), false, "an item the vendor does not sell falls through")
eq(V:Click(thread, 3, true), false, "shift-click only searches, even at a vendor")

--------------------------------------------------------------------------------
-- Confirming
--------------------------------------------------------------------------------

bought = {}
V:Click(thread, 3)
eq(V:Confirm(), true, "the confirmation buys")
eq(#bought, 1, "with one purchase call")
eq(bought[1].index, 3, "from the right row")
eq(bought[1].count, 3, "for the amount prepared")
eq(V:Pending(), nil, "and clears the prepared purchase")
eq(prints[#prints]:find("Bought 3", 1, true) ~= nil, true, "and says so")

-- Larger than one purchase call: the client's cap is respected.
bought = {}
V:Click(thread, 120)
V:Confirm()
eq(#bought, 3, "a big purchase is split into calls")
eq(bought[1].count, 50, "the first at the client's maximum")
eq(bought[2].count, 50, "then the next")
eq(bought[3].count, 20, "and the remainder")

-- The vendor can close between the click and the confirmation.
bought = {}
V:Click(thread, 5)
shown = false
eq(V:Confirm(), false, "a closed vendor buys nothing")
eq(#bought, 0, "no purchase call")
shown = true
eq(V:Pending(), nil, "and the prepared purchase is dropped")

--------------------------------------------------------------------------------
-- A prepared purchase goes stale rather than buying later by surprise
--------------------------------------------------------------------------------

V:Click(thread, 5)
now = now + 120
eq(V:Pending(), nil, "a stale prepared purchase is forgotten")

--------------------------------------------------------------------------------
-- Cancelling
--------------------------------------------------------------------------------

V:Click(thread, 5)
eq(V:Cancel(), true, "a prepared purchase can be cancelled")
eq(V:Pending(), nil, "and is gone")

print("vendor_buy.lua: all assertions passed")
