-- Run from CraftPlan with Lua 5.1.
local now, inbox, visible, open = 1800000000, {}, nil, true
local state, ns = {}, {}
local hook, onEvent = {}, nil
function ns:CharState() return state end
function ns:RequestRefresh() end
function CreateFrame()
    return { RegisterEvent = function() end, SetScript = function(_, _, callback) onEvent = callback end }
end
function TakeInboxMoney() end
function AutoLootMailItem() end
function hooksecurefunc(name, callback) hook[name] = callback end
function time() return now end
GetTime = time
InboxFrame = { IsShown = function() return open end }
function GetInboxNumItems() return visible or #inbox, #inbox end
function GetInboxHeaderInfo(index)
    local msg = inbox[index]
    return nil, nil, msg.sender or "Auction House", msg.subject, msg.money, 0, msg.days, msg.id and 1 or 0
end
function GetInboxItem(index, slot)
    local msg = inbox[index]
    if slot == 1 and msg.id then return msg.name, msg.id, nil, msg.quantity end
end
function GetInboxInvoiceInfo(index)
    local msg = inbox[index]
    return msg.kind, msg.name, nil, msg.bid, 90000, msg.deposit, msg.cut, nil, nil, nil, msg.quantity
end
local function loadMail()
    assert(loadfile("Mail.lua"))("CraftPlan", ns)
end
local function eq(actual, expected, message)
    assert(actual == expected, ("%s: expected %s, got %s"):format(message, tostring(expected), tostring(actual)))
end
loadMail()
local unseen, at, partial = ns.Mail:GetSaleProceeds()
eq(at, nil, "unseen inbox")
eq(partial, true, "unseen inbox incomplete")
local pending = {kind = "seller_temp_invoice", name = "Shard", bid = 1234, deposit = 100, cut = 70,
    money = 0, quantity = 3, days = 1/24}
local ready = {kind = "seller", name = "Dust", bid = 2030, deposit = 30, cut = 103,
    money = 1950, quantity = 10, days = 20.4}
inbox = {pending, ready, ready, {name = "Shard", money = 40000, subject = "Auction successful: Shard"},
    {kind = "buyer", name = "Shard", money = 343}, {kind = "seller", name = "Stone", bid = 500, money = 0}}
