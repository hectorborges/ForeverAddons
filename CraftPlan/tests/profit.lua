-- Run from CraftPlan with Lua 5.1: lua tests/profit.lua
local ns = {}
local wallet, enchanting = 10000, true
GetTime = function() return 500 end
GetMoney = function() return wallet end
local settings = { ahCut = 0 }
function ns:DB() return settings end
for _, name in ipairs({ "Market", "Price", "Profit" }) do
    assert(loadfile(name .. ".lua"))("CraftPlan", ns)
end
local ingredient, output, shard = 101, 102, 103
local per, held, yield, estimate, alt, owned
ns.Bill = {}
function ns.Bill:Build(id, n, countOwned)
    local entry = { itemID = ingredient, quantity = n * per, effective = held,
        missing = math.max(0, n * per - held) }
    if alt then entry.itemIDs = { ingredient, alt } end
    if countOwned then entry.owned = owned or held end
    return { recipeID = id, crafts = n, outputItemID = output, outputCount = yield * n,
        entries = { entry } }
end
ns.Disenchant = { Estimate = function() return estimate end }
ns.Salvage = { HasEnchanting = function() return enchanting end }
local function book(id, levels, stack)
    ns.Price.books[id] = { levels = levels, commodity = not stack, at = GetTime() }
    ns.Price:Touch()
end
local function reset()
    ns.Price.books = {}
    ns.Profit:InvalidateBest()
    per, held, yield, estimate, alt, owned = 1, 0, 1, nil, nil, nil
    wallet, enchanting, settings.ahCut = 10000, true, 0
end
local function best(limit)
    return ns.Profit:BestCrafts(ns.Bill:Build(1, 1), limit)
end
local function eq(got, expected)
    assert(got == expected, ("expected %s, got %s"):format(tostring(expected), tostring(got)))
end
local tests = {}
function tests.output_price_and_total()
    book(ingredient, { { 10, 5 }, { 30, 10 } })
    book(output, { { 20, 1 }, { 500, 1 } })
    settings.ahCut = 5
    local result = assert(best())
    eq(result.crafts, 5)
    eq(result.profit, 45)
    eq(ns.Profit:Analyze(ns.Bill:Build(1, 5)).sellProfit, 45)
end
function tests.whole_stack_budget_and_inventory_value()
    book(ingredient, { { 1, 1, 1 }, { 10, 10, 100 } }, true)
    book(output, { { 20, 30 } })
    wallet = 30
    local result = assert(best())
    eq(result.crafts, 1)
    eq(result.unrestricted.crafts, 11)
    local analysis = ns.Profit:Analyze(ns.Bill:Build(1, 2))
    eq(analysis.cashCost, 101)
    eq(analysis.fullCost, 11)
    held = 2
    result = assert(best())
    eq(result.crafts, 3)
    eq(result.cashCost, 1)
end
function tests.only_profitable_known_routes()
    book(ingredient, { { 40, 15 } })
    book(output, { { 20, 15 } })
    book(shard, { { 110, 1 } })
    estimate = { perItem = { [shard] = 0.5 }, rows = { { itemID = shard, perItem = 0.5 } },
        source = "measured", samples = 20 }
    yield = 2
    local result = assert(best())
    eq(result.route, "disenchant")
    eq(result.crafts, 15)
    eq(result.profit, 1050)
    enchanting = false
    local analysis = ns.Profit:Analyze(ns.Bill:Build(1, 4))
    eq(analysis.bestRoute, "sell")
    eq(analysis.deProfit, 280)
    eq(best(), nil) -- At break-even, keeping the materials is at least as good.
    enchanting = true
    book(shard, {})
    eq(best(), nil)
end
function tests.cached_limits_and_recipe_inputs()
    book(ingredient, { { 5, 20 } })
    book(output, { { 20, 20 } })
    eq(assert(best(2)).crafts, 2)
    eq(assert(best()).crafts, 20)
    per, yield = 2, 3
    local result = assert(best())
    eq(result.crafts, 10)
    eq(result.profit, 500)
end
function tests.partial_stock_and_losing_batches()
    book(ingredient, { { 10, 1 } })
    book(output, { { 9, 1 } })
    held = 4
    eq(best(), nil)
    local loss = ns.Profit:Analyze(ns.Bill:Build(1, 4))
    assert(ns.Profit:BestLabel(loss):find("Sell %-4c"))
    book(output, { { 11, 1 } })
    local result = assert(best())
    eq(result.crafts, 5)
    eq(result.profit, 5)
    eq(result.cashCost, 10)
    eq(result.materialPartial, true)
    local analysis = ns.Profit:Analyze(ns.Bill:Build(1, 6))
    eq(analysis.cashPartial, true)
end

