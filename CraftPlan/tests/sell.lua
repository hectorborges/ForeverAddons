-- Run from CraftPlan with Lua 5.1.
local isCommodity, needsConfirm = true, false
local location, args, method = {}, {}, nil
local ns = {Auction={
    IsOpen=function() return true end,
    Describe=function() return isCommodity end,
}}
ItemLocation = {CreateFromBagAndSlot=function() return location end}
C_AuctionHouse = {
    GetAvailablePostDurations=function() return {43200,86400} end,
    PostCommodity=function(...) args={...}; method="commodity"; return needsConfirm end,
    PostItem=function(...) args={...}; method="item"; return needsConfirm end,
}
assert(loadfile("Sell.lua"))("CraftPlan", ns)
ns.Sell.FindSlot=function() return 0,1 end
assert(ns.Sell:Post(42,7,100,700))
assert(method=="commodity" and args[1]==location and args[2]==86400 and args[3]==7 and args[4]==100,
    "commodity duration and quantity must match click")
isCommodity=false
assert(ns.Sell:Post(42,7,100,700))
assert(method=="item" and #args==5 and args[4]==700 and args[5]==700, "whole-stack bid and buyout")
needsConfirm=true
local saved
AuctionHouseFrame = {ItemSellFrame={CachePendingPost=function(_, ...) saved={...} end}}
local ok, note = ns.Sell:Post(42,7,100,700)
assert(ok and note and saved[1]==location and saved[3]==7 and saved[5]==700)
isCommodity=true
assert(not ns.Sell:Post(42,7,100,700), "missing commodity confirmation UI")
print("posting quantity, price and confirmation checks passed")
