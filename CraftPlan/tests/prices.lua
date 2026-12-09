-- Run from CraftPlan with Lua 5.1.
local store = {}
local ns = { DB = function() return store end, RequestRefresh = function() end }
function GetTime() return 123 end
function time() return 1000 end
assert(loadfile("Price.lua"))("CraftPlan", ns)
ns.Auction = {Describe = function() return false, {itemID=77} end}
-- Bid-only listing, 250 expensive buyouts, then the best-priced stack.
-- Total buyout order and unit price order can differ.
C_AuctionHouse = {
    GetNumItemSearchResults = function() return 252 end,
    GetItemSearchResultInfo = function(key, index)
        if index == 1 then return {quantity=1, buyoutAmount=0} end
        if index == 252 then return {quantity=20, buyoutAmount=60} end
        return {quantity=1,buyoutAmount=55}
    end,
}
ns.Price.waiting = 77
ns.Price:OnSearchResults(77)
assert(ns.Price:UnitPrice(77)==3, "cheapest buyable unit must survive scan cap")
assert(ns.Price:CostFor(77,2)==60)
assert(ns.Price.books[77].truncated)
local saved = ns.Price:SavedStore()
saved[77].levels = {{0,1,0},{3,20,60}}
ns.Price:Clear()
ns.Price:Restore()
assert(ns.Price:UnitPrice(77)==3, "legacy bid-only row survived reload")
print("auction book checks passed")