function tests.restrict_disenchant_estimates_to_equipment()
    local live = {}
    assert(loadfile("Disenchant.lua"))("CraftPlan", live)
    live.Disenchant.ItemInfo = function() return { quality = 3, classID = 7, itemLevel = 30 } end
    eq(live.Disenchant:Estimate(987654), nil)
    live.Disenchant.ItemInfo = function() return { quality = 3, classID = 4, itemLevel = 30 } end
    assert(live.Disenchant:Estimate(987654))
end

function tests.unpriced_materials_and_currency()
    book(ingredient, { { 5, 5 } })
    book(output, { { 20, 1 } })
    book(shard, { { 120, 1 } })
    estimate = { perItem = { [shard] = 1, [104] = 1 }, rows = {
        { itemID = shard, perItem = 1 }, { itemID = 104, perItem = 1 } } }
    local result = assert(best())
    eq(result.route, "sell")
    eq(result.profit, 75)
    local bill = ns.Bill:Build(1, 1)
    bill.entries[2] = { currencyID = 1, quantity = 10, missing = 0 }
    eq(ns.Profit:Analyze(bill).available, false)
end

function tests.reagent_quotes_agree_at_each_quantity()
    local levels = { { 2, 2, 4 }, { 3, 1, 3 }, { 5, 4, 20 } }
    for _, commodity in ipairs({ true, false }) do
        local cursor = {}
        for _, qty in ipairs({ 1, 2, 3, 6, 7, 8, 1 }) do
            local expected, covered, complete, last = ns.Market:Fill(levels, commodity, qty)
            local actual, units, done, price = ns.Market:Fill(levels, commodity, qty, cursor)
            eq(actual, expected)
            eq(units, covered)
            eq(done, complete)
            eq(price, last)
        end
    end
end

function tests.apply_recommended_quantity_in_profit_window()
    local controls, quantity = {}, 1
    local methods = {}
    local frameType = { __index = function(_, key) return methods[key] or function() end end }
    local function widget()
        local obj = setmetatable({ scripts = {}, shown = true }, frameType)
        obj.TitleContainer = obj
        controls[#controls + 1] = obj
        return obj
    end
    function methods:SetScript(key, fn) self.scripts[key] = fn end
    function methods:SetText(value) self.text = value end
    function methods:Enable() self.enabled = true end
    function methods:Disable() self.enabled = false end
    function methods:Show() self.shown = true end
    function methods:Hide() self.shown = false end
    function methods:IsShown() return self.shown end
    methods.CreateTexture, methods.CreateFontString = widget, widget
    ns.AddCloseButton = function() end
    ns.SelectedRecipeID = function() return 1 end
    ns.Quantity = function() return quantity end
    ns.SetQuantity = function(_, value) quantity = value end
    CreateFrame, UIParent = widget, widget()
    assert(loadfile("ProfitUI.lua"))("CraftPlan", ns)
    book(ingredient, { { 10, 4 }, { 20, 1 }, { 30, 10 } })
    book(output, { { 25, 1 } })
    ns.ProfitUI:Toggle()

    local apply
    for _, control in ipairs(controls) do
        if control.text == "Use 5" then apply = control end
    end
    assert(apply and apply.enabled)
    apply.scripts.OnClick()
    eq(quantity, 5)

    -- With a ceiling the recommendation becomes the largest batch that fits,
    -- written as three plain sentences, one after the other.
    settings.ceilingOn, settings.ceilingCopper = true, 11
    settings.ownedFree = true
    ns.ProfitUI:Refresh()
    local buyLine, sellLine, profitLine, planLine
    for _, control in ipairs(controls) do
        if type(control.text) == "string" then
            if control.text:find("You buy ", 1, true) then buyLine = control.text end
            if control.text:find("You sell ", 1, true) then sellLine = control.text end
            if control.text:find("Cash after new purchases", 1, true) then profitLine = control.text end
            if control.text:find("CURRENT PLAN", 1, true) then planLine = control.text end
        end
    end
    assert(buyLine and buyLine:find("4 crafts", 1, true), tostring(buyLine))
    assert(sellLine and sellLine:find("crafted items", 1, true), tostring(sellLine))
    assert(profitLine and profitLine:find("60c", 1, true), tostring(profitLine))
    assert(planLine and planLine:find("SPEND", 1, true), tostring(planLine))

    -- The total row caps the whole batch on its own.
    settings.ceilingCopper, settings.ceilingTotalCopper = 0, 40
    ns.ProfitUI:Refresh()
    local totalLine
    for _, control in ipairs(controls) do
        if type(control.text) == "string"
            and control.text:find("You buy 4 crafts", 1, true) then
            totalLine = control.text
        end
    end
    assert(totalLine, "a 40c total cap stops the batch at 4 crafts")

    -- Without a ceiling, a batch that loses at every size has no recommendation.
    settings.ceilingOn = false
    book(output, { { 8, 1 } })
    ns.ProfitUI:Refresh()
    eq(apply.enabled, false)
end

function tests.alternative_reagent_prices_from_the_cheapest_book()
    alt = 104
    book(alt, { { 10, 10 } })       -- the first item is unlisted, the alternative is not
    book(output, { { 50, 1 } })
    per, yield = 2, 1
    local analysis = ns.Profit:Analyze(ns.Bill:Build(1, 2))
    eq(analysis.fullCost, 40)
    eq(analysis.cashCost, 40)
    eq(analysis.fullCostComplete, true)
    eq(analysis.alternatives, true)
    local result = assert(best())
    eq(result.crafts, 5)
    eq(result.profit, 150)
end

function tests.merged_alternatives_take_the_cheapest_units()
    alt = 104
    book(ingredient, { { 30, 2 } })
    book(alt, { { 10, 1 }, { 20, 10 } })
    per = 1
    local analysis = ns.Profit:Analyze(ns.Bill:Build(1, 2))
    eq(analysis.fullCost, 30)       -- 10 + 20, not 2 x 30
end

function tests.ceiling_returns_the_largest_batch_that_fits()
    book(ingredient, { { 10, 5 }, { 30, 10 } })
    book(output, { { 20, 1 } })
    local bestBatch, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, 21)
    eq(assert(bestBatch).crafts, 5)
    eq(bestBatch.profit, 50)
    eq(bestBatch.cappedBy, "craft")
    eq(bestBatch.limitedByBudget, false)
    eq(spend.crafts, 11)            -- 230 spent, the next craft would need 260
    eq(spend.cashCost, 230)
    eq(spend.profit, -10)
