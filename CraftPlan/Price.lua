--[[----------------------------------------------------------------------------
CraftPlan - prices.

The auction house can be asked about one item at a time and answers in an event,
so prices are collected by a small queue: one search per tick, paced by the
client's own throttle, each answer folded into a per-item "book" of listings.

A book keeps the listings cheapest-first, which is what makes a price for a
*quantity* possible: a commodity is bought unit by unit, so N units cost the N
cheapest units; a stack item has to be bought whole, so its stacks are taken in
order until the quantity is covered.

Auction books are kept in the saved variables, per faction, with the time
they were captured.  A reload therefore does not blind the panel or the
disenchant estimate; restored books are simply older, and every caller that shows
one can say how old it is (`Price:Age`).
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Price = {}
ns.Price = Price

local FRESH_FOR = 600          -- a book is used for 10 minutes
local SAVED_MAX_AGE = 259200   -- a saved book is kept for three days
local ITEM_TIMEOUT = 6         -- give up on one item's answer after this
local SCAN_COOLDOWN = 4        -- minimum gap between automatic scans
local MAX_LEVELS = 250        -- distinct price levels kept per book
local MAX_ROWS = 4000         -- listings inspected in one search

-- How long a book is trusted, for callers that want to label an estimate as
-- "stale" rather than hide it.
Price.FRESH_FOR = FRESH_FOR

Price.books = {}     -- [itemID] = { commodity = bool, levels = { {unit, qty, buyout?} }, at }
Price.version = 0    -- bumped whenever a book changes; profit caches key off it
Price.queue = {}
Price.waiting = nil
Price.waitingAt = 0
Price.ticker = nil
Price.scanning = false
Price.lastScanAt = 0

-- Forever item *search* rows quote the unit buyout. This does not apply
-- to owned auctions, or to clients that report a whole stack buyout.
local interface = tonumber((GetBuildInfo and select(4, GetBuildInfo()))) or 0
local forever = interface >= 16000 and interface < 20000

function Price:Listing(row, commodity)
    if not row or row.containsAccountItem then return end
    local quantity = tonumber(row.quantity) or 0
    local unit = tonumber(row.unitPrice) or 0
    if commodity then
        local own = tonumber(row.numOwnerItems) or (row.containsOwnerItem and quantity or 0)
        quantity = quantity - math.max(0, own)
    elseif row.containsOwnerItem then
        return
    elseif quantity > 0 and unit <= 0 then
        local buyout = tonumber(row.buyoutAmount) or 0
        unit = forever and buyout or buyout / quantity
        if not forever and buyout > 0 then return unit, quantity, buyout end
    end
    if quantity > 0 and unit > 0 then
        return unit, quantity, not commodity and unit * quantity or nil
    end
end

function Price:Touch()
    self.version = (self.version or 0) + 1
end

function Price:Clear()
    self.books = {}
    self:Touch()
end

function Price:Fresh(itemID)
    local book = self.books[itemID]
    return book ~= nil and (GetTime() - (book.at or 0)) <= FRESH_FOR
end

function Price:Known(itemID)
    local book = self.books[itemID]
    if book and book.levels and #book.levels > 0 then return book end
    return nil
end

--- Seconds since this item's book was written, or nil when there is none.
function Price:Age(itemID)
    local book = self.books[itemID]
    if book and book.at then
        return math.max(0, GetTime() - book.at)
    end
    return nil
end

--[[----------------------------------------------------------------------------
Saved books

Books live in memory as ages (`at` is a GetTime() stamp), because that is what
the freshness checks compare.  On disk they are stored with a `time()` stamp
instead, so a book survives a logout; restoring turns it back into an age, and
anything older than SAVED_MAX_AGE is dropped rather than shown as if it were
current.

The store is keyed by faction: this client has one market per faction, and
prices from the other side would be wrong, not merely old.
----------------------------------------------------------------------------]]--

local function FactionKey()
    local faction
    if UnitFactionGroup then
        local ok, value = pcall(UnitFactionGroup, "player")
        if ok then faction = value end
    end
    if type(faction) ~= "string" or faction == "" then return "unknown" end
    return faction
end

function Price:SavedStore()
    local db = ns:DB()
    if type(db.prices) ~= "table" then db.prices = {} end

    local key = FactionKey()
    local store = db.prices[key]
    if type(store) ~= "table" then
        store = {}
        db.prices[key] = store
    end
    return store
end

--- Writes the current books back to the saved variables.
function Price:Save()
    local store = self:SavedStore()
    local now = time()
    local keep = {}

    for itemID, book in pairs(self.books or {}) do
        if type(itemID) == "number" and type(book) == "table"
            and type(book.levels) == "table" and #book.levels > 0
            and type(book.at) == "number" then
            local age = GetTime() - book.at
            if age >= 0 and age <= SAVED_MAX_AGE then
                keep[itemID] = {
                    commodity = book.commodity and true or false,
                    unitBuyouts = forever,
                    levels = book.levels,
                    truncated = book.truncated and true or false,
                    at = now - age,
                }
            end
        end
    end

    -- Replace, do not merge: a book that was dropped must not come back.
    for itemID in pairs(store) do store[itemID] = nil end
    for itemID, book in pairs(keep) do store[itemID] = book end
end

--- Brings the last save's books back as books of that age.
function Price:Restore()
    local store = self:SavedStore()
    local now, uptime = time(), GetTime()

    for itemID, book in pairs(store) do
        if type(itemID) == "number" and type(book) == "table"
            and type(book.levels) == "table" and #book.levels > 0
            and type(book.at) == "number" then
            local age = now - book.at
            if age >= 0 and age <= SAVED_MAX_AGE then
                local levels = {}
                for _, level in ipairs(book.levels) do
                    if type(level) == "table" and (tonumber(level[1]) or 0) > 0
                        and (tonumber(level[2]) or 0) > 0 then
                        levels[#levels + 1] = level
                    end
                end
                -- A pre-fix multi-item search row has an ambiguous unit price.
                -- Re-scan that book without disturbing unrelated price history.
                if forever and not book.commodity and not book.unitBuyouts then
                    for _, level in ipairs(levels) do
                        if level[2] > 1 then levels = {} break end
                    end
                end
                if #levels > 0 then
                    table.sort(levels, function(a, b)
                        if a[1] == b[1] then return a[2] < b[2] end
                        return a[1] < b[1]
                    end)
                    self.books[itemID] = {
                        commodity = book.commodity and true or false,
                        levels = levels,
                        truncated = book.truncated and true or false,
                        at = uptime - age,
                    }
                end
            end
        end
    end
    self:Touch()
end

--- Cheapest unit price, or nil.
function Price:UnitPrice(itemID)
    local book = self:Known(itemID)
    if book then return book.levels[1][1] end
end

--- What buying `quantity` costs from the current listings.
-- @return cost, partial (true when the listings do not cover the quantity)
function Price:CostFor(itemID, quantity, auctionOnly)
    quantity = tonumber(quantity) or 0
    if quantity <= 0 then return nil end

    -- A material a vendor always sells is priced from that vendor: it is the
    -- shop the player will use for it, whatever the auction house asks.
    if not auctionOnly and ns.Vendor and ns.Vendor.UnitPrice then
        local unit, _, bundle, stock = ns.Vendor:UnitPrice(itemID)
        if unit and unit > 0 and stock ~= 0 then
            bundle = bundle or 1
            local units = math.ceil(quantity / bundle) * bundle
            return units * unit, stock ~= nil and units > stock
        end
    end

    local book = self:Known(itemID)
    if not book then return nil end

    local cash, covered, complete, last = ns.Market:Fill(book.levels, book.commodity, quantity)
    if not last then return nil end
    return cash + math.max(0, quantity - covered) * last, not complete
end

--- Is this priced by a vendor rather than by the auction house?
local function VendorPriced(itemID)
    if not (ns.Vendor and ns.Vendor.UnitPrice) then return false end
    local unit, _, _, stock = ns.Vendor:UnitPrice(itemID)
    return unit ~= nil and stock ~= 0
end

function Price:NeedsScan(itemIDs, saleIDs)
    for _, itemID in ipairs(itemIDs) do
        if itemID and not self:Fresh(itemID)
            and ((saleIDs and saleIDs[itemID]) or not VendorPriced(itemID)) then
            return true
        end
    end
    return false
end

--------------------------------------------------------------------------------
-- Scanning
--------------------------------------------------------------------------------

local function Sorts()
    local sorts = {}
    local price = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price
    if price ~= nil then
        sorts[1] = { sortOrder = price, reverseSort = false }
    end
    return sorts
end

function Price:Stop(reason)
    if self.ticker then
        pcall(function() self.ticker:Cancel() end)
    end
    self.ticker = nil
    self.waiting = nil
    self.scanning = false
    self.queue = {}
    if reason == "done" and ns.Auction and ns.Auction.activity and ns.Auction.activity.scanBlocked then
        ns.Auction:ClearActivity()
    end
    if reason == "done" and ns.Profit and ns.Profit.RememberScan then
        ns.Profit:RememberScan()
    end

    -- A finished scan can hand over to something that must not run while the
    -- auction house is still answering us (Auctionator's own search).
    local after = self.afterScan
    self.afterScan = nil
    if reason ~= "done" and ns.Market and ns.Market.CancelPendingSearch then
        ns.Market:CancelPendingSearch()
    end
    if reason == "done" and after then
        if C_Timer and C_Timer.After then
            C_Timer.After(0.05, after)
        else
            after()
        end
    end

    ns:RequestRefresh()
end

function Price:Scan(itemIDs, saleIDs)
    local queue, seen = {}, {}
    for _, itemID in ipairs(itemIDs) do
        -- A vendor can supply a reagent, but cannot set its auction sale price.
        if itemID and not seen[itemID] and ((saleIDs and saleIDs[itemID]) or not VendorPriced(itemID)) then
            seen[itemID] = true
            queue[#queue + 1] = itemID
        end
    end
    if #queue == 0 then return end

    -- A new scan replaces any prior offer and its status message.
    local auction = ns.Auction
    if auction then
        auction.quote = nil
        if not auction.pending and not auction.search and auction.ClearActivity then
            auction:ClearActivity()
        end
    end
    self.queue = queue
    self.scanID = (self.scanID or 0) + 1
    self.lastScanAt = GetTime()
    if not self.ticker and C_Timer and C_Timer.NewTicker then
        self.scanning = true
        self.ticker = C_Timer.NewTicker(0.2, function() Price:Tick() end)
    end
    self:Tick()
    ns:RequestRefresh()
end

--- Automatic scan when prices are missing or stale. Rate limited so a refresh
--- loop cannot turn into a search loop.
function Price:EnsureFor(itemIDs, saleIDs)
    if not (ns.Auction and ns.Auction:IsOpen()) then return end
    if self.ticker or ns.Auction.pending or (ns.Auction.PendingQuote and ns.Auction:PendingQuote()) then return end
    if (GetTime() - (self.lastScanAt or 0)) < SCAN_COOLDOWN then return end
    if self:NeedsScan(itemIDs, saleIDs) then
        self:Scan(itemIDs, saleIDs)
    end
end

function Price:Tick()
    if not (ns.Auction and ns.Auction:IsOpen()) then
        self:Stop("aborted")
        return
    end

    if self.waiting then
        if (GetTime() - self.waitingAt) > ITEM_TIMEOUT then
            -- No answer for this one: record an empty book so the scan moves on
            -- instead of retrying it forever.
            if not self.books[self.waiting] then
                self.books[self.waiting] = { commodity = false, levels = {}, at = GetTime() }
            end
            self.waiting = nil
        end
        return
    end

    if #self.queue == 0 then
        self:Stop("done")
        return
    end

    -- A search the player started by clicking a reagent takes priority, and a
    -- price quote in flight must not be interleaved with scans.
    if ns.Auction.search or ns.Auction.pending or (ns.Auction.PendingQuote and ns.Auction:PendingQuote()) then return end
    if ns.Auction:Throttled() then return end

    local itemID = table.remove(self.queue, 1)
    local key = select(2, ns.Auction:Describe(itemID))
    if not key then return end

    local ok = pcall(C_AuctionHouse.SendSearchQuery, key, Sorts(), false)
    if ok then
        self.waiting = itemID
        self.waitingAt = GetTime()
    end
end

--- Search event: fold the listings for the item being scanned into its book.
function Price:OnSearchResults(eventItemID, event)
    local itemID = self.waiting
    if not itemID then return end

    local id = type(eventItemID) == "table" and eventItemID.itemID or eventItemID
    if id and tonumber(id) and tonumber(id) ~= itemID then return end

    -- The event knows the result type even when item info is uncached.
    local commodity
    if event then
        commodity = event:match("^COMMODITY_") ~= nil
    else
        commodity = ns.Auction:Describe(itemID)
    end
    local levels = {}
    local truncated = false

    if commodity then
        local total = 0
        pcall(function() total = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0 end)
        local limit = math.min(total, MAX_ROWS)
        if limit <= 0 then limit = MAX_ROWS end
        local readRows = 0
        local byPrice = {}

        for index = 1, limit do
            local row
            pcall(function() row = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, index) end)
            -- The count can be a quantity on some builds rather than a row
            -- count; stop at the first missing row instead of probing forever.
            if not row then break end
            readRows = readRows + 1
            local unit, available = self:Listing(row, true)
            if unit then
                byPrice[unit] = (byPrice[unit] or 0) + available
            end
        end

        local prices = {}
        for unit in pairs(byPrice) do prices[#prices + 1] = unit end
        table.sort(prices)
        if #prices > MAX_LEVELS then truncated = true end
        for index = 1, math.min(#prices, MAX_LEVELS) do
            local unit = prices[index]
            levels[#levels + 1] = { unit, byPrice[unit] }
        end
        if readRows >= limit and (total > limit or total <= 0) then truncated = true end
    else
        local key = select(2, ns.Auction:Describe(itemID))
        local total = 0
        pcall(function() total = C_AuctionHouse.GetNumItemSearchResults(key) or 0 end)
        local limit = math.min(total, MAX_ROWS)
        if limit <= 0 then limit = MAX_ROWS end
        local readRows = 0

        for index = 1, limit do
            local row
            pcall(function() row = C_AuctionHouse.GetItemSearchResultInfo(key, index) end)
            if not row then break end
            readRows = readRows + 1
            local unit, quantity, buyout = self:Listing(row, false)
            if unit then
                levels[#levels + 1] = { unit, quantity, buyout }
            end
        end
        if readRows >= limit and (total > limit or total <= 0) then truncated = true end
        table.sort(levels, function(a, b)
            if a[1] ~= b[1] then return a[1] < b[1] end
            return a[2] < b[2]
        end)
        if #levels > MAX_LEVELS then
            truncated = true
            for i = #levels, MAX_LEVELS + 1, -1 do levels[i] = nil end
        end
    end

    self.books[itemID] = {
        commodity = commodity and true or false,
        levels = levels,
        at = GetTime(),
        truncated = truncated and true or false,
    }
    self:Touch()
    self.waiting = nil
    -- Keep a depth-aware history before the next scan can replace the book.
    if ns.Market and ns.Market.Capture then
        pcall(ns.Market.Capture, ns.Market, itemID, self.books[itemID])
    end
    -- One book at a time is written through, so nothing is lost if the client
    -- is closed without a clean logout.
    self:Save()
    -- The disenchant window prices its materials from these books, so it has
    -- to repaint as the answers arrive, not only when the bags change.
    if ns.Salvage and ns.Salvage.Refresh then ns.Salvage:Refresh() end
    ns:RequestRefresh()
end
