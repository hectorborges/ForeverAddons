-- Run from CraftPlan with Lua 5.1: lua tests/timing.lua
--
-- The buy-timing model: timed samples, the window search, the confidence grade
-- and the daily cost trend.  Everything is driven through the public functions
-- so these are the same numbers the Market window paints.

local ns = {}
local settings = { market = { version = 2, factions = {} } }
function ns.DB() return settings end
function ns.Print() end
function ns.RequestRefresh() end

local NOW = 1796778502
local uptime = 100
function time() return NOW end
function GetTime() return uptime end
function UnitFactionGroup() return "Alliance" end

-- A deterministic clock.  The addon reads the player's local hour and weekday
-- through date("*t"); stubbing it keeps the test independent of the machine's
-- time zone.
local clock = { hour = 13, wday = 3 }
function date(format)
    if format == "*t" then
        return { hour = clock.hour, wday = clock.wday, year = 2026, month = 12, day = 8 }
    end
    return ""
end

assert(loadfile("Market.lua"))("CraftPlan", ns)
local M = ns.Market

local failures, passed = 0, 0
local function eq(got, expected, what)
    if got ~= expected then
        error(("%s: expected %s, got %s"):format(tostring(what), tostring(expected),
            tostring(got)), 2)
    end
end
local function near(got, expected, tolerance, what)
    if type(got) ~= "number" or math.abs(got - expected) > (tolerance or 1e-9) then
        error(("%s: expected %s +/- %s, got %s"):format(tostring(what),
            tostring(expected), tostring(tolerance), tostring(got)), 2)
    end
end

local function reset()
    settings.market = { version = 2, factions = { Alliance = { items = {} } } }
    clock.hour, clock.wday = 13, 3
    ns.Price = nil
end

--- Insert one timed sample directly (day/hour are relative to the test clock).
local function sample(itemID, day, hour, weekday, price, count)
    local item = M:Item(itemID, true)
    item.hours[#item.hours + 1] = { day * 24 + hour, hour, weekday, price,
        count or 1, day }
    return item
end

--- Insert a daily bucket with the bands a quantity of ten would read.
local function day(itemID, marketDay, price)
    local item = M:Item(itemID, true)
    item.days[marketDay] = {
        c1 = 1, s1 = price, c10 = 1, s10 = price, n = 1,
        depthsum = 500, depthcount = 1,
    }
    return item
end

local function analysisOf(rows)
    return { entries = rows }
end

local tests = {}

function tests.clock_uses_the_local_hour_and_weekday()
    reset()
    clock.hour, clock.wday = 19, 7
    local item = M:Item(1, true)
    M:RecordSample(item, 500, NOW)
    eq(item.hours[1][2], 19, "stored hour")
    eq(item.hours[1][3], 7, "stored weekday")
    eq(item.hours[1][5], 1, "scan count")
end

function tests.clock_falls_back_to_the_epoch()
    reset()
    local original = date
    date = nil
    local ok, hour, weekday = pcall(function()
        local item = M:Item(2, true)
        M:RecordSample(item, 100, 3 * 86400 + 5 * 3600) -- day 3, 05:00 UTC
        return item.hours[1][2], item.hours[1][3]
    end)
    date = original
    assert(ok, hour)
    eq(hour, 5, "fallback hour")
    eq(weekday, 1, "day three of the epoch is a Sunday")
end

