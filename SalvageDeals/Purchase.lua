--[[--------------------------------------------------------------------------
Salvage Deals - buying one material from the detail panel.

Two clicks, because that is what this client allows.  Finding the cheapest
listing answers asynchronously (an event, or a timer when the client stays
quiet), and C_AuctionHouse.PlaceBid is a protected call that only runs inside
the player's own click.  So:

  click 1   prices the material: a commodity quote, or the cheapest auction
            held ready
  click 2   buys it, still inside a click

The row carries the state: red while it is being priced or waiting for that
second click, green once the purchase went through, amber when the auction
house said no (clicking again retries).  Nothing is ever bought without a
click.

A stack the client cannot buy as one lot is left alone on purpose.  This client
reports a search row's buyout as the price of *one* item and the quantity as
how many are on offer at that price, so the buyer cannot tell what a whole lot
would cost - and bidding a unit price on a multi-item auction would either
underbid silently or overpay by the stack.  Those rows open the auction
house's own search instead, where the lot price is on screen.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Purchase = {}
ns.Purchase = Purchase

local LOOKUP_LIFETIME = 30     -- a held quote/listing is good this long
local LOOKUP_TIMEOUT = 8       -- how long to wait for the client to answer
local RESULT_CHECKS = { 0.4, 1.2, 2.4 }

local states = {}              -- [itemID] = { phase, at, ... }
local awaiting                 -- the item search we are waiting for
local quoting                  -- the commodity quote we are waiting for

Purchase.quoting = nil
Purchase.awaiting = nil

local function now()
    return GetTime and GetTime() or 0
end

local function api()
    return _G.C_AuctionHouse
end

local function repaint()
    if ns.UI and ns.UI.RefreshDetail then pcall(ns.UI.RefreshDetail, ns.UI) end
end

local function status(text, kind)
    if ns.UI and ns.UI.SetStatus then ns.UI:SetStatus(text, kind) end
end

--------------------------------------------------------------------------------
-- State the panel paints from
--------------------------------------------------------------------------------

--- phase ("looking", "ready", "bought", "failed"), plus the state itself.
function Purchase:State(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    local state = states[itemID]
    if not state then return nil end

    local age = now() - (state.at or 0)
    if state.phase == "ready" and age > LOOKUP_LIFETIME then
        states[itemID] = nil
        if awaiting and awaiting.itemID == itemID then awaiting = nil end
        return nil
    end
    if state.phase == "looking" and age > LOOKUP_TIMEOUT then
        states[itemID] = nil
        if awaiting and awaiting.itemID == itemID then awaiting = nil end
        return nil
    end
    return state.phase, state
end

function Purchase:Forget(itemID)
    itemID = tonumber(itemID)
    if not itemID then return end
    states[itemID] = nil
    if awaiting and awaiting.itemID == itemID then awaiting = nil end
    if quoting and quoting.itemID == itemID then quoting = nil; self.quoting = nil end
end

function Purchase:ForgetAll()
    states = {}
    awaiting, quoting = nil, nil
    self.quoting, self.awaiting = nil, nil
end

--------------------------------------------------------------------------------
-- Looking a material up
--------------------------------------------------------------------------------

local function describe(itemID)
    local ah = api()
    if not (ah and ah.MakeItemKey) then return nil, nil end
    local key = ns.Safe(ah.MakeItemKey, itemID)
    if not key then return nil, nil end
    local info = ah.GetItemKeyInfo and ns.Safe(ah.GetItemKeyInfo, key) or nil
    -- Keep `false` ("sold as auctions") apart from nil ("the client does not
    -- know yet"): the difference decides whether a market purchase is tried.
    if info and type(info.isCommodity) == "boolean" then
        return info.isCommodity, key
    end
    return nil, key
end

--- The auction behind a search row, but only when it holds a single item.
-- A lot of several items cannot be bid on without knowing its lot price, which
-- this client does not report, so it is refused rather than guessed at.
function Purchase:SingleItemAuction(row)
    if not (row and row.auctionID) then return nil end
    local ah = api()
    local info = ah.GetAuctionInfoByID and ns.Safe(ah.GetAuctionInfoByID, row.auctionID) or nil
    local quantity = (info and info.quantity) or row.quantity or 1
    local price = (info and info.buyoutAmount) or row.buyoutAmount
    if tonumber(quantity) ~= 1 then return nil end
    if not price or price <= 0 then return nil end
    return { auctionID = row.auctionID, price = price, quantity = 1 }
end

--- Cheapest single-item auction, plus the cheapest lot of any size.
function Purchase:Cheapest(key)
    local ah = api()
    if not (ah and ah.GetNumItemSearchResults and ah.GetItemSearchResultInfo) then return nil, nil end
    local total = ns.Safe(ah.GetNumItemSearchResults, key) or 0

    local single, lot
    for index = 1, math.min(total, 200) do
        local row = ns.Safe(ah.GetItemSearchResultInfo, key, index)
        if row and not row.containsOwnerItem and not row.containsAccountItem then
            local price = tonumber(row.buyoutAmount) or 0
            if price > 0 and (not lot or price < lot.price) then
                lot = { auctionID = row.auctionID, price = price, quantity = row.quantity or 1 }
            end
            local one = self:SingleItemAuction(row)
            if one and (not single or one.price < single.price) then single = one end
        end
    end
    return single, lot
end

function Purchase:Fail(itemID, text)
    local state = states[itemID]
    if state then
        state.phase = "failed"
        state.reason = text
        state.at = now()
    end
    status(text, "warn")
    repaint()
end

function Purchase:Bought(itemID, text)
    states[itemID] = { itemID = itemID, phase = "bought", at = now() }
    status(text, "good")
    repaint()
end

function Purchase:Ready(itemID, data, text)
    local state = states[itemID]
    if not state then return end
    state.phase = "ready"
    state.at = now()
    state.quote = data.quote
    state.listing = data.listing
    state.quantity = data.quantity or state.quantity
    local ok, reason = ns.Plan:Check(state)
    if not ok then return self:Fail(itemID, reason) end
    status(text, "warn")
    repaint()
end

--- Asks the auction house for the item's listings and holds the cheapest one.
function Purchase:Lookup(itemID, key, quantity)
    local ah = api()
    if not (ah and ah.SendSearchQuery) then
        self:Fail(itemID, "This client cannot search the auction house.")
        return
    end

    local state = states[itemID]
    if not state then return end
    state.phase = "looking"
    state.at = now()
    state.quantity = quantity

    awaiting = { itemID = itemID, key = key, quantity = quantity, at = now(), tries = 1 }
    self.awaiting = awaiting

    local sorts
    local order = _G.Enum and _G.Enum.AuctionHouseSortOrder
    if order and order.Price then
        sorts = { { sortOrder = order.Price, reverseSort = false } }
    end
    local sent = pcall(ah.SendSearchQuery, key, sorts, false)
    if not sent then
        awaiting, self.awaiting = nil, nil
        self:Fail(itemID, "The auction house would not search for " .. ns:ItemName(itemID))
        return
    end

    status(("Looking up %s…"):format(ns:ItemName(itemID)), "info")
    repaint()

    for _, delay in ipairs(RESULT_CHECKS) do
        C_Timer.After(delay, function() Purchase:CheckResults(false) end)
    end
    C_Timer.After(LOOKUP_TIMEOUT, function() Purchase:CheckResults(true) end)
end

--- Called when the auction house answers (and again on a short timer).
function Purchase:CheckResults(force)
    local waiting = awaiting
    if not waiting then return end
    if now() - (waiting.at or 0) > LOOKUP_LIFETIME then
        awaiting, self.awaiting = nil, nil
        return
    end

    local listing, lot = self:Cheapest(waiting.key)
    if not listing and not lot and not force then return end

    awaiting, self.awaiting = nil, nil
    local state = states[waiting.itemID]
    if not state then return end

    if listing then
        self:Ready(waiting.itemID, { listing = listing, quantity = waiting.quantity },
            ("%s: %s for %d — click it again to buy"):format(
                ns:ItemName(waiting.itemID), ns.Money(listing.price), listing.quantity))
        return
    end

    -- Only lots are listed.  Their lot price cannot be read from this client,
    -- so the auction house's own search is the place to buy them - and the row
    -- says so instead of guessing a bid.
    if lot then
        state.phase = "lot"
        state.at = now()
        state.lot = lot
        status(("Only lots of %s are listed (%d available at %s each) — click to open the search."):format(
            ns:ItemName(waiting.itemID), lot.quantity, ns.Money(lot.price)), "warn")
        repaint()
        return
    end

    -- No single-item lot: ask the client to price the quantity instead, which
    -- is how a commodity is bought.
    local ah = api()
    if state.commodity ~= false and ah and ah.StartCommoditiesPurchase then
        local ok, answer = pcall(ah.StartCommoditiesPurchase, waiting.itemID, waiting.quantity)
        if ok and answer ~= false and not (type(answer) == "string" and answer ~= "") then
            quoting = { itemID = waiting.itemID, quantity = waiting.quantity, at = now() }
            self.quoting = quoting
            status(("Pricing %d x %s…"):format(waiting.quantity, ns:ItemName(waiting.itemID)), "info")
            return
        end
    end

    self:Fail(waiting.itemID, ("Nothing listed for %s right now."):format(ns:ItemName(waiting.itemID)))
end

--------------------------------------------------------------------------------
-- The click
--------------------------------------------------------------------------------

function Purchase:Click(itemID, quantity, row)
    itemID = tonumber(itemID)
    if not itemID then return end
    quantity = math.floor(tonumber(quantity) or 0)
    row = row or (ns.UI and ns.UI.selectedEntry)
    if not row or quantity <= 0 then
        self:Forget(itemID)
        status("No eligible purchase. Select a deal and verify prices.", "warn")
        return
    end
    local batch = ns.Plan:Batch(row)

    if not ns.Prices:IsOpen() then
        ns:Notify("Open the auction house first - buying happens there.", "warn")
        return
    end

    local phase, state = self:State(itemID)
    if phase == "ready" then
        if state.batch ~= batch or quantity ~= state.quantity then
            return self:Fail(itemID, "The quantity changed. Request a fresh quote.")
        end
        return self:Buy(state)
    end
    if phase == "looking" then
        status(("%s is still being priced - one moment."):format(ns:ItemName(itemID)), "info")
        return
    end
    if phase == "lot" then
        self:Forget(itemID)
        if ns.UI and ns.UI.SearchItem then ns.UI:SearchItem(itemID) end
        return
    end

    local commodity, key = describe(itemID)
    -- One lookup at a time: the auction house answers one search, so a quote or
    -- listing held for another material would go stale (and could be misread as
    -- this purchase completing).
    for id, other in pairs(states) do
        if id ~= itemID and (other.phase == "ready" or other.phase == "looking") then
            states[id] = nil
        end
    end
    awaiting, quoting = nil, nil
    self.awaiting, self.quoting = nil, nil

    if not batch.count then batch.count = quantity end
    states[itemID] = { itemID = itemID, phase = "looking", at = now(),
                       batch = batch, count = batch.count, row = row,
                       quantity = quantity, commodity = commodity, key = key }
    local target = states[itemID]
    local allowed, reason = ns.Plan:Check(target, true)
    if not allowed then return self:Fail(itemID, reason) end
    repaint()

    -- Commodities are bought by quantity, so the client is asked to price the
    -- exact amount the recipe needs.
    local ah = api()
    if commodity ~= false and ah and ah.StartCommoditiesPurchase then
        local ok, answer = pcall(ah.StartCommoditiesPurchase, itemID, quantity)
        if ok and answer ~= false and not (type(answer) == "string" and answer ~= "") then
            quoting = { itemID = itemID, quantity = quantity, at = now() }
            self.quoting = quoting
            status(("Pricing %d x %s…"):format(quantity, ns:ItemName(itemID)), "info")
            C_Timer.After(LOOKUP_TIMEOUT, function()
                if quoting and quoting.itemID == itemID and states[itemID] == target then
                    quoting, Purchase.quoting = nil, nil
                    Purchase:Lookup(itemID, key, quantity)
                end
            end)
            return
        end
    end

    self:Lookup(itemID, key, quantity)
end

function Purchase:Buy(state)
    local ah = api()
    local itemID = state.itemID
    local phase, current = self:State(itemID)
    if phase ~= "ready" or current ~= state or not ns.Prices:IsOpen() then
        return self:Fail(itemID, "The quote expired. Request it again.")
    end
    local allowed, reason = ns.Plan:Check(state)
    if not allowed then return self:Fail(itemID, reason) end
    local name = ns:ItemName(itemID)
    local quantity = math.max(1, math.floor(state.quantity or 1))

    if state.quote then
        if not (ah and ah.ConfirmCommoditiesPurchase) then
            self:Fail(itemID, "This client cannot confirm a purchase.")
            return
        end
        local cp = _G.CraftPlanPricing
        local tracked = cp and cp.BeginReceipt and cp.EndReceipt and cp.BeginReceipt()
        local ok, err = pcall(ah.ConfirmCommoditiesPurchase, itemID, quantity)
        ok = ok and err ~= false and not (type(err) == "string" and err ~= "")
        if tracked then pcall(cp.EndReceipt, ok, itemID, quantity, state.quote.total, state.planned) end
        if not ok then
            self:Fail(itemID, "The auction house refused that purchase: " .. tostring(err))
            return
        end
        ns.Plan:Record(state)
        self:Bought(itemID, ("Bought %d x %s for %s."):format(
            quantity, name, ns.Money(state.quote.total or 0)))
        return
    end

    local listing = state.listing
    if listing then
        if not (ah and ah.PlaceBid) then
            self:Fail(itemID, "This client cannot buy auctions.")
            return
        end
        local live = self:Cheapest(state.key)
        if not live or live.auctionID ~= listing.auctionID or live.price ~= listing.price then
            return self:Fail(itemID, "The listing changed. Request a new price.")
        end
        local ok, err = pcall(ah.PlaceBid, listing.auctionID, listing.price)
        if not ok or err == false or (type(err) == "string" and err ~= "") then
            self:Fail(itemID, "The auction house refused that bid: " .. tostring(err))
            return
        end
        ns.Plan:Record(state)
        local bought = listing.quantity or 1
        local text = ("Bought %d x %s for %s."):format(bought, name, ns.Money(listing.price))
        if quantity > bought then
            text = text .. (" Click again for the other %d."):format(quantity - bought)
        end
        self:Bought(itemID, text)
        return
    end

    self:Fail(itemID, "Nothing to buy - click it again to look it up.")
end

--- The status text for a row, or nil when the row is not being bought.
function Purchase:Hint(itemID)
    local phase = self:State(itemID)
    if phase == "looking" then return "pricing…" end
    if phase == "ready" then return "click to buy" end
    if phase == "bought" then return "bought" end
    if phase == "lot" then return "open search" end
    if phase == "failed" then return "try again" end
    return nil
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local driver = CreateFrame("Frame")

local function register(event)
    pcall(driver.RegisterEvent, driver, event)
end

register("COMMODITY_PRICE_UPDATED")
register("COMMODITY_PRICE_UNAVAILABLE")
register("COMMODITY_PURCHASE_FAILED")
register("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
register("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
register("AUCTION_HOUSE_BROWSE_FAILURE")
register("AUCTION_HOUSE_PURCHASE_COMPLETED")
register("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
register("AUCTION_HOUSE_CLOSED")
register("ITEM_SEARCH_RESULTS_UPDATED")
register("ITEM_SEARCH_RESULTS_ADDED")

function Purchase:OnQuote(unitPrice, totalPrice)
    local request = quoting
    if not request then return end
    quoting, self.quoting = nil, nil

    local phase, state = self:State(request.itemID)
    if phase ~= "looking" or not state or state.quantity ~= request.quantity then return end

    totalPrice = tonumber(totalPrice) or 0
    if totalPrice <= 0 then
        self:Fail(request.itemID, ("%s is not listed right now."):format(ns:ItemName(request.itemID)))
        return
    end

    self:Ready(request.itemID, {
        quantity = request.quantity,
        quote = { unit = tonumber(unitPrice) or 0, total = totalPrice },
    }, ("%d x %s for %s — click again to buy"):format(
        request.quantity, ns:ItemName(request.itemID), ns.Money(totalPrice)))
end

driver:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "COMMODITY_PRICE_UPDATED" then
        Purchase:OnQuote(arg1, arg2)

    elseif event == "COMMODITY_PRICE_UNAVAILABLE" or event == "COMMODITY_PURCHASE_FAILED" then
        local request = quoting
        if request then
            quoting, Purchase.quoting = nil, nil
            Purchase:Fail(request.itemID, ("The auction house could not price %s."):format(
                ns:ItemName(request.itemID)))
        end

    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED"
        or event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
        Purchase:CheckResults(false)

    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        if awaiting then
            local itemID = awaiting.itemID
            awaiting, Purchase.awaiting = nil, nil
            Purchase:Fail(itemID, ("The auction house would not search for %s."):format(
                ns:ItemName(itemID)))
        end

    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        local waiting = awaiting
        if waiting and waiting.key and not waiting.resent and (now() - (waiting.at or 0)) > 0.2 then
            waiting.resent = true
            local ah = api()
            if ah and ah.SendSearchQuery then
                pcall(ah.SendSearchQuery, waiting.key, nil, false)
            end
        end

    elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
        -- This notification carries no reliable receipt for the staged order.
        -- Another buyer can fire it. Never claim a purchase from it.
        for itemID, state in pairs(states) do
            if state.phase == "ready" then
                Purchase:Forget(itemID)
            end
        end

    elseif event == "AUCTION_HOUSE_CLOSED" then
        Purchase:ForgetAll()
        repaint()
    end
end)

ns.Purchase.driver = driver
