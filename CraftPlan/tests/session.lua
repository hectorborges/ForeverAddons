-- Run from CraftPlan with Lua 5.1: lua tests/session.lua
--
-- The session ledger: what a visit cost, what the plan returns, and what is
-- filed when the auction house closes.

local ns = {}
local settings = {}
local state = {}
local now = 1700000000
local selectedRecipe, billRecipe = 1, 1
local analysis
local priceCost, pricePartial = {}, false
local billEntries

time = function() return now end
GetTime = function() return now end
function date(format, stamp)
    if format == "%H:%M" then return "19:42" end
    if format == "*t" then return { wday = 3, hour = 19, min = 42 } end
    return ""
end

function ns:DB() return settings end
function ns:CharState() return state end
function ns:SelectedRecipeID() return selectedRecipe end
function ns:Quantity() return 45 end
function ns:AgeText(seconds) return ("%ds"):format(seconds) end
function ns:Print() end
function ns:RequestRefresh() end
function ns:ItemName(id) return "item " .. tostring(id) end
function ns:KnownPlan() return nil end

ns.Bill = {}
function ns.Bill:Build(recipeID, crafts)
    if not billRecipe then return nil end
    crafts = crafts or 1
    return {
        recipeID = billRecipe,
        name = billRecipe == 1 and "Green Lens" or ("Plan " .. tostring(billRecipe)),
        crafts = crafts,
        outputItemID = 200, outputCount = crafts, entries = billEntries or {},
    }
end

assert(loadfile("Profit.lua"))("CraftPlan", ns)
local realProfit = ns.Profit
ns.Profit = { Analyze = function() return analysis end, BestReturn = ns.Profit.BestReturn }

ns.Price = {}
function ns.Price:CostFor(itemID, quantity)
    local cost = priceCost[itemID]
    if not cost then return nil end
    return cost * quantity, pricePartial
end

