-- Run from CraftPlan with Lua 5.1: lua tests/proceeds.lua
local now, state, events = 10000, {}, {}
local owned, mail, cleared, returned, mailAt, full = {}, {}, {}, {}, nil, true
local advertised
local mailPartial, lastCompleteAt = false, nil
function time() return now end
function CreateFrame()
    return { RegisterEvent = function() end, SetScript = function(_, _, fn) events.fire = fn end }
end
C_AuctionHouse = {
    QueryOwnedAuctions = function() end,
    GetNumOwnedAuctions = function() return advertised or #owned end,
    GetOwnedAuctionInfo = function(i) return owned[i] end,
    HasFullOwnedAuctionResults = function() return full end,
}
local ns = {
    CharState = function() return state end,
    ItemName = function(_, id) return ({ [1] = "Shard", [2] = "Lens" })[id] end,
    RequestRefresh = function() end,
    Mail = { GetSaleProceeds = function() return mail, mailAt, not mailAt or mailPartial, cleared, returned, lastCompleteAt end },
}
local ids = { [1] = true, [2] = true }
local function get() return ns.Proceeds:Estimate(ids, 0.05) end
local function eq(actual, expected, label)
    assert(actual == expected, ("%s: expected %s, got %s"):format(label, tostring(expected), tostring(actual)))
end
local function event(name, ...) events.fire(nil, name, ...) end
local function loadAddon()
    local chunk = loadfile("Proceeds.lua")
    if chunk then chunk("CraftPlan", ns) end
    assert(ns.Proceeds and ns.Proceeds.Estimate, "the plan has no auction proceeds estimate")
end
loadAddon()
eq(get().auctionAt, nil, "unvisited auction house")
eq(get().partial, true, "unknown sources")
owned = {
    { auctionID = 11, itemKey = { itemID = 1 }, status = 0, quantity = 10, unitPrice = 100, deposit = 50, timeLeftSeconds = 8000 },
    { auctionID = 12, itemKey = { itemID = 2 }, status = 0, quantity = 2, buyoutAmount = 600, deposit = 10, timeLeftSeconds = 8000 },
    { auctionID = 13, itemKey = { itemID = 2 }, status = 1, quantity = 1, bidAmount = 330, buyoutAmount = 500, deposit = 8 },
    { auctionID = 17, itemKey = { itemID = 8 }, status = 0, quantity = 7, buyoutAmount = 10000 },
}
advertised, mailAt = 0, now
event("AUCTION_HOUSE_SHOW")
event("OWNED_AUCTIONS_UPDATED")
eq(get().active, 1580, "unit price and whole-stack buyout, after fee plus deposits")
eq(get().activeQuantity, 12, "relevant units read despite stubbed count")
eq(get().pending, 322, "winning bid and refundable deposit")
eq(get().auctionAt, now, "known AH snapshot")
eq(get().partial, false, "known sources with known amounts")
event("AUCTION_HOUSE_CLOSED")
now = now + 10
mail = { { itemName = "Lens", quantity = 1, gross = 330, money = 323, firstSeen = now } }
mailAt = now
eq(get().ready, 323, "actual receipt carries exact money")
eq(get().pending, 0, "sold estimate replaced")
cleared, mail = mail, {}
eq(get().ready + get().pending, 0, "collection already in wallet")
loadAddon()
eq(get().active, 1580, "reload retains per-character AH snapshot")
eq(get().pending, 0, "reload retains collection evidence")
mail = { { itemID = 1, quantity = 3, gross = 300, pending = true, money = 300, firstSeen = now } }
eq(get().activeQuantity, 9, "partial commodity fill reduces stale listing")
eq(ns.Proceeds:ListedQuantity(1), 7, "already invoiced units cannot be spent on another craft")
eq(get().active, 1280, "partial commodity fill prorates remaining deposit")
eq(get().pendingQuantity, 3, "pending invoice counted once")
event("AUCTION_CANCELED", 12)
eq(get().active, 700, "cancelled item immediately removed")
now = now + 9000
eq(get().active, 0, "expired cached listing")
eq(get().auctionPartial, true, "expired listing needs new evidence")
owned, mail, cleared, full = {}, {}, {}, true
event("AUCTION_HOUSE_SHOW")
event("OWNED_AUCTIONS_UPDATED")
mailAt = now
eq(get().active + get().pending + get().ready, 0, "fully checked empty sources")
eq(get().partial, false, "checked empty differs from unvisited")

