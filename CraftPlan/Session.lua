--[[----------------------------------------------------------------------------
CraftPlan - the auction house session.

The panel answers "what will this batch cost".  This module answers the two
questions a player actually asks, one in the moment and one the next day:

    "I bought enough for 45 crafts.  What did that cost me, and what will it pay?"

A session is one visit to the auction house.  It starts with the first purchase
and is filed when the auction house closes.  Every purchase is booked from the
call itself (Auction.lua hooks it), so it does not matter whether the click was
the panel's Buy bar, the auction house's own Buy button or Auctionator: one
purchase, one line.

What was **paid** is the exact total the client quoted, when the click came
through a quote this addon asked for.  A purchase made some other way has no
quote in hand, so it is priced from the same cheapest-first book the panel
prices with and marked as an estimate.

What it **returns** is a projection, not a promise: the crafted item (or the
materials it disenchants into) at the current posting price, after the auction
house cut, for the plan on screen.  Only cash is counted as spent - materials
that were already in the bags were paid for on an earlier visit - so the cash
figure here and the economic profit in the Profit window are different questions
and both are shown.

A filed session keeps the numbers it had when it closed.  Today's prices cannot
retroactively change what last Tuesday's visit cost, which is the whole point of
a history.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Session = {}
ns.Session = Session

local HISTORY_MAX = 40       -- visits kept per character
local PURCHASE_KEEP = 12     -- purchase lines kept per visit, for the history
local KEEP_DAYS = 120        -- older visits are dropped
local DAY = 86400

local DAY_SHORT = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local function Money(value)
    if ns.Market and ns.Market.Money then return ns.Market:Money(value) end
    value = math.max(0, math.floor(tonumber(value) or 0))
    if value >= 10000 then
        return ("%dg %ds"):format(math.floor(value / 10000), math.floor(value % 10000 / 100))
    elseif value >= 100 then
        return ("%ds %dc"):format(math.floor(value / 100), value % 100)
    end
    return ("%dc"):format(value)
end

Session.Money = Money

--- "19:42", in the clock the player reads.
local function ClockText(stamp)
    stamp = tonumber(stamp) or time()
    if type(date) == "function" then
        local ok, text = pcall(date, "%H:%M", stamp)
        if ok and type(text) == "string" then return text end
    end
    local seconds = math.floor(stamp % DAY)
    return ("%02d:%02d"):format(math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

--- "Sun" for a timestamp, or "" when the client has no calendar.
local function WeekdayText(stamp)
    stamp = tonumber(stamp)
    if not stamp then return "" end
    if type(date) == "function" then
        local ok, parts = pcall(date, "*t", stamp)
        if ok and type(parts) == "table" then
            local names = (ns.Market and ns.Market.DAY_SHORT) or DAY_SHORT
            return names[math.floor(tonumber(parts.wday) or 1)] or ""
        end
    end
    return ""
end

--- "Sun 19:42" - the way a visit is named in the history.
local function WhenText(stamp)
    local day, clock = WeekdayText(stamp), ClockText(stamp)
    if day == "" then return clock end
    return day .. " " .. clock
end

Session.ClockText = ClockText
Session.WeekdayText = WeekdayText
Session.WhenText = WhenText

--------------------------------------------------------------------------------
-- Saved state: one open visit and a list of filed ones, per character.
--------------------------------------------------------------------------------

function Session:Store()
    local state = ns:CharState()
    local store = state.sessions
    if type(store) ~= "table" then
        store = {}
        state.sessions = store
    end
    if type(store.history) ~= "table" then store.history = {} end
    return store
end

--- The visit in progress, or nil when nothing has been bought yet.
function Session:OpenEntry()
    local open = self:Store().open
    if type(open) ~= "table" then return nil end
    return open
end

--- Starts a visit.  An unfinished one is filed first, so a reload cannot hand
--- another visit's money to the new one.
function Session:Begin()
    local store = self:Store()
    if type(store.open) == "table" then
        self:Close("replaced", true)
    end
    store.open = {
        startedAt = time(),
        purchases = {},
        spend = 0,
        unpriced = 0,
        recipes = {},
    }
    return store.open
end

--------------------------------------------------------------------------------
-- What a purchase cost
--------------------------------------------------------------------------------

--- The listings' price for `quantity` of an item, as an estimate.
-- Only used when the purchase did not come with a quote: the auction house does
-- not repeat the price after the fact, but its book is still the same cheapest
-- units the purchase took.  Anything priced here is an estimate by definition.
function Session:PriceOf(itemID, quantity)
    quantity = math.floor(tonumber(quantity) or 0)
    if quantity <= 0 or not (ns.Price and ns.Price.CostFor) then return nil end
    local ok, cost = pcall(ns.Price.CostFor, ns.Price, itemID, quantity, true)
    cost = ok and tonumber(cost) or nil
    if not cost or cost <= 0 then return nil end
    return math.floor(cost + 0.5)
end

--- Books one purchase against the visit in progress.
-- @param copper     the exact total paid, when the caller knows it
-- @param estimated  true when `copper` came from the price book, not a quote
function Session:Record(itemID, quantity, copper, estimated)
    itemID, quantity = tonumber(itemID), tonumber(quantity)
    if not itemID or not quantity or quantity <= 0 then return end

    local store = self:Store()
    local open = store.open
    if type(open) ~= "table" then open = self:Begin() end

    copper = tonumber(copper)
    if not copper or copper <= 0 then
        copper = self:PriceOf(itemID, quantity)
        estimated = copper ~= nil
    end

    local paid = copper and math.floor(copper + 0.5) or nil
    open.purchases[#open.purchases + 1] = {
        itemID = itemID,
        quantity = quantity,
        copper = paid,
        at = time(),
        estimate = (paid and estimated) and true or nil,
    }
    if paid then
        open.spend = (open.spend or 0) + paid
    else
        open.unpriced = (open.unpriced or 0) + 1
    end

    -- The recipe the purchase was made for.  Kept even after the player moves
    -- to another recipe, so the visit can still be labelled in the history.
    local recipeID = ns:SelectedRecipeID()
    if recipeID then
        open.recipeID = open.recipeID or recipeID
        if open.recipes[recipeID] == nil then
            local name
            local bill = ns.Bill and ns.Bill:Build(recipeID, 1)
            if bill and bill.name then
                name = bill.name
            else
                local known = ns.KnownPlan and ns:KnownPlan()
                if known and known.recipeID == recipeID then name = known.name end
            end
            open.recipes[recipeID] = name or ("recipe " .. tostring(recipeID))
        end
    end

    return paid
end

--------------------------------------------------------------------------------
-- What the plan returns
--------------------------------------------------------------------------------

function Session:Bill()
    if not (ns.Bill and ns:SelectedRecipeID()) then return nil end
    local ok, bill = pcall(ns.Bill.Build, ns.Bill, ns:SelectedRecipeID(), ns:Quantity())
    if ok and type(bill) == "table" then return bill end
    return nil
end

--- Crafts whose materials this visit actually bought.
--
-- The plan's craft count is the batch the player *intends*.  What a visit paid
-- for is narrower: for every reagent the visit bought, the units bought divided
-- by the units one craft needs; the smallest of those is the batch, because a
-- batch is only as big as its scarcest reagent.  A reagent the visit did not
-- buy (it was already in the bags) does not constrain the batch - the visit did
-- not have to pay for it.
--
-- This is what stops a batch bought over two visits from claiming its whole
-- return twice in the history.
function Session:PurchasedCrafts(purchases, bill)
    if type(bill) ~= "table" or (bill.crafts or 0) <= 0 then return nil end
    if type(bill.entries) ~= "table" then return nil end

    local bought = {}
    for _, line in ipairs(purchases or {}) do
        local itemID = tonumber(line.itemID)
        if itemID then
            bought[itemID] = (bought[itemID] or 0) + (tonumber(line.quantity) or 0)
        end
    end

    local crafts, constrained
    for _, entry in ipairs(bill.entries) do
        if entry.itemID and (entry.quantity or 0) > 0 then
            local units = 0
            for _, itemID in ipairs(entry.itemIDs or { entry.itemID }) do
                units = units + (bought[itemID] or 0)
            end
            local perCraft = entry.quantity / bill.crafts
            if units > 0 and perCraft > 0 then
                constrained = true
                -- The epsilon absorbs the float division of an exact ratio.
                local made = math.floor(units / perCraft + 0.0001)
                if not crafts or made < crafts then crafts = made end
            end
        end
    end
    if not constrained then return nil end
    return math.min(crafts or 0, bill.crafts)
end

--- Items a batch produces, read off a bill for the whole plan.
local function OutputsFor(crafts, bill)
    if not bill or not crafts then return nil end
    if crafts == bill.crafts then return bill.outputCount end
    local planCrafts = math.max(1, tonumber(bill.crafts) or 1)
    return math.floor((tonumber(bill.outputCount) or 0) * crafts / planCrafts + 0.5)
end

--- Best cash-in for a bill: the crafted item or its disenchant materials, at
--- the current posting price, after the cut.
-- `crafts` is the part of the plan this visit bought; nil means the whole plan.
function Session:Projection(bill, crafts)
    if type(bill) ~= "table" or not bill.outputItemID then return nil end
    if not (ns.Profit and ns.Profit.Analyze) then return nil end

    local planCrafts = math.max(0, tonumber(bill.crafts) or 0)
    crafts = math.floor(tonumber(crafts) or planCrafts)
    if planCrafts > 0 and crafts > planCrafts then crafts = planCrafts end
    if crafts <= 0 then return nil end
    if planCrafts <= 0 then planCrafts = crafts end

    local ok, analysis = pcall(ns.Profit.Analyze, ns.Profit, bill)
    if not ok or type(analysis) ~= "table" then return nil end

    -- Profit:Analyze picks a route only when the material cost is complete,
    -- because it is answering "what is the profit".  What a sale *pays* does not
    -- need the material side, so the route is picked here from revenue alone.
    local sellNet, deNet = analysis.sellNet, analysis.deNet
    local usableDE = analysis.canDisenchant and deNet or nil
    local route, receive, gross
    if sellNet and (not usableDE or sellNet >= usableDE) then
        route, receive, gross = "sell", sellNet, analysis.sellGross
    elseif usableDE then
        route, receive, gross = "disenchant", deNet, analysis.deGross
    end
    if not receive then return nil end

    local uncertain = analysis.stale and true or false
    if route == "disenchant" then
        local source = analysis.disenchant and analysis.disenchant.source
        if not source or (source ~= "item"
            and (source ~= "measured" or (analysis.disenchant.samples or 0) < 10)) then
            uncertain = true
        end
        -- A material with no price is not counted at all, so the total is a
        -- lower bound rather than a number to trust.
        if (analysis.deMissing or 0) > 0 then uncertain = true end
    end

    -- Revenue scales linearly, but the replacement cost of a small batch
    -- uses the cheaper front of each book, not the full plan's average.
    local scale = crafts / planCrafts
    local materials, materialsKnown = analysis.fullCost, analysis.fullCostComplete
    if scale ~= 1 then
        receive, gross = receive * scale, gross and gross * scale
        materials, materialsKnown = 0, not bill.reagentsPending and #(bill.entries or {}) > 0
        for _, entry in ipairs(bill.entries or {}) do
            local quote = entry.itemID and ns.Profit.EntryValue
                and ns.Profit:EntryValue(entry, math.floor(entry.quantity * scale + 0.5), true)
            if quote then materials = materials + quote.total else materialsKnown = false end
        end
    end

    return {
        route = route,
        receive = math.floor(receive + 0.5),
        gross = gross and math.floor(gross + 0.5) or nil,
        cut = analysis.cut,
        -- The batch this visit paid for, and the plan it is part of.
        crafts = crafts,
        planCrafts = planCrafts,
        partialBatch = crafts < planCrafts,
        outputCount = OutputsFor(crafts, bill),
        outputItemID = bill.outputItemID,
        unit = analysis.sell and analysis.sell.unit or nil,
        sellNet = sellNet and math.floor(sellNet * scale + 0.5) or nil,
        deNet = deNet and math.floor(deNet * scale + 0.5) or nil,
        materials = materialsKnown and materials or nil,
        materialsKnown = materialsKnown and true or false,
        stale = analysis.stale and true or false,
        uncertain = uncertain and true or false,
    }
end

--- Everything the session window needs for the visit in progress.
function Session:View(open)
    local bill = self:Bill()
    local spent = math.max(0, math.floor(tonumber(open.spend) or 0))
    local started = tonumber(open.startedAt) or time()

    local name, matches
    if bill then
        name = bill.name
        matches = not open.recipeID or bill.recipeID == open.recipeID
    else
        name = open.recipeID and open.recipes[open.recipeID] or nil
        matches = true
    end

    local batch = matches and bill and self:PurchasedCrafts(open.purchases, bill) or nil
    -- nil is the full-plan default for Projection, not evidence that a visit
    -- bought the whole plan. Never project unrelated purchases.
    if bill and bill.entries and #bill.entries > 0 and not batch then batch = 0 end
    local projection = matches and bill and not bill.reagentsPending and self:Projection(bill, batch) or nil

    return {
        open = open,
        bill = bill,
        projection = projection,
        batch = batch,
        name = name,
        matches = matches,
        recipeID = open.recipeID,
        recipes = open.recipes or {},
        purchases = open.purchases or {},
        spent = spent,
        unpriced = open.unpriced or 0,
        receive = projection and projection.receive or nil,
        profit = (open.unpriced or 0) == 0 and (projection and projection.receive)
            and (projection.receive - spent) or nil,
        startedAt = started,
        duration = math.max(0, time() - started),
        count = #(open.purchases or {}),
    }
end

function Session:Current()
    local open = self:OpenEntry()
    if not open then return nil end
    return self:View(open)
end

--- True when the visit has spent money worth showing.
function Session:Active()
    local open = self:OpenEntry()
    return open ~= nil and (#(open.purchases or {}) > 0)
end

--------------------------------------------------------------------------------
-- Filing a visit
--------------------------------------------------------------------------------

--- Files the visit in progress.  Numbers are frozen here, against the plan that
--- is on screen at the close, without ever pairing one recipe's spend with
--- another recipe's return.
function Session:Close(reason, quiet)
    local store = self:Store()
    local open = store.open
    store.open = nil
    if type(open) ~= "table" then return nil end

    local purchases = type(open.purchases) == "table" and open.purchases or {}
    if #purchases == 0 then return nil end

    local view = self:View(open)
    local samePlan = view.matches and view.bill ~= nil

    local kept, more = {}, 0
    for index, line in ipairs(purchases) do
        if index > PURCHASE_KEEP then
            more = more + 1
        else
            kept[#kept + 1] = {
                itemID = line.itemID,
                quantity = line.quantity,
                copper = line.copper,
                at = line.at,
                estimate = line.estimate,
            }
        end
    end

    -- The batch is what the visit's purchases covered, which is not always the
    -- whole plan - and the count survives even when no sale price is known.
    local projection = samePlan and view.projection or nil
    local batch = samePlan
        and (projection and projection.crafts or view.batch or view.bill.crafts)
        or nil
    local planCrafts = samePlan and view.bill.crafts or nil
    local outputCount
    if samePlan and batch then
        outputCount = projection and projection.outputCount
            or OutputsFor(batch, view.bill)
    end

    local record = {
        startedAt = open.startedAt,
        endedAt = time(),
        spend = view.spent,
        unpriced = view.unpriced,
        recipeID = open.recipeID,
        name = samePlan and view.bill.name
            or (open.recipeID and open.recipes[open.recipeID]) or view.name,
        crafts = batch,
        planCrafts = planCrafts,
        outputCount = outputCount,
        outputItemID = samePlan and view.bill.outputItemID or nil,
        receive = samePlan and view.receive or nil,
        route = samePlan and view.projection and view.projection.route or nil,
        gross = samePlan and view.projection and view.projection.gross or nil,
        cut = samePlan and view.projection and view.projection.cut or nil,
        uncertain = samePlan and view.projection and view.projection.uncertain or nil,
        materials = samePlan and view.projection and view.projection.materials or nil,
        purchases = kept,
        more = more,
        reason = reason,
    }
    -- A plan that changed mid-visit still files its spend; the revenue is left
    -- unknown rather than borrowed from the recipe that happens to be open now.

    local history = store.history
    history[#history + 1] = record
    self:Prune()

    if not quiet then self:Announce(record) end
    ns:RequestRefresh()
    return record
end

--- One line in chat, in the same voice as the mail check.
function Session:Announce(record)
    if type(record) ~= "table" then return end
    local parts = {}
    if record.name then
        if (tonumber(record.crafts) or 0) > 0 then
            parts[#parts + 1] = ("%s x%d"):format(record.name, record.crafts)
        else
            parts[#parts + 1] = tostring(record.name)
        end
    end
    parts[#parts + 1] = ("spent %s"):format(self:SpentText(record))
    if record.receive then
        parts[#parts + 1] = ("returns %s%s"):format(
            record.uncertain and "~" or "", Money(record.receive))
        if (record.unpriced or 0) > 0 then
            parts[#parts + 1] = "cash profit unknown"
        else
            local profit = record.receive - (tonumber(record.spend) or 0)
            parts[#parts + 1] = ("cash %s%s"):format(
                profit >= 0 and "+" or "-", Money(math.abs(profit)))
        end
    else
        parts[#parts + 1] = "return unknown"
    end
    ns:Print("Session: " .. table.concat(parts, " - "))
end

--------------------------------------------------------------------------------
-- History
--------------------------------------------------------------------------------

function Session:History()
    return self:Store().history
end

function Session:Prune()
    local history = self:Store().history
    local cutoff = time() - KEEP_DAYS * DAY
    for index = #history, 1, -1 do
        local entry = history[index]
        if type(entry) ~= "table" or (tonumber(entry.endedAt) or 0) < cutoff then
            table.remove(history, index)
        end
    end
    while #history > HISTORY_MAX do table.remove(history, 1) end
end

function Session:ClearHistory()
    local store = self:Store()
    local count = #store.history
    store.history = {}
    if count > 0 then
        ns:Print(("Session history cleared (%d visit%s)."):format(count, count == 1 and "" or "s"))
    else
        ns:Print("Session history is already empty.")
    end
    ns:RequestRefresh()
    return count
end

--- Totals for the history header.  Only visits that recorded a return are
--- counted on the return side, so one unpriced visit cannot make the rest look
--- like a loss.
function Session:HistoryTotals()
    local history = self:Store().history
    local totals = { count = #history, spend = 0, receive = 0, priced = 0, profit = 0 }
    for _, entry in ipairs(history) do
        totals.spend = totals.spend + math.max(0, math.floor(tonumber(entry.spend) or 0))
        if entry.receive and (entry.unpriced or 0) == 0 then
            totals.priced = totals.priced + 1
            totals.receive = totals.receive + (tonumber(entry.receive) or 0)
            totals.profit = totals.profit + (tonumber(entry.receive) or 0)
                - (tonumber(entry.spend) or 0)
        end
    end
    return totals
end

--- A copy of a visit's purchases, biggest first, for the window's rows.
function Session:Purchases(view)
    local list = {}
    for _, line in ipairs(view and view.purchases or {}) do
        list[#list + 1] = line
    end
    table.sort(list, function(left, right)
        local leftPaid, rightPaid = left.copper or -1, right.copper or -1
        if leftPaid == rightPaid then return (left.itemID or 0) < (right.itemID or 0) end
        return leftPaid > rightPaid
    end)
    return list
end

--- What was spent, or "?" when nothing could be priced at all.
-- Accepts a live view (`spent`) or a filed record (`spend`): showing "0c" for a
-- visit that did buy things would be a lie, not a zero.
function Session:SpentText(view)
    if not view then return "?" end
    local amount = tonumber(view.spent) or tonumber(view.spend) or 0
    if amount <= 0 and (view.unpriced or 0) > 0 then return "?" end
    return Money(amount)
end

function Session:TooltipLines(view)
    local lines = {}
    if not view then return lines end
    lines[#lines + 1] = ("Spent this visit: %s"):format(self:SpentText(view))
    lines[#lines + 1] = ("Purchases: %d"):format(view.count or 0)
    if view.unpriced and view.unpriced > 0 then
        lines[#lines + 1] = ("%d purchase%s could not be priced"):format(
            view.unpriced, view.unpriced == 1 and "" or "s")
    end
    lines[#lines + 1] = ("Started %s (%s ago)"):format(
        ClockText(view.startedAt), ns:AgeText(view.duration))

    if not view.bill then
        lines[#lines + 1] = "Will receive: pick a recipe to price the batch"
        return lines
    end
    if not view.matches then
        lines[#lines + 1] = ("This plan is %s now, not the one first bought for."):format(
            view.bill.name or "another recipe")
        return lines
    end

    local projection = view.projection
    if not projection then
        if view.bill and view.batch == 0 then
            lines[#lines + 1] = "Will receive: not enough bought for one craft yet"
        elseif view.bill then
            lines[#lines + 1] = ("Will receive: no price for %s yet"):format(
                ns:ItemName(view.bill.outputItemID))
        end
        return lines
    end

    lines[#lines + 1] = ("Will receive: %s%s"):format(
        projection.uncertain and "~" or "", Money(projection.receive))
    if projection.partialBatch then
        lines[#lines + 1] = ("  for the %d of %d crafts this visit bought"):format(
            projection.crafts, projection.planCrafts)
    end
    lines[#lines + 1] = ("  %d %s, %s before the %g%% cut"):format(
        projection.outputCount or 0,
        projection.route == "disenchant" and "disenchant materials" or "items made",
        Money(projection.gross or projection.receive),
        (projection.cut or 0) * 100)
    if view.profit then
        lines[#lines + 1] = ("Cash profit: %s%s"):format(
            view.profit >= 0 and "+" or "-", Money(math.abs(view.profit)))
    end
    if projection.materialsKnown then
        lines[#lines + 1] = ("Materials for %d: %s at today's prices"):format(
            projection.crafts or 0, Money(projection.materials))
        lines[#lines + 1] = "Materials already in your bags were paid for before this visit."
    end
    return lines
end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

--- The auction house closed: file the visit.
function Session:Finish(reason)
    return self:Close(reason or "closed")
end

--- After a reload the auction house is closed whether or not the client said so.
function Session:Restore()
    local store = self:Store()
    if type(store.open) == "table" then
        self:Close("reload", true)
    end
    self:Prune()
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "AUCTION_HOUSE_CLOSED" }) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        Session:Restore()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Session:Finish("closed")
    end
end)