-- Session.lua registers its own events frame at load.
local frame = { events = {} }
function frame:RegisterEvent(event) self.events[#self.events + 1] = event end
function frame:SetScript() end
CreateFrame = function() return frame end

assert(loadfile("Session.lua"))("CraftPlan", ns)
local S = ns.Session

local function eq(got, expected)
    assert(got == expected, ("expected %s, got %s"):format(tostring(expected), tostring(got)))
end

local function reset()
    state = {}
    settings = {}
    now = 1700000000
    selectedRecipe, billRecipe = 1, 1
    priceCost, pricePartial = {}, false
    billEntries = nil
    analysis = {
        sellNet = 1000, sellGross = 1052, deNet = nil, canDisenchant = false,
        cut = 0.05, stale = false, fullCost = 800, fullCostComplete = true,
        sell = { unit = 24 },
    }
end

local tests = {}

function tests.a_quoted_purchase_books_the_exact_total()
    S:Record(101, 20, 5000)
    local current = assert(S:Current())
    eq(current.spent, 5000)
    eq(current.count, 1)
    eq(current.purchases[1].copper, 5000)
    eq(current.purchases[1].estimate, nil)
end

function tests.a_purchase_without_a_quote_is_estimated_from_the_book()
    priceCost[101], pricePartial = 13, true
    S:Record(101, 20)
    local current = assert(S:Current())
    eq(current.spent, 260)
    eq(current.purchases[1].estimate, true)
end

function tests.an_unpriceable_purchase_is_counted_and_flagged()
    S:Record(101, 5)
    local current = assert(S:Current())
    eq(current.spent, 0)
    eq(current.unpriced, 1)
    eq(current.count, 1)
    eq(current.profit, nil)
    S:Close("closed", true)
    eq(S:HistoryTotals().priced, 0)
    eq(S:HistoryTotals().profit, 0)
end

function tests.the_visit_starts_with_the_first_purchase()
    eq(S:Current(), nil)
    eq(S:Active(), false)
    S:Record(101, 2, 100)
    S:Record(102, 3, 200)
    local current = assert(S:Current())
    eq(current.count, 2)
    eq(current.spent, 300)
    eq(S:Active(), true)
    eq(current.startedAt, now)
end

function tests.the_return_is_the_better_of_the_two_routes()
    analysis.sellNet, analysis.deNet = 900, 1200
    analysis.canDisenchant = true
    S:Record(101, 10, 400)
    local current = assert(S:Current())
    eq(current.receive, 1200)
    eq(current.projection.route, "disenchant")
    eq(current.profit, 800)
end

function tests.selling_wins_when_it_pays_more()
    analysis.sellNet, analysis.deNet = 1500, 1200
    analysis.canDisenchant = true
    S:Record(101, 10, 400)
    local current = assert(S:Current())
    eq(current.projection.route, "sell")
    eq(current.receive, 1500)
    eq(current.profit, 1100)
end

function tests.disenchant_needs_an_enchanter()
    analysis.sellNet, analysis.deNet = 900, 1200
    analysis.canDisenchant = false
    S:Record(101, 10, 400)
    local current = assert(S:Current())
    eq(current.projection.route, "sell")
    eq(current.receive, 900)
end

function tests.a_table_estimate_is_marked_uncertain()
    analysis.deNet, analysis.canDisenchant = 1200, true
    analysis.disenchant = { source = "table", samples = 0 }
    S:Record(101, 10, 400)
    eq(assert(S:Current()).projection.uncertain, true)

    reset()
    analysis.deNet, analysis.canDisenchant = 1200, true
    analysis.disenchant = { source = "item" }
    S:Record(101, 10, 400)
    eq(assert(S:Current()).projection.uncertain, false)
end

function tests.no_output_price_leaves_the_return_unknown()
    analysis.sellNet, analysis.deNet = nil, nil
    S:Record(101, 10, 400)
    local current = assert(S:Current())
    eq(current.receive, nil)
    eq(current.profit, nil)
    eq(current.projection, nil)
end

function tests.closing_files_the_visit_and_starts_clean()
    S:Record(101, 20, 5000)
    local record = S:Close("closed", true)
    assert(record, "the visit was not filed")
    eq(record.spend, 5000)
    eq(record.crafts, 45)
    eq(record.receive, 1000)
    eq(record.name, "Green Lens")
    eq(#S:History(), 1)
    eq(S:Current(), nil)
end

function tests.an_empty_visit_is_not_filed()
    S:Begin()
    eq(S:Close("closed", true), nil)
    eq(#S:History(), 0)
end

function tests.filed_numbers_do_not_follow_later_prices()
    S:Record(101, 20, 5000)
    S:Close("closed", true)
    analysis.sellNet = 99999
    eq(S:History()[1].receive, 1000)
end

function tests.a_changed_recipe_is_never_paired_with_another_return()
    S:Record(101, 10, 500)
    billRecipe = 2 -- the player moved to another recipe before closing
    eq(S:Current().receive, nil)
    local record = assert(S:Close("closed", true))
    eq(record.spend, 500)
    eq(record.crafts, nil)
    eq(record.receive, nil)
    eq(record.name, "Green Lens")
end

function tests.history_is_capped_and_pruned()
    for _ = 1, 45 do
        S:Record(101, 1, 100)
        S:Close("closed", true)
    end
    eq(#S:History(), 40)

    local history = S:History()
    history[#history].endedAt = now - 121 * 86400
    S:Prune()
    eq(#S:History(), 39)
end

function tests.a_reload_files_the_open_visit()
    S:Record(101, 5, 250)
    S:Restore()
    eq(S:Current(), nil)
    eq(#S:History(), 1)
    eq(S:History()[1].spend, 250)
end

function tests.totals_skip_visits_without_a_return()
    S:Record(101, 10, 400)
    S:Close("closed", true)
    analysis.sellNet = nil
    S:Record(102, 10, 600)
    S:Close("closed", true)

    local totals = S:HistoryTotals()
    eq(totals.count, 2)
    eq(totals.spend, 1000)
    eq(totals.priced, 1)
    eq(totals.receive, 1000)
    eq(totals.profit, 600)
end

function tests.purchases_are_listed_biggest_first()
    S:Record(101, 1, 100)
    S:Record(102, 1, 900)
    S:Record(103, 1)
    local list = S:Purchases(assert(S:Current()))
    eq(list[1].itemID, 102)
    eq(list[2].itemID, 101)
    eq(list[3].itemID, 103)
end

function tests.a_visit_that_could_not_be_priced_reads_as_unknown()
    S:Record(101, 5)
    local current = assert(S:Current())
    eq(S:SpentText(current), "?")

    S:Record(102, 5, 250)
    eq(S:SpentText(assert(S:Current())), "2s 50c")
end

--- A bill for 45 crafts: 8 leather and 2 jade each.
local function planBill(crafts)
    crafts = crafts or 45
    return {
        recipeID = 1, name = "Green Lens", crafts = crafts, outputItemID = 200,
        outputCount = crafts,
        entries = {
            { itemID = 101, itemIDs = { 101 }, quantity = 8 * crafts },
            { itemID = 102, itemIDs = { 102, 104 }, quantity = 2 * crafts },
        },
    }
end

function tests.the_batch_is_what_the_visit_bought()
    local bill = planBill()
    eq(S:PurchasedCrafts({ { itemID = 101, quantity = 200 } }, bill), 25)
    -- The scarcest reagent decides: 200 of 360 leather is 25 crafts.
    eq(S:PurchasedCrafts({ { itemID = 101, quantity = 200 },
        { itemID = 102, quantity = 90 } }, bill), 25)
    -- Buying more than the plan needs does not invent crafts.
    eq(S:PurchasedCrafts({ { itemID = 101, quantity = 400 } }, bill), 45)
    -- An interchangeable reagent counts for its slot.
    eq(S:PurchasedCrafts({ { itemID = 104, quantity = 90 } }, bill), 45)
    -- Nothing this visit bought belongs to the plan.
    eq(S:PurchasedCrafts({ { itemID = 999, quantity = 400 } }, bill), nil)
    eq(S:PurchasedCrafts({}, bill), nil)
end

function tests.a_partial_batch_is_scaled_not_repriced()
    analysis.sellNet = 1000 -- for the plan's 45 crafts
    local projection = assert(S:Projection(planBill(), 9))
    eq(projection.crafts, 9)
    eq(projection.planCrafts, 45)
    eq(projection.partialBatch, true)
    eq(projection.receive, 200)
    eq(projection.outputCount, 9)
    eq(S:Projection(planBill(), 0), nil)
end

function tests.unrelated_purchases_cannot_buy_the_plan()
    billEntries = planBill().entries
    S:Record(999, 50, 100)
    eq(S:Current().receive, nil)
    eq(S:Current().profit, nil)
    eq(S:Close("closed", true).crafts, 0)
end

function tests.partial_batch_replacement_cost_uses_the_first_units()
    ns.Profit.Materials, ns.Profit.GetCut = realProfit.Materials, realProfit.GetCut
    ns.Profit.EntryValue = function(_, entry, n)
        return {total=math.min(n, 10) + 5 * math.max(0, n - 10)}
    end
    local bill = planBill()
    bill.entries = {{itemID=101, quantity=45}}
    analysis.fullCost = 185
    local projection = assert(S:Projection(bill, 9))
    ns.Profit.Materials, ns.Profit.GetCut = nil, nil
    ns.Profit.EntryValue = nil
    eq(projection.materials, 9)
end

function tests.the_view_reports_the_batch_it_bought()
    analysis.sellNet = 1000
    billEntries = planBill().entries
    S:Record(101, 200, 200000) -- 200 of the 360 leather a 45-craft plan needs
    local current = assert(S:Current())
    eq(current.batch, 25)
    eq(current.projection.crafts, 25)
    eq(current.receive, 556) -- 25/45 of the plan's return
    eq(current.profit, 556 - 200000)
end

function tests.the_tooltip_explains_the_return()
    S:Record(101, 10, 400)
    local lines = table.concat(S:TooltipLines(assert(S:Current())), "\n")
    assert(lines:find("Spent this visit: 4s 0c", 1, true), lines)
    assert(lines:find("before the 5% cut", 1, true), lines)
    assert(lines:find("Net profit: +6s 0c", 1, true), lines)
    assert(lines:find("Materials already in your bags"), lines)
end

function tests.clearing_history_keeps_the_visit_in_progress()
    S:Record(101, 1, 100)
    S:Close("closed", true)
    S:Record(101, 1, 200)
    eq(S:ClearHistory(), 1)
    eq(#S:History(), 0)
    eq(assert(S:Current()).spent, 200)
end

function tests.auction_hands_the_quote_to_the_session()
    local booked = {}
    local localns = {
        RequestRefresh = function() end,
        ItemName = function() return "reagent" end,
        Incoming = { Record = function() end },
    }
    localns.Session = {
        Record = function(_, itemID, quantity, copper, estimated)
            booked[#booked + 1] = { itemID, quantity, copper, estimated }
        end,
        PriceOf = function() return 777, true end,
    }
    GetTime = function() return 10 end
    C_AuctionHouse = { ConfirmCommoditiesPurchase = function() return true end }
    function hooksecurefunc(table_, key, callback)
        local original = table_[key]
        table_[key] = function(...)
            local result = original(...)
            callback(...)
            return result
        end
    end
    assert(loadfile("Auction.lua"))("CraftPlan", localns)

    assert(localns.Auction:Confirm({ itemID = 10, quantity = 3, totalPrice = 450 }))
    eq(#booked, 1)
    eq(booked[1][3], 450)
    eq(booked[1][4], nil)

    -- A purchase made through the auction house's own button carries no quote:
    -- the session prices it from the book instead.
    localns.Auction:OnPurchaseCall(11, 2)
    eq(#booked, 2)
    eq(booked[2][3], 777)
    eq(booked[2][4], true)
end

local count, failures = 0, 0
for name, test in pairs(tests) do
    reset()
    local ok, message = pcall(test)
    if not ok then
        print(name .. ": " .. tostring(message))
        failures = failures + 1
    end
    count = count + 1
end
assert(failures == 0, failures .. " session regression(s) failed")
print(count .. " session regression cases passed")
