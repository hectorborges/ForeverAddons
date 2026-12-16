-- Price the selected deal at every attainable quantity. The ranking remains
-- per craft. Only this selection walks the books for a whole batch.
local _, ns = ...
local Plan = { orders = {} }
ns.Plan = Plan

local function smallerCap(a,b)
    if not a or a <= 0 then return b or 0 end
    if not b or b <= 0 then return a end
    return math.min(a,b)
end

function Plan:Limits(settings)
    local s = settings or ns:Settings()
    local cp = _G.CraftPlanPricing
    local roi, drop, per, total
    if cp and cp.Limits then roi, drop, per, total = cp.Limits() end
    local risk = tonumber(s.profitRisk)
    if drop then risk = math.min(drop, risk or drop) end
    if risk == nil and not cp then risk = 10 end
    return math.max(0, tonumber(s.minMargin) or 0, (roi or 0) / 100),
        risk, smallerCap(tonumber(s.maxCost), per), total or 0
end

local function minimumProfit(profit, risk)
    local cp = _G.CraftPlanPricing
    if cp and cp.ProtectedProfit then return cp.ProtectedProfit(profit, risk) end
    return risk and math.max(0, profit * (1 - risk / 100)) or 0
end

-- Discovery can display a profitable item outside the buying limits. The
-- marginal checks still apply to each unit in the selected plan.
function Plan:MinimumIssue(value, cost, floor, minimum)
    if value <= cost + 1e-6 then return "No positive profit" end
    if value + 1e-6 < cost * (1 + floor) then return "Below minimum ROI" end
    if value - cost + 1e-6 < (minimum or 0) then return "Below minimum profit" end
end

local function exitView()
    return ns:Settings().view == "vendor" and "vendor" or "salvage"
end

local function fresh(id, input)
    local b = ns.Prices:Get(id)
    if not b or not b.at or time() - b.at > 600 or time() < b.at
        or b.failed or b.complete == false then return nil end
    if input and (b.summary or b.source == "browse" or not b.levels or not b.levels[1]) then
        return nil
    end
    return b
end

-- A selection owns its receipts. Changing a limit or getting a new price
-- never turns an already purchased unit back into a missing unit.
function Plan:Select(row, count, newBatch)
    if ns.Purchase then ns.Purchase:ForgetAll() end
    if not row then self.active = nil return end
    if newBatch then self.orders[row.key] = nil end
    local active = self.orders[row.key] or { key = row.key, paid = {},
        count = row.kind ~= "buy" and 1 or nil }
    local view = exitView()
    if active.view ~= view or (count and active.count ~= count) then active.baseline = nil end
    active.count, active.view = count or active.count, view
    self.active = active
    return self.active
end

function Plan:Batch(row)
    local a = self.active
    if not a or row.key ~= a.key or exitView() ~= a.view then
        a = self:Select(row)
    end
    return a
end

local function verificationItems(row, add)
    if row.kind == "buy" then add(row.itemID, true)
    else
        for _, slot in ipairs(row.recipe.reagents) do
            for _, id in ipairs(slot.ids) do
                local unit, _, _, stock = ns.Prices:Vendor(id)
                if not unit or stock == 0 then add(id, true) end
            end
        end
    end
    if ns:Settings().view ~= "vendor" then
        for _, line in ipairs(row.de and row.de.rows or {}) do add(line.itemID) end
    end
end

