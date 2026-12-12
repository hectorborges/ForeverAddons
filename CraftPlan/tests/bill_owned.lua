-- Run from CraftPlan with Lua 5.1: lua tests/bill_owned.lua
--
-- The "owned materials are free" count: bags + bank + mailbox + the player's
-- active auctions, with the mailbox forced on even when the panel's Check mail
-- box is off.
local ns = {}
local state = {}
local counts = { [10] = 2 }
local mail = { [10] = 3 }
local incoming = { [10] = 1 }
local listed = { [10] = 4 }

function ns.DB() return {} end
function ns.CharState() return state end
function ns.IncludeBank() return false end
function ns.CheckMail() return false end
function ns.CountItem(self, itemID) return counts[itemID] or 0 end
function ns.ItemName(itemID) return "Item " .. tostring(itemID) end
ns.Mail = { Available = function(_, itemID) return mail[itemID] or 0 end }
ns.Incoming = { Outstanding = function(_, itemID) return incoming[itemID] or 0 end }
ns.Proceeds = { ListedQuantity = function(_, itemID) return listed[itemID] or 0 end }

assert(loadfile("Bill.lua"))("CraftPlan", ns)
local Bill = ns.Bill
Bill.Fetch = function()
    return {
        recipeID = 1, name = "Test", numMade = 1, maxMade = 1, outputItemID = 20,
        slots = { { itemIDs = { 10 }, quantity = 1 } },
    }
end

local plain = assert(Bill:Build(1, 5))
local entry = plain.entries[1]
assert(entry.have == 2, "bags counted")
assert(entry.inMail == 0, "Check mail off leaves the mailbox out")
assert(entry.missing == 3, "shortfall from bags only")
assert(entry.owned == nil, "owned is only computed when asked")

local owned = assert(Bill:Build(1, 5, true))
local held = owned.entries[1]
assert(held.have == 2, "bags still counted")
assert(held.inMail == 4, "mailbox and incoming forced on")
assert(held.listed == 4, "active auctions counted")
assert(held.owned == 10, "2 bags + 4 mail + 4 auctions")
assert(held.effective == 10, "owned stock covers the requirement")
assert(held.missing == 0, "nothing missing once owned stock is counted")

Bill.Fetch = function()
    return {recipeID=2, numMade=1, outputItemID=20, slots={
        {itemIDs={10,11}, quantity=2}, {itemIDs={11,10}, quantity=2},
    }}
end
local shared = Bill:Build(2, 1)
assert(#shared.entries == 1 and shared.entries[1].missing == 2, "shared stock counted only once")

print("owned bill accounting checks passed")
