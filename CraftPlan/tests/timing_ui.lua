-- Run from CraftPlan with Lua 5.1: lua tests/timing_ui.lua
--
-- A headless pass over the Market window's "when to buy" block: create the
-- frame, paint all three charts, fold it away and open it again.  The widgets
-- are stubs, so this checks the glue rather than the pixels.

local created = {}
local methods = {}

local function newWidget(kind)
    local widget = setmetatable({
        kind = kind, scripts = {}, shown = true, width = 0, height = 0,
    }, { __index = function(self, key)
        local method = methods[key]
        if method then return method end
        return function() end
    end })
    widget.TitleContainer = widget
    created[#created + 1] = widget
    return widget
end

function methods:SetSize(width, height) self.width, self.height = width, height end
function methods:SetWidth(width) self.width = width end
function methods:SetHeight(height) self.height = height end
function methods:GetWidth() return self.width end
function methods:GetHeight() return self.height end
function methods:Show() self.shown = true end
function methods:Hide() self.shown = false end
function methods:IsShown() return self.shown end
function methods:SetScript(name, fn) self.scripts[name] = fn end
function methods:SetText(text) self.text = text end
function methods:CreateTexture() return newWidget("Texture") end
function methods:CreateFontString() return newWidget("FontString") end
function methods:GetHighlightTexture() return newWidget("Texture") end
function methods:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
function methods:SetTextColor(r, g, b, a) self.textColor = { r, g, b, a } end

function CreateFrame(kind, name, parent)
    local widget = newWidget(kind or "Frame")
    widget.name = name
    widget.parent = parent
    if name then _G[name] = widget end
    return widget
end

UIParent = newWidget("Frame")
C_Timer = { After = function() end }
UISpecialFrames = {}
GameTooltip = {
    AddLine = function() end, AddDoubleLine = function() end,
    SetOwner = function() end, Show = function() end, Hide = function() end,
}

local ns = {}
local settings = {
    marketTimingOpen = true,
    market = { version = 2, factions = { Alliance = { items = {} } } },
}
function ns.DB() return settings end
function ns.SelectedRecipeID() return 1 end
function ns.Quantity() return 5 end
function ns.ItemIcon() return 12345 end
function ns.ItemName(id) return "Item " .. tostring(id) end
function ns.AgeText(seconds) return tostring(seconds) .. "s" end
function ns.AddCloseButton() return newWidget("Button") end
ns.Auction = { IsOpen = function() return true end }
ns.Price = { scanning = false, FRESH_FOR = 600, Age = function() return 120 end }

assert(loadfile("Market.lua"))("CraftPlan", ns)
assert(loadfile("MarketUI.lua"))("CraftPlan", ns)
local M = ns.Market

local bill = {
    name = "Test Plan", crafts = 5, outputCount = 5,
    entries = {
        { itemID = 50, name = "Reagent A", quantity = 50, missing = 50,
            have = 0, inMail = 0, cost = 300 },
        { itemID = 51, name = "Reagent B", quantity = 20, missing = 20,
            have = 0, inMail = 0, cost = 100 },
    },
}
local analysis = {
    entries = {
        { itemID = 50, name = "Reagent A", need = 50, missing = 50, cost = 300,
            avg = 6, ref = 6, delta = 0.01, refSource = "history", depth = 400,
            listings = 12, share = 0.75, commodity = true },
        { itemID = 51, name = "Reagent B", need = 20, missing = 20, cost = 100,
            avg = 5, ref = 5, delta = -0.01, refSource = "history", depth = 200,
            listings = 8, share = 0.25, commodity = true },
    },
    missingCount = 2, priced = 2, cost = 400, normalCost = 400, delta = 0,
    hasHistory = true, lowballCount = 0, partialCount = 0, cappedCount = 0,
    oldestAge = 120,
}
ns.Bill = { Build = function() return bill end }
ns.Market.Analyze = function() return analysis end

local failures, passed = 0, 0
local function check(ok, message)
    if not ok then error(message, 2) end
end
local function textMatching(needle)
    for _, widget in ipairs(created) do
        if type(widget.text) == "string" and widget.text:find(needle, 1, true) then
            return widget
        end
    end
    return nil
end

local function seedSamples()
    settings.market = { version = 2, factions = { Alliance = { items = {} } } }
    for offset = 1, 10 do
        local day = 20780 + offset
        for _, spec in ipairs({
            { 50, 9, 90 }, { 50, 19, 100 }, { 51, 9, 95 }, { 51, 19, 100 },
        }) do
            local item = M:Item(spec[1], true)
            item.hours[#item.hours + 1] = { day * 24 + spec[2], spec[2], 2, spec[3], 1 }
        end
    end
end

local tests = {}

function tests.window_paints_the_block()
    seedSamples()
    ns.MarketUI:Create()
    ns.MarketUI:Toggle()
    local timing = ns.MarketUI.timing
    check(timing and timing.samples == 40, "the block read the timed samples")
    check(timing.best and timing.best.start == 9, "the cheap hour is 09:00")
    check(ns.MarketUI:TimingTab() == "hours", "timed data opens on the hour chart")
    check(textMatching("WHEN TO BUY"), "the block title is there")
    check(textMatching("cheaper than usual"), "the verdict names the saving")
    local frame = _G.CraftPlanMarketFrame
    check(frame.height > 400, "the window grew for the block")
end

function tests.hour_bars_stay_inside_the_chart()
    ns.MarketUI:SetTimingTab("hours")
    local bars = 0
    for _, widget in ipairs(created) do
        if widget.width == 13 and widget.height and widget.height >= 2 then
            check(widget.height <= 46, "bar height stays inside the chart")
            bars = bars + 1
        end
    end
    check(bars == 24, "all twenty-four hours are drawn")
end

function tests.every_tab_paints()
    for _, tab in ipairs({ "days", "trend", "hours" }) do
        ns.MarketUI:SetTimingTab(tab)
        check(ns.MarketUI:TimingTab() == tab, "tab " .. tab .. " is selected")
    end
    ns.MarketUI:SetTimingTab("days")
    check(textMatching("weekdays measured"), "the weekday hint is painted")
end

function tests.collapse_and_reopen()
    ns.MarketUI:ToggleTiming()
    check(settings.marketTimingOpen == false, "collapsed state is saved")
    local frame = _G.CraftPlanMarketFrame
    check(frame.height < 400, "collapsing shrinks the window")
    check(textMatching("09:00"), "the folded header keeps the summary")
    ns.MarketUI:ToggleTiming()
    check(settings.marketTimingOpen == true, "open state is saved")
    check(frame.height > 400, "reopening grows the window again")
end

function tests.sparse_timing_prefers_the_trend()
    settings.market = { version = 2, factions = { Alliance = { items = {} } } }
    settings.marketTimingTab = nil
    for _, spec in ipairs({ { 50, 9, 90 }, { 50, 19, 100 }, { 51, 9, 95 }, { 51, 19, 100 } }) do
        local item = M:Item(spec[1], true)
        item.hours[#item.hours + 1] = { 20790 * 24 + spec[2], spec[2], 2, spec[3], 1 }
    end
    ns.MarketUI:Refresh()
    check(ns.MarketUI:TimingTab() == "trend", "one day of samples is not a window yet")
end

function tests.no_timed_data_shows_the_empty_state()
    settings.market = { version = 2, factions = { Alliance = { items = {} } } }
    ns.MarketUI:SetTimingTab("hours")
    ns.MarketUI:Refresh()
    check(textMatching("No timed scans yet"), "the empty state is explained")
end

function tests.no_daily_history_shows_the_trend_empty_state()
    ns.MarketUI:SetTimingTab("trend")
    ns.MarketUI:Refresh()
    check(textMatching("No daily prices yet"), "an empty trend says what to do")
end

function tests.no_recipe_hides_the_block()
    ns.Bill.Build = function() return nil end
    ns.MarketUI:Refresh()
    local frame = _G.CraftPlanMarketFrame
    check(frame.height < 320, "the block is gone without a plan")
    ns.Bill.Build = function() return bill end
    ns.MarketUI:Refresh()
    check(frame.height > 320, "and it comes back with one")
end

local heldAnalysis = {
    entries = {}, missingCount = 0, priced = 0, cost = 0, normalCost = 0,
    hasHistory = true, lowballCount = 0, partialCount = 0, cappedCount = 0,
}

function tests.fully_held_plan_still_shows_the_block()
    ns.Market.Analyze = function() return heldAnalysis end
    ns.MarketUI:Refresh()
    check(ns.MarketUI.timing and ns.MarketUI.timing.totalItems == 2,
        "the basket is read from the bill, not the shortfall")
    check(_G.CraftPlanMarketFrame.height > 400, "the block is shown for a held plan")
    check(textMatching("Nothing to buy today"), "the duplicated advice line is gone")
end

local order = {
    "window_paints_the_block",
    "hour_bars_stay_inside_the_chart",
    "every_tab_paints",
    "collapse_and_reopen",
    "sparse_timing_prefers_the_trend",
    "no_timed_data_shows_the_empty_state",
    "no_daily_history_shows_the_trend_empty_state",
    "no_recipe_hides_the_block",
    "fully_held_plan_still_shows_the_block",
}
for _, name in ipairs(order) do
    local test = tests[name]
    local ok, message = pcall(test)
    if ok then
        passed = passed + 1
    else
        failures = failures + 1
        print(("%s: %s"):format(name, tostring(message)))
    end
end

assert(failures == 0, failures .. " timing UI check(s) failed")
print(passed .. " timing UI checks passed")
