-- WritCrate: buying what a row needs.
--
-- Two routes:
--
--   1. Auctionator's documented shopping-list API.  One click, opens its Buy
--      tab with every needed item and quantity queued.  Works for crafted goods
--      as well as materials, so it is the default.
--
--   2. The client's own commodity purchase, for trade goods only.  Some builds
--      never deliver COMMODITY_* events to addons, so each request has a
--      timeout; if the client stays quiet the queue hands over to route 1
--      instead of hanging.
--
-- Nothing here sells, bids, or spends money without the player having clicked.
local ADDON, W = ...

local Buy = {}
W.Buy = Buy

local QUOTE_TIMEOUT = 6

Buy.queue = nil
Buy.pending = nil
Buy.quote = nil

local function now() return GetTime and GetTime() or 0 end

--------------------------------------------------------------------------------
-- Capability probes
--------------------------------------------------------------------------------

function Buy:Frame() return _G.AuctionHouseFrame end

function Buy:IsOpen()
  local frame = self:Frame()
  return frame ~= nil and frame:IsShown()
end

local function describe(itemID)
  local api = C_AuctionHouse
  if not (api and api.MakeItemKey) then return nil, nil end
  local ok, key = pcall(api.MakeItemKey, itemID)
  if not ok or not key then return nil, nil end
  if type(api.GetItemKeyInfo) == "function" then
    local infoOk, info = pcall(api.GetItemKeyInfo, key)
    if infoOk and type(info) == "table" and type(info.isCommodity) == "boolean" then
      return info.isCommodity, key
    end
  end
  return nil, key
end

local function throttleReady()
  local api = C_AuctionHouse
  if not (api and api.IsThrottledMessageSystemReady) then return true end
  local ok, ready = pcall(api.IsThrottledMessageSystemReady)
  if not ok then return true end
  return ready ~= false
end

local function auctionatorAPI()
  local addon = _G.Auctionator
  local api = addon and addon.API and addon.API.v1
  if api then return api end
end

function Buy:HasAuctionatorList()
  local api = auctionatorAPI()
  if not api then return false end
  return type(api.MultiSearchAdvanced) == "function" or type(api.MultiSearch) == "function"
end