end

function tests.ceiling_caps_the_profit_best()
    book(ingredient, { { 10, 5 }, { 30, 10 } })
    book(output, { { 40, 1 } })
    -- Per craft, 20 only fits the first 10 crafts; the 11th pushes the average
    -- past it, so the capped best is 10 and the uncapped best is 15.
    local bestBatch, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, 20)
    eq(assert(bestBatch).crafts, 10)
    eq(bestBatch.profit, 200)
    eq(bestBatch.cappedBy, "craft")
    eq(bestBatch.limitedByBudget, true)
    eq(bestBatch.unrestricted.crafts, 15)
    eq(spend.crafts, 10)
end

function tests.ceiling_below_one_craft_says_so()
    book(ingredient, { { 10, 5 } })
    book(output, { { 20, 1 } })
    local bestBatch, reason, _, spend, spendReason =
        ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, 5)
    eq(bestBatch, nil)
    assert(reason:find("per%-craft ceiling"), tostring(reason))
    eq(spend, nil)
    assert(spendReason:find("per%-craft ceiling"), tostring(spendReason))
end

function tests.truncated_book_marks_the_supply_cap()
    ns.Price.books[ingredient] = {
        levels = { { 10, 100 } }, commodity = true, at = GetTime(), truncated = true,
    }
    ns.Price:Touch()
    book(output, { { 20, 1 } })
    local result = assert(best())
    eq(result.scanCapped, true)
    eq(result.crafts, 100)
end

function tests.owned_free_counts_bags_up_to_the_need()
    book(ingredient, { { 10, 20 } })
    book(output, { { 8, 1 } })
    per, yield, held, owned = 1, 1, 0, 5
    -- At replacement value every batch loses, so there is no recommendation.
    eq(ns.Profit:BestCrafts(ns.Bill:Build(1, 1)), nil)
    local bestBatch = assert(ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, nil, true))
    eq(bestBatch.crafts, 5)          -- the five crafts the owned units cover
    eq(bestBatch.profit, 40)         -- 5 x 8, with nothing bought
    eq(bestBatch.cashCost, 0)
    eq(bestBatch.fullCost, 50)
    eq(bestBatch.costBasis, "cash")
end

function tests.total_ceiling_caps_the_batch()
    book(ingredient, { { 10, 5 }, { 30, 10 } })
    book(output, { { 20, 1 } })
    local bestBatch, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, nil, false, 45)
    eq(assert(bestBatch).crafts, 4)
    eq(bestBatch.profit, 40)
    eq(bestBatch.cappedBy, "total")
    eq(bestBatch.limitedByBudget, true)
    eq(bestBatch.unrestricted.crafts, 5)
    eq(spend.crafts, 4)
    eq(spend.cashCost, 40)
end

function tests.total_ceiling_below_one_craft_says_so()
    book(ingredient, { { 10, 5 } })
    book(output, { { 20, 1 } })
    local bestBatch, reason = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, nil, false, 5)
    eq(bestBatch, nil)
    assert(reason:find("total ceiling"), tostring(reason))
end

