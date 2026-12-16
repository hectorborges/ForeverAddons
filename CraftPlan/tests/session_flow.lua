-- Run from CraftPlan with Lua 5.1: lua tests/session_flow.lua
--
-- The real modules, in manifest order, through two auction house visits: buy,
-- see the return, close the house, file the visit, and start the next one.

local ns, frames = {}, {}
local now = 1800000000
local messages = {}
local wallet = 1000000

SlashCmdList = {}
function time() return now end
function GetTime() return now - 1799999900 end
function GetMoney() return wallet end
function UnitName() return "Friend" end
function GetRealmName() return "Example" end
function UnitFactionGroup() return "Alliance" end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) messages[#messages + 1] = text end }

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

local names = {
    [4304] = "Thick Leather", [10504] = "Green Lens",
    [11178] = "Large Radiant Shard",
}
C_Item = {
    GetItemNameByID = function(id) return names[id] end,
    GetItemCount = function() return 0 end,
    GetItemQualityByID = function() return 1 end,
}
C_AuctionHouse = { ConfirmCommoditiesPurchase = function() return true end }
function hooksecurefunc(table_, key, callback)
    local original = table_[key]
    table_[key] = function(...)
        local result = original(...)
        callback(...)
        return result
    end
end

local recipe, leather, lens = 12622, 4304, 10504
local schematic = {
    recipeID = recipe, name = "Green Lens", outputItemID = lens, quantityMin = 1,
    reagentSlotSchematics = { { quantityRequired = 8, reagents = { { itemID = leather } } } },
}
C_TradeSkillUI = {
    GetRecipeSchematic = function() return schematic end,
    GetRecipeNumItemsProduced = function() return 1 end,
}

for line in io.lines("CraftPlan.toc") do
    local module = line:match("^%s*(%S+%.lua)%s*$")
    if module then assert(loadfile(module))("CraftPlan", ns) end
end
fire("ADDON_LOADED", "CraftPlan")
fire("PLAYER_LOGIN")

local function eq(got, expected)
    assert(got == expected, ("expected %s, got %s"):format(tostring(expected), tostring(got)))
end
local function check(ok, message)
    if not ok then error(message, 2) end
end
local function recent(needle)
    for index = #messages, 1, -1 do
        if messages[index]:find(needle, 1, true) then return messages[index] end
    end
    return nil
end

-- A plan of 45 Green Lenses at 10s of leather each, the lens selling at 4g.
local leatherCopper, lensCopper = 1000, 40000
local function seedBook(itemID, unit, quantity)
    ns.Price.books[itemID] = {
        levels = { { unit, quantity } }, commodity = true, at = GetTime(),
    }
    ns.Price:Touch()
end

ns:ObserveRecipe(recipe)
ns:SetQuantity(45)
seedBook(leather, leatherCopper, 4000)
seedBook(lens, lensCopper, 500)
ns.Profit:InvalidateBest()

local failures, passed = 0, 0
local tests = {}

function tests.a_quoted_buy_opens_the_visit_with_the_exact_total()
    fire("AUCTION_HOUSE_SHOW")
    check(ns.Session:Current() == nil, "an empty visit is not a session yet")
    eq(ns:DB().profitRisk,10)
    eq(ns:DB().minROI,0)
    SlashCmdList.CRAFTPLAN("roi 8.5")
    SlashCmdList.CRAFTPLAN("risk 2")
    eq(ns:DB().minROI,8.5)
    eq(ns:DB().profitRisk,2)
    SlashCmdList.CRAFTPLAN("roi 0")
    SlashCmdList.CRAFTPLAN("risk 10")

    assert(ns.Auction:Confirm({ itemID = leather, quantity = 200, totalPrice = 200000 }))
    local current = assert(ns.Session:Current())
    eq(current.spent, 200000)
    eq(current.count, 1)
    eq(current.name, "Green Lens")
    eq(current.purchases[1].copper, 200000)
    eq(current.purchases[1].estimate, nil)
end

function tests.the_return_follows_the_batch_that_was_bought()
    -- 200 of the 360 leather a 45-craft plan needs is 25 crafts' worth.
    local current = assert(ns.Session:Current())
    eq(current.batch, 25)
    eq(current.projection.route, "sell")
    eq(current.projection.outputCount, 25)
    eq(current.receive, 950000) -- 25 x 4g, after the default 5% cut
    eq(current.profit, 750000)

    local lines = table.concat(ns.Session:TooltipLines(current), "\n")
    assert(lines:find("Spent this visit: 20g 0s", 1, true), lines)
    assert(lines:find("Will receive: 95g 0s", 1, true), lines)
    assert(lines:find("for the 25 of 45 crafts this visit bought", 1, true), lines)
end

function tests.a_buy_without_a_quote_is_estimated_from_the_book()
    -- The auction house's own Buy button: no quote reaches the addon.
    assert(ns.Auction:Book(leather, 160))
    local current = assert(ns.Session:Current())
    eq(current.count, 2)
    eq(current.spent, 360000) -- the remaining 160 units at 10s
    eq(current.purchases[2].estimate, true)
    -- The whole plan is covered now: 360 of 360 leather.
    eq(current.batch, 45)
    eq(current.receive, 1710000)
end

function tests.a_bigger_plan_does_not_invent_a_bigger_batch()
    ns:SetQuantity(50)
    local current = assert(ns.Session:Current())
    eq(current.batch, 45) -- the visit bought 45 crafts' worth, not 50
    eq(current.receive, 1710000)
    ns:SetQuantity(45)
end

function tests.closing_files_the_visit_and_says_so_once()
    fire("AUCTION_HOUSE_CLOSED")
    check(ns.Session:Current() == nil, "the visit is closed")
    local history = ns.Session:History()
    eq(#history, 1)
    eq(history[1].spend, 360000)
    eq(history[1].crafts, 45)
    eq(history[1].receive, 1710000)
    eq(history[1].route, "sell")

    local line = recent("Session: Green Lens x45")
    check(line, "the visit is reported in chat")
    assert(line:find("spent 36g 0s", 1, true), line)
    assert(line:find("returns 171g 0s", 1, true), line)
    assert(line:find("profit +135g 0s", 1, true), line)
end

function tests.the_next_visit_is_a_new_session()
    fire("AUCTION_HOUSE_SHOW")
    seedBook(leather, leatherCopper, 4000)
    -- The previous 45 crafts were collected and consumed between visits.
    -- A new order while they are still in the mail must be rejected.
    check(not ns.Auction:Confirm({ itemID = leather, quantity = 80, totalPrice = 80000 }),
        "do not buy a second time for a covered plan")
    ns:CharState().incoming = {}
    fire("BAG_UPDATE_DELAYED")
    assert(ns.Auction:Confirm({ itemID = leather, quantity = 80, totalPrice = 80000 }))
    local current = assert(ns.Session:Current())
    eq(current.spent, 80000)
    eq(current.count, 1)
    eq(current.batch, 10) -- 80 of 360 leather: a tenth of the plan
    eq(current.receive, 380000)
    fire("AUCTION_HOUSE_CLOSED")
    eq(#ns.Session:History(), 2)
    eq(ns.Session:History()[2].spend, 80000)
    eq(ns.Session:History()[2].crafts, 10)
    eq(ns.Session:History()[2].planCrafts, 45)
    eq(ns.Session:History()[2].receive, 380000)
end

function tests.a_visit_with_nothing_bought_is_not_recorded()
    fire("AUCTION_HOUSE_SHOW")
    fire("AUCTION_HOUSE_CLOSED")
    eq(#ns.Session:History(), 2)
end

function tests.a_reload_files_the_open_visit()
    fire("AUCTION_HOUSE_SHOW")
    seedBook(leather, leatherCopper, 4000)
    assert(ns.Auction:Confirm({ itemID = leather, quantity = 40, totalPrice = 40000 }))
    eq(#ns.Session:History(), 2)

    fire("PLAYER_LOGIN") -- a reload: the auction house is gone without closing
    eq(#ns.Session:History(), 3)
    check(ns.Session:Current() == nil, "the reloaded visit is filed")
    eq(ns.Session:History()[3].spend, 40000)
    eq(ns.Session:History()[3].reason, "reload")
end

function tests.history_totals_add_up()
    -- Three visits that each bought part of the same 45-craft plan: the returns
    -- must not claim the whole plan three times.
    local totals = ns.Session:HistoryTotals()
    eq(totals.count, 3)
    eq(totals.spend, 480000)
    eq(totals.receive, 1710000 + 380000 + 190000)
    eq(totals.profit, 1710000 + 380000 + 190000 - 480000)
end

function tests.clearing_keeps_the_visit_in_progress()
    fire("AUCTION_HOUSE_SHOW")
    seedBook(leather, leatherCopper, 4000)
    assert(ns.Auction:Confirm({ itemID = leather, quantity = 10, totalPrice = 10000 }))
    eq(ns.Session:ClearHistory(), 3)
    eq(#ns.Session:History(), 0)
    eq(assert(ns.Session:Current()).spent, 10000)
end

local order = {
    "a_quoted_buy_opens_the_visit_with_the_exact_total",
    "the_return_follows_the_batch_that_was_bought",
    "a_buy_without_a_quote_is_estimated_from_the_book",
    "a_bigger_plan_does_not_invent_a_bigger_batch",
    "closing_files_the_visit_and_says_so_once",
    "the_next_visit_is_a_new_session",
    "a_visit_with_nothing_bought_is_not_recorded",
    "a_reload_files_the_open_visit",
    "history_totals_add_up",
    "clearing_keeps_the_visit_in_progress",
}

for _, name in ipairs(order) do
    local ok, message = pcall(tests[name])
    if ok then
        passed = passed + 1
    else
        failures = failures + 1
        print(("%s: %s"):format(name, tostring(message)))
    end
end

assert(failures == 0, failures .. " session flow check(s) failed")
print(passed .. " session flow checks passed")
