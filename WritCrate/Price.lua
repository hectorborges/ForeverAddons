-- WritCrate: where prices come from.
--
-- Auctionator publishes a small, documented API for other addons
-- (Auctionator.API.v1.GetAuctionPriceByItemID).  That is the only entry point
-- used here: nothing else inside Auctionator is touched, so a future
-- Auctionator release cannot break this addon beyond losing scan prices.
--
-- When Auctionator is missing or has never scanned, prices fall back to manual
-- values the player can set by right-clicking any price in the window.
local ADDON, W = ...

local CACHE_LIFETIME = 30

local cache = {}
local cacheStamp = nil

local function now()
  return GetTime and GetTime() or 0
end

--- Drops cached prices so the next refresh asks Auctionator again.
function W.InvalidatePrices()
  cache = {}
  cacheStamp = now()
end

local function auctionatorAPI()
  local addon = _G.Auctionator
  local api = addon and addon.API and addon.API.v1
  if api and type(api.GetAuctionPriceByItemID) == "function" then return api end
end

--- Is Auctionator present and usable as a price source?
function W.HasAuctionator()
  return auctionatorAPI() ~= nil
end

function W.AuctionatorEnabled()
  return W.db and W.db.useAuctionator ~= false
end

local function auctionatorPrice(itemID)
  if not W.AuctionatorEnabled() then return nil end
  local api = auctionatorAPI()
  if not api then return nil end
  local ok, price = pcall(api.GetAuctionPriceByItemID, W.ADDON, itemID)
  if not ok then return nil end
  if type(price) ~= "number" or price <= 0 or price >= math.huge then return nil end
  return price
end

--- Unit price in copper for one item, or nil when nothing is known.
--- The second return value names the source: "manual" or "auctionator".
function W.Price(itemID)
  if type(itemID) ~= "number" then return nil end

  local overrides = W.db and W.db.priceOverrides
  local manual = overrides and overrides[itemID]
  if type(manual) == "number" and manual > 0 then return manual, "manual" end

  local stamp = now()
  local entry = cache[itemID]
  if entry and cacheStamp and (stamp - cacheStamp) < CACHE_LIFETIME then
    return entry.price, entry.source
  end

  local price = auctionatorPrice(itemID)
  cache[itemID] = { price = price, source = price and "auctionator" or nil }
  if not cacheStamp then cacheStamp = stamp end
  return price, price and "auctionator" or nil
end

--- True when at least one price source is configured, so the UI can explain
--- itself instead of just showing blank columns.
function W.HasPriceSource()
  if W.HasAuctionator() and W.AuctionatorEnabled() then return true end
  local overrides = W.db and W.db.priceOverrides
  return overrides ~= nil and next(overrides) ~= nil
end

function W.SetPriceOverride(itemID, copper)
  if not W.db or type(itemID) ~= "number" then return false end
  W.db.priceOverrides = W.db.priceOverrides or {}
  if type(copper) == "number" and copper > 0 then
    W.db.priceOverrides[itemID] = math.floor(copper + 0.5)
  else
    W.db.priceOverrides[itemID] = nil
  end
  W.InvalidatePrices()
  return true
end

function W.GetPriceOverride(itemID)
  local overrides = W.db and W.db.priceOverrides
  return overrides and overrides[itemID] or nil
end

function W.OverrideCount()
  local overrides = W.db and W.db.priceOverrides
  if not overrides then return 0 end
  local count = 0
  for _ in pairs(overrides) do count = count + 1 end
  return count
end

--------------------------------------------------------------------------------
-- Event wiring: prices go stale when the auction house is closed.
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
W.Watch(events, "AUCTION_HOUSE_CLOSED", "PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    W.InvalidatePrices()
  elseif event == "AUCTION_HOUSE_CLOSED" then
    W.InvalidatePrices()
    if W.Refresh then W.Refresh() end
  end
end)