function Plan:Verify(row)
    if not row then return end
    local ids, seen = {}, {}
    verificationItems(row, function(id)
        if id and not seen[id] then ids[#ids+1], seen[id] = id, true end
    end)
    if #ids == 0 then return end
    if ns.Prices:Enqueue(ids, "replace") then
        ns.Purchase:ForgetAll()
        self:Batch(row).baseline = nil
    end
end

-- Read-only searches. Work down the visible list and skip shared inputs and
-- recent complete results, so another click can progress to the next rows.
function Plan:VerifyTop(rows)
    if ns.Prices:IsScanning() then return ns:Notify("Wait for the current scan to finish.", "warn") end
    local ids, seen, checked = {}, {}, 0
    local function add(id, input)
        if seen[id] then return end
        local book = fresh(id, input)
        if book and book.source ~= "browse" and not book.summary then return end
        ids[#ids+1], seen[id] = id, true
    end
    for _, row in ipairs(rows) do
        local before = #ids
        verificationItems(row, add)
        if #ids > before then checked = checked + 1 end
        if checked == 10 then break end
    end
    if #ids == 0 then
        return ns:Notify("No more visible auction prices to verify. Scan prices to find new deals.", "info")
    end
    if ns.Prices:Enqueue(ids, "replace") then
        ns.Purchase:ForgetAll()
        ns:Notify(("Checking %d auction prices for the top deals."):format(#ids), "info")
    end
end

-- Running cost of the first N units. Offer prices replace just their own
-- units. A commodity quote has no per-tier breakdown, so scale the verified
-- tiers to the exact quoted total. A single auction only replaces one unit.
local function fill(line, n)
    local paid = line.paid
    local held = paid and math.min(paid.qty, n) or 0
    -- Preserve the tiers after checkout. Averaging all paid units here can
    -- mask a loss on the last craft when the next ingredient goes up.
    while line.applied < held do
        local part = paid.tiers[line.part]
        local take = math.min(held, part.through) - line.applied
        line.charged = line.charged + part.unit * take
        line.applied = line.applied + take
        if line.applied == part.through then line.part = line.part + 1 end
    end
    local charged = paid and held == paid.qty and paid.cost or line.charged
    local missing = n - held
    if missing == 0 then return charged, 0 end
    if line.vendor then
        local units = math.ceil(missing / line.bundle) * line.bundle
        if units > line.stock then return end
        return charged + missing * line.unit, units * line.unit
    end
    while line.filled < missing do
        local tier = line.book and line.book.levels[line.index]
        if not tier then return end
        local amount = math.min(missing - line.filled, tier.qty - line.used)
        local quoted = math.min(amount, math.max(0, line.quoted - line.filled))
        line.cash = line.cash + tier.price * (amount + quoted * (line.factor - 1))
        line.filled, line.used = line.filled + amount, line.used + amount
        if line.used >= tier.qty then line.index, line.used = line.index + 1, 0 end
    end
    return charged + line.cash, line.cash
end

local verify = "Click Verify for fresh auction prices and quantities."
local changed = "The plan changed. Verify prices and request a new quote."

function Plan:Evaluate(row, batch, limit, offer)
    if not row or not batch or not row.key or row.key ~= batch.key or batch.view ~= exitView() then
        return nil, changed
    end
    if ns.Prices:IsScanning() then return nil, "Wait for the scan to finish." end
    local settings = ns:Settings()
    local floor, risk, per, total = self:Limits(settings)
    local refs, lines, ordered = {}, {}, {}
    local value, source, samples = row.vendorValue, "vendor"
    if batch.view ~= "vendor" then
        local estimate = ns.Disenchant:Estimate(row.itemID)
        if not estimate then return nil, "No disenchant estimate." end
        local payout = ns.Disenchant:Value(estimate, function(id)
            refs[id] = fresh(id, false)
            if refs[id] then return ns.Prices:Unit(id) end
        end, settings.cut)
        if not payout.complete then return nil, verify end
        value = payout.net * row.made
        source, samples = estimate.source, estimate.samples
    end
    if not value or value <= 0 then return nil, "No reliable return for this deal." end
    for _, input in ipairs(row.reagentLines) do
        local id = input.itemID
        local line = lines[id]
        if not line then
            line = { id=id, per=0, paid=batch.paid[id], index=1, used=0, filled=0, cash=0,
                quoted=0, factor=1, applied=0, part=1, charged=0 }
            lines[id], ordered[#ordered+1] = line, line
            if row.kind ~= "buy" then
                local unit, exact, bundle, stock = ns.Prices:Vendor(id)
                if unit and stock ~= 0 then
                    if not exact then return nil, "Visit the vendor to confirm " .. ns:ItemName(id) .. "." end
                    line.vendor, line.unit, line.bundle, line.stock = true, unit, bundle or 1, stock or math.huge
                    refs[id] = table.concat({unit, line.bundle, line.stock}, "/")
                end
            end
            if not line.vendor then
                line.book = fresh(id, true)
                refs[id] = line.book
                if not line.book and not line.paid then return nil, verify end
                if offer and offer.itemID == id then
                    local quote = offer.quote or offer.listing
                    if quote then
                        local n = offer.listing and 1 or offer.quantity
                        local planned, filled = ns.Prices:Depth(id,n)
                        local actual = quote.total or quote.price
                        if not planned or filled < n or not actual or actual <= 0 then return nil, verify end
                        line.quoted, line.factor = n, actual / planned
                        offer.planned = planned
                    end
                end
            end
        end
        line.per = line.per + input.count
    end
    if #ordered == 0 then return nil, "No materials for this deal." end
    local wallet = ns.Safe(_G.GetMoney) or math.huge
    local best, reason, previous = nil, "No profitable quantity at this ROI.", 0
    local bestProfit = 0
    local candidates = math.min(limit or 999, row.kind == "buy" and 40 or 999)
    for count = 1, candidates do
        local cost, cash, spent = 0, 0, 0
        for _, line in ipairs(ordered) do
            local used, spend = fill(line, line.per * count)
            if not used then return best, "Not enough verified listings for this quantity." end
            line.cost, line.spend = used, spend
            cost, cash = cost + used, cash + spend
            spent = spent + line.charged
        end
        local profit = value * count - cost
        if cash > wallet + 1e-6 or (total > 0 and cash + spent > total + 1e-6) then
            reason = "This purchase exceeds your budget." break
        end
        local extra = cost - previous
        previous = cost
        if self:MinimumIssue(value, extra, floor, settings.minProfit) then
            reason = "The next unit misses your profit or ROI minimum." break
        end
        if (per <= 0 or cash + spent <= per * count + 1e-6) and profit > bestProfit + 1e-6 then
            bestProfit = profit
            best = best or { refs=refs, value=value, risk=risk, inputs={}, source=source, samples=samples }
            best.count, best.cost, best.cash, best.profit = count, cost, cash, profit
            for _, line in ipairs(ordered) do
                local input = best.inputs[line.id] or {}
                input.cost, input.cash, input.vendor = line.cost, line.spend, line.vendor
                input.need = line.per * count
                input.remaining = math.max(0,input.need - (line.paid and line.paid.qty or 0))
                best.inputs[line.id] = input
            end
        end
    end
    return best, reason
end

function Plan:Check(state, first)
    local row, batch = state.row, state.batch
    if not row or not batch or batch ~= self.active or batch.count ~= state.count then
        return false, changed
    end
    local result, reason = self:Evaluate(row, batch, state.count, state)
    if not result or result.count ~= state.count then
        return false, result and ("Reduce to %d and verify prices."):format(result.count) or reason
    end
    local input = result.inputs[state.itemID]
    if not input or input.vendor or state.quantity ~= input.remaining or input.remaining <= 0 then
        return false, input and input.vendor and "Buy this supply from the vendor." or changed
    end
    if first then
        batch.baseline = batch.baseline or result.profit
        state.refs, state.value, state.scan = result.refs, result.value, ns.Prices.generation
    else
        if state.value ~= result.value or state.scan ~= ns.Prices.generation then return false, changed end
        for id, source in pairs(state.refs) do
            if source ~= result.refs[id] then return false, changed end
        end
    end
    local keep = minimumProfit(batch.baseline, result.risk)
    if result.profit + 1e-6 < keep then
        return false, ("Profit would fall to %s. Protecting %s. Verify again."):format(
            ns.MoneyExact(result.profit), ns.MoneyExact(math.ceil(keep - 1e-6)))
    end
    state.result = result
    return true
end

function Plan:Record(state)
    local batch, id = state.batch, state.itemID
    local amount = state.listing and 1 or state.quantity
    local total = state.listing and state.listing.price or state.quote.total
    local paid = batch.paid[id] or {qty=0,cost=0,tiers={}}
    local left = amount
    for _, level in ipairs(state.refs[id].levels) do
        local take = math.min(left, level.qty)
        paid.tiers[#paid.tiers+1] = {through=paid.qty + amount - left + take,
            unit=level.price * total / state.planned}
        left = left - take
        if left == 0 then break end
    end
    paid.qty, paid.cost = paid.qty + amount, paid.cost + total
    batch.paid[id] = paid
    self.orders[batch.key] = batch
    ns.Prices:Consume(id, amount)
end
