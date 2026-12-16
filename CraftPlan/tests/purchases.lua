-- Run from CraftPlan with Lua 5.1.
local booked, activity = 0
local ns = {
    RequestRefresh = function() end,
    ItemName = function() return "reagent" end,
    Incoming = {Record = function(_, _, qty) booked=booked+qty end},
}
GetTime = function() return 10 end
time = GetTime
assert(loadfile("Auction.lua"))("CraftPlan", ns)
local refuse = true
C_AuctionHouse = {ConfirmCommoditiesPurchase = function()
    if refuse then return "protected function" end
end}
function hooksecurefunc(tbl, key, callback)
    local original = tbl[key]
    tbl[key] = function(...)
        local result = original(...)
        callback(...)
        return result
    end
end
local a = ns.Auction
a:InstallHooks()
a:InstallHooks()
local quote = {itemID=10,quantity=3}
assert(not a:Confirm(quote))
assert(booked==0, "refused purchase counted as incoming")
refuse = false
assert(a:Confirm(quote))
a:OnPurchaseSucceeded(10,3)
assert(booked==3, "one purchase was booked twice")
C_AuctionHouse.ConfirmCommoditiesPurchase(11,2)
a:OnPurchaseSucceeded(11,2)
a:OnPurchaseSucceeded(10,3)
a:OnPurchaseSucceeded(11,2)
assert(booked==5, "external buy hook installed twice")
C_AuctionHouse.ConfirmCommoditiesPurchase(11,2)
a:OnPurchaseSucceeded(11,2)
assert(booked==7, "a second real confirmation was lost")
a:OnPurchaseSucceeded(13,4)
a:OnPurchaseSucceeded(13,4)
assert(booked==11, "duplicate event with no hook was booked twice")
GetTime = function() return 11 end
a:OnPurchaseSucceeded(13,4)
assert(booked==15, "a later event-only purchase was lost")
print("purchase accounting checks passed")