ns.Mail:Scan()
local rows, checked, incomplete, cleared = ns.Mail:GetSaleProceeds()
eq(#rows, 3, "only outstanding seller invoices, including equal lots")
eq(rows[1].money, 1264, "pending follows completed bid plus refunded deposit less cut")
eq(rows[1].quantity, 3, "lot quantity")
eq(rows[1].pending, true, "pending status")
eq(rows[2].money, 1950, "exact deliverable amount")
assert(rows[2].saleAt < now - 8*86400, "old mail must predate a fresh listing")
eq(checked, now, "snapshot timestamp")
eq(incomplete, false, "complete read")
ns.Mail:Scan()
eq(#ns.Mail:GetSaleProceeds(), 3, "repeated reads replace the snapshot")
local originalSeen = rows[1].firstSeen
now = now + 120
pending.kind, pending.money, pending.days = "seller", 1270, 30
ready.money = 0 -- both matching stacks were looted, but the letters remain
ns.Mail:Scan()
rows, checked, incomplete, cleared = ns.Mail:GetSaleProceeds()
eq(#rows, 1, "collected copper no longer in projected payouts")
eq(rows[1].money, 1270, "pending replaced with ready payout")
eq(rows[1].firstSeen, originalSeen, "pending invoice retains identity through arrival")
eq(rows[1].pending, false, "ready status")
local function dustCount()
    local n = 0
    for _, row in ipairs(cleared) do
        if row.itemName == "Dust" then n = n + 1 end
    end
    return n
end
eq(dustCount(), 2, "separate settled sales suppress stale auction rows")
inbox = {}
ns.Mail:Scan()
rows, checked, incomplete, cleared = ns.Mail:GetSaleProceeds()
eq(#rows, 0, "immediate removal after collecting a letter")
eq(dustCount(), 2, "empty letters disappearing cannot retire an invoice twice")
loadMail()
rows, checked, incomplete, cleared = ns.Mail:GetSaleProceeds()
eq(dustCount(), 2, "reload preserves sale evidence")
eq(#rows, 0, "reload does not accrue wallet income")
inbox = {{kind = "seller_temp_invoice", name = "Missing details", bid = 700, money = 0}, pending}
visible = 1
ns.Mail:Scan()
rows, checked, incomplete = ns.Mail:GetSaleProceeds()
eq(#rows, 0, "no pending quote without the cut and deposit")
eq(incomplete, true, "incomplete mail is flagged")
open = false
now = now + 30
ns.Mail:Scan()
eq(select(2, ns.Mail:GetSaleProceeds()), checked, "closed inbox preserves last read")
state = {}
eq(select(2, ns.Mail:GetSaleProceeds()), nil, "separate character")
open, visible = true, nil
local function invoice(kind, money, days)
    return {kind = kind, money = money, days = days, name = "Dust", quantity = 2, bid = 100, deposit = 0, cut = 5}
end
-- A temp notice due now and the matching actual receipt may be visible together.
-- A second identical sale due in half an hour must survive that handoff.
local delivered = invoice("seller", 95, 30)
inbox = {invoice("seller_temp_invoice", 0, 0), delivered, invoice("seller_temp_invoice", 0, 0.5/24)}
ns.Mail:Scan()
rows = ns.Mail:GetSaleProceeds()
eq(#rows, 2, "ready replaces only its own overlapping pending notice")
local temporary = inbox[1]
inbox = {temporary}
ns.Mail:Scan()
eq(#ns.Mail:GetSaleProceeds(), 0, "an expired overlapping notice cannot restore a collected payout")
inbox = {delivered}
ns.Mail:Scan()
local posted = select(1, ns.Mail:GetSaleProceeds())[1].firstSeen
visible = 0
now = now + 5
ns.Mail:Scan()
rows, checked, incomplete = ns.Mail:GetSaleProceeds()
eq(incomplete, true, "inbox loading")
eq(#rows, 1, "temporarily invisible known receipt")
visible = nil
ns.Mail:Scan()
rows, _, _, cleared = ns.Mail:GetSaleProceeds()
eq(rows[1].firstSeen, posted, "paging does not reset sale identity")
AUCTION_HOUSE = "Auction House"
AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s"
AUCTION_REMOVED_MAIL_SUBJECT = "Auction cancelled: %s"
inbox = {{money = 0, name = "Dust", id = 2, days = 29.5, quantity = 10, subject = "Auction expired: Dust"},
    {money = 0, name = "Dust", id = 2, days = 30, quantity = 7, sender = "Fred", subject = "Auction expired: Dust"}}
ns.Mail:Scan()
local returns = select(5, ns.Mail:GetSaleProceeds())
eq(#returns, 1, "only actual AH returns")
eq(returns[1].itemID, 2, "returned item identity")
eq(returns[1].quantity, 10, "returned quantity")
assert(returns[1].saleAt < now, "old return predates listing made today")
inbox = {}
ns.Mail:Scan()
eq(#select(5, ns.Mail:GetSaleProceeds()), 1, "return evidence survives collection into bags")

inbox = {delivered, {money = 0}, {money = 0}}
ns.Mail:Scan()
local lastComplete = now
visible = 1
now = now + 20
ns.Mail:Scan()
eq(select(6, ns.Mail:GetSaleProceeds()), lastComplete, "partial read preserves timestamp of last full check")
hook.AutoLootMailItem(1)
C_Mail = {IsCommandPending = function() return true end}
ns.Mail:Scan()
eq(#ns.Mail:GetSaleProceeds(), 1, "issuing a take is not receipt")
table.remove(inbox, 1)
C_Mail.IsCommandPending = function() return false end
ns.Mail:Scan()
eq(#ns.Mail:GetSaleProceeds(), 0, "successful take in a paged inbox reaches wallet only")
inbox, visible = {}, nil
now = now + 30
onEvent(nil, "MAIL_SHOW")
eq(select(6, ns.Mail:GetSaleProceeds()), lastComplete, "empty pre-load frame cannot settle sold auctions")
onEvent(nil, "MAIL_INBOX_UPDATE")
eq(select(6, ns.Mail:GetSaleProceeds()), now, "server confirms complete empty mailbox")
InboxFrame.IsVisible = function() return false end
now = now + 10
ns.Mail:Scan()
eq(select(6, ns.Mail:GetSaleProceeds()), now - 10, "hidden mailbox parent cannot produce a settlement")
print("sale mail tests passed")
