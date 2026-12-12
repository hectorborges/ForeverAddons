--[[--------------------------------------------------------------------------
Salvage Deals - the fast price scan.

The exact scan asks the auction house about one item at a time, and the client
throttles that to roughly one search a second: 552 materials cannot be priced
faster than several minutes that way.  The other door is the *browse* query the
Buy tab uses: it hands back listings a page at a time (RequestMoreBrowseResults
for the next page), so one pass can see a whole slice of the auction house.

One unfiltered browse - "everything, now" - is the wrong way to use it.  The
client builds and sorts the whole result list before the first page is even
shown, and an auction house with thousands of auctions freezes the frame while
it does.  So the pass asks for one class/subclass slice at a time (Trade Goods
alone is split into cloth, leather, metal, herbs, enchanting and so on), reads
that slice, and moves on: every query stays small enough for the client to
answer smoothly, and the frame never has to hold the whole auction house.

Two more things keep it gentle: the query is unsorted (sorting the entire slice
is what costs the server the most), and the pass reads new rows from the event
payload where the client provides one instead of copying the accumulated list
over and over.

The catch is what a browse row's price means.  A row carries a price and a
quantity, and depending on how the realm answers that price is either the whole
lot or the price of one item.  The vendor price settles it: nothing sits on the
auction house below what a vendor pays, so if reading a row's price as a lot
puts it under the item's vendor value, the realm is quoting per item.  That
vote is taken across the whole pass, not per row.

A browse pass also cannot prove an item is *absent*, only that this pass did not
see it - so anything the catalogue still needs is handed to the exact scan,
which then runs over that short list.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local FastScan = {}
ns.FastScan = FastScan

local PAGE_GAP = 0.15          -- between "more results" requests
local GROUP_GAP = 0.30         -- between two slices, so the client can breathe
local PAGE_LIMIT = 80          -- pages per slice
local ROW_LIMIT = 1500         -- listings per slice before moving on
local MAX_GROUPS = 40          -- slices per pass
local DEADLINE = 180           -- give up on a pass after this many seconds
local FIRST_ANSWER = 5         -- give up when the client says nothing at all
local STAGNANT_LIMIT = 10      -- pages in a row that add nothing
local STATE_GAP = 0.30         -- how often the footer is allowed to update

local scan = {
    running = false,
    token = 0,
    pages = 0,                 -- total pages this pass
    rows = 0,                  -- total listings harvested
    harvested = 0,             -- index into the client's browse list
    stagnant = 0,
    lastCount = -1,
    startedAt = 0,
    complete = false,
    truncated = false,
    answered = false,
    groups = {},
    groupIndex = 0,
    groupPages = 0,
    groupRows = 0,
    planned = 0,
    found = 0,
}

local levels = {}              -- [itemID] = { { price =, qty = }, ... }
local seenAuctions            -- auctionID -> true, so a repeated row cannot
                              -- inflate the depth of a price level
local wanted                 -- itemID -> true: the catalogue's price plan
local lastState = 0

local function api()
    return _G.C_AuctionHouse
end

local function now()
    return GetTime and GetTime() or 0
end

--- State updates are cheap, but they redraw the footer: keep them off the
--- per-row path.
local function fireState(force)
    local at = now()
    if not force and (at - lastState) < STATE_GAP then return end
    lastState = at
    ns.Events:Fire(ns.EVENT.SCAN_STATE, ns.Prices:State())
end

local function throttled()
    local ah = api()
    if ah and ah.IsThrottledMessageSystemReady then
        local ok, ready = pcall(ah.IsThrottledMessageSystemReady)
        return ok and not ready
    end
    return false
end

function FastScan:Available()
    local ah = api()
    return not not (ah and ah.SendBrowseQuery and ah.GetBrowseResults
        and ah.RequestMoreBrowseResults)
end

function FastScan:IsRunning()
    return scan.running
end

--- A browse pass was completed recently: skip straight to the exact scan,
--- which is what filling in the few missing items wants.
function FastScan:RecentlyBrowsed()
    local last = ns:DB().meta.lastBrowse
    return last ~= nil and last > 0 and (time() - last) < 600
end

function FastScan:State()
    return {
        running = scan.running,
        browse = true,
        pages = scan.pages,
        rows = scan.rows,
        total = scan.planned or 0,
        done = scan.found or 0,
        failed = 0,
        group = scan.groupIndex,
        groups = #scan.groups,
        startedAt = scan.startedAt,
    }
end

--------------------------------------------------------------------------------
-- Reading a browse row
--------------------------------------------------------------------------------

local function rowOf(entry)
    if type(entry) ~= "table" then return nil end
    if entry.containsOwnerItem or entry.containsAccountItem then return nil end

    local key = entry.itemKey
    local itemID = tonumber((type(key) == "table" and key.itemID) or entry.itemID)
    if not itemID then return nil end
    -- Only the catalogue's own materials are worth keeping: an auction house
    -- holds thousands of items this addon will never rank.
    if wanted and not wanted[itemID] then return nil end

    local price = tonumber(entry.minPrice) or tonumber(entry.buyoutAmount) or tonumber(entry.buyout)
    local qty = tonumber(entry.totalQuantity) or tonumber(entry.quantity) or tonumber(entry.count)
    if not price or price <= 0 then return nil end
    if not qty or qty <= 0 then qty = 1 end
    return itemID, price, qty
end

local function keep(entry)
    local itemID, price, qty = rowOf(entry)
    if not itemID then return false end
    local auctionID = tonumber(entry.auctionID)
    if auctionID then
        if seenAuctions[auctionID] then return false end
        seenAuctions[auctionID] = true
    end
    local book = levels[itemID]
    if not book then
        book = {}
        levels[itemID] = book
    end
    book[#book + 1] = { price = price, qty = qty }
    scan.rows = scan.rows + 1
    scan.groupRows = scan.groupRows + 1
    return true
end

--- Harvest what the client has.  `payload` is the added-rows list when the
--- client provides one, which avoids rebuilding the whole accumulated list on
--- every page.
local function harvest(payload)
    if type(payload) == "table" and type(payload[1]) == "table" then
        for index = 1, #payload do keep(payload[index]) end
        return
    end

    local ah = api()
    local list = (ah.GetBrowseResults and ah.GetBrowseResults()) or {}
    local count = #list
    -- If the client replaced its list for this query, start again; if it kept
    -- it and appended, skip what was already read.
    if count < scan.harvested then scan.harvested = 0 end
    for index = scan.harvested + 1, count do keep(list[index]) end
    scan.harvested = count
end

--- Is the row's price a lot price or a unit price?
-- Vote across every row in the pass: a lot price that lands below the item's
-- vendor value is impossible, so it must have been a unit price.
local function priceIsPerUnit()
    local perUnit, total = 0, 0
    for itemID, list in pairs(levels) do
        local item = ns:Item(itemID)
        local vendor = (item and item.vendorSell) or 0
        if vendor > 0 then
            for _, level in ipairs(list) do
                if level.qty > 1 then
                    if (level.price / level.qty) < vendor then
                        perUnit = perUnit + 1
                    else
                        total = total + 1
                    end
                end
            end
        end
    end
    return perUnit > total
end

--------------------------------------------------------------------------------
-- Slices of the auction house
--------------------------------------------------------------------------------

--- One group per class/subclass the catalogue actually needs.
local function buildGroups(plan)
    local groups, byKey = {}, {}
    for _, itemID in ipairs(plan) do
        local item = ns:Item(itemID)
        local classID = (item and item.classID) or 0
        local subID = (item and item.subclassID) or 0
        local key = classID * 1000 + subID
        local group = byKey[key]
        if not group then
            group = { classID = classID, subClassID = subID, ids = {} }
            byKey[key] = group
            groups[#groups + 1] = group
        end
        group.ids[#group.ids + 1] = itemID
    end
    -- Biggest slices first: the materials that most recipes use are priced
    -- earliest, so the window becomes useful while the pass is still running.
    table.sort(groups, function(a, b)
        if #a.ids ~= #b.ids then return #a.ids > #b.ids end
        if a.classID ~= b.classID then return a.classID < b.classID end
        return a.subClassID < b.subClassID
    end)
    return groups
end

local FinishPass, Pump

local function startGroup(index)
    local ah = api()
    local group = scan.groups[index]
    if not group then return FinishPass(false) end

    scan.groupIndex = index
    scan.groupPages, scan.groupRows = 0, 0
    scan.stagnant, scan.lastCount = 0, -1
    -- Whatever is already in the browse list belongs to an earlier query (or to
    -- the player's own search): read only what this query adds.
    scan.harvested = #((ah.GetBrowseResults and ah.GetBrowseResults()) or {})

    local query = {
        searchString = "",
        sorts = {},                -- sorting the slice is the expensive part
        filters = {},
        itemClassFilters = { { classID = group.classID, subClassID = group.subClassID } },
    }
    if not pcall(ah.SendBrowseQuery, query) then
        return FinishPass(false)
    end
    fireState(true)
end

local function nextGroup(complete)
    if not complete then scan.truncated = true end
    local index = scan.groupIndex + 1
    if index > #scan.groups or index > MAX_GROUPS then
        return FinishPass(true)
    end
    C_Timer.After(GROUP_GAP, function()
        if scan.running then startGroup(index) end
    end)
end

local function finishGroup(complete)
    if not scan.running then return end
    scan.pages = scan.pages + scan.groupPages
    nextGroup(complete)
end

FinishPass = function(fromGroups)
    if not scan.running then return end
    local token = scan.token
    scan.running = false
    scan.complete = fromGroups and not scan.truncated

    local perUnit = priceIsPerUnit()
    local plan = scan.plan or {}
    local stored, unseen = 0, {}

    for _, itemID in ipairs(plan) do
        local list = levels[itemID]
        if list and #list > 0 then
            local entries, units, cost = {}, 0, 0
            for _, level in ipairs(list) do
                local unit = perUnit and level.price or (level.price / level.qty)
                if unit > 0 then
                    entries[#entries + 1] = { price = unit, qty = level.qty }
                    units = units + level.qty
                    cost = cost + unit * level.qty
                end
            end
            if #entries > 0 then
                local record = ns.Prices.BuildLadder(entries, #entries, units, cost)
                record.complete = scan.complete
                record.source = "browse"
                record.at = time()
                ns.Prices:Set(itemID, record, "browse")
                stored = stored + 1
            end
        else
            unseen[#unseen + 1] = itemID
        end
    end

    -- Is the sweep believable as a picture of the whole auction house?  It has
    -- to have finished *and* found a sane share of the catalogue: a browse
    -- query that quietly only returns one class must not be read as "every
    -- herb is gone".
    local believable = scan.complete and stored >= math.floor(#plan * 0.4)

    if believable then
        -- The sweep saw everything, so a material it did not see is genuinely
        -- unlisted.  Keeping an old price for it would rank a deal that cannot
        -- be bought.
        for _, itemID in ipairs(unseen) do
            local record = ns.Prices:Get(itemID)
            if record and record.source ~= "browse" then
                ns:DB().prices[itemID] = nil
            end
        end
    end

    scan.found = stored
    scan.planned = #plan
    fireState(true)

    ns:DB().meta.scans = (ns:DB().meta.scans or 0) + 1
    ns:DB().meta.lastScan = time()
    ns:DB().meta.lastBrowse = time()

    if stored > 0 then
        ns:Notify(("Browsed the auction house: %d listing%s, %d material%s priced."):format(
            scan.rows, scan.rows == 1 and "" or "s",
            stored, stored == 1 and "" or "s"), "good")
    else
        ns:Notify("The browse pass found no listings - switching to the item-by-item scan.", "warn")
    end

    -- Anything the sweep did not price is left to the exact search, which is
    -- then working on a short list.
    local missing = {}
    if not believable then
        for _, itemID in ipairs(unseen) do
            if not ns.Prices:Get(itemID) then missing[#missing + 1] = itemID end
        end
    end
    if #missing > 0 and #missing <= 200 and ns.Prices:IsOpen() then
        C_Timer.After(0.2, function()
            if scan.token == token and not scan.running then
                ns.Prices:Enqueue(missing, "replace")
            end
        end)
    elseif #missing > 200 then
        ns:Notify(("%d materials were not in the sweep - press Scan prices again to price them one by one."):format(#missing), "warn")
    end
end

local function abandon(reason)
    if not scan.running then return end
    scan.running = false
    fireState(true)
    ns:Notify(reason, "warn")
    local plan = scan.plan or {}
    if #plan > 0 and ns.Prices:IsOpen() then
        ns.Prices:Enqueue(plan, "replace")
    end
end

Pump = function()
    if not scan.running then return end
    local ah = api()

    -- Results can land without an event on this client; read whatever this
    -- slice holds before deciding there is nothing new.
    harvest(nil)

    if (now() - scan.startedAt) > DEADLINE then
        return FinishPass(false)
    end

    -- The client drops browse requests while its throttle system is busy.
    if throttled() then
        C_Timer.After(0.5, function() if scan.running then Pump() end end)
        return
    end

    -- This slice is done when it is complete, or when it has grown too big to
    -- be worth holding: the rest of it is left to the exact scan.
    if ah.HasFullBrowseResults and ah.HasFullBrowseResults() then
        scan.answered = true
        return finishGroup(true)
    end
    if scan.groupPages >= PAGE_LIMIT or scan.groupRows >= ROW_LIMIT then
        return finishGroup(false)
    end

    local count = (ah.GetBrowseResults and #(ah.GetBrowseResults() or {})) or 0
    if count == scan.lastCount then
        scan.stagnant = scan.stagnant + 1
    else
        scan.stagnant = 0
        scan.lastCount = count
    end
    if scan.stagnant >= STAGNANT_LIMIT then
        return finishGroup(false)
    end

    scan.groupPages = scan.groupPages + 1
    local ok = pcall(ah.RequestMoreBrowseResults)
    fireState()
    if not ok then return abandon("The auction house stopped answering the browse request.") end

    -- A quiet client gets a little more room before the slice is cut short.
    local gap = PAGE_GAP * (1 + math.floor(scan.stagnant / 4))
    C_Timer.After(gap, function() if scan.running then Pump() end end)
end

--------------------------------------------------------------------------------
-- Start / stop
--------------------------------------------------------------------------------

function FastScan:Start(plan)
    if scan.running then return false end
    if not self:Available() then return false end
    if not ns.Prices:IsOpen() then return false end
    if type(plan) ~= "table" or #plan == 0 then return false end

    scan.token = scan.token + 1
    scan.running = true
    scan.pages, scan.rows = 0, 0
    scan.harvested = 0
    scan.stagnant, scan.lastCount = 0, -1
    scan.startedAt = now()
    scan.complete, scan.truncated = false, false
    scan.answered = false
    scan.plan = plan
    scan.planned = #plan
    scan.found = 0
    levels = {}
    seenAuctions = {}
    lastState = 0

    wanted = {}
    for _, itemID in ipairs(plan) do wanted[tonumber(itemID)] = true end
    scan.groups = buildGroups(plan)
    scan.groupIndex = 0

    if #scan.groups == 0 then
        scan.running = false
        return false
    end

    startGroup(1)
    if not scan.running then return false end

    ns:Notify(("Browsing the auction house in %d slice%s - the frame stays responsive."):format(
        #scan.groups, #scan.groups == 1 and "" or "s"), "info")

    local token = scan.token
    C_Timer.After(FIRST_ANSWER, function()
        -- "No listings" is an answer; "nothing at all" is not.  A slice that is
        -- simply empty must not be mistaken for a client that refuses to browse.
        if scan.running and scan.token == token and not scan.answered then
            abandon("The auction house did not answer the browse request - pricing item by item instead.")
        end
    end)
    C_Timer.After(PAGE_GAP, function() if scan.running and scan.token == token then Pump() end end)
    return true
end

function FastScan:Cancel()
    if not scan.running then return false end
    scan.running = false
    scan.token = scan.token + 1
    fireState(true)
    return true
end

function FastScan:Reset()
    scan.running = false
    scan.token = scan.token + 1
    levels, seenAuctions = {}, {}
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local driver = CreateFrame("Frame")
FastScan.driver = driver

local function register(event)
    pcall(driver.RegisterEvent, driver, event)
end

register("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
register("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
register("AUCTION_HOUSE_BROWSE_FAILURE")
register("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
register("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
register("AUCTION_HOUSE_CLOSED")

driver:SetScript("OnEvent", function(_, event, payload)
    if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        if not scan.running then return end
        scan.answered = true
        harvest(nil)
        fireState()
        if api().HasFullBrowseResults and api().HasFullBrowseResults() then
            finishGroup(true)
        end

    elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
        if not scan.running then return end
        scan.answered = true
        harvest(payload)
        fireState()

    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
        if scan.running then
            abandon("The auction house rejected the browse request - pricing item by item instead.")
        end

    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if scan.running then Pump() end

    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        -- The browse list simply does not advance; the stagnant guard ends the
        -- slice if this keeps happening.

    elseif event == "AUCTION_HOUSE_CLOSED" then
        if scan.running then
            scan.running = false
            fireState(true)
        end
    end
end)