function tests.per_craft_and_total_ceilings_combine()
    book(ingredient, { { 10, 5 }, { 30, 10 } })
    book(output, { { 40, 1 } })
    -- 20 per craft allows 10; the 250 total would allow 11, so the per-craft
    -- ceiling is the binding one.
    local bestBatch, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, 20, false, 250)
    eq(assert(bestBatch).crafts, 10)
    eq(bestBatch.profit, 200)
    eq(bestBatch.cappedBy, "craft")
    eq(spend.crafts, 10)
end

function tests.owned_free_works_with_the_ceiling()
    book(ingredient, { { 10, 20 } })
    book(output, { { 8, 1 } })
    per, yield, held, owned = 1, 1, 0, 5
    local bestBatch, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, 6, true)
    eq(assert(bestBatch).crafts, 5)
    eq(bestBatch.profit, 40)
    eq(spend.crafts, 12)             -- 7 bought units x 10 = 70; 12 x 6 = 72
    eq(spend.cashCost, 70)
    eq(spend.profit, 26)             -- 12 x 8 - 70
    eq(spend.costBasis, "cash")
end

function tests.owned_view_makes_current_cash_profit()
    book(ingredient, { { 10, 20 } })
    book(output, { { 8, 1 } })
    per, yield, held = 1, 1, 5
    local full = ns.Profit:Analyze(ns.Bill:Build(1, 5))
    eq(full.costBasis, "full")
    eq(full.sellProfit, -10)         -- 5 x 8 - 5 x 10
    local cash = ns.Profit:Analyze(ns.Bill:Build(1, 5), true)
    eq(cash.costBasis, "cash")
    eq(cash.sellProfit, 40)          -- 5 x 8, nothing bought
    eq(cash.bestProfit, 40)
    eq(cash.cashCost, 0)
end

function tests.owned_unknown_prices_and_incomplete_bills()
    book(output, { { 100, 1 } })
    per, held = 2, 7
    local one = ns.Bill:Build(1, 1)
    local result = assert(ns.Profit:BestCrafts(one, nil, nil, true))
    eq(result.crafts, 3)
    eq(result.fullCost, nil)
    eq(result.profit, 300)
    eq(best(), nil)
    book(ingredient, { { 1, 1 } })
    local current = ns.Profit:Analyze(ns.Bill:Build(1, 5), true)
    eq(current.cashCostComplete, false)
    eq(current.bestProfit, nil)
    one.entries[2] = { currencyID = 1, quantity = 5, missing = 5 }
    eq(ns.Profit:Analyze(one, true).available, false)
    one.entries[2], one.reagentsPending = nil, true
    eq(ns.Profit:Analyze(one).available, false)
    eq(ns.Profit:Analyze(one, true).available, false)
end

function tests.lower_profit_can_be_the_best_affordable_choice()
    book(ingredient, { { 10, 3, 30 } }, true)
    book(104, { { 1, 1 }, { 15, 2 } })
    book(output, { { 21, 1 } })
    local build = ns.Bill.Build
    function ns.Bill:Build(id, n)
        local bill = build(self, id, n)
        bill.entries[2] = { itemID = 104, quantity = n, missing = n }
        return bill
    end
    local result, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), 3, 23)
    ns.Bill.Build = build
    -- Profit falls from 10 to 6 to 2, but checkout averages 31, 23 and 20.33.
    eq(assert(result).crafts, 2)
    eq(result.profit, 6)
    eq(result.unrestricted.crafts, 1)
    eq(spend.crafts, 3)
end

function tests.mixed_slot_keeps_stack_checkout()
    alt, per = 104, 3
    book(ingredient, { { 4, 1 } })
    book(alt, { { 5, 5, 25 } }, true)
    book(output, { { 24, 1 } })
    local current = ns.Profit:Analyze(ns.Bill:Build(1, 1))
    eq(current.fullCost, 14)
    eq(current.cashCost, 29)
    eq(assert(best()).crafts, 2)
end

function tests.forever_fixed_yields_and_wands()
    local live, info, log = {}, {quality=3, classID=4, itemLevel=56}
    assert(loadfile("Disenchant.lua"))("CraftPlan", live)
    live.Disenchant.ItemInfo = function() return info end
    live.Salvage = { AverageYield = function() return log, 12 end }
    local function estimate() return live.Disenchant:Estimate(777) end
    eq(estimate().perItem[14344], 1)
    eq(estimate().perItem[20725], nil)
    log = { [20725] = 1 }
    eq(estimate().perItem[14344], 1)
    info.quality, info.itemLevel = 4, 88
    log = { [20725] = 1.5 }
    eq(estimate().perItem[20725], 1)
    info.classID, info.subclassID = 2, 19
    eq(estimate(), nil)
end

function tests.whole_copper_roundoff()
    assert(ns.Market:Money(0.29 * 100) == "29c")
    assert(ns.Market:Money(28.99) == "28c")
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
assert(failures == 0, failures .. " profit regression(s) failed")
print(count .. " profit regression cases passed")
