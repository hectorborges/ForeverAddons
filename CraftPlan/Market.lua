--[[----------------------------------------------------------------------------
CraftPlan - market.

The panel has always been able to say "the shortfall costs 3g 10s".  That is a
price, but it is not an explanation: a cheap 1-unit listing can make the number
look good, a single reagent can be the whole reason a recipe is expensive, and
the auction house has no memory of what "normal" is.

This module keeps the missing pieces:

  * a depth-aware cost, worked out from the same cheapest-first book the panel
    already uses, so "15 x Jade" means the 15 units that would actually be
    bought, not "15 times the cheapest single unit";
  * a per-item history, sampled from every scan, so a current price can be
    compared with what that reagent usually costs;
  * a lowball test that notices when the first few units are far cheaper than
    the rest of the market and tells the player what the rest of the purchase
    will really average;
  * a purchase hook that removes bought units from the live book, so the next
    price shown is the price after the cheap units are gone;
  * a bridge to Auctionator's public MultiSearch API, so the same click that
    prices the plan can also open all of the reagents in Auctionator's shopping
    tab.

Everything here is optional: if a book, a history, Auctionator or the auction
house is missing, the caller gets less information rather than a wrong number.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Market = {}
ns.Market = Market

local DAY_SECONDS = 86400
local KEEP_DAYS = 21          -- daily history kept per reagent
local BASELINE_DAYS = 14      -- days used for "normal"
local CAPTURE_COOLDOWN = 20   -- do not count the same scan twice
local BANDS = { 1, 10, 50, 200, 500, 1000, 2000 }

-- Buy timing.  One timed sample per reagent per hour, so "when is this cheap"
-- can be answered without keeping every scan the client ever made.
local SAMPLE_KEEP_DAYS = 14   -- timed samples kept per reagent
local SAMPLE_CAP = 400        -- hard cap, for a session that scans very often
local SAMPLE_BAND = 10        -- a ten-unit buy is the reference price
local TIMING_WINDOW = 3       -- longest recommended window, in hours
local TIMING_MIN_SCANS = 6    -- fewer scans than this is not called a window
local TIMING_MIN_DAYS = 2     -- ... and neither is a single day
local TIMING_MIN_EFFECT = 0.02
local TREND_DAYS = 14         -- market days drawn in the cost trend
local TREND_MIN_COVERAGE = 0.5

local HOURS_PER_DAY = 24
local DAY_SHORT = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
local DAY_LONG = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday",
    "Friday", "Saturday" }
local MONTH_SHORT = { "Jan", "Feb", "Mar", "Apr", "May", "Jun",
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local GRADE_WORDS = {
    none = "not enough data",
    unclear = "no clear pattern",
    rough = "rough guess",
    fair = "fair guess",
    good = "good guess",
}

local COLOR_HIGH = { 0.98, 0.42, 0.38 }
local COLOR_LOW = { 0.42, 0.91, 0.55 }
local COLOR_AMBER = { 1.0, 0.78, 0.28 }
local COLOR_DIM = { 0.62, 0.62, 0.66 }
local COLOR_TEXT = { 1, 0.92, 0.78 }
local COLOR_CYAN = { 0.45, 0.86, 1.0 }

Market.BANDS = BANDS
Market.COLOR_HIGH = COLOR_HIGH
Market.COLOR_LOW = COLOR_LOW
Market.COLOR_AMBER = COLOR_AMBER
Market.COLOR_DIM = COLOR_DIM
Market.DAY_SHORT = DAY_SHORT
Market.DAY_LONG = DAY_LONG
Market.GRADE_WORDS = GRADE_WORDS
Market.SAMPLE_BAND = SAMPLE_BAND

local function FactionKey()
    local faction
    if UnitFactionGroup then
        local ok, value = pcall(UnitFactionGroup, "player")
        if ok then faction = value end
    end
    if type(faction) ~= "string" or faction == "" then return "unknown" end
    return faction
end

local function Today()
    return math.floor(time() / DAY_SECONDS)
end

local function Round(value)
    return math.floor((tonumber(value) or 0) + 0.5)
end

local function Clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

local function Median(values)
    local count = #values
    if count == 0 then return nil end
    local copy = {}
    for index = 1, count do copy[index] = values[index] end
    table.sort(copy)
    if count % 2 == 1 then
        return copy[(count + 1) / 2]
    end
    return (copy[count / 2] + copy[count / 2 + 1]) / 2
end

local function Percentile(values, fraction)
    local count = #values
    if count == 0 then return nil end
    local copy = {}
    for index = 1, count do copy[index] = values[index] end
    table.sort(copy)
    local position = (count - 1) * fraction + 1
    local lower = math.floor(position)
    local upper = math.ceil(position)
    if lower == upper then return copy[lower] end
    local weight = position - lower
    return copy[lower] * (1 - weight) + copy[upper] * weight
end

--------------------------------------------------------------------------------
-- Small formatters (the panel's ns:Money carries coin textures; columns and
-- one-line summaries read better as plain text)
--------------------------------------------------------------------------------

function Market:Money(value)
    value = math.max(0, math.floor((tonumber(value) or 0) + 1e-7))
    local gold = math.floor(value / 10000)
    local silver = math.floor((value % 10000) / 100)
    local copper = value % 100
    if gold > 0 then
        return ("%dg %ds"):format(gold, silver)
    end
    if silver > 0 then
        return ("%ds %dc"):format(silver, copper)
    end
    return ("%dc"):format(copper)
end

function Market:DeltaText(delta, approximate)
    if type(delta) ~= "number" then return nil end
    local percent = Round(delta * 100)
    percent = Clamp(percent, -999, 999)
    local sign = percent > 0 and "+" or ""
    return ("%s%s%d%%"):format(approximate and "~" or "", sign, percent)
end

function Market:DeltaColor(delta)
    if type(delta) ~= "number" then return COLOR_DIM end
    if delta >= 0.05 then return COLOR_HIGH end
    if delta <= -0.05 then return COLOR_LOW end
    return COLOR_AMBER
end

function Market:ShortName(name, limit)
    name = tostring(name or "?")
    limit = limit or 14
    if #name <= limit then return name end
    return name:sub(1, limit - 1) .. "."
end

--------------------------------------------------------------------------------
-- Saved history
--
-- One bucket per reagent per day.  Each bucket stores a count and a sum for a
-- few reference quantities, so the daily mean can be recovered without keeping
-- every scan.  A "normal" price is the median of those daily means: one strange
-- afternoon cannot move it the way a simple average would.
--------------------------------------------------------------------------------

function Market:Store()
    local db = ns:DB()
    if type(db.market) ~= "table" then
        db.market = { version = 2, factions = {} }
    end
    local market = db.market
    if type(market.factions) ~= "table" then market.factions = {} end
    if (tonumber(market.version) or 0) < 2 then market.version = 2 end

    local key = FactionKey()
    local store = market.factions[key]
    if type(store) ~= "table" then
        store = { items = {} }
        market.factions[key] = store
    end
    if type(store.items) ~= "table" then store.items = {} end
    return store
end

function Market:Item(itemID, create)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    local store = self:Store()
    local item = store.items[itemID]
    if type(item) ~= "table" and create then
        item = { days = {}, hours = {}, scans = 0 }
        store.items[itemID] = item
    end
    if type(item) == "table" then
        if type(item.days) ~= "table" then item.days = {} end
        if type(item.hours) ~= "table" then item.hours = {} end
    end
    return item
end

function Market:Clear()
    local db = ns:DB()
    db.market = { version = 2, factions = {} }
    self.timingCache = {}
    self.pendingTerms = nil
    if ns.Price then ns.Price.afterScan = nil end
    ns:Print("Market history cleared, including buy timing.")
    ns:RequestRefresh()
end

--- Drop history that is older than the comparison window, for one reagent.
function Market:PruneItem(item, now)
    if type(item) ~= "table" then return end
    local cutoff = Today() - KEEP_DAYS
    if type(item.days) == "table" then
        for day in pairs(item.days) do
            if type(day) == "number" and day < cutoff then
                item.days[day] = nil
            end
        end
    end
    self:PruneSamples(item, now)
end

function Market:PruneSamples(item, now)
    if type(item) ~= "table" or type(item.hours) ~= "table" then return end
    local cutoff = math.floor((tonumber(now) or time()) / 3600)
        - SAMPLE_KEEP_DAYS * HOURS_PER_DAY
    local index = 1
    while index <= #item.hours do
        local sample = item.hours[index]
        if type(sample) ~= "table" or (tonumber(sample[1]) or 0) < cutoff then
            table.remove(item.hours, index)
        else
            index = index + 1
        end
    end
    while #item.hours > SAMPLE_CAP do table.remove(item.hours, 1) end
end

function Market:Prune()
    local market = ns:DB().market
    if type(market) ~= "table" or type(market.factions) ~= "table" then return end
    -- The per-item timing answers are rebuilt from the samples; drop them with
    -- the history they described rather than keeping stale tables around.
    self.timingCache = {}
    local stale = time() - KEEP_DAYS * 3 * DAY_SECONDS
    for _, store in pairs(market.factions) do
        if type(store) == "table" and type(store.items) == "table" then
            for itemID, item in pairs(store.items) do
                if type(item) == "table" then
                    self:PruneItem(item)
                    local noDays = type(item.days) ~= "table" or next(item.days) == nil
                    local noSamples = type(item.hours) ~= "table" or #item.hours == 0
                    if noDays and noSamples and (item.updated or 0) < stale then
                        store.items[itemID] = nil
                    end
                end
            end
        end
    end
end

--- Cost of exactly `want` units from a book, cheapest first.
-- Pass a cursor when quoting progressively larger quantities from one book.
-- It remembers only fully crossed levels, so a partial final stack is repriced.
-- @return cost, covered units, complete, unit price of the last unit taken
function Market:Fill(levels, commodity, want, cursor)
    want = math.max(0, math.floor(tonumber(want) or 0))
    if want == 0 then return 0, 0, true, nil end

    local first, cost, covered, lastUnit = 1, 0, 0, nil
    if cursor and cursor.covered and cursor.covered < want then
        first, cost, covered, lastUnit = cursor.first, cursor.cost, cursor.covered, cursor.lastUnit
    end
    local remaining = want - covered
    for index = first, #(levels or {}) do
        local level = levels[index]
        local unit = tonumber(level[1])
        local quantity = tonumber(level[2]) or 0
        if unit and unit > 0 and quantity > 0 then
            if level.bundle then
                -- Merchant offers repeat in bundles. Buy the last bundle whole
                -- and leave any unused units in inventory.
                local take = math.min(quantity, math.ceil(remaining / level.bundle) * level.bundle)
                cost = cost + take * unit
                covered = covered + take
                remaining = remaining - take
                lastUnit = unit
            elseif commodity and not level.whole then
                local take = math.min(remaining, quantity)
                cost = cost + take * unit
                covered = covered + take
                remaining = remaining - take
                lastUnit = unit
            else
                -- Whole stacks: the stack's own buyout is what gets paid.  The
                -- extra units are still the player's, so they count as covered.
                local stackCost = tonumber(level[3]) or unit * quantity
                cost = cost + stackCost
                covered = covered + quantity
                remaining = remaining - quantity
                lastUnit = unit
            end
            if remaining <= 0 then break end
            if cursor then
                cursor.first, cursor.cost = index + 1, cost
                cursor.covered, cursor.lastUnit = covered, lastUnit
            end
        end
    end

    return cost, covered, remaining <= 0, lastUnit
end

function Market:Depth(levels)
    local depth = 0
    for _, level in ipairs(levels or {}) do
        depth = depth + (tonumber(level[2]) or 0)
    end
    return depth
end

--- The book a bill entry is really bought from.
-- A slot may accept any of several interchangeable items, so a purchase can mix
-- them. Preserve the indivisible lots when mixing different listing types.
function Market:BookFor(entry)
    if type(entry) ~= "table" then return nil end
    local ids = entry.itemIDs
    if type(ids) ~= "table" or #ids == 0 then ids = { entry.itemID } end
    if not ns.Price or not ns.Price.Known then return nil end

    local books, seen = {}, {}
    for _, itemID in ipairs(ids) do
        if itemID and not seen[itemID] then
            seen[itemID] = true
            local book
            if ns.Vendor and ns.Vendor.UnitPrice then
                local unit, exact, bundle, stock = ns.Vendor:UnitPrice(itemID)
                if unit and unit > 0 and stock ~= 0 then
                    book = { vendor = true, estimated = not exact, commodity = true,
                        levels = { { unit, stock or math.huge, bundle = bundle or 1 } } }
                end
            end
            book = book or ns.Price:Known(itemID)
            if book and type(book.levels) == "table" and #book.levels > 0 then
                books[#books + 1] = book
            end
        end
    end
    if #books == 0 then return nil end
    if #books == 1 then return books[1] end

    local levels, truncated, vendor, estimated = {}, false, false, false
    for _, book in ipairs(books) do
        for _, level in ipairs(book.levels) do
            levels[#levels + 1] = book.commodity and level
                or { level[1], level[2], level[3], whole = true }
        end
        vendor = vendor or book.vendor
        estimated = estimated or book.estimated
        truncated = truncated or book.truncated and true or false
    end
    table.sort(levels, function(left, right)
        if left[1] ~= right[1] then return left[1] < right[1] end
        return (left[2] or 0) < (right[2] or 0)
    end)
    return {
        commodity = true,
        vendor = vendor,
        estimated = estimated,
        levels = levels,
        truncated = truncated,
        merged = true,
    }
end

--- Daily mean unit price for `quantity`, interpolated between the stored bands.
local function BucketPrice(bucket, quantity)
    if type(bucket) ~= "table" then return nil end

    -- A day when the market only held a handful of units cannot say what a
    -- larger purchase normally costs; its cheapest band would bias the normal
    -- price downwards.
    if type(bucket.depthcount) == "number" and bucket.depthcount > 0
        and type(bucket.depthsum) == "number" then
        local averageDepth = bucket.depthsum / bucket.depthcount
        if quantity > averageDepth then return nil end
    end

    local means = {}
    for _, band in ipairs(BANDS) do
        local count = bucket["c" .. band]
        local sum = bucket["s" .. band]
        if type(count) == "number" and count > 0 and type(sum) == "number" then
            means[#means + 1] = { band = band, value = sum / count }
        end
    end
    if #means == 0 then return nil end

    if quantity <= means[1].band then return means[1].value end
    for index = 1, #means - 1 do
        local lower, upper = means[index], means[index + 1]
        if quantity <= upper.band then
            local span = upper.band - lower.band
            if span <= 0 then return lower.value end
            local weight = (quantity - lower.band) / span
            return lower.value * (1 - weight) + upper.value * weight
        end
    end
    return means[#means].value
end

--- The normal price for `quantity`, its confidence, and its typical range.
-- @return unit price, days of history, last update time, p25, p75, freshOnly
function Market:Baseline(itemID, quantity)
    local item = self:Item(itemID, false)
    if not item then return nil end

    local day = Today()
    local values = {}
    for offset = BASELINE_DAYS, 1, -1 do
        local value = BucketPrice(item.days[day - offset], quantity)
        if value then values[#values + 1] = value end
    end

    local freshOnly = false
    if #values == 0 then
        -- A brand-new reagent has no yesterday.  Today's own mean is still a
        -- better reference than nothing, but it is marked as weak.
        local value = BucketPrice(item.days[day], quantity)
        if value then
            values[1] = value
            freshOnly = true
        end
    end
    if #values == 0 then return nil end

    return Median(values), #values, item.updated, Percentile(values, 0.25),
        Percentile(values, 0.75), freshOnly
end

--- The price at the depth the player is actually asking for.  This is the
-- fallback reference when there is no history yet: it is not "normal over
-- time", but it is the market's own core price rather than a 1-unit teaser.
function Market:CorePrice(levels, needed)
    local depth = self:Depth(levels)
    if depth <= 0 then return nil, 0 end

    local probe = math.min(depth, math.max(needed or 1, 10))
    local seen = 0
    for _, level in ipairs(levels) do
        seen = seen + (tonumber(level[2]) or 0)
        if seen >= probe then return tonumber(level[1]), depth end
    end
    return tonumber(levels[#levels] and levels[#levels][1]), depth
end

--- Notice a cheap leading lot that is too small to be the real price.
function Market:ThinInfo(row, levels, needed)
    needed = math.max(1, tonumber(needed) or 1)
    local cheapest = tonumber(levels[1] and levels[1][1]) or 0
    local core = self:CorePrice(levels, needed) or cheapest
    local depth = self:Depth(levels)

    -- Callers normally pass an already-computed average, but the lowball test
    -- is useful on its own too.
    local average = row.avg
    if not average then
        local cost, covered = self:Fill(levels, row.commodity ~= false, needed)
        if covered > 0 then average = cost / covered end
    end

    row.cheapest = cheapest
    row.depth = depth
    row.listings = #levels
    row.corePrice = core
    row.gap = cheapest > 0 and (core / cheapest - 1) or 0
    row.partial = depth < needed

    -- A "teaser" is a run of tiny listings at the front of the book that are
    -- clearly below the price the rest of the purchase will pay.
    local small = math.max(2, math.ceil(needed * 0.05))
    local teaserUnits, teaserCost = 0, 0
    for _, level in ipairs(levels) do
        local unit = tonumber(level[1]) or 0
        local quantity = tonumber(level[2]) or 0
        if quantity > 0 and quantity <= small and unit > 0 and unit < core * 0.92
            and teaserUnits < needed then
            teaserUnits = teaserUnits + quantity
            teaserCost = teaserCost + unit * quantity
        else
            break
        end
    end

    row.teaserUnits = teaserUnits
    row.teaserAvg = teaserUnits > 0 and (teaserCost / teaserUnits) or nil
    row.lowball = teaserUnits > 0 and row.gap >= 0.08
        and average and average > cheapest * 1.03
    row.thin = row.lowball or row.partial
    row.fillVsCheapest = average and cheapest > 0 and (average / cheapest - 1) or nil
end

--------------------------------------------------------------------------------
-- Recording a scan
--------------------------------------------------------------------------------

function Market:Capture(itemID, book)
    if type(book) ~= "table" or type(book.levels) ~= "table" or #book.levels == 0 then
        return
    end

    local item = self:Item(itemID, true)
    if not item then return end

    -- A book is stamped with GetTime() when it is written; the same book must
    -- not be counted again just because a redraw asked for it.
    if item.lastBookAt and book.at and item.lastBookAt == book.at then return end
    if item.lastCapture and (time() - item.lastCapture) < CAPTURE_COOLDOWN then
        return
    end
    item.lastBookAt = book.at
    item.lastCapture = time()

    local day = Today()
    local bucket = item.days[day]
    if type(bucket) ~= "table" then
        bucket = {}
        item.days[day] = bucket
    end
    bucket.n = (bucket.n or 0) + 1

    for _, band in ipairs(BANDS) do
        local cost, covered, complete = self:Fill(book.levels, book.commodity, band)
        if complete and covered >= band and cost > 0 then
            bucket["s" .. band] = (bucket["s" .. band] or 0) + cost / covered
            bucket["c" .. band] = (bucket["c" .. band] or 0) + 1
        end
    end

    local cheapest = tonumber(book.levels[1][1]) or 0
    if cheapest > 0 then
        bucket.minsum = (bucket.minsum or 0) + cheapest
        bucket.mincount = (bucket.mincount or 0) + 1
    end

    local depth = self:Depth(book.levels)
    if depth > 0 then
        bucket.depthsum = (bucket.depthsum or 0) + depth
        bucket.depthcount = (bucket.depthcount or 0) + 1
    end

    -- A timed sample for "when is it cheap".  The daily bucket above cannot say
    -- what hour of the day its mean came from, so a window could never be
    -- recovered from it later.  One sample per reagent per hour is enough: it
    -- is averaged in place when a second scan lands in the same hour.
    local spotCost, spotCovered, spotComplete =
        self:Fill(book.levels, book.commodity, SAMPLE_BAND)
    if spotComplete and spotCovered > 0 and spotCost > 0 then
        self:RecordSample(item, spotCost / spotCovered)
    end

    item.updated = time()
    item.scans = (item.scans or 0) + 1
    item.lastDepth = depth
    item.lastCheapest = cheapest

    self:PruneItem(item)
end

-- Remove purchased units from both the live and restored book until rescan.
function Market:OnPurchase(itemID, quantity)
    itemID, quantity = tonumber(itemID), tonumber(quantity)
    if not itemID or not quantity or quantity <= 0 then return end

    local book = ns.Price and ns.Price:Known(itemID)
    if not book or not book.commodity or type(book.levels) ~= "table" then return end

    local remaining = quantity
    local levels = {}
    for _, level in ipairs(book.levels) do
        local unit = tonumber(level[1]) or 0
        local available = tonumber(level[2]) or 0
        if remaining > 0 and available > 0 then
            if available <= remaining then
                remaining = remaining - available
            else
                levels[#levels + 1] = { unit, available - remaining, level[3] }
                remaining = 0
            end
        else
            levels[#levels + 1] = level
        end
    end
    book.levels = levels
    book.adjusted = (book.adjusted or 0) + quantity
    book.adjustedAt = time()
    if ns.Price and ns.Price.Touch then ns.Price:Touch() end
    -- Reloading must not put the cheapest units we just bought back on sale.
    if ns.Price and ns.Price.Save then ns.Price:Save() end

    self.lastPurchase = { itemID = itemID, quantity = quantity, at = time() }
    ns:RequestRefresh()
end

--------------------------------------------------------------------------------
-- Buy timing
--
-- A normal price answers "is 3g expensive?".  It cannot answer "should I wait
-- until Saturday?", because a daily mean has forgotten what hour of the day it
-- was taken.  Every scan therefore also leaves a timed sample: one per reagent
-- per hour, holding the hour of day, the day of week and the price of a
-- ten-unit buy.  The daily means stay exactly as they are, for "normal"; these
-- samples are only ever used to compare hours and weekdays with each other.
--
-- Everything here is deliberately conservative.  Six scans on one evening are
-- not a pattern, so a difference has to clear both a floor and the spread
-- between reagents before it is called a guess - and the guess is graded so the
-- window can say how much data stands behind it.
--------------------------------------------------------------------------------

--- Whole days since the epoch for a calendar date (used for the local day).
local function DayIndex(year, month, day)
    year, month, day = tonumber(year), tonumber(month), tonumber(day)
    if not (year and month and day) then return nil end
    if month <= 2 then year = year - 1 end
    local era = math.floor(year / 400)
    local yoe = year - era * 400
    local adjusted = month + (month > 2 and -3 or 9)
    local doy = math.floor((153 * adjusted + 2) / 5) + day - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

--- Hour of day (0-23) and day of week (1-7, 1 = Sunday) of a timestamp.
-- The player's own clock is used: "buy at 03:00" has to be an hour they can see.
-- The local day is returned too, because a US evening is already the next UTC
-- day: counting UTC days would double the apparent history of an evening
-- player and make the guess look better than it is.
local function Clock(now)
    now = tonumber(now) or time()
    if type(date) == "function" then
        local ok, value = pcall(date, "*t", now)
        if ok and type(value) == "table" and tonumber(value.hour) then
            local weekday = math.floor(tonumber(value.wday) or 1)
            if weekday < 1 or weekday > 7 then weekday = 1 end
            return math.floor(tonumber(value.hour)) % HOURS_PER_DAY, weekday,
                DayIndex(value.year, value.month, value.day)
        end
    end
    local day = math.floor(now / DAY_SECONDS)
    if type(GetGameTime) == "function" then
        local ok, hour = pcall(GetGameTime)
        if ok and tonumber(hour) then
            return math.floor(tonumber(hour)) % HOURS_PER_DAY,
                math.floor(math.fmod(day + 4, 7)) + 1, day
        end
    end
    return math.floor(now / 3600) % HOURS_PER_DAY,
        math.floor(math.fmod(day + 4, 7)) + 1, day
end

--- "2 Dec" for a market day (whole days since the epoch, server time).
local function DayLabel(day)
    day = math.floor(tonumber(day) or 0)
    local z = day + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524)
        - math.floor(doe / 146096)) / 365)
    local year = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local dayOfMonth = doy - math.floor((153 * mp + 2) / 5) + 1
    local month = mp + (mp < 10 and 3 or -9)
    if month <= 2 then year = year + 1 end
    return ("%d %s"):format(dayOfMonth, MONTH_SHORT[month] or "?")
end

Market.DayLabel = DayLabel

local function CountKeys(map)
    local count = 0
    for _ in pairs(map or {}) do count = count + 1 end
    return count
end

local function WeightedMean(values, weights)
    local sum, total = 0, 0
    for index = 1, #values do
        local weight = weights[index] or 0
        sum = sum + values[index] * weight
        total = total + weight
    end
    if total <= 0 then return nil end
    return sum / total
end

local function WeightedSpread(values, weights, mean)
    local sum, total = 0, 0
    for index = 1, #values do
        local weight = weights[index] or 0
        local delta = values[index] - mean
        sum = sum + delta * delta * weight
        total = total + weight
    end
    if total <= 0 then return 0 end
    return math.sqrt(sum / total)
end

--- How much credit a difference has earned.
-- No guess without a few scans on more than one day; no guess when the
-- difference is smaller than the spread between reagents; otherwise the grade
-- says how much history stands behind it.
local function Grade(effect, se, scans, days, coverage, items)
    effect = tonumber(effect)
    if not effect then return "none" end
    if (tonumber(coverage) or 0) < 0.5 then return "none" end
    if (tonumber(scans) or 0) < TIMING_MIN_SCANS
        or (tonumber(days) or 0) < TIMING_MIN_DAYS then
        return "none"
    end
    local threshold = TIMING_MIN_EFFECT
    if se and se > 0 then threshold = math.max(threshold, 1.5 * se) end
    if effect > -threshold then return "unclear" end
    if days < 3 or scans < 12 then return "rough" end
    if days < 6 or scans < 30 or (tonumber(items) or 0) < 2 then return "fair" end
    return "good"
end

Market.Grade = Grade

--- Add one timed observation, averaging into the current hour if there is one.
function Market:RecordSample(item, price, now)
    if type(item) ~= "table" then return end
    price = tonumber(price)
    if not price or price <= 0 then return end
    if type(item.hours) ~= "table" then item.hours = {} end

    now = tonumber(now) or time()
    local index = math.floor(now / 3600)
    local samples = item.hours
    local last = samples[#samples]

    if last and tonumber(last[1]) == index then
        local count = (tonumber(last[5]) or 0) + 1
        local mean = tonumber(last[4]) or price
        last[5] = count
        last[4] = mean + (price - mean) / count
    else
        local hour, weekday, localDay = Clock(now)
        samples[#samples + 1] = { index, hour, weekday, price, 1, localDay }
    end

    local cutoff = index - SAMPLE_KEEP_DAYS * HOURS_PER_DAY
    while samples[1] and (tonumber(samples[1][1]) or 0) < cutoff do
        table.remove(samples, 1)
    end
    while #samples > SAMPLE_CAP do table.remove(samples, 1) end
end

--- Timed samples of one reagent, normalised and with their day resolved.
local function SamplesOf(item)
    local list = {}
    if type(item) ~= "table" or type(item.hours) ~= "table" then return list end
    for _, sample in ipairs(item.hours) do
        if type(sample) == "table" then
            local index = tonumber(sample[1])
            local price = tonumber(sample[4])
            if index and price and price > 0 then
                list[#list + 1] = {
                    index = index,
                    hour = math.floor(tonumber(sample[2]) or 0) % HOURS_PER_DAY,
                    weekday = math.floor(tonumber(sample[3]) or 1),
                    price = price,
                    n = math.max(1, tonumber(sample[5]) or 1),
                    -- Older samples have no local day; their UTC hour bucket is
                    -- the closest thing to one.
                    day = tonumber(sample[6]) or math.floor(index / HOURS_PER_DAY),
                }
            end
        end
    end
    return list
end

--- The best contiguous window of measured cells.
-- A window never spans an hour that was not measured: with two scans a day a
-- single-hour window is the honest answer, not an invented three-hour one.
local function WindowSearch(cells, firstKey, lastKey, maxLength, wrap)
    local count = lastKey - firstKey + 1
    local best
    for start = firstKey, lastKey do
        for length = 1, maxLength do
            if wrap or (start + length - 1) <= lastKey then
                local sum, weight, scans, days, present, coverage = 0, 0, 0, 0, 0, 1
                local complete = true
                for offset = 0, length - 1 do
                    local key = start + offset
                    if wrap then key = firstKey + ((key - firstKey) % count) end
                    local cell = cells[key]
                    if cell and cell.ratio and (cell.weight or 0) > 0 then
                        sum = sum + cell.ratio * cell.weight
                        weight = weight + cell.weight
                        scans = scans + (cell.scans or 0)
                        if (cell.days or 0) > days then days = cell.days end
                        if cell.coverage and cell.coverage < coverage then
                            coverage = cell.coverage
                        end
                        present = present + 1
                    elseif length > 1 then
                        complete = false
                        break
                    end
                end
                if complete and present > 0 and weight > 0 then
                    local ratio = sum / weight
                    local better = not best or ratio < best.ratio - 1e-9
                        or (math.abs(ratio - best.ratio) <= 1e-9 and length > best.length)
                    if better then
                        best = { start = start, length = length, ratio = ratio,
                            scans = scans, days = days, present = present,
                            coverage = coverage }
                    end
                end
            end
        end
    end
    return best
end

--- Spread of the samples inside a window, one observation per measured day.
local function WindowError(cells, window, count, wrap)
    local values, total, weight = {}, 0, 0
    for offset = 0, window.length - 1 do
        local key = window.start + offset
        if wrap then key = key % count end
        local cell = cells[key]
        if cell and cell.ratio then
            for _, sample in ipairs(cell.ratios or {}) do
                values[#values + 1] = sample
                total = total + sample.ratio * sample.n
                weight = weight + sample.n
            end
        end
    end
    if weight <= 0 then return nil end
    local mean = total / weight
    local variance = 0
    for _, sample in ipairs(values) do
        local delta = sample.ratio - mean
        variance = variance + delta * delta * sample.n
    end
    variance = variance / weight
    return math.sqrt(variance / math.max(1, window.days or 1))
end

--- When one reagent is usually cheap.  nil until it has timed samples.
-- The answer is cached against the item's last capture: a scan redraws the
-- window once per reagent, and walking 400 samples eight times per scan would
-- be more work than the advice is worth.
function Market:ItemTiming(itemID)
    local item = self:Item(itemID, false)
    if not item then return nil end

    local last = item.hours[#item.hours]
    local key = ("%d:%d:%d"):format(tonumber(item.updated) or 0, #item.hours,
        last and (tonumber(last[5]) or 0) or 0)
    self.timingCache = self.timingCache or {}
    local cached = self.timingCache[itemID]
    if cached and cached.key == key then return cached.value end

    local samples = SamplesOf(item)
    if #samples == 0 then
        self.timingCache[itemID] = { key = key, value = nil }
        return nil
    end

    local prices = {}
    for index = 1, #samples do prices[index] = samples[index].price end
    local typical = Median(prices)
    if not typical or typical <= 0 then
        self.timingCache[itemID] = { key = key, value = nil }
        return nil
    end

    local result = { itemID = itemID, typical = typical, samples = 0, days = 0,
        hours = {}, weekdays = {} }
    local seenDays, hourDays, weekdayDays = {}, {}, {}

    for index = 1, #samples do
        local sample = samples[index]
        local ratio = sample.price / typical
        result.samples = result.samples + sample.n
        seenDays[sample.day] = true

        local hour = result.hours[sample.hour]
        if not hour then
            hour = { sum = 0, weight = 0, scans = 0, ratios = {} }
            result.hours[sample.hour] = hour
            hourDays[sample.hour] = {}
        end
        hour.sum = hour.sum + ratio * sample.n
        hour.weight = hour.weight + sample.n
        hour.scans = hour.scans + sample.n
        hour.ratios[#hour.ratios + 1] = { ratio = ratio, n = sample.n }
        hourDays[sample.hour][sample.day] = true

        local weekday = result.weekdays[sample.weekday]
        if not weekday then
            weekday = { sum = 0, weight = 0, scans = 0, ratios = {} }
            result.weekdays[sample.weekday] = weekday
            weekdayDays[sample.weekday] = {}
        end
        weekday.sum = weekday.sum + ratio * sample.n
        weekday.weight = weekday.weight + sample.n
        weekday.scans = weekday.scans + sample.n
        weekday.ratios[#weekday.ratios + 1] = { ratio = ratio, n = sample.n }
        weekdayDays[sample.weekday][sample.day] = true
    end

    local function Finish(cells, days)
        for key, cell in pairs(cells) do
            cell.ratio = cell.weight > 0 and cell.sum / cell.weight or nil
            cell.days = CountKeys(days[key])
        end
    end
    Finish(result.hours, hourDays)
    Finish(result.weekdays, weekdayDays)
    result.days = CountKeys(seenDays)

    local best = WindowSearch(result.hours, 0, HOURS_PER_DAY - 1,
        TIMING_WINDOW, true)
    if best then
        best.effect = best.ratio - 1
        best.se = WindowError(result.hours, best, HOURS_PER_DAY, true)
        best.grade = Grade(best.effect, best.se, best.scans, best.days, 1, 1)
    end
    result.best = best

    local bestDay = WindowSearch(result.weekdays, 1, 7, 1, false)
    if bestDay then
        bestDay.weekday = bestDay.start
        bestDay.effect = bestDay.ratio - 1
        bestDay.se = WindowError(result.weekdays, bestDay, 7, false)
        bestDay.grade = Grade(bestDay.effect, bestDay.se, bestDay.scans,
            bestDay.days, 1, 1)
    end
    result.bestDay = bestDay
    self.timingCache[itemID] = { key = key, value = result }
    return result
end

--- One row per reagent in the plan, with its full requirement.
-- The timing advice is about the material basket, not only today's shortfall:
-- a plan whose materials are already in the bags still has a "when is this
-- cheapest" answer, and a held reagent is still part of what the next batch
-- costs.  The bill is the source of the basket; a lone analysis still works
-- (it describes the shortfall only), which is what /cp debug and the tests use.
function Market:TimingRows(analysis, bill)
    local rows, totalCost = {}, 0
    local byItem = (analysis and analysis.byItem) or {}
    local entries = (bill and bill.entries) or (analysis and analysis.entries) or {}

    for _, entry in ipairs(entries) do
        local itemID = entry.itemID
        local need = tonumber(entry.quantity) or tonumber(entry.need)
            or tonumber(entry.missing) or 0
        if itemID and need > 0 then
            local analyzed = byItem[itemID]
            local cost = analyzed and tonumber(analyzed.costAll)
            if not cost then
                cost = tonumber(entry.costAll) or tonumber(entry.cost)
            end
            local source = entry.entry or entry
            local vendor = (analyzed and analyzed.vendor) or entry.vendor
            if not cost and ns.Price and ns.Price.Known then
                local book = self:BookFor(source)
                if book and type(book.levels) == "table" and #book.levels > 0 then
                    vendor = book.vendor
                    local value, covered = self:Fill(book.levels, book.commodity, need)
                    if covered > 0 and value > 0 then cost = value end
                end
            end
            -- A vendor quote or a mix of alternatives has no matching
            -- single-item auction history. Keep its cost in the coverage base.
            local mixed = type(source.itemIDs) == "table" and #source.itemIDs > 1
            rows[#rows + 1] = { itemID = itemID, need = need, cost = cost,
                skipHistory = vendor or mixed or entry.alternatives }
            totalCost = totalCost + (cost or 0)
        end
    end
    return rows, totalCost
end

--- What the plan's materials would have cost on each recent market day.
-- Uses the daily means that already exist for "normal": the same numbers, read
-- across time instead of across reagents.  A day is left out when too little of
-- the bill could be priced for it, rather than drawing a partial total.
function Market:Trend(analysis, bill)
    local points, keys, seen = {}, {}, {}
    local all, totalCost = self:TimingRows(analysis, bill)
    local rows = {}

    for _, row in ipairs(all) do
        local item = self:Item(row.itemID, false)
        if not row.skipHistory and row.cost and item and type(item.days) == "table" then
            rows[#rows + 1] = { row = row, item = item }
            for day in pairs(item.days) do
                if type(day) == "number" and not seen[day] then
                    seen[day] = true
                    keys[#keys + 1] = day
                end
            end
        end
    end
    if #rows == 0 or totalCost <= 0 then return points, 0 end

    table.sort(keys)
    for index = math.max(1, #keys - TREND_DAYS + 1), #keys do
        local day = keys[index]
        local cost, covered = 0, 0
        for _, entry in ipairs(rows) do
            local price = BucketPrice(entry.item.days[day], entry.row.need)
            if price then
                cost = cost + price * entry.row.need
                covered = covered + (tonumber(entry.row.cost) or 0)
            end
        end
        local coverage = covered / totalCost
        if coverage >= TREND_MIN_COVERAGE then
            points[#points + 1] = { day = day, cost = cost, coverage = coverage }
        end
    end
    return points, #keys
end

--- Everything the "when to buy" block shows, for the whole plan.
function Market:Timing(analysis, bill)
    local timing = {
        hours = {}, weekdays = {},
        samples = 0, days = 0,
        items = 0, coveredItems = 0, totalItems = 0,
        cost = 0, trend = {}, trendDays = 0,
        best = nil, bestDay = nil, grade = "none",
    }

    local rows, totalCost = self:TimingRows(analysis, bill)
    timing.totalItems = #rows
    timing.cost = totalCost

    local items = {}
    for _, row in ipairs(rows) do
        local weight = totalCost > 0 and (tonumber(row.cost) or 0) / totalCost
            or (1 / math.max(1, #rows))
        -- A reagent with no current price has no share of the bill, so its
        -- samples must not make the plan's window look better covered or
        -- better sampled than it is.
        if weight > 0 and not row.skipHistory then
            local itemTiming = self:ItemTiming(row.itemID)
            if itemTiming then
                items[#items + 1] = { row = row, timing = itemTiming, weight = weight }
                timing.coveredItems = timing.coveredItems + 1
                timing.samples = timing.samples + itemTiming.samples
                if itemTiming.days > timing.days then timing.days = itemTiming.days end
            end
        end
    end

    local function Add(cells, key, weight, cell)
        local aggregate = cells[key]
        if not aggregate then
            aggregate = { sum = 0, weight = 0, scans = 0, days = 0, items = 0 }
            cells[key] = aggregate
        end
        aggregate.sum = aggregate.sum + weight * cell.ratio
        aggregate.weight = aggregate.weight + weight
        aggregate.scans = aggregate.scans + (cell.scans or 0)
        aggregate.items = aggregate.items + 1
        if (cell.days or 0) > aggregate.days then aggregate.days = cell.days end
    end

    for _, entry in ipairs(items) do
        for hour, cell in pairs(entry.timing.hours) do
            if cell.ratio then Add(timing.hours, hour, entry.weight, cell) end
        end
        for weekday, cell in pairs(entry.timing.weekdays) do
            if cell.ratio then Add(timing.weekdays, weekday, entry.weight, cell) end
        end
    end
    for _, cells in ipairs({ timing.hours, timing.weekdays }) do
        for _, cell in pairs(cells) do
            cell.ratio = cell.weight > 0 and cell.sum / cell.weight or nil
            cell.coverage = cell.weight
        end
    end

    local best = WindowSearch(timing.hours, 0, HOURS_PER_DAY - 1,
        TIMING_WINDOW, true)
    if best then
        best.effect = best.ratio - 1
        local values, weights = {}, {}
        for _, entry in ipairs(items) do
            local sum, weight = 0, 0
            for offset = 0, best.length - 1 do
                local cell = entry.timing.hours[(best.start + offset) % HOURS_PER_DAY]
                if cell and cell.ratio then
                    sum = sum + cell.ratio * cell.weight
                    weight = weight + cell.weight
                end
            end
            if weight > 0 then
                values[#values + 1] = sum / weight
                weights[#weights + 1] = entry.weight
            end
        end
        local mean = WeightedMean(values, weights)
        local spread = mean and WeightedSpread(values, weights, mean) or nil
        best.se = spread and (spread / math.sqrt(math.max(1, #values))) or nil
        -- The guess is about the plan, so it is the agreement between reagents
        -- that decides whether a difference is real: one noisy reagent is not.
        best.grade = Grade(best.effect, best.se, best.scans, best.days,
            best.coverage, #values)
    end

    local bestDay = WindowSearch(timing.weekdays, 1, 7, 1, false)
    if bestDay then
        bestDay.weekday = bestDay.start
        bestDay.effect = bestDay.ratio - 1
        local values, weights = {}, {}
        for _, entry in ipairs(items) do
            local cell = entry.timing.weekdays[bestDay.weekday]
            if cell and cell.ratio then
                values[#values + 1] = cell.ratio
                weights[#weights + 1] = entry.weight
            end
        end
        local mean = WeightedMean(values, weights)
        local spread = mean and WeightedSpread(values, weights, mean) or nil
        bestDay.se = spread and (spread / math.sqrt(math.max(1, #values))) or nil
        bestDay.grade = Grade(bestDay.effect, bestDay.se, bestDay.scans,
            bestDay.days, bestDay.coverage, #values)
    end

    timing.best = best
    timing.bestDay = bestDay
    timing.grade = best and best.grade or "none"
    timing.items = #items

    timing.trend, timing.trendDays = self:Trend(analysis, bill)
    if #timing.trend > 0 then
        local costs = {}
        for index = 1, #timing.trend do
            costs[index] = timing.trend[index].cost
            local point = timing.trend[index]
            if not timing.trendBest or point.cost < timing.trendBest.cost then
                timing.trendBest = point
            end
        end
        timing.trendMedian = Median(costs)
        local first, last = timing.trend[1], timing.trend[#timing.trend]
        if first and last and first.cost > 0 then
            timing.trendChange = last.cost / first.cost - 1
        end
        if timing.trendMedian and timing.trendMedian > 0 and last then
            timing.trendDelta = last.cost / timing.trendMedian - 1
        end
    end

    timing.verdict, timing.verdictColor, timing.hint = self:TimingText(timing)
    timing.short = self:TimingShort(timing)
    return timing
end

--- "03:00-06:00" for a window of one or more hours.
function Market:WindowLabel(window)
    if type(window) ~= "table" then return "?" end
    local start = math.floor(tonumber(window.start) or 0)
    local length = math.max(1, math.floor(tonumber(window.length) or 1))
    return ("%02d:00-%02d:00"):format(start % HOURS_PER_DAY,
        (start + length) % HOURS_PER_DAY)
end

--- The one-line recommendation and the line of context under it.
function Market:TimingText(timing)
    if type(timing) ~= "table" then return "", COLOR_DIM, "" end

    if timing.samples == 0 then
        local verdict = "No timed scans yet - the hour and weekday charts start with your next scan."
        local hint
        if (timing.trendDays or 0) > 0 then
            hint = ("Daily prices cover %d day%s"):format(timing.trendDays,
                timing.trendDays == 1 and "" or "s")
            if timing.trendBest then
                hint = hint .. (", cheapest %s (%s)"):format(
                    DayLabel(timing.trendBest.day), self:Money(timing.trendBest.cost))
            end
            hint = hint .. "; the Trend tab shows the plan by day."
        else
            hint = "Scan at the auction house to start the history."
        end
        return verdict, COLOR_DIM, hint
    end

    local best = timing.best
    local verdict, color
    if not best or timing.grade == "none" then
        verdict = "Not enough timed scans to call an hour window yet."
        color = COLOR_AMBER
    elseif timing.grade == "unclear" then
        verdict = ("No window clearly beats usual prices yet (best %s, %s)."):format(
            self:WindowLabel(best), self:DeltaText(best.effect))
        color = COLOR_AMBER
    else
        verdict = ("%s is about %d%% cheaper than usual - %s."):format(
            self:WindowLabel(best), math.floor(-best.effect * 100 + 0.5),
            GRADE_WORDS[timing.grade] or timing.grade)
        color = COLOR_LOW
    end

    if timing.bestDay and (timing.bestDay.grade == "rough"
        or timing.bestDay.grade == "fair" or timing.bestDay.grade == "good") then
        verdict = verdict .. (" %ss look best."):format(
            DAY_LONG[timing.bestDay.weekday] or "?")
    end

    local hint = ("%d scan%s over %d day%s; %d of 24 hours measured."):format(
        timing.samples, timing.samples == 1 and "" or "s",
        timing.days, timing.days == 1 and "" or "s", CountKeys(timing.hours))
    if timing.coveredItems < timing.totalItems then
        hint = hint .. (" %d of %d reagents have timed prices."):format(
            timing.coveredItems, timing.totalItems)
    end
    if timing.grade == "rough" or timing.grade == "fair" then
        hint = hint .. " More scans per hour sharpen this."
    end
    return verdict, color, hint
end

--- A short form of the recommendation for the collapsed header.
function Market:TimingShort(timing)
    if type(timing) ~= "table" or timing.samples == 0 then
        return "collecting timed prices"
    end
    local best = timing.best
    if not best or timing.grade == "none" then return "not enough timed scans yet" end
    if timing.grade == "unclear" then return "no clear window yet" end
    return ("%s  %s"):format(self:WindowLabel(best), self:DeltaText(best.effect))
end

--- The same answer in chat, for /cp timing.
function Market:TimingLines(timing, name)
    local lines = {}
    lines[#lines + 1] = ("CraftPlan buy timing - %s"):format(name or "plan")
    lines[#lines + 1] = ("  timed samples: %d scans over %d day%s (%d of 24 hours, %d of 7 weekdays)"):format(
        timing.samples, timing.days, timing.days == 1 and "" or "s",
        CountKeys(timing.hours), CountKeys(timing.weekdays))
    if timing.best then
        lines[#lines + 1] = ("  best window: %s, %s (%s; %d scans over %d days)"):format(
            self:WindowLabel(timing.best), self:DeltaText(timing.best.effect),
            GRADE_WORDS[timing.grade] or timing.grade,
            timing.best.scans, timing.best.days)
    else
        lines[#lines + 1] = "  best window: none yet - scan at different hours of the day"
    end
    if timing.bestDay then
        lines[#lines + 1] = ("  best weekday: %s, %s (%s)"):format(
            DAY_LONG[timing.bestDay.weekday] or "?",
            self:DeltaText(timing.bestDay.effect),
            GRADE_WORDS[timing.bestDay.grade] or timing.bestDay.grade)
    end
    if #timing.trend > 0 and timing.trendBest then
        lines[#lines + 1] = ("  daily prices: %d day%s, cheapest %s (%s)"):format(
            #timing.trend, #timing.trend == 1 and "" or "s",
            DayLabel(timing.trendBest.day), self:Money(timing.trendBest.cost))
    end
    lines[#lines + 1] = "  Hours use your local clock; market days are whole days of server time."
    lines[#lines + 1] = "  Every scan adds samples. A window needs a few scans per hour on several days."
    return lines
end

function Market:PrintTiming(analysis, bill, name)
    local timing = self:Timing(analysis, bill)
    for _, line in ipairs(self:TimingLines(timing, name)) do
        ns:Print(line)
    end
end

--------------------------------------------------------------------------------
-- Analysis
--------------------------------------------------------------------------------

function Market:NewAnalysis()
    return {
        entries = {},
        byItem = {},
        cost = 0,
        normalCost = 0,
        comparedCost = 0,
        compared = 0,
        historyCompared = 0,
        priced = 0,
        missingCount = 0,
        thinCount = 0,
        lowballCount = 0,
        partialCount = 0,
        cappedCount = 0,
        at = time(),
    }
end

function Market:Analyze(bill)
    local result = self:NewAnalysis()
    if type(bill) ~= "table" or type(bill.entries) ~= "table" then
        return result
    end

    local total = 0
    local historyCost, historyNormal = 0, 0
    for _, entry in ipairs(bill.entries) do
        local missing = tonumber(entry.missing) or 0
        if entry.itemID and missing > 0 then
            local row = {
                itemID = entry.itemID,
                name = entry.name or ns:ItemName(entry.itemID),
                need = tonumber(entry.quantity) or missing,
                missing = missing,
                entry = entry,
            }
            result.missingCount = result.missingCount + 1

            local book = self:BookFor(entry)
            if book and type(book.levels) == "table" and #book.levels > 0 then
                -- Interchangeable slots are priced from the cheapest mix, so
                -- their per-item "normal" history no longer matches the row.
                row.alternatives = type(entry.itemIDs) == "table" and #entry.itemIDs > 1
                local cost, covered, complete, lastUnit =
                    self:Fill(book.levels, book.commodity, missing)
                row.cost = cost
                row.covered = covered
                row.complete = complete
                row.lastUnit = lastUnit
                row.avg = covered > 0 and (cost / covered) or nil
                row.age = nil
                for _, itemID in ipairs(entry.itemIDs or { entry.itemID }) do
                    local age = ns.Price.Age and ns.Price:Age(itemID)
                    if age and (not row.age or age > row.age) then row.age = age end
                end
                row.commodity = book.commodity and true or false
                row.vendor = book.vendor
                row.estimated = book.estimated
                if book.vendor and not book.merged then row.age = nil end

                self:ThinInfo(row, book.levels, missing)

                -- The scan stopped before the end of a very deep book.  Then a
                -- "short" verdict would be a lie: there may be plenty more
                -- listed just past the cap.  Say capped instead, and do not
                -- compare a partial average with a normal price.
                row.truncated = book.truncated and true or false
                if row.truncated and not row.complete then
                    row.capped = true
                    row.partial = false
                    row.thin = row.lowball or false
                end

                -- A merged slot has no single "normal": comparing its cheapest
                -- mix with one item's history would invent a delta, so it is
                -- left out of the versus-normal columns.
                local baseline, days, updated, low, high, freshOnly
                if not row.alternatives and not row.vendor then
                    baseline, days, updated, low, high, freshOnly =
                        self:Baseline(entry.itemID, missing)
                    if baseline then
                        row.baseline = baseline
                        row.baselineDays = days
                        row.baselineAt = updated
                        row.baselineLow = low
                        row.baselineHigh = high
                        row.baselineFresh = freshOnly
                        row.ref = baseline
                        -- A mean built only from today is not "normal"; keep it
                        -- as a useful reference but do not let it claim one.
                        row.refSource = freshOnly and "today" or "history"
                    elseif row.corePrice then
                        row.ref = row.corePrice
                        row.refSource = "core"
                    end
                end

                if row.ref and row.avg and not row.capped then
                    row.delta = row.avg / row.ref - 1
                    row.excess = row.cost - row.ref * row.covered
                    result.compared = result.compared + 1
                    if row.refSource == "history" then
                        result.historyCompared = result.historyCompared + 1
                        historyCost = historyCost + row.cost
                        historyNormal = historyNormal + row.ref * row.covered
                    end
                end

                -- What the *next* batch of the same size would cost if nothing
                -- else changed.  This is the number that jumps after a buy.
                local doubleCost, doubleCovered = self:Fill(book.levels,
                    book.commodity, missing * 2)
                if doubleCovered >= missing * 2 then
                    row.nextBatchCost = doubleCost - cost
                end

                row.costAll, row.coveredAll = self:Fill(book.levels,
                    book.commodity, row.need)

                total = total + cost
                result.priced = result.priced + 1
                if row.thin then result.thinCount = result.thinCount + 1 end
                if row.capped then result.cappedCount = result.cappedCount + 1 end
                if row.lowball then result.lowballCount = result.lowballCount + 1 end
                if row.partial then result.partialCount = result.partialCount + 1 end
            else
                row.noprice = true
            end

            result.entries[#result.entries + 1] = row
            result.byItem[entry.itemID] = row
        end
    end

    result.cost = total
    -- A total "normal" comparison is only honest when every priced reagent has
    -- a real history and nothing was capped or missing.  Otherwise the row-level
    -- VS column still speaks, but the header must not invent a whole-bill figure.
    if historyNormal > 0 and result.historyCompared == result.priced
        and result.priced == result.missingCount
        and result.cappedCount == 0 and result.partialCount == 0 then
        result.delta = historyCost / historyNormal - 1
        result.comparedCost = historyCost
        result.normalCost = historyNormal
    end
    result.hasHistory = false

    local topShare
    for _, row in ipairs(result.entries) do
        if row.cost and total > 0 then
            row.share = row.cost / total
            if not topShare or row.share > topShare.share then topShare = row end
        end
        if row.refSource == "history" then result.hasHistory = true end
    end

    -- When any reagent has a real history, the driver is chosen among those
    -- rows: a core-price row is a useful fallback, but it is not "normal".
    for _, row in ipairs(result.entries) do
        if row.excess and (not result.hasHistory or row.refSource == "history") then
            if not result.driver or row.excess > result.driver.excess then
                result.driver = row
            end
            if not result.saver or row.excess < result.saver.excess then
                result.saver = row
            end
        end
    end

    if result.driver and result.driver.excess <= 0 then result.driver = nil end
    if result.saver and result.saver.excess >= 0 then result.saver = nil end
    result.topShare = topShare
    if not result.driver then result.driver = topShare end

    for _, row in ipairs(result.entries) do
        if row.age and (not result.oldestAge or row.age > result.oldestAge) then
            result.oldestAge = row.age
        end
    end
    result.stale = result.oldestAge ~= nil
        and result.oldestAge > (ns.Price and ns.Price.FRESH_FOR or 600)

    return result
end

--------------------------------------------------------------------------------
-- One-line explanations
--------------------------------------------------------------------------------

function Market:Insight(analysis)
    if not analysis then return nil end
    if analysis.missingCount == 0 then
        return "all reagents held", COLOR_LOW
    end
    if analysis.priced == 0 then
        return "no prices yet - press Prices", COLOR_DIM
    end

    local parts = {}
    if analysis.delta and math.abs(analysis.delta) < 0.05 then
        parts[#parts + 1] = "near normal"
    elseif analysis.delta then
        -- The sign and colour already say above or below; the one-line strip
        -- next to the recipe has no room for the words as well.
        parts[#parts + 1] = self:DeltaText(analysis.delta)
    elseif analysis.hasHistory then
        parts[#parts + 1] = "history building"
    else
        parts[#parts + 1] = "learning normal"
    end

    local row = analysis.driver
    if analysis.delta and analysis.delta < -0.05 and analysis.saver then
        row = analysis.saver
    end
    if row then
        if analysis.delta and row.refSource == "history" and row.excess and row.excess > 0 then
            parts[#parts + 1] = ("%s +%s"):format(self:ShortName(row.name, 12),
                self:Money(row.excess))
        elseif analysis.delta and row.refSource == "history" and row.excess and row.excess < 0 then
            parts[#parts + 1] = ("%s -%s"):format(self:ShortName(row.name, 12),
                self:Money(-row.excess))
        elseif row.share then
            parts[#parts + 1] = ("%s %d%%"):format(self:ShortName(row.name, 12),
                Round(row.share * 100))
        end
    end

    if analysis.lowballCount > 0 then
        parts[#parts + 1] = ("%d lowball"):format(analysis.lowballCount)
    elseif analysis.partialCount > 0 then
        parts[#parts + 1] = ("%d short"):format(analysis.partialCount)
    elseif analysis.cappedCount > 0 then
        parts[#parts + 1] = ("%d capped"):format(analysis.cappedCount)
    end
    if analysis.stale then
        parts[#parts + 1] = "stale"
    end

    local color = COLOR_DIM
    if analysis.delta and analysis.delta >= 0.08 then
        color = COLOR_HIGH
    elseif analysis.delta and analysis.delta <= -0.08 then
        color = COLOR_LOW
    elseif analysis.lowballCount > 0 or analysis.partialCount > 0
        or analysis.cappedCount > 0 then
        color = COLOR_AMBER
    end
    if analysis.stale then color = COLOR_AMBER end

    return table.concat(parts, " - "), color
end

function Market:Summary(analysis)
    if not analysis then return nil end
    if analysis.missingCount == 0 then
        return "Everything the plan needs is already in your bags or the post."
    end
    if analysis.priced == 0 then
        return "No prices yet. Open the auction house and press Scan market."
    end

    local parts = { ("%s: %s"):format(
        (analysis.partialCount > 0 or analysis.cappedCount > 0)
            and "Listed cost" or "Cost to finish",
        self:Money(analysis.cost)) }
    if analysis.delta then
        parts[#parts + 1] = ("normal %s (%s)"):format(
            self:Money(analysis.normalCost), self:DeltaText(analysis.delta))
    elseif analysis.hasHistory then
        parts[#parts + 1] = "history is still building for some reagents"
    else
        parts[#parts + 1] = "still learning what normal is"
    end
    local text = table.concat(parts, " - ")
    if analysis.cappedCount > 0 then
        text = text .. " - scan capped"
    end
    if analysis.stale and analysis.oldestAge then
        text = text .. (" - prices %s old"):format(ns:AgeText(analysis.oldestAge))
    end
    return text
end

function Market:Advice(analysis)
    if not analysis then return nil end
    if analysis.missingCount == 0 then
        return "Everything the plan needs is already in your bags or the post."
    end
    local lines = {}

    local row = analysis.driver
    if analysis.delta and analysis.delta < -0.05 and analysis.saver then
        row = analysis.saver
    end
    if row and analysis.delta and row.refSource == "history"
        and row.excess and row.excess > 0 and row.delta then
        lines[#lines + 1] = ("%s is %d%% above normal (%s; %d%% of the cost)."):format(
            row.name, Round(row.delta * 100), self:Money(row.excess),
            Round((row.share or 0) * 100))
    elseif row and analysis.delta and row.refSource == "history"
        and row.excess and row.excess < 0 and row.delta then
        lines[#lines + 1] = ("%s is %d%% below normal (%s); it is holding the total down."):format(
            row.name, Round(-row.delta * 100), self:Money(-row.excess))
    elseif row and row.share then
        lines[#lines + 1] = ("%s is %d%% of the material cost."):format(
            row.name, Round(row.share * 100))
    end

    for _, entry in ipairs(analysis.entries) do
        if entry.lowball then
            lines[#lines + 1] = ("%s: %d unit(s) near %s, then %s (+%d%%). Buying %d averages %s."):format(
                entry.name, entry.teaserUnits, self:Money(entry.teaserAvg),
                self:Money(entry.corePrice), Round(entry.gap * 100),
                entry.missing, self:Money(entry.avg))
            break
        end
    end

    for _, entry in ipairs(analysis.entries) do
        if entry.partial then
            lines[#lines + 1] = ("%s: only %d listed, %d short. The rest has no price."):format(
                entry.name, entry.covered, entry.missing - entry.covered)
            break
        end
    end

    for _, entry in ipairs(analysis.entries) do
        if entry.capped then
            lines[#lines + 1] = ("%s: scan capped at %d listed; more may be available."):format(
                entry.name, entry.covered)
            break
        end
    end

    for _, entry in ipairs(analysis.entries) do
        if entry.noprice then
            lines[#lines + 1] = ("%s has no listings right now."):format(entry.name)
            break
        end
    end

    if #lines == 0 then
        if analysis.hasHistory then
            lines[1] = "Normal is known for some reagents but not all; keep scanning."
        else
            lines[1] = "Keep scanning: after a few visits this can compare today with normal."
        end
    end
    return table.concat(lines, " ")
end

--------------------------------------------------------------------------------
-- Tooltip
--------------------------------------------------------------------------------

function Market:AddTooltipLines(tooltip, row)
    if not tooltip or not row then return end
    tooltip:AddLine(" ")

    if row.avg then
        tooltip:AddDoubleLine(("Buy %d"):format(row.missing),
            self:Money(row.cost) .. ((row.partial or row.capped) and " (partial)" or ""),
            0.78, 0.78, 0.78, 1, 1, 1)
        tooltip:AddDoubleLine("Average unit", self:Money(row.avg),
            0.78, 0.78, 0.78, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
        tooltip:AddDoubleLine("Cheapest unit", self:Money(row.cheapest),
            0.78, 0.78, 0.78, COLOR_CYAN[1], COLOR_CYAN[2], COLOR_CYAN[3])
    end

    if row.ref and row.delta then
        local label = "Normal"
        if row.refSource == "core" then
            label = "Market core"
        elseif row.refSource == "today" then
            label = "Today's average"
        elseif row.baselineDays then
            label = ("Normal (%d day%s)"):format(row.baselineDays,
                row.baselineDays == 1 and "" or "s")
        end
        tooltip:AddDoubleLine(label, self:Money(row.ref), 0.78, 0.78, 0.78,
            0.85, 0.85, 0.85)
        local color = self:DeltaColor(row.delta)
        tooltip:AddDoubleLine("Difference", self:DeltaText(row.delta),
            0.78, 0.78, 0.78, color[1], color[2], color[3])
        if row.baselineLow and row.baselineHigh then
            tooltip:AddDoubleLine("Typical range",
                self:Money(row.baselineLow) .. " - " .. self:Money(row.baselineHigh),
                0.78, 0.78, 0.78, 0.7, 0.7, 0.7)
        end
    end

    if row.share then
        tooltip:AddDoubleLine("Share of cost", ("%d%%"):format(Round(row.share * 100)),
            0.78, 0.78, 0.78, 0.85, 0.85, 0.85)
    end
    if row.vendor then
        tooltip:AddDoubleLine(row.estimated and "Vendor estimate" or "Vendor supply",
            row.depth == math.huge and "Unlimited" or tostring(row.depth),
            0.78, 0.78, 0.78, 0.85, 0.85, 0.85)
    elseif row.depth then
        tooltip:AddDoubleLine(row.capped and "Listed (at least)" or "Listed",
            ("%d in %d entr%s"):format(row.depth, row.listings,
                row.listings == 1 and "y" or "ies"),
            0.78, 0.78, 0.78, 0.85, 0.85, 0.85)
    end
    if row.nextBatchCost then
        tooltip:AddDoubleLine(("Next %d after this"):format(row.missing),
            self:Money(row.nextBatchCost), 0.78, 0.78, 0.78, 0.85, 0.85, 0.85)
    end

    if row.lowball then
        tooltip:AddLine(" ")
        tooltip:AddLine("Thin cheap listings", COLOR_AMBER[1], COLOR_AMBER[2], COLOR_AMBER[3])
        tooltip:AddLine(("%d unit(s) at about %s, then the price steps up to %s (+%d%%)."):format(
            row.teaserUnits, self:Money(row.teaserAvg), self:Money(row.corePrice),
            Round(row.gap * 100)), 0.85, 0.82, 0.74)
        tooltip:AddLine(("Buying %d costs %s: %s each."):format(row.missing,
            self:Money(row.cost), self:Money(row.avg)), 0.85, 0.82, 0.74)
    end

    if row.partial then
        tooltip:AddLine(" ")
        tooltip:AddLine(("Only %d of %d listed - the rest has no price."):format(
            row.covered, row.missing), COLOR_HIGH[1], COLOR_HIGH[2], COLOR_HIGH[3])
    end

    if row.capped then
        tooltip:AddLine(" ")
        tooltip:AddLine("Scan capped before the end of the listings.", COLOR_AMBER[1],
            COLOR_AMBER[2], COLOR_AMBER[3])
        tooltip:AddLine(("There may be more than %d listed; the cost above is only what was read."):format(
            row.covered), 0.85, 0.82, 0.74)
    end

    local age = row.age
    if age and age > (ns.Price.FRESH_FOR or 600) then
        tooltip:AddLine(("prices checked %s ago"):format(ns:AgeText(age)),
            0.62, 0.62, 0.62)
    end

    if row.alternatives and row.entry and type(row.entry.itemIDs) == "table" then
        local names = {}
        for _, itemID in ipairs(row.entry.itemIDs) do
            names[#names + 1] = ns:ItemName(itemID) or tostring(itemID)
        end
        tooltip:AddLine(" ")
        tooltip:AddLine("Interchangeable slot", COLOR_CYAN[1], COLOR_CYAN[2],
            COLOR_CYAN[3])
        tooltip:AddLine(table.concat(names, " / "), 0.85, 0.82, 0.74)
        tooltip:AddLine("Priced from the cheapest of them; the normal history is per item.",
            0.7, 0.7, 0.7)
    end

    -- When this reagent is usually cheap.  Only a graded guess is shown: a
    -- one-evening sample would be a number without an answer.
    local timing = self:ItemTiming(row.itemID)
    if timing and timing.best and timing.best.grade ~= "none"
        and timing.best.grade ~= "unclear" then
        tooltip:AddLine(" ")
        tooltip:AddLine("Buy timing (your local clock)", COLOR_CYAN[1],
            COLOR_CYAN[2], COLOR_CYAN[3])
        tooltip:AddDoubleLine("Cheapest hours", self:WindowLabel(timing.best),
            0.78, 0.78, 0.78, 1, 1, 1)
        local color = self:DeltaColor(timing.best.effect)
        tooltip:AddDoubleLine("vs usual", self:DeltaText(timing.best.effect),
            0.78, 0.78, 0.78, color[1], color[2], color[3])
        tooltip:AddDoubleLine("Based on", ("%d scans over %d days"):format(
            timing.best.scans, timing.best.days), 0.78, 0.78, 0.78, 0.72, 0.72, 0.72)
        if timing.bestDay and (timing.bestDay.grade == "rough"
            or timing.bestDay.grade == "fair" or timing.bestDay.grade == "good") then
            tooltip:AddDoubleLine("Best day", DAY_LONG[timing.bestDay.weekday] or "?",
                0.78, 0.78, 0.78, 0.85, 0.85, 0.85)
        end
    end
end

--------------------------------------------------------------------------------
-- Auctionator bridge
--
-- MultiSearch is the documented public entry point: it opens the Shopping tab,
-- builds a temporary list and searches every reagent at once.  Nothing here
-- depends on Auctionator's internals, and every call is guarded.
--------------------------------------------------------------------------------

function Market:Auctionator()
    local addon = _G.Auctionator
    if type(addon) ~= "table" then return nil end
    local api = addon.API
    local version = api and api.v1
    if type(version) ~= "table" then return nil end
    if type(version.MultiSearch) ~= "function"
        and type(version.MultiSearchExact) ~= "function" then
        return nil
    end
    return version
end

function Market:Terms(bill)
    local terms, seen = {}, {}
    if type(bill) ~= "table" or type(bill.entries) ~= "table" then return terms end

    local function Add(name)
        if not name then return end
        name = tostring(name):gsub("[;^\"\r\n]", " "):gsub("%s+", " ")
            :gsub("^%s+", ""):gsub("%s+$", "")
        if name ~= "" and not seen[name] then
            seen[name] = true
            terms[#terms + 1] = name
        end
    end

    for _, entry in ipairs(bill.entries) do
        Add(entry.name or (entry.itemID and ns:ItemName(entry.itemID)))
        -- A slot that accepts any of several items needs all of them searched,
        -- not only the one the bill happens to display.
        for _, itemID in ipairs(entry.itemIDs or {}) do
            if itemID ~= entry.itemID then Add(ns:ItemName(itemID)) end
        end
    end
    return terms
end

function Market:SearchAuctionator(terms, quiet)
    local api = self:Auctionator()
    if not api then
        if not quiet then
            ns:Print("Auctionator is not installed (or its API is unavailable).")
        end
        return false, "no Auctionator"
    end
    if not (ns.Auction and ns.Auction:IsOpen()) then
        if not quiet then
            ns:Print("Open the auction house first.")
        end
        return false, "auction house closed"
    end
    if type(terms) ~= "table" or #terms == 0 then
        return false, "no terms"
    end

    local exact = type(api.MultiSearchExact) == "function"
    local search = exact and api.MultiSearchExact or api.MultiSearch
    local ok, errorText = pcall(search, ADDON, terms)
    if not ok then
        if not quiet then
            ns:Print("Auctionator search failed: " .. tostring(errorText))
        end
        return false, tostring(errorText)
    end

    if ns.Auction and ns.Auction.SetActivity then
        ns.Auction:SetActivity("searching", nil,
            ("Auctionator: %s search for %d reagent%s"):format(
                exact and "exact" or "name", #terms, #terms == 1 and "" or "s"))
    end
    return true
end

--- Queue an Auctionator search for after the current price scan finishes.
-- Calling it earlier would put two searches into the same auction-house query.
function Market:QueueAuctionator(bill)
    if not self:Auctionator() then return false end
    local terms = self:Terms(bill)
    if #terms == 0 then return false end

    self.pendingTerms = terms
    if ns.Price then
        ns.Price.afterScan = function()
            ns.Market:FlushAuctionator()
        end
    end
    return true
end

function Market:FlushAuctionator()
    local terms = self.pendingTerms
    self.pendingTerms = nil
    if not terms or #terms == 0 then return end
    if ns.Price then ns.Price.afterScan = nil end

    local function run()
        -- A tab click from a timer is normally fine; pcall makes a protected
        -- client refuse it without breaking the price scan that just finished.
        local ok, reason = pcall(self.SearchAuctionator, self, terms, true)
        if not ok then
            ns:Print("Auctionator search failed: " .. tostring(reason))
        elseif reason ~= true and reason ~= "auction house closed" then
            ns:Print("Could not open Auctionator's search (" .. tostring(reason)
                .. ") - press its Shopping tab and Search.")
        end
    end

    if C_Timer and C_Timer.After then
        C_Timer.After(0.35, run)
    else
        run()
    end
end

function Market:CancelPendingSearch()
    self.pendingTerms = nil
    if ns.Price then ns.Price.afterScan = nil end
end

--- Scan the bill's reagents, optionally forcing fresh books and then handing the
-- same reagent names to Auctionator.
function Market:ScanBill(bill, force, withAuctionator)
    if type(bill) ~= "table" then
        ns:Print("Pick a recipe first.")
        return false
    end
    if not (ns.Auction and ns.Auction:IsOpen()) then
        ns:Print("Open the auction house first - prices come from it.")
        return false
    end

    local ids, seen = {}, {}
    local function Add(itemID)
        if itemID and not seen[itemID] then
            seen[itemID] = true
            ids[#ids + 1] = itemID
        end
    end
    for _, entry in ipairs(bill.entries or {}) do
        Add(entry.itemID)
        -- Every interchangeable reagent needs a book, or the cheapest mix
        -- cannot be priced.
        for _, itemID in ipairs(entry.itemIDs or {}) do Add(itemID) end
    end
    local saleIDs = {}
    Add(bill.outputItemID)
    if bill.outputItemID then saleIDs[bill.outputItemID] = true end
    -- The disenchant route needs its own materials priced too, not just the
    -- recipe's reagents.
    if ns.Disenchant and ns.Disenchant.Estimate and bill.outputItemID then
        local estimate = ns.Disenchant:Estimate(bill.outputItemID)
        for _, row in ipairs(estimate and estimate.rows or {}) do
            Add(row.itemID)
            if row.itemID then saleIDs[row.itemID] = true end
        end
    end
    if #ids == 0 then return false end

    if withAuctionator then self:QueueAuctionator(bill) end

    if force and ns.Price then
        for _, itemID in ipairs(ids) do
            ns.Price.books[itemID] = nil
        end
        ns.Price.lastScanAt = 0
        ns.Price:Touch()
    end
    ns.Price:Scan(ids, saleIDs)
    return true
end

--------------------------------------------------------------------------------
-- Debug
--------------------------------------------------------------------------------

function Market:LegendLines()
    return {
        "CraftPlan market labels:",
        "MARKET = how this reagent compares with its normal price for the quantity you need.",
        "  +18% / -12% = paying 18% more / 12% less than normal.",
        "  0% or near normal = within 5% of normal.",
        "  ~+8% = approximate; there is no real history yet, so today's average or the market core is used.",
        "  short = fewer units are listed than the plan needs; the cost covers only what is listed.",
        "  thin = a cheap leading listing is too small to be the real price; your average will be higher.",
        "  capped = the scan stopped at its read limit; there may be more listed.",
        "  ! = warning marker; hover the reagent for the full explanation.",
        "  stale = prices are older than 10 minutes; press Prices again.",
        "  lowball = the main line's count of reagents with a thin cheap listing.",
        "NEED = total units the plan requires.",
        "HAVE+MAIL = units in your bags plus the mailbox and anything on its way.",
        "Price line = ~cost for N, the cost of the shortfall; ~ means an estimate.",
        "WHEN TO BUY = the hour and weekday window the timed samples point to.",
        "  rough / fair / good guess = how much timed history stands behind it.",
        "  unclear = the difference is smaller than the spread between reagents.",
        "  Hours are your local clock; the daily trend uses whole market days.",
    }
end

function Market:Legend()
    for _, line in ipairs(self:LegendLines()) do
        ns:Print(line)
    end
end

function Market:Debug()
    local store = self:Store()
    local items, scans = 0, 0
    for _, item in pairs(store.items or {}) do
        if type(item) == "table" then
            items = items + 1
            scans = scans + (item.scans or 0)
        end
    end
    ns:Print(("market: %d reagent%s, %d scan%s, Auctionator=%s"):format(
        items, items == 1 and "" or "s", scans, scans == 1 and "" or "s",
        self:Auctionator()
            and (type(self:Auctionator().MultiSearchExact) == "function"
                and "yes (exact)" or "yes (fuzzy only)")
            or "no"))
    local bill = ns.Bill and ns.Bill:Build(ns:SelectedRecipeID(), ns:Quantity())
    local analysis = bill and self:Analyze(bill)
    if analysis and analysis.priced > 0 then
        ns:Print(("  cost=%s normal=%s delta=%s thin=%d lowball=%d"):format(
            self:Money(analysis.cost),
            analysis.normalCost > 0 and self:Money(analysis.normalCost) or "?",
            analysis.delta and self:DeltaText(analysis.delta) or "?",
            analysis.thinCount, analysis.lowballCount))
        for _, row in ipairs(analysis.entries) do
            ns:Print(("  %s need=%d cost=%s avg=%s normal=%s (%s) depth=%s"):format(
                row.name, row.missing,
                row.cost and self:Money(row.cost) or "?",
                row.avg and self:Money(row.avg) or "?",
                row.ref and self:Money(row.ref) or "?",
                row.refSource or "none",
                tostring(row.depth or 0)))
        end
        local timing = self:Timing(analysis)
        ns:Print(("  timing: %d sample%s over %d day%s, %d/24 hours, %d/%d reagents, grade=%s"):format(
            timing.samples, timing.samples == 1 and "" or "s",
            timing.days, timing.days == 1 and "" or "s",
            CountKeys(timing.hours), timing.coveredItems, timing.totalItems,
            timing.grade))
        if timing.best then
            ns:Print(("  best window: %s %s (%d scans, %d days), trend=%d days"):format(
                self:WindowLabel(timing.best), self:DeltaText(timing.best.effect),
                timing.best.scans, timing.best.days, #timing.trend))
        end
    end
end