function tests.one_sample_per_hour_and_a_running_mean()
    reset()
    local item = M:Item(3, true)
    M:RecordSample(item, 100, NOW)
    M:RecordSample(item, 200, NOW + 60)
    M:RecordSample(item, 300, NOW + 120)
    eq(#item.hours, 1, "one sample in the hour")
    near(item.hours[1][4], 200, 1e-9, "running mean")
    eq(item.hours[1][5], 3, "three scans")
    M:RecordSample(item, 400, NOW + 3600)
    eq(#item.hours, 2, "the next hour is a new sample")
end

function tests.old_samples_are_pruned()
    reset()
    local item = M:Item(4, true)
    sample(4, math.floor(NOW / 86400) - 20, 3, 1, 100)
    M:RecordSample(item, 200, NOW)
    eq(#item.hours, 1, "20-day-old sample dropped")
    eq(item.hours[1][1], math.floor(NOW / 3600), "the new sample survives")
end

function tests.window_label_wraps_midnight()
    eq(M:WindowLabel({ start = 3, length = 2 }), "03:00-05:00", "plain window")
    eq(M:WindowLabel({ start = 23, length = 3 }), "23:00-02:00", "wrapped window")
    eq(M:WindowLabel({ start = 9, length = 1 }), "09:00-10:00", "one hour")
end

function tests.day_label_is_a_market_day()
    eq(M.DayLabel(20796), "9 Dec", "9 December 2026")
    eq(M.DayLabel(20785), "28 Nov", "28 November 2026")
end

function tests.item_timing_finds_the_cheapest_window()
    reset()
    for offset = 0, 9 do
        local dayIndex = 20780 + offset
        sample(10, dayIndex, 3, 1, 90, 2)
        sample(10, dayIndex, 4, 1, 95, 2)
        sample(10, dayIndex, 12, 3, 100, 2)
        sample(10, dayIndex, 13, 3, 105, 2)
    end
    local timing = assert(M:ItemTiming(10))
    eq(timing.best.start, 3, "best window starts at 03:00")
    eq(timing.best.length, 1, "one measured hour is enough to recommend")
    -- Typical is the median of the four hourly means (97.5), so the cheapest
    -- hour is read against the middle of the day, not against a single hour.
    near(timing.best.effect, 90 / 97.5 - 1, 0.001, "the cheap hour against typical")
    eq(timing.days, 10, "ten distinct days")
    eq(timing.samples, 80, "eighty scans")
    eq(timing.best.grade, "fair", "a fair guess after ten days at one hour")
end

function tests.item_timing_needs_samples()
    reset()
    eq(M:ItemTiming(11), nil, "no samples, no timing")
end

function tests.item_timing_ignores_a_single_day()
    reset()
    sample(12, 20790, 3, 1, 50)
    sample(12, 20790, 3, 1, 50)
    local timing = assert(M:ItemTiming(12))
    eq(timing.best.grade, "none", "one day is not a pattern")
end

function tests.plan_timing_weights_by_cost()
    reset()
    for offset = 0, 9 do
        local dayIndex = 20780 + offset
        sample(20, dayIndex, 8, 1, 90)    -- 10% below its usual 100
        sample(20, dayIndex, 20, 1, 100)
        sample(20, dayIndex, 21, 1, 100)
        sample(21, dayIndex, 8, 1, 100)   -- unchanged all day
        sample(21, dayIndex, 20, 1, 100)
        sample(21, dayIndex, 21, 1, 100)
    end
    local timing = M:Timing(analysisOf({
        { itemID = 20, missing = 10, cost = 300 },
        { itemID = 21, missing = 10, cost = 100 },
    }))
    eq(timing.totalItems, 2, "two reagents in the plan")
    eq(timing.coveredItems, 2, "both have timed prices")
    eq(timing.samples, 60, "samples are summed")
    near(timing.hours[8].ratio, 0.925, 0.001, "cost-weighted ratio")
    near(timing.hours[8].coverage, 1, 0.001, "both reagents covered at 08:00")
    near(timing.best.effect, -0.075, 0.001, "the plan is 7.5% cheaper at 08:00")
    eq(timing.best.start, 8, "best window is 08:00")
end

function tests.plan_timing_reports_partial_coverage()
    reset()
    for offset = 0, 9 do
        local dayIndex = 20780 + offset
        sample(30, dayIndex, 8, 1, 90)
        sample(30, dayIndex, 20, 1, 100)
    end
    local timing = M:Timing(analysisOf({
        { itemID = 30, missing = 10, cost = 300 },
        { itemID = 31, missing = 10, cost = 100 },
    }))
    eq(timing.coveredItems, 1, "one reagent has timed prices")
    near(timing.hours[8].coverage, 0.75, 1e-9, "coverage is the cost share")
    assert(timing.hint:find("1 of 2 reagents"), "hint names the missing reagent")
end

function tests.unclear_when_the_difference_is_noise()
    reset()
    for offset = 0, 9 do
        local dayIndex = 20780 + offset
        sample(40, dayIndex, 8, 1, 100 + (offset % 2) * 4)
        sample(40, dayIndex, 20, 1, 100)
        sample(41, dayIndex, 8, 1, 96 + (offset % 2) * 4)
        sample(41, dayIndex, 20, 1, 100)
    end
    local timing = M:Timing(analysisOf({
        { itemID = 40, missing = 10, cost = 200 },
        { itemID = 41, missing = 10, cost = 200 },
    }))
    eq(timing.grade, "unclear", "opposite reagents cancel out")
    assert(timing.verdict:find("No window clearly"), "verdict says it is unclear")
end

function tests.trend_reads_the_daily_means()
    reset()
    day(50, 20790, 100)
    day(50, 20791, 120)
    day(50, 20792, 90)
    local points, span = M:Trend(analysisOf({
        { itemID = 50, missing = 10, cost = 1000 },
    }))
    eq(span, 3, "three market days seen")
    eq(#points, 3, "three points drawn")
    eq(points[1].day, 20790, "oldest first")
    eq(points[3].day, 20792, "newest last")
    near(points[2].cost, 1200, 1e-6, "cost scales with the shortfall")
    near(points[1].coverage, 1, 1e-9, "full coverage on a priced day")
end

function tests.trend_skips_days_it_cannot_price()
    reset()
    day(60, 20790, 100)
    day(61, 20790, 100)
    day(60, 20791, 100)   -- 61 is missing on this day
    day(60, 20792, 100)
    day(61, 20792, 100)
    local points = M:Trend(analysisOf({
        { itemID = 60, missing = 10, cost = 100 },
        { itemID = 61, missing = 10, cost = 500 },
    }))
    eq(#points, 2, "the mostly-unpriced day is left out")
    eq(points[1].day, 20790, "first full day")
    eq(points[2].day, 20792, "second full day")
end

function tests.trend_and_timing_survive_an_empty_plan()
    reset()
    local timing = M:Timing(nil)
    eq(timing.samples, 0, "no samples")
    eq(timing.grade, "none", "no grade")
    eq(#timing.trend, 0, "no trend")
    assert(timing.verdict:find("No timed scans"), "verdict explains the empty state")
    eq(M:Timing(analysisOf({})).samples, 0, "an empty analysis is harmless")
end

function tests.local_day_does_not_follow_the_utc_day()
    reset()
    -- 2026-12-09 01:00 UTC is still 2026-12-08 in the player's evening.
    local item = M:Item(45, true)
    M:RecordSample(item, 100, 1796778000)
    eq(math.floor(item.hours[1][1] / 24), 20796, "the UTC hour bucket is the 9th")
    eq(item.hours[1][6], 20795, "the local day is the 8th")
    local timing = M:ItemTiming(45)
    eq(timing.days, 1, "one local day, not two")
end

function tests.capture_records_a_timed_sample()
    reset()
    M:Capture(42, { commodity = true, levels = { { 100, 500 } }, at = GetTime() })
    local item = assert(M:Item(42, false))
    eq(#item.hours, 1, "one timed sample from the scan")
    near(item.hours[1][4], 100, 1e-9, "ten-unit unit price")
    eq(item.hours[1][5], 1, "one scan in the hour")
    eq(item.scans, 1, "the daily history still counted the scan")
    -- A book that cannot cover ten units is not comparable, so it is not timed.
    M:Capture(43, { commodity = true, levels = { { 100, 3 } }, at = GetTime() + 1 })
    local shallow = assert(M:Item(43, false))
    eq(#shallow.hours, 0, "a shallow book leaves no timed sample")
end

function tests.prune_keeps_items_that_only_have_samples()
    reset()
    local item = M:Item(44, true)
    item.updated = time() - 999 * 86400
    item.hours[1] = { math.floor(time() / 3600), 12, 2, 100, 1 }
    M:Prune()
    assert(M:Item(44, false) ~= nil, "timed samples alone keep the reagent")
end

function tests.unpriced_reagent_does_not_count_toward_the_guess()
    reset()
    for offset = 0, 9 do
        local dayIndex = 20780 + offset
        sample(90, dayIndex, 8, 1, 90)
        sample(90, dayIndex, 20, 1, 100)
        sample(91, dayIndex, 8, 1, 90)
        sample(91, dayIndex, 20, 1, 100)
    end
    local timing = M:Timing(analysisOf({
        { itemID = 90, missing = 10, cost = 300 },
        { itemID = 91, missing = 10 }, -- no current price
    }))
    eq(timing.totalItems, 2, "both reagents are short")
    eq(timing.coveredItems, 1, "only the priced one shapes the window")
    eq(timing.samples, 20, "the unpriced reagent's samples are not counted")
    near(timing.hours[8].coverage, 1, 1e-9, "the priced reagent covers the bill")
end

function tests.fully_held_plan_still_has_a_basket()
    reset()
    -- Every reagent is in the bags, so the analysis has no shortfall rows at
    -- all.  The basket must still come from the bill and its books.
    ns.Price = { Known = function()
        return { commodity = true, levels = { { 100, 500 } } }
    end }
    local item = M:Item(100, true)
    item.days[20790] = { c1 = 1, s1 = 100, c10 = 1, s10 = 100,
        depthsum = 500, depthcount = 1 }
    item.days[20791] = { c1 = 1, s1 = 90, c10 = 1, s10 = 90,
        depthsum = 500, depthcount = 1 }
    local bill = { entries = {
        { itemID = 100, quantity = 10, missing = 0, name = "Held" },
    } }
    local timing = M:Timing({ entries = {}, missingCount = 0 }, bill)
    ns.Price = nil
    eq(timing.totalItems, 1, "the held reagent is part of the basket")
    eq(#timing.trend, 2, "the basket has a daily trend")
    near(timing.trend[1].cost, 1000, 1e-9, "first day at 100 each")
    near(timing.trend[2].cost, 900, 1e-9, "second day at 90 each")
    near(timing.cost, 1000, 1e-9, "the basket's current cost")
end

function tests.grade_thresholds()
    eq(M.Grade(-0.05, 0, 6, 2, 1, 2), "rough", "six scans on two days")
    eq(M.Grade(-0.05, 0, 12, 3, 1, 2), "fair", "twelve scans on three days")
    eq(M.Grade(-0.05, 0, 40, 7, 1, 3), "good", "forty scans on a week")
    eq(M.Grade(-0.05, 0.04, 40, 7, 1, 3), "unclear", "inside the noise")
    eq(M.Grade(-0.05, 0, 5, 7, 1, 3), "none", "too few scans")
    eq(M.Grade(-0.05, 0, 40, 1, 1, 3), "none", "one day only")
    eq(M.Grade(-0.05, 0, 40, 7, 0.4, 3), "none", "too little of the bill covered")
end

function tests.timing_lines_are_printable()
    reset()
    for offset = 0, 9 do
        sample(70, 20780 + offset, 8, 1, 90)
        sample(70, 20780 + offset, 20, 1, 100)
    end
    day(70, 20790, 100)
    local timing = M:Timing(analysisOf({
        { itemID = 70, missing = 10, cost = 100 },
    }))
    local lines = M:TimingLines(timing, "Test Plan")
    assert(#lines >= 5, "a readable report")
    eq(lines[1], "CraftPlan buy timing - Test Plan", "heading")
end

for name, test in pairs(tests) do
    reset()
    local ok, message = pcall(test)
    if ok then
        passed = passed + 1
    else
        failures = failures + 1
        print(("%s: %s"):format(name, tostring(message)))
    end
end

assert(failures == 0, failures .. " timing regression(s) failed")
print(passed .. " timing regression cases passed")
