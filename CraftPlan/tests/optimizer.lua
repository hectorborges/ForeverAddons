-- Independent check of cheapest-first replacement value and checkout. Expand
-- each price level into individual units, charging each stack on its first unit.
local ns, wallet, settings = {}, 0, {}
function GetTime() return 1 end
function GetMoney() return wallet end
function ns:DB() return settings end
for _, module in ipairs({"Price", "Market", "Profit"}) do
    assert(loadfile(module .. ".lua"))("CraftPlan", ns)
end
local inputs, made
ns.Bill = {}
function ns.Bill:Build(id, n)
    local bill = {recipeID=id, crafts=n, outputItemID=99, outputCount=n*made, entries={}}
    for i, item in ipairs(inputs) do
        local need = item.per*n
        bill.entries[i] = {itemID=i, quantity=need, effective=item.held,
            missing=math.max(0, need-item.held)}
    end
    return bill
end

math.randomseed(24781)
local random = math.random
local function check(actual, expected, scenario)
    assert((actual and actual.crafts) == (expected and expected.crafts), "wrong batch in case "..scenario)
    if expected then
        assert(math.abs(actual.profit - expected.profit) < 1e-6, "profit in case "..scenario)
        assert(actual.cashCost == expected.cash, "cash in case "..scenario)
        assert(math.abs(actual.fullCost - expected.full) < 1e-6, "materials in case "..scenario)
    end
end
for scenario = 1, 500 do
    ns.Price:Clear()
    inputs, made, wallet, settings.ahCut = {}, random(1, 4), random(0, 1500), random(0, 50)
    local perCap, totalCap = random(0, 3)*50, random(0, 4)*200
    local owned, sale = random(0, 1)==1, random(1, 90)
    ns.Price.books[99] = {levels={{sale, 1}}, commodity=true, at=1}
    local limit = 25
    for i = 1, random(1, 3) do
        local item = {per=random(1, 4), held=random(0, 9), values={}, charges={}}
        inputs[i] = item
        local book = {commodity=random(0, 1)==1, levels={}, at=1}
        ns.Price.books[i] = book
        local price = 0
        for j = 1, random(1, 7) do
            price = price + random(1, 10)
            local qty = random(1, 8)
            book.levels[j] = {price, qty, price*qty}
            for k = 1, qty do
                item.values[#item.values+1] = price
                item.charges[#item.charges+1] = book.commodity and price or (k==1 and price*qty or 0)
            end
        end
        limit = math.min(limit, math.floor((#item.values + item.held)/item.per))
    end
    local optimum, largest
    for n = 1, limit do
        local full, cash = 0, 0
        for _, item in ipairs(inputs) do
            for j = 1, item.per*n do
                full = full + (item.values[j] or item.values[#item.values])
                if j > item.held then cash = cash + item.charges[j-item.held] end
            end
        end
        local profit = n*made*sale*(100-settings.ahCut)/100 - (owned and cash or full)
        if cash <= wallet and (perCap==0 or cash<=n*perCap) and (totalCap==0 or cash<=totalCap) then
            largest = {crafts=n, profit=profit, cash=cash, full=full}
            if profit > 0 and (not optimum or profit > optimum.profit+1e-6) then optimum = largest end
        end
    end
    local best, _, _, spend = ns.Profit:BestCrafts(ns.Bill:Build(1, 1), 25, perCap, owned, totalCap)
    check(best, optimum, scenario)
    check(spend, largest, scenario)
    if best then
        local plan = ns.Profit:Analyze(ns.Bill:Build(1, best.crafts), owned)
        assert(math.abs(plan.bestProfit - best.profit) < 1e-6)
    end
end
print("500 independent batch comparisons passed")
