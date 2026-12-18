--[[----------------------------------------------------------------------------
CraftPlan - auction house hand-off.

What this client actually does (verified against AuctionBuddy, which drives the
same API):

    StartCommoditiesPurchase(itemID, quantity)
        -> asks the client to QUOTE that many units of a commodity.
        -> answers with COMMODITY_PRICE_UPDATED(unitPrice, totalPrice), or
           COMMODITY_PRICE_UNAVAILABLE. Nothing is bought and no window opens.

    ConfirmCommoditiesPurchase(itemID, quantity)
        -> buys at the quoted price. Only honoured while the quote is fresh.

Both calls are *protected*: refused from a timer or an event handler, accepted
from a real click or keypress. So the two steps are two clicks, and every
purchase call stays inside a button's OnClick.

A refusal is not always a Lua error: the client often answers a protected call
made outside a click with a *string*, which plain pcall would read as success.

Every step also sets an activity, so the panel can show what is happening
instead of leaving the player to read the chat window.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Auction = {}
ns.Auction = Auction

local QUOTE_LIFETIME = 45        -- the client stops honouring a quote after a while
local QUOTE_REQUEST_TIMEOUT = 6  -- give up waiting for COMMODITY_PRICE_UPDATED
local SEARCH_TIMEOUT = 8

local COMMODITY_STATUS = 2 -- Enum.ItemCommodityStatus.Commodity

Auction.quote = nil    -- { itemID, quantity, unitPrice, totalPrice, at }
Auction.pending = nil  -- quote requested, waiting for the answer
Auction.search = nil   -- search sent, waiting for results
Auction.activity = nil -- { kind, itemID, text, at }
Auction.open = false

--------------------------------------------------------------------------------
-- Activity (what the panel shows)
--------------------------------------------------------------------------------

--- kinds: checking | quoted | searching | found | bought | error | info
function Auction:SetActivity(kind, itemID, text)
    self.activity = { kind = kind, itemID = itemID, text = text, at = GetTime() }
    ns:RequestRefresh()
end

function Auction:GetActivity()
    return self.activity
end

function Auction:ClearActivity()
    self.activity = nil
end

--------------------------------------------------------------------------------
-- Capability probes
--------------------------------------------------------------------------------

function Auction:Frame()
    return _G.AuctionHouseFrame
end

function Auction:IsOpen()
    local frame = self:Frame()
    return frame ~= nil and frame:IsShown()
end

local function IsProtected(errorText)
    local text = tostring(errorText or ""):lower()
    return text:find("protected function", 1, true) ~= nil
        or text:find("action blocked", 1, true) ~= nil
        or text:find("only be called", 1, true) ~= nil
        or text:find("secure", 1, true) ~= nil
end

Auction.IsProtected = IsProtected

--[[----------------------------------------------------------------------------
A refusal here is usually not a Lua error: the client answers a protected call
made outside a click with a *string*, so a bare pcall would look like success
and the addon would wait for an answer that never comes.
----------------------------------------------------------------------------]]--
local function ProtectedCall(fn, ...)
    local ok, answer = pcall(fn, ...)
    if not ok then return false, tostring(answer) end
    if answer == false then return false, "request refused" end
    if type(answer) == "string" and answer ~= "" and IsProtected(answer) then
        return false, answer
    end
    return true, nil
end

-- GetItemKeyInfo answers for anything on the auction house; GetItemCommodityStatus
-- needs an ItemLocation, so it can only speak for something in the bags.
local function StatusFromBags(itemID)
    if type(_G.ItemLocation) ~= "table" then return nil end
    if not (C_AuctionHouse and C_AuctionHouse.GetItemCommodityStatus) then return nil end

    for bag = 0, 5 do
        local slotsOk, slots = pcall(C_Container.GetContainerNumSlots, bag)
        if slotsOk and slots and slots > 0 then
            for slot = 1, slots do
                local infoOk, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
                if infoOk and info and info.itemID == itemID then
                    local locOk, location = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
                    if locOk and location then
                        local statusOk, status = pcall(C_AuctionHouse.GetItemCommodityStatus, location)
                        if statusOk then return status == COMMODITY_STATUS end
                    end
                end
            end
        end
    end
    return nil
end

--- @return boolean|nil isCommodity, itemKey|nil
function Auction:Describe(itemID)
    if not (C_AuctionHouse and C_AuctionHouse.MakeItemKey) then return nil, nil end

    local ok, key = pcall(C_AuctionHouse.MakeItemKey, itemID)
    if not ok or not key then return nil, nil end

    if type(C_AuctionHouse.GetItemKeyInfo) == "function" then
        local okInfo, info = pcall(C_AuctionHouse.GetItemKeyInfo, key)
        if okInfo and type(info) == "table" and type(info.isCommodity) == "boolean" then
            return info.isCommodity, key
        end
    end
    return StatusFromBags(itemID), key
end

function Auction:Throttled()
    if not (C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady) then
        return false
    end
    local ok, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    if not ok then return false end
    return ready == false
end

--- The quote waiting for a confirming click, if it is still fresh.
function Auction:PendingQuote()
    local quote = self.quote
    if not quote then return nil end
    if (GetTime() - (quote.at or 0)) > QUOTE_LIFETIME then
        self.quote = nil
        self:ClearActivity()
        return nil
    end
    return quote
end

function Auction:Clear()
    self.quote = nil
    self.pending = nil
    self.search = nil
end

--------------------------------------------------------------------------------
-- Noticing a purchase
--
-- The client does not reliably announce a commodity purchase: on this build the
-- COMMODITY_* events are not delivered to addons at all, which is why a purchase
-- went unnoticed and the count never moved.  So the call itself is hooked
-- instead of waiting to be told about it.  hooksecurefunc runs after the game
-- function, is allowed on protected functions, and fires for *every* caller -
-- this panel's Buy bar, the auction house's own Buy button, or another addon
-- such as Auctionator.
--------------------------------------------------------------------------------

function Auction:InstallHooks()
    if type(C_AuctionHouse) ~= "table" then return end

    local method = C_AuctionHouse.ConfirmCommoditiesPurchase
    if type(method) ~= "function" then return end
    -- Re-checked on every auction house visit: if the client rebuilt the table
    -- the old hook is gone, and hooking the same function twice would count a
    -- purchase twice.
    if self.hookedMethod == method then return end

    local ok = pcall(hooksecurefunc, C_AuctionHouse, "ConfirmCommoditiesPurchase",
        function(itemID, quantity)
            ns.Auction:OnPurchaseCall(itemID, quantity)
        end)

    if ok then
        self.hookedMethod = C_AuctionHouse.ConfirmCommoditiesPurchase
        self.purchaseHookActive = true
    end

    -- The quote that precedes a purchase also says what it was for, which is the
    -- only record if a build confirms without repeating the arguments.
    if type(C_AuctionHouse.StartCommoditiesPurchase) == "function" then
        pcall(hooksecurefunc, C_AuctionHouse, "StartCommoditiesPurchase",
            function(itemID, quantity)
                itemID, quantity = tonumber(itemID), tonumber(quantity)
                if itemID and quantity and quantity > 0 then
                    ns.Auction.lastQuoted = {
                        itemID = itemID,
                        quantity = quantity,
                        at = GetTime(),
                    }
                end
            end)
    end
end

--- Books one purchase and says so in the panel.
-- `paid` is the total the client quoted when this addon asked for the price.
-- A purchase made any other way (the auction house's own Buy button,
-- Auctionator) has no quote on this side, so the session prices it from the
-- price book it is about to spend - before the units are taken out of it.
function Auction:Book(itemID, quantity, paid, planned)
    itemID, quantity = tonumber(itemID), tonumber(quantity)
    if not itemID or not quantity or quantity <= 0 then return false end
    if not (ns.Incoming and ns.Incoming.Record) then return false end

    paid = tonumber(paid)
    local estimate
    if not paid or paid <= 0 then
        if ns.Session then
            -- Before the units are taken out of the book, so the estimate is
            -- the price that was actually on offer.
            estimate = ns.Session:PriceOf(itemID, quantity)
        end
    end

    ns.Incoming:Record(itemID, quantity)
    if ns.Session then
        -- Never let the ledger break a purchase that already happened.
        pcall(ns.Session.Record, ns.Session, itemID, quantity, paid or estimate,
            estimate and true or nil, planned)
    end
    -- The live price book still contains the units just bought.  Take them out
    -- now, otherwise the next "cost to buy" would pretend the cheap listings
    -- are still available and understate what the next batch costs.
    if ns.Market and ns.Market.OnPurchase then
        pcall(ns.Market.OnPurchase, ns.Market, itemID, quantity)
    end
    self.lastBooked = { itemID = itemID, quantity = quantity, at = time() }
    self:SetActivity("bought", itemID,
        ("Bought %d x %s - arriving by mail"):format(quantity, ns:ItemName(itemID)))
    if ns.UI and ns.UI.FlashRow then ns.UI:FlashRow(itemID) end
    ns:RequestRefresh()
    return true
end

--- The API hook fired. The purchase is taken as done: the goods are on their way,
--- so they count immediately and the next mailbox read checks them.
function Auction:OnPurchaseCall(itemID, quantity)
    -- Our own click has the return value. A post-hook also fires on a
    -- protected-call refusal and cannot distinguish it from a purchase.
    if self.confirming then return end
    itemID, quantity = tonumber(itemID), tonumber(quantity)

    -- A build that confirms without repeating the arguments leaves the quote
    -- that preceded it as the only record of what was bought.
    if not itemID or not quantity then
        local quoted = self.lastQuoted
        if type(quoted) == "table" and (GetTime() - (quoted.at or 0)) < 90 then
            itemID = itemID or quoted.itemID
            quantity = quantity or quoted.quantity
        end
    end

    if not itemID or not quantity or quantity <= 0 then return end

    -- Remembered so the confirm this addon started, and the event if the client
    -- does send one, do not book the same purchase a second time.
    self:RememberConfirmation(itemID, quantity)
    -- Never let a bug in here break the purchase the player just made.
    pcall(self.Book, self, itemID, quantity)
end

-- Events can arrive out of order or more than once. A second real click
-- still books its own purchase through the hook or our confirmation.
function Auction:RememberConfirmation(itemID, quantity)
    local now = GetTime()
    self.confirmations = self.confirmations or {}
    for key, at in pairs(self.confirmations) do
        if now - at > QUOTE_LIFETIME then self.confirmations[key] = nil end
    end
    self.confirmations[itemID .. "/" .. quantity] = now
end

--- COMMODITY_PURCHASE_SUCCEEDED, when the client does send it.
function Auction:OnPurchaseSucceeded(itemID, quantity)
    itemID, quantity = tonumber(itemID), tonumber(quantity)
    if not itemID or not quantity or quantity <= 0 then return end

    if self.confirming then return end
    local at = self.confirmations and self.confirmations[itemID .. "/" .. quantity]
    if at and GetTime() - at <= QUOTE_LIFETIME then return end

    -- Event-only clients have no confirmation ID. Suppress a repeated
    -- notification in the same frame without hiding a later purchase.
    local previous = self.lastSuccess
    local now = GetTime()
    if previous and previous.at == now and previous.itemID == itemID
        and previous.quantity == quantity then return end
    self.lastSuccess = { at = now, itemID = itemID, quantity = quantity }
    self:Book(itemID, quantity)
end

--------------------------------------------------------------------------------
-- Listing (items sold as stacks)
--------------------------------------------------------------------------------

local function Sorts()
    local sorts = {}
    local price = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price
    if price ~= nil then
        sorts[1] = { sortOrder = price, reverseSort = false }
    end
    return sorts
end

function Auction:Search(itemID, key)
    if not (C_AuctionHouse and C_AuctionHouse.SendSearchQuery) then
        self:SetActivity("error", itemID, "This client cannot search the auction house")
        return false
    end

    key = key or select(2, self:Describe(itemID))
    if not key then
        self:SetActivity("error", itemID, "No auction key for " .. ns:ItemName(itemID))
        return false
    end
    if self:Throttled() then
        self:SetActivity("error", itemID, "Auction house is busy - try again")
        return false
    end

    local ok, errorText = pcall(C_AuctionHouse.SendSearchQuery, key, Sorts(), false)
    if not ok then
        self:SetActivity("error", itemID, "Search failed: " .. tostring(errorText))
        return false
    end

    local isCommodity = self:Describe(itemID)
    self.search = {
        itemID = itemID,
        key = key,
        commodity = isCommodity and true or false,
        at = GetTime(),
    }
    self:SetActivity("searching", itemID,
        ("Listing auctions for %s"):format(ns:ItemName(itemID)))

    -- A search that never answers must not leave the panel spinning.
    if C_Timer and C_Timer.After then
        C_Timer.After(SEARCH_TIMEOUT, function()
            local waiting = self.search
            if waiting and waiting.itemID == itemID then
                self.search = nil
                self:SetActivity("error", itemID, "The auction house did not answer")
            end
        end)
    end
    return true
end

--- Result events: read how much is listed and at what price.
function Auction:OnSearchResults(eventItemID)
    local search = self.search
    if not search then return end

    local id = type(eventItemID) == "table" and eventItemID.itemID or eventItemID
    if id and tonumber(id) and tonumber(id) ~= search.itemID then return end

    local count, cheapest = 0, nil

    if search.commodity then
        local total = 0
        pcall(function() total = C_AuctionHouse.GetNumCommoditySearchResults(search.itemID) or 0 end)
        for index = 1, math.min(total, 50) do
            local row
            pcall(function() row = C_AuctionHouse.GetCommoditySearchResultInfo(search.itemID, index) end)
            local unit, quantity = ns.Price:Listing(row, true)
            if unit then
                count = count + quantity
                cheapest = math.min(cheapest or unit, unit)
            end
        end
    else
        local total = 0
        pcall(function() total = C_AuctionHouse.GetNumItemSearchResults(search.key) or 0 end)
        for index = 1, math.min(total, 50) do
            local row
            pcall(function() row = C_AuctionHouse.GetItemSearchResultInfo(search.key, index) end)
            local unit, quantity = ns.Price:Listing(row, false)
            if unit then
                count = count + quantity
                cheapest = math.min(cheapest or unit, unit)
            end
        end
    end

    local itemID = search.itemID
    self.search = nil

    if count > 0 and cheapest then
        self:SetActivity("found", itemID,
            ("%s: %d listed from %s each"):format(ns:ItemName(itemID), count, ns:Money(cheapest)))
    elseif count > 0 then
        self:SetActivity("found", itemID, ("%s: %d listed"):format(ns:ItemName(itemID), count))
    else
        self:SetActivity("error", itemID, ("%s: nothing listed"):format(ns:ItemName(itemID)))
    end
end

--------------------------------------------------------------------------------
-- Commodities: quote, then confirm
--------------------------------------------------------------------------------

function Auction:RequestQuote(itemID, quantity, manual)
    if not (C_AuctionHouse and C_AuctionHouse.StartCommoditiesPurchase) then
        return self:Search(itemID)
    end
    if self.pending then
        self:SetActivity("info", itemID, "Still waiting for the last price")
        return false
    end

    -- A quote for another item must not be left on the Buy bar: its price is
    -- not this item's price.
    self.quote = nil
    local reference, planned, shortfall
    if ns.Profit then
        local allowed
        allowed, reference, planned, shortfall = ns.Profit:AllowOrder(itemID, quantity, nil, manual)
        if not allowed then return false end
    end
    -- Remembered so a purchase event with no arguments can still be attributed.
    self.lastRequested = { itemID = itemID, quantity = quantity }

    local ok, errorText = ProtectedCall(C_AuctionHouse.StartCommoditiesPurchase, itemID, quantity)
    if not ok then
        if IsProtected(errorText) then
            self:SetActivity("error", itemID, "The client blocked that - click again")
            return false
        end
        -- Not buyable by quantity (sold as stacks): show the listings instead of
        -- leaving the click with nothing to show for it.
        return self:Search(itemID)
    end

    self.pending = { itemID = itemID, quantity = quantity, at = GetTime(),
        manual = manual, reference = reference, planned = planned, shortfall = shortfall }
    self:SetActivity("checking", itemID,
        ("Checking the price of %d x %s"):format(quantity, ns:ItemName(itemID)))

    if C_Timer and C_Timer.After then
        local request = self.pending
        C_Timer.After(QUOTE_REQUEST_TIMEOUT, function()
            local waiting = self.pending
            if waiting and waiting == request then
                self.pending = nil
                self:SetActivity("error", itemID, "No price came back - try again")
            end
        end)
    end
    return true
end

function Auction:Confirm(quote)
    quote = quote or self:PendingQuote()
    if not quote then
        self:SetActivity("error", nil, "That price expired - click the reagent again")
        return false
    end
    if not (C_AuctionHouse and C_AuctionHouse.ConfirmCommoditiesPurchase) then
        self:SetActivity("error", quote.itemID, "This client cannot confirm a purchase")
        return false
    end

    if quote.at and GetTime() - quote.at > QUOTE_LIFETIME then
        self.quote = nil
        self:SetActivity("error", quote.itemID, "Expired quote. Request a new one.")
        return false
    end
    if quote.booked then return false end
    if ns.Profit and not ns.Profit:AllowOrder(quote.itemID, quote.quantity, quote) then
        self.quote = nil
        ns:RequestRefresh()
        return false
    end
    self.confirming = true
    local ok, errorText = ProtectedCall(C_AuctionHouse.ConfirmCommoditiesPurchase, quote.itemID, quote.quantity)
    self.confirming = nil
    if not ok then
        self.quote = nil
        if IsProtected(errorText) then
            self:SetActivity("error", quote.itemID, "The client blocked that - click Buy again")
        else
            self:SetActivity("error", quote.itemID, "Purchase refused: " .. tostring(errorText))
        end
        return false
    end

    local itemID, quantity = quote.itemID, quote.quantity
    self.quote = nil

    -- The quote is the receipt: it is what the client actually charges.  The
    -- session ledger takes the exact total rather than re-deriving it.
    quote.booked = true
    self:Book(itemID, quantity, quote.totalPrice, quote.planned)
    -- However it was booked, a follow-up event for this same purchase must not
    -- book it a second time.
    self:RememberConfirmation(itemID, quantity)

    if ns.UI and ns.UI.FlashRow then
        ns.UI:FlashRow(itemID)
    end
    self:SetActivity("bought", itemID,
        ("Bought %d x %s - arriving by mail"):format(quantity, ns:ItemName(itemID)))
    return true
end

--- COMMODITY_PRICE_UPDATED from the client.
function Auction:OnPriceUpdated(unitPrice, totalPrice)
    local pending = self.pending
    if not pending then return end -- a quote this addon did not ask for

    self.pending = nil
    pending.unitPrice = tonumber(unitPrice) or 0
    pending.totalPrice = tonumber(totalPrice) or 0
    pending.at = GetTime()
    if ns.Profit and not ns.Profit:AllowOrder(pending.itemID, pending.quantity, pending) then
        self.quote = nil
        return
    end
    if pending.totalPrice > 0 then
        self.quote = pending
        self:SetActivity("quoted", pending.itemID,
            ("%d x %s for %s - press Buy"):format(
                pending.quantity, ns:ItemName(pending.itemID), ns:Money(pending.totalPrice)))
    else
        self:SetActivity("error", pending.itemID,
            ("%s is not listed right now"):format(ns:ItemName(pending.itemID)))
    end
end

function Auction:OnPriceUnavailable()
    if not self.pending then return end
    local pending = self.pending
    self.pending = nil
    self:SetActivity("error", pending.itemID,
        ("Nothing listed for %d x %s"):format(pending.quantity, ns:ItemName(pending.itemID)))
end

function Auction:OnPurchaseFailed()
    local quote = self.quote
    self:Clear()
    if quote then
        self:SetActivity("error", quote.itemID, "The auction house refused that purchase")
    end
end

--------------------------------------------------------------------------------
-- Entry point, straight from a click
--------------------------------------------------------------------------------

--- What a reagent row does. Must be called from a click/keypress.
function Auction:Click(itemID, quantity, searchOnly, manual)
    if not itemID then return false end
    if not self:IsOpen() then
        self:SetActivity("error", itemID, "Open the auction house first")
        return false
    end

    quantity = math.max(1, math.floor(tonumber(quantity) or 1))

    -- A completed quote for this exact item and quantity is confirmed rather
    -- than re-quoted: asking twice would silently replace the shown price.
    local quote = self:PendingQuote()
    if not manual and quote and not quote.manual and quote.itemID == itemID and quote.quantity == quantity then
        return self:Confirm(quote)
    end

    local isCommodity, key = self:Describe(itemID)
    -- A live commodity response is stronger evidence than a cold item key.
    local price = ns.Price
    local book = price and price.Known and price:Known(itemID)
    if book and book.commodity and price:Fresh(itemID) then isCommodity = true end
    if searchOnly or isCommodity == false then
        return self:Search(itemID, key)
    end
    return self:RequestQuote(itemID, quantity, manual)
end