-- A previous seller invoice and a separate identical auction can coexist.
now = now + 10
mail = { { itemID = 2, quantity = 1, gross = 400, money = 390, firstSeen = now } }
now = now + 10
owned = { { auctionID = 14, itemKey = { itemID = 2 }, status = 0, quantity = 1, buyoutAmount = 400 } }
event("OWNED_AUCTIONS_UPDATED")
eq(get().active, 380, "later active listing survives old invoice")
eq(get().unknownDeposit, true, "undisclosed deposit")
now = now + 10
owned[1].status = 1
event("OWNED_AUCTIONS_UPDATED")
eq(get().pending, 380, "older invoice cannot cover newly sold item")
mail[#mail + 1] = { itemID = 2, quantity = 1, gross = 400, money = 391, firstSeen = now }
eq(get().pending, 0, "new matching invoice replaces sale")
eq(get().readyQuantity, 2, "identical listings sold twice")
owned = { { auctionID = 15, itemKey = { itemID = 2 }, status = 0, quantity = 1, buyoutAmount = 450, deposit = 0 } }
event("OWNED_AUCTIONS_UPDATED")
event("AUCTION_HOUSE_CLOSED")
event("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", 4, "Lens", 15)
eq(get().activeQuantity, 0, "single-item sale notification outside AH")
eq(get().pending, 428, "sale waits for invoice at estimated payout")

-- Partial reads cannot silently erase other known listings or turn an
-- interrupted read into a verified zero.
now = now + 4500
mailAt = now
full = true
owned = { { auctionID = 16, itemKey = { itemID = 2 }, status = 0, quantity = 1, buyoutAmount = 1000, deposit = 0 } }
event("AUCTION_HOUSE_SHOW")
event("OWNED_AUCTIONS_UPDATED")
full, owned = false, {}
event("OWNED_AUCTIONS_UPDATED")
eq(get().active, 950, "incomplete page retains previous listing")
eq(get().partial, true, "incomplete page marked")
now = now + 16000
full, mailAt = true, now
owned = {
    { auctionID = 21, itemKey = { itemID = 1 }, status = 1, quantity = 1, buyoutAmount = 900, deposit = 0 },
    { auctionID = 22, itemKey = { itemID = 2 }, status = 0, quantity = 1, minBid = 800, deposit = 0 },
}
mail = { { itemName = "Shard", quantity = 1, gross = 900, money = 857, firstSeen = now - 2 * 3600 } }
event("OWNED_AUCTIONS_UPDATED")
eq(get().pending, 0, "already delivered older receipt replaces first sight of sold listing")
eq(get().active, 760, "bid-only listing at its opening price")
local requestID
ns.ItemName = function(_, id) return "item:" .. id end
ns.RequestItem = function(_, id) requestID = id end
eq(get().mailPartial, true, "unresolved localized item name leaves sale matching incomplete")
assert(requestID == 1 or requestID == 2, "request plan item data to resolve invoice name")
event("AUCTION_HOUSE_AUCTIONS_EXPIRED", 22)
eq(get().active, 0, "expired event drops returned stock from auction value")
now = now + 10
owned = { { auctionID = 23, itemKey = { itemID = 2 }, status = 0, quantity = 1, buyoutAmount = 1000, deposit = 0 } }
event("OWNED_AUCTIONS_UPDATED")
returned = { { itemID = 2, quantity = 1, saleAt = now - 100 } }
eq(get().active, 950, "old return does not remove newly observed listing")
returned = { { itemID = 2, quantity = 1, saleAt = now + 1 } }
eq(get().active, 0, "new expired attachment replaces stale active listing")
now, returned, state = now + 10, {}, {}
owned = {
    { auctionID = 24, itemKey = { itemID = 2 }, status = 1, quantity = 1, buyoutAmount = 1000, deposit = 0 },
    { auctionID = 25, itemKey = { itemID = 2 }, status = 0, quantity = 1, buyoutAmount = 1000, deposit = 0 },
}
event("OWNED_AUCTIONS_UPDATED")
cleared = { { itemID = 2, quantity = 1, gross = 1000, money = 950, firstSeen = now - 10 } }
mail = { { itemID = 2, quantity = 1, gross = 1000, money = 950, firstSeen = now + 1 } }
eq(get().active, 0, "earlier cleared sale reserves sold row before later receipt")
eq(get().pending, 0, "both historical sales have a receipt")
eq(get().ready, 950, "only the uncleared receipt is still money owed")
now, mail, cleared, state = now + 10, {}, {}, {}
owned = { { auctionID = 26, itemKey = { itemID = 2 }, status = 0, quantity = 1, buyoutAmount = 400, deposit = 0 } }
event("OWNED_AUCTIONS_UPDATED")
event("AUCTION_HOUSE_CLOSED")
now = now + 5
event("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", 4, "Lens", 26)
mail = { { itemID = 2, quantity = 1, gross = 360, money = 345, firstSeen = now + 2 } }
eq(get().pending, 0, "real winning bid replaces notification's buyout estimate")
eq(get().ready, 345, "exact under-buyout receipt")
now, mail, mailPartial = now + 3 * 86400, {}, true
loadAddon()
eq(get().pending, 0, "reconciled sold row stays settled when receipt history ages out")
event("AUCTION_HOUSE_SHOW")
owned = { { auctionID = 27, itemKey = { itemID = 2 }, status = 1, quantity = 1, buyoutAmount = 300, deposit = 0 } }
event("OWNED_AUCTIONS_UPDATED")
eq(get().pending, 285, "distinct sold listing has its own lifetime")
now = now + 2 * 86400
lastCompleteAt = now - 86400
eq(get().pending, 0, "later complete mailbox covers sold row even if stale before the panel opens")
now, state, mail, cleared, returned = now + 10, {}, {}, {}, {}
owned = { { auctionID = 28, itemKey = { itemID = 1 }, status = 0, quantity = 10, unitPrice = 100, deposit = 0 } }
event("OWNED_AUCTIONS_UPDATED")
now = now + 5
owned[1].quantity = 7
event("OWNED_AUCTIONS_UPDATED")
eq(get().activeQuantity, 7, "refreshed remaining commodity units")
eq(get().pending, 285, "known three-unit fill awaiting its invoice")
now = now + 5
mail = { { itemID = 1, quantity = 3, gross = 300, money = 285, firstSeen = now } }
eq(get().activeQuantity, 7, "invoice for already observed fill leaves seven active")
eq(ns.Proceeds:ListedQuantity(1), 7, "an observed partial fill is subtracted only once")
eq(get().ready + get().pending, 285, "three-unit fill counted once")
event("OWNED_AUCTIONS_UPDATED")
eq(get().activeQuantity + get().pendingQuantity + get().readyQuantity, 10, "repeat refresh preserves fill")
now = now + 5
owned[1].quantity = 5
event("OWNED_AUCTIONS_UPDATED")
eq(get().activeQuantity, 5, "second fill leaves five active")
eq(get().pending, 190, "second fill awaits payout independently")
now = now + 5
mail[#mail + 1] = { itemID = 1, quantity = 2, gross = 200, money = 190, firstSeen = now }
eq(get().ready, 475, "both completed fills delivered")
eq(get().active, 475, "second invoice leaves remaining stock unchanged")
now = now + 5
owned[1].status = 1
event("OWNED_AUCTIONS_UPDATED")
eq(get().pending, 475, "final five sold and awaiting payment")
mail[#mail + 1] = { itemID = 1, quantity = 5, gross = 500, money = 475, firstSeen = now }
eq(get().pending + get().active, 0, "all units invoiced")
eq(get().ready, 950, "full lot invoiced once")
cleared, mail = mail, {}
loadAddon()
eq(get().ready + get().pending + get().active, 0, "all three collected once across reload")

-- The "owned materials are free" option counts only stock still up for auction.
state.ownedProceeds = { rows = {
    a = { auctionID = 101, itemID = 1, quantity = 7, sold = false },
    b = { auctionID = 102, itemID = 1, quantity = 3, sold = true },
    c = { auctionID = 103, itemID = 1, quantity = 4, sold = false, expires = now - 1 },
    d = { auctionID = 104, itemID = 2, quantity = 9, sold = false },
} }
eq(ns.Proceeds:ListedQuantity(1), 7, "active unsold unexpired auction stock")
eq(ns.Proceeds:ListedQuantity(2), 9, "other item counted separately")
eq(ns.Proceeds:ListedQuantity(3), 0, "no listings for that item")

state.ownedProceeds.rows.d.quantity = 1
state.ownedProceeds.rows.d.gross = 100
eq(ns.Proceeds:Estimate({[2]=true}, 0.29).active, 71, "exact copper fee survives binary rounding")

state = {}
eq(get().auctionAt, nil, "other character has own history")
print("auction proceeds tests passed")
