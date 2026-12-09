-- Load a clean install in manifest order and follow a Green Lens sale into the wallet.
local ns, frames = {}, {}
local now, wallet = 1800000000, 1000000
local owned, inbox = {}, {}
SlashCmdList = {}
function time() return now end
function GetTime() return now - 1799999900 end
function GetMoney() return wallet end
function UnitName() return "Friend" end
function GetRealmName() return "Example" end
function UnitFactionGroup() return "Alliance" end
function CreateFrame()
    local frame = { events = {} }
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:SetScript(script, fn) self[script] = fn end
    frames[#frames + 1] = frame
    return frame
end
local function fire(event, ...)
    for _, frame in ipairs(frames) do
        if frame.events[event] then frame:OnEvent(event, ...) end
    end
end
C_Item = { GetItemNameByID = function(id)
    return ({ [10504] = "Green Lens", [11178] = "Large Radiant Shard" })[id]
end }
C_AuctionHouse = {
    QueryOwnedAuctions = function() end,
    HasFullOwnedAuctionResults = function() return true end,
    GetNumOwnedAuctions = function() return #owned end,
    GetOwnedAuctionInfo = function(index) return owned[index] end,
}
InboxFrame = { IsShown = function() return true end }
function GetInboxNumItems() return #inbox, #inbox end
function GetInboxHeaderInfo(i)
    local r = inbox[i]
    return nil, nil, "Auction House", r.name, r.money, 0, r.days, 0
end
function GetInboxInvoiceInfo(i)
    local r = inbox[i]
    return r.kind, r.name, "Buyer", r.gross, r.gross, r.deposit, r.cut, nil, nil, nil, r.qty
end
for line in io.lines("CraftPlan.toc") do
    local module = line:match("^%s*(%S+%.lua)%s*$")
    if module then assert(loadfile(module))("CraftPlan", ns) end
end
fire("ADDON_LOADED", "CraftPlan")
fire("PLAYER_LOGIN")
assert(Auctionator == nil and ns:SelectedRecipeID() == nil and ns:Quantity() == 5)
assert(ns.Price:Known(11178) == nil)
local sales = ns.Proceeds:Estimate({ [11178] = true }, 0.05)
assert(sales.partial and sales.active + sales.ready + sales.pending == 0)

-- Seven complete sets, one spare reagent and three shards already on hand.
local bill = { outputItemID = 10504, numMade = 1, entries = { { itemID = 4304, quantity = 8 } } }
local bags = { [4304] = 57, [11178] = 3 }
ns.Price.books[11178] = { levels = { { 20000, 20 } }, at = GetTime() }
local function estimate() return ns.Salvage:Estimate(7, bill, 0, bags) end
fire("MAIL_INBOX_UPDATE")
fire("AUCTION_HOUSE_SHOW")
fire("OWNED_AUCTIONS_UPDATED")
local value = estimate()
assert(value.inventory == 200000 and value.physicalCrafts == 7 and not value.sales.partial)
assert(value.projectedGold == 1190000)

-- Post two shards, paying a deposit out of the wallet.
now = now + 1
bags[11178], wallet = 1, wallet - 100
owned = { { itemKey = { itemID = 11178 }, quantity = 2, auctionID = 21, status = 0,
    buyoutAmount = 40000, deposit = 100, timeLeftSeconds = 7200 } }
fire("OWNED_AUCTIONS_UPDATED")
value = estimate()
assert(value.sales.active == 38100 and value.projectedGold == 1190000)
-- Sold below buyout. The actual bid replaces the asking price.
now = now + 1
owned[1].status, owned[1].bidAmount = 1, 36000
fire("OWNED_AUCTIONS_UPDATED")
value = estimate()
assert(value.sales.active == 0 and value.sales.pending == 34300 and value.projectedGold == 1186200)
-- A pending invoice, then its deliverable payout. The stale AH row still exists.
now = now + 2
inbox = { { name = "Large Radiant Shard", kind = "seller_temp_invoice",
    gross = 36000, cut = 1800, deposit = 100, qty = 2, days = 1 / 24, money = 0 } }
fire("MAIL_INBOX_UPDATE")
value = estimate()
assert(value.sales.pending == 34300 and value.sales.ready == 0 and value.projectedGold == 1186200)
now = now + 3600
inbox[1].kind, inbox[1].money, inbox[1].days = "seller", 34300, 30
fire("MAIL_INBOX_UPDATE")
value = estimate()
assert(value.sales.pending == 0 and value.sales.ready == 34300 and value.projectedGold == 1186200)
wallet, inbox = wallet + 34300, {}
fire("PLAYER_MONEY")
fire("MAIL_INBOX_UPDATE")
value = estimate()
assert(value.sales.ready + value.sales.pending == 0 and value.currentGold == wallet)
assert(value.projectedGold == 1186200)
-- A replacement mailbox need not show Blizzard's InboxFrame. Server events
-- still establish when this character can read mail, and closing ends access.
InboxFrame = nil
fire("MAIL_SHOW")
assert(ns.Mail:IsOpen(), "MAIL_SHOW must work with a replacement mailbox")
InboxFrame = { IsShown = function() return true end }
fire("MAIL_CLOSED")
assert(not ns.Mail:IsOpen(), "a lingering visible frame must not reopen a closed mailbox")

-- The client may stop serving profession schematics after the trip to the
-- mailbox. Remember only the recipe and rebuild stock from this character.
local recipe, reagent = 12622, 4304
local loadedRecipe = false
C_TradeSkillUI = { GetRecipeSchematic = function(id)
    assert(id == recipe)
    if not loadedRecipe then return { recipeID = recipe, name = "Green Lens", reagentSlotSchematics = {} } end
    return { recipeID = recipe, name = "Green Lens", outputItemID = 10504, quantityMin = 1,
        reagentSlotSchematics = {{ quantityRequired = 8, reagents = {{ itemID = reagent }} }} }
end }
ns:ObserveRecipe(recipe)
loadedRecipe = true
assert(ns.Bill:Build(recipe, 1).entries[1].quantity == 8)
C_TradeSkillUI = nil
assert(loadfile("Bill.lua"))("CraftPlan", ns)
GetItemCount = function(id) return id == reagent and 57 or 0 end
local mailPlan = assert(ns.Mail:BuildPlan(7), "mail must retain the selected recipe after reload")
assert(mailPlan.maxCrafts == 7 and mailPlan.rows[1].need == 0 and mailPlan.outputItemID == 10504)
assert(ns.Bill:Build(recipe + 1, 1) == nil, "unread recipe must not inherit another recipe's bill")
-- Prefer updated live requirements when the profession becomes available again.
C_TradeSkillUI = { GetRecipeSchematic = function()
    return { name = "Green Lens", outputItemID = 10504, quantityMin = 1,
        reagentSlotSchematics = {{ quantityRequired = 10, reagents = {{ itemID = reagent }} }} }
end }
assert(ns.Mail:BuildPlan(7).maxCrafts == 5)
-- Green Lens with five required reagents, a cold aggregate item count, and
-- two full stacks of leather delivered in separate letters.
local ingredients = {{4304,8}, {1529,3}, {7909,3}, {8153,2}, {10286,2}}
local slots, stock = {}, {}
for _, ingredient in ipairs(ingredients) do
    local id, per = unpack(ingredient)
    slots[#slots + 1] = { quantityRequired = per, reagents = {{ itemID = id }} }
    local stacks = per - (id == 4304 and 2 or 0)
    for i = 1, stacks do stock[#stock + 1] = { itemID = id, stackCount = 20 } end
end
ns.Bill:Clear()
C_TradeSkillUI.GetRecipeSchematic = function()
    return { name = "Green Lens", outputItemID = 10504, reagentSlotSchematics = slots }
end
GetItemCount = function() return 0 end
C_Item.GetItemMaxStackSizeByID = function(id) return id == 10504 and 1 or 20 end
C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and #stock + 23 or 0 end,
    GetContainerNumFreeSlots = function(bag) return bag == 0 and 23 or 0, 0 end,
    GetContainerItemInfo = function(bag, slot) if bag == 0 then return stock[slot] end end,
}
GetInboxNumItems = function() return 2, 2 end
GetInboxHeaderInfo = function() return nil, nil, "Friend", "Leather", 0, 0, 30, 1 end
GetInboxItem = function(_, slot) if slot == 1 then return "Thick Leather", 4304, 1, 20 end end
GetInboxInvoiceInfo = function() end
-- Use the event for a live replacement mailbox without building window widgets.
ns.MailUI.OnMailShow = function() end
fire("MAIL_SHOW")
local fit, facts = ns.Mail:FitCrafts(999)
assert(fit and fit.crafts == 20 and facts.maxCrafts == 20 and not facts.incomplete)
local pull = ns.Mail:BuildPlan(20)
assert(pull.rows[1].taken == 40 and #pull.rows[1].picks == 2)
assert(ns.Mail:SlotForecast(pull).allFits)
print("fresh install and projected gold lifecycle passed")
