--[[--------------------------------------------------------------------------
Salvage Deals - the fast price scan.

The exact scan asks the auction house about one item at a time, and the client
throttles that to roughly one search a second: hundreds of items cannot be priced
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

Browse summaries give a minimum unit price and the total quantity of a key.
Only rows with a bare lot buyout need a conversion to a unit price.

Exact searches fill gaps in material prices and check any old quotes missed
by a partial sweep. A full exact scan is also available from /sd scan full.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local FastScan = {}
ns.FastScan = FastScan

local PAGE_GAP = 0.15          -- between "more results" requests
local GROUP_GAP = 0.30         -- between two slices, so the client can breathe
local PAGE_LIMIT = 80          -- pages per slice
local ROW_LIMIT = 1500         -- listings per slice before moving on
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
    -- Keep only the inputs and eligible outputs in this price plan.
    if wanted and not wanted[itemID] then return nil end

    local unit = tonumber(entry.unitPrice) or tonumber(entry.minPrice)
    local price = unit or tonumber(entry.buyoutAmount) or tonumber(entry.buyout)
    local qty = tonumber(entry.totalQuantity) or tonumber(entry.quantity) or tonumber(entry.count)
    if not price or price <= 0 then return nil end
    if not qty or qty <= 0 then qty = 1 end
    if not unit and qty > 1 then
        local item = ns:Item(itemID)
        local divided = price / qty
        if divided >= (item and item.vendorSell or 0) then price = divided end
    end
    return itemID, price, qty
end

local function keep(entry)
    local itemID, price, qty = rowOf(entry)
    if not itemID then return false end
    local auctionID = tonumber(entry.auctionID)
    if auctionID then
        if seenAuctions[auctionID] then return false end
        seenAuctions[auctionID] = true
    elseif entry.minPrice and entry.totalQuantity then
        -- An ADDED payload and the accumulated browse list can describe the
        -- same item key. Count that snapshot only once, including across slices.
        local key = type(entry.itemKey) == "table" and entry.itemKey or {}
        local id = table.concat({itemID, key.itemLevel or 0, key.itemSuffix or 0,
            key.battlePetSpeciesID or 0}, ":")
        if seenAuctions[id] then return false end
        seenAuctions[id] = true
    end
    local book = levels[itemID]
    if not book then
        book = {}
        levels[itemID] = book
    end
    book[#book + 1] = { price = price, qty = qty }
    if entry.minPrice and entry.totalQuantity and qty > 1 then book.summary = true end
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
        scan.harvested = scan.harvested + #payload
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

--------------------------------------------------------------------------------
-- Slices of the auction house
--------------------------------------------------------------------------------

--- One group per class/subclass the catalogue actually needs.
local function buildGroups(plan)
    local groups, byKey = {}, {}
    local materials = {}
    for _, id in ipairs(ns.Catalog:PricePlan(false, true)) do materials[id] = true end
    for _, itemID in ipairs(plan) do
        local item = ns:Item(itemID)
        local classID = (item and item.classID) or 0
        -- Bundled subclass numbers index our list of display names. Only a
        -- client subclass ID is valid in an auction filter.
        local subID = item and item.clientSubclassID
        local key = classID * 1000 + (subID or -1)
        local group = byKey[key]
        if not group then
            group = { classID = classID, subClassID = subID, ids = {}, materials = 0 }
            byKey[key] = group
            groups[#groups + 1] = group
        end
        group.ids[#group.ids + 1] = itemID
        if materials[itemID] then group.materials = group.materials + 1 end
    end
    -- Biggest slices first: the materials that most recipes use are priced
    -- earliest, so the window becomes useful while the pass is still running.
    table.sort(groups, function(a, b)
        if a.materials ~= b.materials then return a.materials > b.materials end
        if #a.ids ~= #b.ids then return #a.ids > #b.ids end
        if a.classID ~= b.classID then return a.classID < b.classID end
        return (a.subClassID or -1) < (b.subClassID or -1)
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
    -- Each query replaces its predecessor, even when the row counts match.
    scan.harvested = 0
    scan.betweenGroups = false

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

local function schedulePump(delay)
    local token, group = scan.token, scan.groupIndex
    scan.tick = (scan.tick or 0) + 1
    local tick = scan.tick
    C_Timer.After(delay, function()
        if scan.running and scan.token == token and scan.groupIndex == group and scan.tick == tick then
            Pump()
        end
    end)
end

local function nextGroup(complete)
    if not complete then scan.truncated = true end
    local index = scan.groupIndex + 1
    if index > #scan.groups then return FinishPass(true) end
    if now() - scan.startedAt > DEADLINE then return FinishPass(false) end
    local token = scan.token
    C_Timer.After(GROUP_GAP, function()
        if scan.running and scan.token == token then
            startGroup(index)
            schedulePump(PAGE_GAP)
        end
    end)
end

local function finishGroup(complete)
    if not scan.running or scan.betweenGroups then return end
    scan.betweenGroups = true
    scan.pages = scan.pages + scan.groupPages
    nextGroup(complete)
end

-- When most equipment isn't listed, avoid thousands of empty searches.
-- Recheck old prices that a partial browse couldn't safely invalidate.
local function exactFallback(ids)
    if #ids <= 200 then return ids end
    local materials, missing = {}, {}
    for _, id in ipairs(ns.Catalog:PricePlan(false, true)) do materials[id] = true end
    for _, id in ipairs(ids) do
        if materials[id] or ns.Prices:Get(id) then missing[#missing + 1] = id end
    end
    if #missing < #ids then
        ns:Notify(("Checking %d material and cached item prices. Use /sd scan full to check all outputs."):format(#missing), "info")
    end
    return missing
end

FinishPass = function(fromGroups)
    if not scan.running then return end
    local token = scan.token
    scan.running = false
    scan.complete = fromGroups and not scan.truncated

    local plan = scan.plan or {}
    local stored, unseen = 0, {}

    for _, itemID in ipairs(plan) do
        local list = levels[itemID]
        if list and #list > 0 then
            local entries, units, cost = {}, 0, 0
            for _, level in ipairs(list) do
                local unit = level.price
                if unit > 0 then
                    entries[#entries + 1] = { price = unit, qty = level.qty }
                    units = units + level.qty
                    cost = cost + unit * level.qty
                end
            end
            if #entries > 0 then
                local record = ns.Prices.BuildLadder(entries, #entries, units, cost)
                record.complete = scan.complete
                record.summary = list.summary or false
                record.source = "browse"
                record.at = time()
                local prior = ns.Prices:Get(itemID)
                -- Keep recent depth only if the fresh minimum still agrees.
                -- A cheaper listing can turn a previously hidden item into a deal.
                if not (record.summary and prior and prior.low == record.low and prior.complete and not prior.summary
                    and prior.source ~= "browse" and (ns.Prices:Age(itemID) or math.huge) <= 600) then
                    ns.Prices:Set(itemID, record, "browse")
                end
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
    local believable = scan.complete and stored >= math.ceil(#plan * 0.4)

    if believable then
        -- The sweep saw everything, so a material it did not see is genuinely
        -- unlisted.  Keeping an old price for it would rank a deal that cannot
        -- be bought.
        for _, itemID in ipairs(unseen) do
            local record = ns.Prices:Get(itemID)
            if record then
                ns:DB().prices[itemID] = nil
                ns.Events:Fire(ns.EVENT.PRICES_UPDATED, itemID)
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
        ns:Notify(("Browsed the auction house: %d listing%s, %d item%s priced."):format(
            scan.rows, scan.rows == 1 and "" or "s",
            stored, stored == 1 and "" or "s"), "good")
    else
        ns:Notify("The browse pass found no listings - switching to the item-by-item scan.", "warn")
    end

    local missing = exactFallback(unseen)
    if #missing > 0 and ns.Prices:IsOpen() then
        C_Timer.After(0.2, function()
            if scan.token == token and not scan.running then
                ns.Prices:Enqueue(missing, "replace", stored)
            end
        end)
    end
end

local function abandon(reason)
    if not scan.running then return end
    scan.running = false
    fireState(true)
    ns:Notify(reason, "warn")
    local plan = exactFallback(scan.plan or {})
    if #plan > 0 and ns.Prices:IsOpen() then
        ns.Prices:Enqueue(plan, "replace")
    end
end

Pump = function()
    if not scan.running or scan.betweenGroups then return end
    local ah = api()

    -- Results can land without an event on this client; read whatever this
    -- slice holds before deciding there is nothing new.
    harvest(nil)

    if (now() - scan.startedAt) > DEADLINE then
        return FinishPass(false)
    end

    -- The client drops browse requests while its throttle system is busy.
    if throttled() then
        schedulePump(0.5)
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
    schedulePump(gap)
end

--------------------------------------------------------------------------------
-- Start / stop
--------------------------------------------------------------------------------

function FastScan:Start(plan)
    if scan.running then return false end
    if not self:Available() then return false end
    if not ns.Prices:IsOpen() then return false end
    if type(plan) ~= "table" or #plan == 0 then return false end

    ns.Prices.generation = (ns.Prices.generation or 0) + 1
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
    schedulePump(PAGE_GAP)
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
