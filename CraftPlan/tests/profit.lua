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
local per, held, yield, estimate, alt
ns.Bill = {}
function ns.Bill:Build(id, n)
    local entry = { itemID = ingredient, quantity = n * per, effective = held,
        missing = math.max(0, n * per - held) }
    if alt then entry.itemIDs = { ingredient, alt } end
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
    per, held, yield, estimate, alt = 1, 0, 1, nil, nil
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
    book(ingredient, { { 10, 5 }, { 30, 10 } })
    book(output, { { 20, 1 } })
    ns.ProfitUI:Toggle()

    local apply
    for _, control in ipairs(controls) do
        if control.text == "Use 5" then apply = control end
    end
    assert(apply and apply.enabled)
    apply.scripts.OnClick()
    eq(quantity, 5)

    -- With a ceiling the best batch is capped and the ceiling line offers the
    -- largest batch that fits.
    settings.ceilingOn, settings.ceilingCopper = true, 45
    ns.ProfitUI:Refresh()
    local ceilingLine, bestLine
    for _, control in ipairs(controls) do
        if type(control.text) == "string" then
            if control.text:find("SPEND CEILING", 1, true) then ceilingLine = control.text end
            if control.text:find("BEST BATCH", 1, true) then bestLine = control.text end
        end
    end
    assert(ceilingLine and ceilingLine:find("4 crafts", 1, true), tostring(ceilingLine))
    assert(bestLine and bestLine:find("(ceiling)", 1, true), tostring(bestLine))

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
    local bestBatch, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, 250)
    eq(assert(bestBatch).crafts, 5)
    eq(bestBatch.profit, 50)
    eq(bestBatch.cappedBy, "ceiling")
    eq(bestBatch.limitedByBudget, false)
    eq(spend.crafts, 11)            -- 230 spent, the next craft would need 260
    eq(spend.cashCost, 230)
    eq(spend.profit, -10)
end

function tests.ceiling_caps_the_profit_best()
    book(ingredient, { { 10, 5 }, { 30, 10 } })
    book(output, { { 20, 1 } })
    local bestBatch, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, 45)
    eq(assert(bestBatch).crafts, 4)
    eq(bestBatch.profit, 40)
    eq(bestBatch.cappedBy, "ceiling")
    eq(bestBatch.limitedByBudget, true)
    eq(bestBatch.unrestricted.crafts, 5)
    eq(spend.crafts, 4)
end

function tests.ceiling_below_one_craft_says_so()
    book(ingredient, { { 10, 5 } })
    book(output, { { 20, 1 } })
    local bestBatch, reason, _, spend, spendReason =
        ns.Profit:BestCrafts(ns.Bill:Build(1, 1), nil, 5)
    eq(bestBatch, nil)
    assert(reason:find("ceiling below"), tostring(reason))
    eq(spend, nil)
    assert(spendReason:find("ceiling below"), tostring(spendReason))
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