--- Which list calls this Auctionator actually offers, for /wc debug.
function Buy:ListCapabilities()
  local api = auctionatorAPI()
  if not api then return "not installed" end
  local names = {}
  if type(api.MultiSearchAdvanced) == "function" then names[#names + 1] = "MultiSearchAdvanced" end
  if type(api.MultiSearch) == "function" then names[#names + 1] = "MultiSearch" end
  if #names == 0 then return "no list API" end
  return table.concat(names, " + ")
end

--- Is this item sold by quantity on the auction house (a trade good), rather
--- than as stacks?  Unknown answers are treated as "try it and see".
function Buy:IsCommodity(itemID)
  local isCommodity = describe(itemID)
  return isCommodity
end

--------------------------------------------------------------------------------
-- Status line
--------------------------------------------------------------------------------

function Buy:SetStatus(text, isError)
  self.status, self.statusError = text, isError and true or false
  if W.UI and W.UI.SetBuyStatus then W.UI:SetBuyStatus(text, isError) end
  -- The detail pane tints the item that is being looked up or is ready to buy,
  -- so it has to redraw when this changes.
  if W.UI and W.UI.UpdateDetail and W.UI.ready then W.UI:UpdateDetail() end
end

function Buy:ClearStatus()
  self.status, self.statusError = nil, nil
  if W.UI and W.UI.SetBuyStatus then W.UI:SetBuyStatus(nil) end
end

--------------------------------------------------------------------------------
-- What a row needs
--------------------------------------------------------------------------------

--- The item/qty list a purchase has to cover, bag shortfall included.
function Buy:Items(row)
  local items, index = {}, {}
  if not row then return items end
  for _, line in ipairs(row.lines or {}) do
    local itemID, qty = line.itemID, line.qty
    if type(itemID) == "number" and type(qty) == "number" and qty > 0 then
      local existing = index[itemID]
      if existing then
        existing.qty = existing.qty + qty
      else
        local entry = { itemID = itemID, qty = qty, name = line.name or W.ItemName(itemID) }
        index[itemID] = entry
        items[#items + 1] = entry
      end
    end
  end
  return items
end

--------------------------------------------------------------------------------
-- Route 1: Auctionator's shopping list
--
-- Auctionator exposes two list calls.  MultiSearchAdvanced takes structured
-- terms and honours quantity, which is what a shopping list wants; MultiSearch
-- takes plain search strings.  Which of them exists (and what shape it wants)
-- has changed between Auctionator releases, so both are tried, best first, and
-- the failure reason is kept instead of being thrown away.
--------------------------------------------------------------------------------

function Buy:ListTerms(items)
  local advanced, plain = {}, {}
  for index, item in ipairs(items) do
    local name = W.ItemName(item.itemID, item.name)
    advanced[index] = { searchString = name, isExact = true, quantity = item.qty }
    plain[index] = name
  end
  return advanced, plain
end

function Buy:OpenList(items, silent)
  items = items or {}
  if #items == 0 then
    if not silent then self:SetStatus("Nothing to buy: you already have everything", true) end
    return false
  end
  if not self:HasAuctionatorList() then
    self:SetStatus("Auctionator is not installed, so there is no list to open", true)
    return false
  end
  if not self:IsOpen() then
    self:SetStatus("Open the auction house first", true)
    return false
  end

  local api = auctionatorAPI()
  local advanced, plain = self:ListTerms(items)
  local failures = {}

  GameTooltip:Hide()

  for _, attempt in ipairs({
    { name = "MultiSearchAdvanced", fn = api.MultiSearchAdvanced, terms = advanced },
    { name = "MultiSearch", fn = api.MultiSearch, terms = plain },
    -- Some builds want the structured shape on the plain call as well.
    { name = "MultiSearch(structured)", fn = api.MultiSearch, terms = advanced },
  }) do
    if type(attempt.fn) == "function" then
      local ok, error = pcall(attempt.fn, W.ADDON, attempt.terms)
      if ok then
        self.lastListError = nil
        self:SetStatus(#items .. " item" .. (#items == 1 and "" or "s")
          .. " sent to Auctionator's Buy tab")
        return true
      end
      failures[#failures + 1] = attempt.name .. ": " .. tostring(error)
    end
  end

  self.lastListError = table.concat(failures, " · ")
  self:SetStatus("Auctionator would not take the list", true)
  if not silent then
    W.Print("|cffff5555Auctionator refused the list.|r")
    W.Print("  " .. self.lastListError)
    W.Print("  The items are still on the clipboard: use Copy list, or search them by hand.")
  end
  return false
end

--------------------------------------------------------------------------------
-- Route 3: a stack-listed item (the writ itself, crafted gear)
--
-- These are not commodities: the client cannot buy "1 of them", only a specific
-- auction.  Buying it means C_AuctionHouse.PlaceBid, and on this client that is
-- a protected call - it is refused from an event handler or a timer and only
-- works inside the player's own click.  A search answers in an event, so one
-- click cannot both look a listing up and buy it:
--
--   click 1  looks the item up and remembers the cheapest listing
--   click 2  buys it, still inside a click
--
-- If the item was already looked up (Auctionator's list does that, for one) the
-- first click buys straight away.
--------------------------------------------------------------------------------

local LISTING_LIFETIME = 30

function Buy:CheapestListing(itemID, needed, key)
  local api = C_AuctionHouse
  if not (api and api.GetNumItemSearchResults and api.GetItemSearchResultInfo) then
    return nil
  end

  -- Reuse the exact key the search was sent with: the results are keyed by it.
  if not key then
    if not api.MakeItemKey then return nil end
    local made, madeKey = pcall(api.MakeItemKey, itemID)
    if not made or not madeKey then return nil end
    key = madeKey
  end

  local totalOk, total = pcall(api.GetNumItemSearchResults, key)
  if not totalOk or type(total) ~= "number" then return nil end

  local best, fallback
  for index = 1, math.min(total, 200) do
    local rowOk, row = pcall(api.GetItemSearchResultInfo, key, index)
    if rowOk and type(row) == "table" and row.auctionID
      and type(row.buyoutAmount) == "number" and row.buyoutAmount > 0 then
      local quantity = row.quantity or 1
      local candidate = { auctionID = row.auctionID, price = row.buyoutAmount, quantity = quantity }
      if quantity >= (needed or 1) then
        if not best or candidate.price < best.price then best = candidate end
      end
      if not fallback or candidate.price < fallback.price then fallback = candidate end
    end
  end
  return best or fallback
end

--- Buys one stack-listed item.  Must be reached from a click.
---
--- Three states, and the window shows them: nothing known (search), a listing
--- held (buy it), or no auction listing at all but the item is sellable by
--- quantity (buy it at market).  Every purchase still happens inside a click.
function Buy:BuyAuction(itemID, qty, name)
  local api = C_AuctionHouse
  name = W.ItemName(itemID, name)
  qty = math.max(1, math.floor(tonumber(qty) or 1))
  -- The client cannot classify an item it has not loaded, so ask for the data.
  W.RequestItem(itemID)

  local function fresh(state)
    return state and state.itemID == itemID and (GetTime() - (state.at or 0)) < LISTING_LIFETIME
  end

  -- A listing from the last look-up: buy it.
  if fresh(self.listing) then
    if not (api and api.PlaceBid) then
      self.listing = nil
      if self:HasAuctionatorList() then
        return self:OpenList({ { itemID = itemID, qty = qty, name = name } })
      end
      self:SetStatus("This client cannot buy auctions", true)
      return false
    end
    local held = self.listing
    local ok, error = pcall(api.PlaceBid, held.auctionID, held.price)
    self.listing = nil
    if ok then
      self:SetStatus(string.format("bought %s for %s", name, W.Money(held.price)))
      if W.Refresh then W.Refresh() end
      return true
    end
    self:SetStatus("the auction house refused that bid: " .. tostring(error), true)
    return false
  end

  -- The last look-up found no auction listing but the item sells by quantity.
  if fresh(self.commodityReady) then
    self.commodityReady = nil
    if api and api.StartCommoditiesPurchase then
      self.pending = { itemID = itemID, qty = qty, name = name }
      local ok = pcall(api.StartCommoditiesPurchase, itemID, qty)
      if ok then
        self:SetStatus("buying " .. qty .. " x " .. name .. "…")
        return true
      end
      self.pending = nil
    end
  end

  -- Nothing known: look it up and ask for one more click.
  if not (api and api.SendSearchQuery and api.MakeItemKey) then
    if self:HasAuctionatorList() then
      return self:OpenList({ { itemID = itemID, qty = qty, name = name } })
    end
    self:SetStatus("This client cannot search the auction house", true)
    return false
  end

  -- An earlier search may still be cached in the client.  If it is, this click
  -- can buy straight away instead of searching and asking for another one.
  local cached = self:CheapestListing(itemID, qty)
  if cached and api.PlaceBid then
    self.listing = {
      itemID = itemID,
      auctionID = cached.auctionID,
      price = cached.price,
      quantity = cached.quantity,
      name = name,
      at = GetTime(),
    }
    return self:BuyAuction(itemID, qty, name)
  end

  local sortOrders
  local price = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price
  if price then
    sortOrders = { { sortOrder = price, reverseSort = false } }
  end

  local ok, key = pcall(api.MakeItemKey, itemID)
  if not ok or not key then
    self:SetStatus("no auction key for " .. name, true)
    return false
  end
  local searched = pcall(api.SendSearchQuery, key, sortOrders, false)
  if not searched then
    self:SetStatus("the auction house would not search for " .. name, true)
    return false
  end

  self.awaiting = { itemID = itemID, qty = qty, name = name, key = key, at = GetTime() }
  self:SetStatus("looking up the cheapest " .. name .. " — click it once more to buy")
  self:ScheduleResultChecks()
  return true
end

-- How long to wait before looking for the answer ourselves.  The client does
-- not always announce an item search with a browse event, so waiting for one
-- leaves the line stuck on "looking up" for ever.
local RESULT_CHECKS = {0.4, 1.2, 2.4}

function Buy:ScheduleResultChecks()
  if not (C_Timer and C_Timer.After) then return end
  for _, delay in ipairs(RESULT_CHECKS) do
    C_Timer.After(delay, function()
      if Buy.awaiting then Buy:OnBrowseResults(false) end
    end)
  end
  -- Last chance: whatever is in the results now is what there is.
  C_Timer.After(3.2, function()
    if Buy.awaiting then Buy:OnBrowseResults(true) end
  end)
  -- And never leave the line red for ever.
  C_Timer.After(LISTING_LIFETIME, function()
    if Buy.awaiting then
      Buy.awaiting = nil
      Buy:SetStatus("the auction house did not answer — click again to retry", true)
    end
  end)
end

--- Called when the auction house answers a search, and again on a short timer
--- in case it never announces one.
function Buy:OnBrowseResults(force)
  local awaiting = self.awaiting
  if not awaiting then return end
  local elapsed = GetTime() - (awaiting.at or 0)
  if elapsed > LISTING_LIFETIME then
    self.awaiting = nil
    return
  end

  local listing = self:CheapestListing(awaiting.itemID, awaiting.qty, awaiting.key)
  -- Results can arrive in pieces; only give up when told to.
  if not listing and not force and elapsed < 2.4 then return end
  self.awaiting = nil

  if listing then
    self.listing = {
      itemID = awaiting.itemID,
      auctionID = listing.auctionID,
      price = listing.price,
      quantity = listing.quantity,
      name = awaiting.name,
      at = GetTime(),
    }
    self:SetStatus(string.format("%s: %s for %d — click it again to buy",
      awaiting.name, W.Money(listing.price), listing.quantity or 1))
    return
  end

  -- No stacks listed.  If the item is not definitely a stack-only item, it may
  -- be a commodity, which the client can buy by quantity on the next click.
  if self:IsCommodity(awaiting.itemID) ~= false
    and C_AuctionHouse and C_AuctionHouse.StartCommoditiesPurchase then
    self.commodityReady = {
      itemID = awaiting.itemID,
      qty = awaiting.qty,
      name = awaiting.name,
      at = GetTime(),
    }
    self:SetStatus(string.format("%s: no stacks listed — click again to buy %d at market",
      awaiting.name, awaiting.qty))
    return
  end

  self:SetStatus(string.format("nothing listed for %s — try Auctionator list", awaiting.name), true)
  if W.Print then
    W.Print("no auction listings came back for " .. awaiting.name
      .. "; Auctionator's list will show what the auction house has.")
  end
end

--------------------------------------------------------------------------------
-- Route 2: the client's own commodity purchase
--------------------------------------------------------------------------------

function Buy:Cancel(reason)
  self.queue, self.pending, self.quote = nil, nil, nil
  self.listing, self.awaiting, self.commodityReady = nil, nil, nil
  if reason then self:SetStatus(reason) end
end

function Buy:IsBusy()
  return self.pending ~= nil or (self.queue ~= nil and #self.queue > 0)
end

function Buy:Queue(items)
  self.queue = {}
  for _, item in ipairs(items) do
    self.queue[#self.queue + 1] = { itemID = item.itemID, qty = item.qty, name = item.name }
  end
  self.total = #self.queue
  self.bought, self.skipped, self.failed = 0, 0, 0
  self.skippedItems = {}
  self.waitingForQuote = false
  self:Step()
end

local function finish(self)
  local parts = {}
  if (self.bought or 0) > 0 then parts[#parts + 1] = self.bought .. " bought" end
  if (self.failed or 0) > 0 then parts[#parts + 1] = self.failed .. " failed" end
  local skipped = self.skippedItems or {}
  if #skipped > 0 then
    local names = {}
    for index = 1, math.min(#skipped, 2) do
      names[#names + 1] = W.ItemName(skipped[index].itemID, skipped[index].name)
    end
    local more = #skipped > 2 and string.format(" and %d more", #skipped - 2) or ""
    parts[#parts + 1] = string.format("%d left to buy by hand: %s%s",
      #skipped, table.concat(names, ", "), more)
  end

  self.queue, self.pending, self.quote = nil, nil, nil
  if #parts == 0 then return self:ClearStatus() end
  self:SetStatus(table.concat(parts, " · "), #skipped > 0 or (self.failed or 0) > 0)
end

--- Hands whatever is left to Auctionator, so a quiet client never strands the
--- player with items they think were bought.
function Buy:FallBackToAuctionator(reason)
  local remaining = {}
  if self.pending then remaining[#remaining + 1] = self.pending end
  for _, step in ipairs(self.queue or {}) do remaining[#remaining + 1] = step end
  self.queue, self.pending, self.quote = nil, nil, nil

  if #remaining == 0 then
    return self:SetStatus(reason, true)
  end
  if self:HasAuctionatorList() and self:IsOpen() then
    if self:OpenList(remaining, true) then return end
  end
  self:SetStatus(reason, true)
end

function Buy:Step()
  if not self.queue then return end
  if not self:IsOpen() then return self:Cancel("The auction house closed") end

  local step = table.remove(self.queue, 1)
  if not step then return finish(self) end

  local isCommodity, key = describe(step.itemID)
  if isCommodity == false then
    -- Sold as a stack, not by quantity: the client cannot buy this one for us.
    self.skipped = self.skipped + 1
    self.skippedItems = self.skippedItems or {}
    self.skippedItems[#self.skippedItems + 1] = step
    if key and C_AuctionHouse and C_AuctionHouse.SendSearchQuery and throttleReady() then
      pcall(C_AuctionHouse.SendSearchQuery, key, nil, false)
    end
    return self:Step()
  end

  local api = C_AuctionHouse
  if not (api and api.StartCommoditiesPurchase) then
    return self:FallBackToAuctionator("This client cannot buy from the auction house")
  end
  if not throttleReady() then
    table.insert(self.queue, 1, step)
    self:SetStatus("Auction house is busy, retrying…")
    C_Timer.After(0.5, function() if self.queue then self:Step() end end)
    return
  end

  local ok, answer = pcall(api.StartCommoditiesPurchase, step.itemID, math.max(1, math.floor(step.qty)))
  if not ok or (type(answer) == "string" and answer ~= "") then
    -- Not buyable by quantity: show it in the Buy tab and carry on.
    self.skipped = self.skipped + 1
    if key and C_AuctionHouse.SendSearchQuery and throttleReady() then
      pcall(C_AuctionHouse.SendSearchQuery, key, nil, false)
    end
    return self:Step()
  end

  self.pending = step
  self:SetStatus("Pricing " .. step.qty .. " x " .. W.ItemName(step.itemID, step.name) .. "…")

  C_Timer.After(QUOTE_TIMEOUT, function()
    local waiting = self.pending
    if waiting and waiting.itemID == step.itemID then
      self.pending = nil
      self:FallBackToAuctionator("The auction house did not price the item; handing the rest to Auctionator")
    end
  end)
end

function Buy:Confirm()
  local quote = self.quote
  self.quote = nil
  if not quote then return end

  local api = C_AuctionHouse
  if not (api and api.ConfirmCommoditiesPurchase) then
    self.pending = nil
    return self:Step()
  end

  local ok = pcall(api.ConfirmCommoditiesPurchase, quote.itemID, quote.qty)
  if ok then
    self.bought = self.bought + 1
  else
    self.failed = self.failed + 1
  end
  self.pending = nil
  self:Step()
end

--------------------------------------------------------------------------------
-- Entry points
--------------------------------------------------------------------------------

--- Buys exactly one line of a basket, for clicking a single item in the detail
--- pane.  Trade goods take the queue, stack-listed items take the two-click
--- auction route, and anything unknown falls back to the Auctionator list.
function Buy:BuyItem(itemID, qty, name)
  if type(itemID) ~= "number" then return false end
  qty = math.max(1, math.floor(tonumber(qty) or 1))
  if not self:IsOpen() then
    self:SetStatus("Open the auction house first", true)
    return false
  end

  local isCommodity = self:IsCommodity(itemID)
  if isCommodity == true then
    return self:BuyRow({ lines = { { itemID = itemID, qty = qty, name = name } } }, true)
  end
  -- Anything that is not definitely a commodity is looked up as an auction.
  -- The client cannot classify an item whose data it has not loaded, and
  -- treating that as "no idea, show the list" is what made clicking the writ
  -- open a search instead of pricing it.  BuyAuction falls back to a market
  -- purchase if the search finds no stacks.
  return self:BuyAuction(itemID, qty, name)
end

function Buy:BuyRow(row, preferQueue)
  local items = self:Items(row)
  if #items == 0 then
    self:SetStatus("Nothing to buy: you already have everything", true)
    return false
  end
  if not self:IsOpen() then
    self:SetStatus("Open the auction house first", true)
    return false
  end

  -- Which of these can the client buy in bulk?  Trade goods can (potions,
  -- bombs, bars, cloth); crafted gear and the writ itself cannot - they are
  -- auctioned in stacks, and the queue can only *skip* those.
  --
  -- A basket that mixes the two therefore cannot be finished by the queue: it
  -- buys the trade goods and drops the writ on the floor.  Most writs are
  -- exactly that mix, so the Auctionator list - which searches everything -
  -- has to take the whole basket unless every single item is bulk-buyable.
  local commodities, unknown = 0, 0
  for _, item in ipairs(items) do
    local isCommodity = self:IsCommodity(item.itemID)
    if isCommodity == true then
      commodities = commodities + 1
    elseif isCommodity == nil then
      unknown = unknown + 1
    end
  end

  local queueSupported = C_AuctionHouse and C_AuctionHouse.StartCommoditiesPurchase
  local allCommodities = (commodities == #items) and unknown == 0
  local hasList = self:HasAuctionatorList()

  local wantQueue = preferQueue or (W.db and W.db.buyMode == "queue")
  if not hasList then wantQueue = true end

  if queueSupported and wantQueue and allCommodities then
    self.queue, self.pending, self.quote = nil, nil, nil
    self:Queue(items)
    return true
  end

  if hasList then
    if self:OpenList(items) then return true end
    -- The list refused.  Buying the trade goods is still progress, and the
    -- reason for the refusal has already been printed by OpenList.
    if queueSupported and commodities > 0 then
      self.queue, self.pending, self.quote = nil, nil, nil
      self:Queue(items)
      return true
    end
    return false
  end

  if queueSupported and commodities > 0 then
    -- No Auctionator to fall back on: buy what can be bought, and say plainly
    -- that the rest needs doing by hand.
    self.queue, self.pending, self.quote = nil, nil, nil
    self:Queue(items)
    return true
  end

  self:SetStatus("This one cannot be bought automatically — use Copy list", true)
  return false
end

function Buy:CopyList(row)
  local items = self:Items(row)
  if #items == 0 then
    self:SetStatus("Nothing to buy: you already have everything", true)
    return false
  end
  local lines = {}
  for _, item in ipairs(items) do
    lines[#lines + 1] = string.format("%dx %s", item.qty, W.ItemName(item.itemID, item.name))
  end
  local text = table.concat(lines, "\n")
  if W.UI and W.UI.ShowCopyBox then
    W.UI:ShowCopyBox(text)
  else
    W.Print(text)
  end
  return true
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
W.Watch(events,
  "COMMODITY_PRICE_UPDATED",
  "COMMODITY_PRICE_UNAVAILABLE",
  "COMMODITY_PURCHASE_FAILED",
  "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
  "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
  "AUCTION_HOUSE_BROWSE_FAILURE",
  "AUCTION_HOUSE_PURCHASE_COMPLETED",
  "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
  "AUCTION_HOUSE_CLOSED")
events:SetScript("OnEvent", function(_, event, unitPrice, totalPrice)
  if event == "COMMODITY_PRICE_UPDATED" then
    local pending = Buy.pending
    if not pending then return end
    if type(totalPrice) == "number" and totalPrice <= 0 then
      Buy.pending = nil
      Buy.failed = (Buy.failed or 0) + 1
      Buy:Step()
      return
    end
    Buy.quote = { itemID = pending.itemID, qty = pending.qty, total = totalPrice }
    Buy:Confirm()
  elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
    if Buy.pending then
      Buy.pending = nil
      Buy.failed = (Buy.failed or 0) + 1
      Buy:Step()
    end
  elseif event == "COMMODITY_PURCHASE_FAILED" then
    if Buy.pending then
      Buy.pending = nil
      Buy.failed = (Buy.failed or 0) + 1
      Buy:Step()
    end
  elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"
    or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
    Buy:OnBrowseResults()
  elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
    if Buy.awaiting then
      Buy.awaiting = nil
      Buy:SetStatus("the auction house would not search for that item", true)
    end
  elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
    -- A search sent while the throttled queue was busy is dropped silently, so
    -- send it once more now that the client says it is ready.
    local awaiting = Buy.awaiting
    if awaiting and awaiting.key and not awaiting.resent
      and (GetTime() - (awaiting.at or 0)) > 0.2 then
      awaiting.resent = true
      if C_AuctionHouse and C_AuctionHouse.SendSearchQuery then
        pcall(C_AuctionHouse.SendSearchQuery, awaiting.key, nil, false)
      end
    end
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
    if W.Refresh then W.Refresh() end
  elseif event == "AUCTION_HOUSE_CLOSED" then
    Buy:Cancel("The auction house closed")
  end
end)
