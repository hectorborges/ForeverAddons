--[[--------------------------------------------------------------------------
Salvage Deals - auction house price book.

Every price in the addon comes from the live auction house: this client has no
external price feed, and a price typed in by hand would make a "deal" that is
not one.  One item is queried at a time, the answer is stored as a small ladder
of price levels (so a purchase of N units can be priced properly instead of
pretending the cheapest single auction sells N times), and the whole book is
kept in SavedVariables so a reload does not blind the window.

The search engine follows the same rules the Auction House itself enforces:
~80 searches a minute, one outstanding query, a retry when a query is dropped,
and "request more" for a paginated result set.

Commodities and plain item auctions are both read as unit prices.  This client
reports an item auction's buyout as the price of one item plus how many are on
offer at that price; a stack of 20 x Ornate Spyglass at 38s each is "20
available, 38s", not "38s for the stack".  Dividing the buyout by the quantity
made every stackable item several times too cheap (see parseItemAuctions), and
the price book is versioned so records written before that was fixed are thrown
away instead of ranking deals.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Prices = {}
ns.Prices = Prices

local GAP = 0.35            -- seconds between two searches
local TIMEOUT = 8.0         -- seconds to wait for one answer
local MAX_TRIES = 2         -- attempts when a query is dropped
local MAX_MORE = 3          -- "request more results" rounds
local MAX_KEY_WAIT = 20     -- x ~0.6s waiting for the item key to be cached
local RATE_WINDOW = 60
local RATE_LIMIT = 75       -- the client allows ~100/minute; stay clear of it
local MAX_LEVELS = 40       -- price levels kept per item (cheap ones)
local MAX_AGE = 30 * 86400  -- forget a price after 30 days

local scan = {
    running = false,
    cancelled = false,
    queue = {},
    total = 0,
    done = 0,
    failed = 0,
    noListings = 0,
    currentID = nil,
    currentName = nil,
    startedAt = 0,
}

local active                -- { itemID, key, commodity, tries, more, token }
local activeToken = 0
local keyWaits = {}
local sends = {}
local Advance

--------------------------------------------------------------------------------
-- Price records
--------------------------------------------------------------------------------

function Prices:Book()
    return ns:PriceBook()
end

function Prices:Get(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    return self:Book()[itemID]
end

function Prices:Unit(itemID)
    local record = self:Get(itemID)
    if not record then return nil end
    return record.low or record.median
end

function Prices:Age(itemID)
    local record = self:Get(itemID)
    if not record or not record.at then return nil end
    return time() - record.at
end

function Prices:Set(itemID, record, source)
    itemID = tonumber(itemID)
    if not itemID or not record then return end
    record.source = source or record.source or "scan"
    record.at = record.at or time()
    self:Book()[itemID] = record
    ns.Events:Fire(ns.EVENT.PRICES_UPDATED, itemID)
end

-- Summaries contain the minimum and the total across every price. Only
-- the first unit is known to be available at the minimum.
function Prices:Vendor(itemID)
    local cp = _G.CraftPlanPricing
    if cp and cp.VendorPrice then return cp.VendorPrice(itemID) end
end

function Prices:Input(itemID, count)
    local unit, exact, bundle, stock = self:Vendor(itemID)
    if unit and unit > 0 and stock ~= 0 then
        local filled = math.min(stock or count, count)
        return unit * count, filled, unit, filled < count, true, not exact
    end
    return self:Depth(itemID, count)
end

function Prices:Consume(itemID, count)
    local record = self:Get(itemID)
    if not record or not record.levels then return end
    local left = count
    while left > 0 and record.levels[1] do
        local level = record.levels[1]
        local taken = math.min(left, level.qty)
        left, level.qty = left - taken, level.qty - taken
        if level.qty == 0 then table.remove(record.levels, 1) end
    end
    if record.levels[1] then
        record.low = record.levels[1].price
        record.units = math.max(0, (record.units or 0) - count)
        record.median, record.mean = nil, nil
    else
        self:Book()[itemID] = nil
    end
    ns.Events:Fire(ns.EVENT.PRICES_UPDATED, itemID)
    ns:QueueRebuild()
end

--- Cost of buying `quantity` units, walking the ladder cheapest first.
-- @return cost, filled, averageUnit, thin
function Prices:Depth(itemID, quantity)
    quantity = math.max(0, tonumber(quantity) or 0)
    local record = self:Get(itemID)
    if not record or not record.levels or #record.levels == 0 then
        return nil, 0, nil, true
    end

    if record.summary and quantity > 1 then return nil, 1, nil, true end
    local cost, remaining = 0, quantity
    for _, level in ipairs(record.levels) do
        if remaining <= 0 then break end
        local take = math.min(remaining, level.qty or 0)
        if take > 0 and (level.price or 0) > 0 then
            cost = cost + take * level.price
            remaining = remaining - take
        end
    end

    local filled = quantity - remaining
    if filled <= 0 then return nil, 0, nil, true end
    local thin = remaining > 0
    if thin then
        -- The ladder ran out.  Price the rest at the deepest level we actually
        -- saw - not at the cheap front of the book - and mark the cost as thin,
        -- so a half-empty market cannot look like a bargain.
        local last = record.levels[#record.levels]
        local marginal = (last and last.price) or record.low
        if marginal then
            cost = cost + remaining * marginal
        end
    end
    local average = (quantity > 0) and (cost / quantity) or record.low
    return cost, filled, average, thin
end

--- How many units of the ladder cost no more than `maxUnit` each, and what
--- they total.  A quantity answer ("buy this many, no more"), not a price.
-- @return units, cost
function Prices:Affordable(itemID, maxUnit)
    local record = self:Get(itemID)
    if not record or not record.levels or record.summary then return 0, 0 end
    maxUnit = tonumber(maxUnit) or 0
    if maxUnit <= 0 then return 0, 0 end

    local units, cost = 0, 0
    for _, level in ipairs(record.levels) do
        local price = tonumber(level.price) or 0
        local qty = tonumber(level.qty) or 0
        if price > 0 and qty > 0 then
            if price > maxUnit then break end   -- cheapest first
            units = units + qty
            cost = cost + qty * price
        end
    end
    return units, cost
end

function Prices:Prune(force)
    local book = self:Book()
    local now = time()
    local removed = 0
    for itemID, record in pairs(book) do
        if type(record) ~= "table" or not record.at or (now - record.at) > MAX_AGE then
            book[itemID] = nil
            removed = removed + 1
        end
    end
    if removed > 0 and force then
        ns:Print(("forgot %d price%s older than 30 days."):format(removed, removed == 1 and "" or "s"))
    end
end

function Prices:Clear()
    ns:DB().prices = {}
    ns.Events:Fire(ns.EVENT.PRICES_UPDATED)
end

function Prices:Coverage()
    local book = self:Book()
    local total, priced = 0, 0
    if ns.Catalog then
        for _, itemID in ipairs(ns.Catalog:ReagentIDs()) do
            total = total + 1
            if book[itemID] then priced = priced + 1 end
        end
    end
    return priced, total
end

--------------------------------------------------------------------------------
-- Rate limiting / capability
--------------------------------------------------------------------------------

local function api()
    return _G.C_AuctionHouse
end

function Prices:IsOpen()
    if _G.AuctionHouseFrame and _G.AuctionHouseFrame.IsShown and _G.AuctionHouseFrame:IsShown() then
        return true
    end
    if _G.AuctionFrame and _G.AuctionFrame.IsShown and _G.AuctionFrame:IsShown() then
        return true
    end
    return false
end

local function pruneSends()
    local now = GetTime()
    for index = #sends, 1, -1 do
        if now - sends[index] > RATE_WINDOW then table.remove(sends, index) end
    end
end

local function rateLimited()
    pruneSends()
    return #sends >= RATE_LIMIT
end

local function throttled()
    local ah = api()
    if ah and ah.IsThrottledMessageSystemReady then
        local ok, ready = pcall(ah.IsThrottledMessageSystemReady)
        return ok and not ready
    end
    return false
end

local function getSorts()
    local sorts = {}
    local order = Enum and Enum.AuctionHouseSortOrder
    if order and order.Buyout then
        sorts[1] = { sortOrder = order.Buyout, reverseSort = false }
    end
    return sorts
end

function Prices:Available()
    local ah = api()
    return not not (ah and ah.MakeItemKey and ah.SendSearchQuery
        and ah.GetNumCommoditySearchResults and ah.GetNumItemSearchResults)
end

--------------------------------------------------------------------------------
-- Result parsing
--------------------------------------------------------------------------------

local function weightedMedian(entries)
    if not entries or #entries == 0 then return nil end
    local total = 0
    for index = 1, #entries do total = total + entries[index].qty end
    if total <= 0 then return entries[1].price end
    local half, cumulative = total / 2, 0
    for index = 1, #entries do
        cumulative = cumulative + entries[index].qty
        if cumulative >= half then return entries[index].price end
    end
    return entries[#entries].price
end

--- Turn a list of { price, qty } listings into a compact ladder.
local function BuildLadder(entries, listings, units, cost)
    table.sort(entries, function(a, b) return a.price < b.price end)

    local levels = {}
    for _, entry in ipairs(entries) do
        local last = levels[#levels]
        if last and last.price == entry.price then
            last.qty = last.qty + entry.qty
        elseif #levels < MAX_LEVELS then
            levels[#levels + 1] = { price = entry.price, qty = entry.qty }
        else
            -- Never sell the unrecorded tail at the last retained price.
            break
        end
    end

    return {
        low = levels[1] and levels[1].price or nil,
        median = weightedMedian(entries),
        units = units,
        listings = listings,
        levels = levels,
        truncated = #levels == MAX_LEVELS and entries[#entries].price > levels[#levels].price,
        mean = (units > 0) and (cost / units) or nil,
    }
end

-- The browse scan builds its records with the same ladder code, so a price
-- looks the same whichever way it was read.
Prices.BuildLadder = BuildLadder

local function parseCommodities(itemID, source)
    local ah = api()
    local count = ns.Safe(ah.GetNumCommoditySearchResults, itemID) or 0
    if count <= 0 then return nil, "empty" end

    local entries, listings, units, cost = {}, 0, 0, 0
    for index = 1, count do
        local result = ns.Safe(ah.GetCommoditySearchResultInfo, itemID, index)
        if result and (result.unitPrice or 0) > 0 and (result.quantity or 0) > 0
            and not result.containsAccountItem then
            local own = tonumber(result.numOwnerItems) or (result.containsOwnerItem and result.quantity or 0)
            local quantity = math.max(0, result.quantity - own)
            if quantity > 0 then
                listings = listings + 1
                units = units + quantity
                cost = cost + result.unitPrice * quantity
                entries[#entries + 1] = { price = result.unitPrice, qty = quantity }
            end
        end
    end
    if listings == 0 then return nil, "no_listings" end

    local record = BuildLadder(entries, listings, units, cost)
    record.complete = (ah.HasFullCommoditySearchResults and ns.Safe(ah.HasFullCommoditySearchResults, itemID)) or false
    record.source = source or "scan"
    record.at = time()
    return record
end

local function parseItemAuctions(itemKey, itemID, source)
    local ah = api()
    local count = ns.Safe(ah.GetNumItemSearchResults, itemKey) or 0
    if count <= 0 then return nil, "empty" end

    local entries, listings, units, cost = {}, 0, 0, 0
    for index = 1, count do
        local result = ns.Safe(ah.GetItemSearchResultInfo, itemKey, index)
        if result and not result.containsOwnerItem and not result.containsAccountItem then
            local quantity = result.quantity or 0
            local buyout = result.buyoutAmount or 0
            -- Item results on this client are already unit-priced: `buyoutAmount`
            -- is what one item costs and `quantity` is how many are on offer at
            -- that price.  Reading the buyout as a stack total and dividing by
            -- the quantity is what turned a stack of 83 Copper Rods (28c each,
            -- and any vendor pays 24c) into 0.34c each, and a 20 x Ornate
            -- Spyglass listing at 38s each into 1s 90c.
            local unit = tonumber(result.unitPrice)
            if not unit or unit <= 0 then unit = buyout end
            if quantity > 0 and unit > 0 then
                listings = listings + 1
                units = units + quantity
                cost = cost + unit * quantity
                entries[#entries + 1] = { price = unit, qty = quantity }
            end
        end
    end
    if listings == 0 then return nil, "no_listings" end

    local record = BuildLadder(entries, listings, units, cost)
    record.complete = (ah.HasFullItemSearchResults and ns.Safe(ah.HasFullItemSearchResults, itemKey)) or false
    record.source = source or "scan"
    record.at = time()
    return record
end

local function payloadItemID(payload)
    if type(payload) == "number" then return payload end
    if type(payload) == "table" then return payload.itemID end
    return nil
end

--------------------------------------------------------------------------------
-- Query lifecycle
--------------------------------------------------------------------------------

local function fireState()
    ns.Events:Fire(ns.EVENT.SCAN_STATE, Prices:State())
end

function Prices:State()
    if ns.FastScan and ns.FastScan:IsRunning() then
        return ns.FastScan:State()
    end
    return {
        running = scan.running,
        total = scan.total,
        done = scan.done,
        failed = scan.failed,
        noListings = scan.noListings,
        browseCount = scan.browseCount,
        currentID = scan.currentID,
        currentName = scan.currentName,
        startedAt = scan.startedAt,
    }
end

function Prices:IsScanning()
    return scan.running or (ns.FastScan ~= nil and ns.FastScan:IsRunning())
end

local function finish(reason)
    local wasRunning = scan.running
    scan.running = false
    scan.queue = {}
    scan.currentID = nil
    scan.currentName = nil
    active = nil
    activeToken = activeToken + 1
    fireState()

    if not wasRunning then return end
    if reason == "cancelled" then
        ns:Notify(("Scan stopped: %d of %d items priced."):format(scan.done, scan.total), "warn")
    elseif reason == "ah_closed" then
        ns:Notify("Auction house closed - the price scan stopped.", "warn")
    elseif reason == "unsupported" then
        ns:Notify("This client does not expose the auction house search API.", "error")
    else
        -- A fast scan can be followed by a search for only its gaps. Keep
        -- the successful browse count visible when those items are unlisted.
        local text = scan.browseCount and ("%d browse prices, %d/%d extra prices"):format(
            scan.browseCount, scan.done, scan.total)
            or ("%d/%d items priced"):format(scan.done, scan.total)
        local errors = scan.failed - scan.noListings
        if scan.noListings > 0 then text = text .. (", %d without buyouts"):format(scan.noListings) end
        if errors > 0 then text = text .. (", %d searches failed"):format(errors) end
        local warn = errors > 0 or scan.done + (scan.browseCount or 0) == 0
        ns:Notify(text .. ".", warn and "warn" or "good")
        ns:DB().meta.scans = (ns:DB().meta.scans or 0) + 1
        ns:DB().meta.lastScan = time()
    end
end

local function store(itemID, record, source)
    if not record then return end
    Prices:Set(itemID, record, source)
end

local function finalize(itemID, record, source)
    active = nil
    activeToken = activeToken + 1
    keyWaits[itemID] = nil
    store(itemID, record, source)

    if scan.running then
        if scan.currentID == itemID then
            scan.done = scan.done + 1
            scan.currentID = nil
            scan.currentName = nil
        end
        fireState()
        C_Timer.After(GAP, function()
            if scan.running then Advance() end
        end)
    end
end

local function fail(reason)
    local item = active
    active = nil
    activeToken = activeToken + 1
    if item then
        local previous = Prices:Get(item.itemID)
        if previous then previous.failed = true end
        keyWaits[item.itemID] = nil
        if scan.running then
            scan.failed = scan.failed + 1
            if reason == "no_listings" then scan.noListings = scan.noListings + 1 end
            if scan.currentID == item.itemID then
                scan.currentID = nil
                scan.currentName = nil
            end
        end
    end
    fireState()
    if scan.running then
        C_Timer.After(GAP, function()
            if scan.running then Advance() end
        end)
    end
end

local function recordSend()
    sends[#sends + 1] = GetTime()
end

local function watch(token, attempt)
    C_Timer.After(TIMEOUT, function()
        if not active or active.token ~= token then return end
        if attempt < MAX_TRIES then
            local ah = api()
            if ah and ah.SendSearchQuery and not throttled() and not rateLimited() then
                if pcall(ah.SendSearchQuery, active.key, getSorts(), false) then
                    recordSend()
                    active.tries = active.tries + 1
                    watch(token, attempt + 1)
                    return
                end
            end
        end
        fail("timeout")
    end)
end

local function startRequest(itemID, source)
    local ah = api()
    if not (ah and ah.MakeItemKey and ah.SendSearchQuery and ah.GetItemKeyInfo) then
        return false, "unsupported"
    end

    local key = ns.Safe(ah.MakeItemKey, itemID)
    if not key then return false, "no_key" end
    local info = ns.Safe(ah.GetItemKeyInfo, key)
    if not info then return false, "key_not_cached" end
    if throttled() then return false, "throttled" end
    if rateLimited() then return false, "rate_limited" end

    activeToken = activeToken + 1
    active = {
        itemID = itemID,
        key = key,
        commodity = info.isCommodity and true or false,
        tries = 1,
        more = 0,
        token = activeToken,
        source = source or "scan",
    }

    if not pcall(ah.SendSearchQuery, key, getSorts(), false) then
        active = nil
        return false, "query_failed"
    end
    recordSend()
    watch(activeToken, 1)
    return true
end

Advance = function()
    if not scan.running then return end
    if scan.cancelled then
        finish("cancelled")
        return
    end
    if active then return end
    if #scan.queue == 0 then
        finish("done")
        return
    end
    if not Prices:IsOpen() then
        finish("ah_closed")
        return
    end

    local itemID = table.remove(scan.queue, 1)
    if not itemID then
        finish("done")
        return
    end

    scan.currentID = itemID
    scan.currentName = ns:ItemName(itemID)
    fireState()

    local ok, reason = startRequest(itemID, "scan")
    if ok then return end

    if reason == "throttled" then
        table.insert(scan.queue, 1, itemID)
        scan.currentID, scan.currentName = nil, nil
        fireState()
        C_Timer.After(0.6, function() if scan.running then Advance() end end)
        return
    end
    if reason == "rate_limited" then
        table.insert(scan.queue, 1, itemID)
        scan.currentID, scan.currentName = nil, nil
        fireState()
        C_Timer.After(2.0, function() if scan.running then Advance() end end)
        return
    end
    if reason == "key_not_cached" then
        keyWaits[itemID] = (keyWaits[itemID] or 0) + 1
        if keyWaits[itemID] <= MAX_KEY_WAIT then
            table.insert(scan.queue, 1, itemID)
            scan.currentID, scan.currentName = nil, nil
            fireState()
            C_Timer.After(0.65, function() if scan.running then Advance() end end)
            return
        end
        keyWaits[itemID] = nil
    end

    local previous = Prices:Get(itemID)
    if previous then previous.failed = true end
    scan.failed = scan.failed + 1
    scan.currentID, scan.currentName = nil, nil
    fireState()
    if reason == "unsupported" then
        finish("unsupported")
        return
    end
    C_Timer.After(GAP, function() if scan.running then Advance() end end)
end

--------------------------------------------------------------------------------
-- Public scan API
--------------------------------------------------------------------------------

function Prices:Enqueue(itemIDs, mode, browseCount)
    if not itemIDs or #itemIDs == 0 then
        ns:Notify("Nothing to price - every material already has a fresh price. /sd scan all forces a full refresh.", "warn")
        return false
    end
    if not self:IsOpen() then
        ns:Notify("Open the auction house first - prices can only be read there.", "warn")
        return false
    end
    if not self:Available() then
        ns:Notify("This client does not expose the auction house search API.", "error")
        return false
    end
    if (ns.FastScan and ns.FastScan:IsRunning()) or (scan.running and mode == "replace") then
        ns:Notify("A scan is already running - let it finish or press Stop.", "warn")
        return false
    end

    if mode == "replace" or not scan.running then
        self.generation = (self.generation or 0) + 1
        scan.queue = {}
        scan.total = 0
        scan.done = 0
        scan.failed = 0
        scan.noListings = 0
        scan.browseCount = browseCount
        scan.cancelled = false
        scan.startedAt = GetTime()
        scan.running = true
    end

    local queued = {}
    for _, id in ipairs(scan.queue) do queued[id] = true end
    if active then queued[active.itemID] = true end

    for _, id in ipairs(itemIDs) do
        id = tonumber(id)
        if id and not queued[id] then
            scan.queue[#scan.queue + 1] = id
            scan.total = scan.total + 1
            queued[id] = true
        end
    end

    fireState()
    if not active then Advance() end
    return true
end

function Prices:Cancel()
    if ns.FastScan and ns.FastScan:Cancel() then return true end
    if not scan.running then return false end
    scan.cancelled = true
    finish("cancelled")
    return true
end

--- Price everything the current ranking needs: materials first (they drive the
--- cost), then the disenchant materials that are not already materials.
function Prices:ScanAll(onlyMissing)
    if self:IsScanning() then
        ns:Notify("A scan is already running - let it finish or press Stop.", "warn")
        return false
    end
    local ids = ns.Catalog:PricePlan(onlyMissing)

    -- A browse pass prices everything at once, but it costs a fixed sweep of
    -- the auction house: worth it for a full book, not for a handful of stale
    -- items (and not twice in a row when the point is to fill in gaps).
    local fast = ns.FastScan
    if fast and fast:Available() and ns:Settings().fastScan ~= false
        and #ids >= 60 and (#ids > 200 or not fast:RecentlyBrowsed()) then
        if fast:Start(ids) then return true end
    end
    return self:Enqueue(ids, "replace")
end

function Prices:ScanVisible()
    local ids = {}
    if ns.Model then
        for _, row in ipairs(ns.Model:Visible()) do
            ids[#ids + 1] = row.itemID
            if row.kind ~= "buy" then
                for _, slot in ipairs(row.recipe.reagents) do
                    for _, id in ipairs(slot.ids) do ids[#ids + 1] = id end
                end
            end
            if ns.Model:View() ~= "vendor" and row.de then
                for _, line in ipairs(row.de.rows) do ids[#ids + 1] = line.itemID end
            end
        end
    end
    return self:Enqueue(ids, "replace")
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local driver = CreateFrame("Frame")

local function register(event)
    pcall(driver.RegisterEvent, driver, event)
end

register("AUCTION_HOUSE_SHOW")
register("AUCTION_HOUSE_CLOSED")
register("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
register("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
register("AUCTION_HOUSE_BROWSE_FAILURE")
register("COMMODITY_SEARCH_RESULTS_UPDATED")
register("COMMODITY_SEARCH_RESULTS_ADDED")
register("ITEM_SEARCH_RESULTS_UPDATED")
register("ITEM_SEARCH_RESULTS_ADDED")
register("ITEM_KEY_ITEM_INFO_RECEIVED")

local function onResults(source, payload, itemKey)
    local itemID = payloadItemID(payload)
    if not itemID then return end

    local isActive = active and active.itemID == itemID
    local ah = api()
    local key = itemKey
    if not key and ah.MakeItemKey then key = ns.Safe(ah.MakeItemKey, itemID) end

    -- The other search type can still have cached rows for this ID.
    local record
    if itemKey then record = parseItemAuctions(key, itemID, source)
    else record = parseCommodities(itemID, source) end

    if not record then
        -- A complete answer with no buyable rows supersedes an old quote.
        local complete = itemKey and ns.Safe(ah.HasFullItemSearchResults, itemKey)
            or (not itemKey and ns.Safe(ah.HasFullCommoditySearchResults, itemID))
        if isActive and complete then
            Prices:Book()[itemID] = nil
            ns.Events:Fire(ns.EVENT.PRICES_UPDATED, itemID)
            fail("no_listings")
        elseif isActive then
            fail("no_result")
        end
        return
    end

    if isActive then
        if not record.complete and active.more < MAX_MORE then
            active.more = active.more + 1
            local moreOk
            if not itemKey and ah.RequestMoreCommoditySearchResults then
                moreOk = pcall(ah.RequestMoreCommoditySearchResults, itemID)
            elseif itemKey and ah.RequestMoreItemSearchResults then
                moreOk = pcall(ah.RequestMoreItemSearchResults, key)
            end
            if moreOk then
                local token, pendingID, page = active.token, active.itemID, active.more
                C_Timer.After(1.2, function()
                    if active and active.token == token and active.itemID == pendingID and active.more == page then
                        finalize(pendingID, record, source)
                    end
                end)
                return
            end
        end
        finalize(itemID, record, source)
    else
        -- A search the player started: keep it as a free price, but a partial
        -- result must never overwrite a complete one.
        local existing = Prices:Get(itemID)
        -- A single-auction lookup for a pending buy supplies the live
        -- listing. It must not replace the scan used for comparison.
        if ns.Purchase and ns.Purchase.awaiting and ns.Purchase.awaiting.itemID == itemID then return end
        if not existing or record.complete or not existing.complete then
            store(itemID, record, "passive")
        end
    end
end

driver:SetScript("OnEvent", function(self, event, ...)
    if event == "AUCTION_HOUSE_SHOW" then
        ns.Events:Fire("AH_STATE", true)
        -- Continue a scan that was waiting for the window.
        if scan.running and not active then Advance() end
        if ns.UI and ns.UI.OnAuctionHouseOpened then ns.UI:OnAuctionHouseOpened() end

    elseif event == "AUCTION_HOUSE_CLOSED" then
        ns.Events:Fire("AH_STATE", false)
        if scan.running then finish("ah_closed") end

    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if scan.running and not active then Advance() end

    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        if scan.running and not active then
            C_Timer.After(1.0, function() if scan.running then Advance() end end)
        end

    elseif event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
        local itemID = ...
        if scan.running and not active and itemID then
            if scan.queue[1] == tonumber(itemID) then Advance() end
        end

    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED" then
        local itemID = ...
        onResults("scan", itemID, nil)

    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
        local itemKey = ...
        onResults("scan", itemKey, itemKey)
    end
end)

ns.Prices.driver = driver
