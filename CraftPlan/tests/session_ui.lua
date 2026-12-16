-- Run from CraftPlan with Lua 5.1: lua tests/session_ui.lua
--
-- A headless pass over the session window: both tabs, the empty states, the
-- history rows and the detail tooltips.  The widgets are stubs, so this checks
-- the glue rather than the pixels.

local created = {}
local methods = {}

local function newWidget(kind)
    local widget = setmetatable({ kind = kind, scripts = {}, shown = true, width = 0, height = 0 },
        { __index = function(_, key)
            local method = methods[key]
            if method then return method end
            return function() end
        end })
    widget.TitleContainer = widget
    created[#created + 1] = widget
    return widget
end

function methods:SetSize(width, height) self.width, self.height = width, height end
function methods:SetPoint(...) self.anchor = { ... } end
function methods:ClearAllPoints() self.anchor = nil end
function methods:SetWidth(width) self.width = width end
function methods:SetHeight(height) self.height = height end
function methods:GetWidth() return self.width end
function methods:GetHeight() return self.height end
function methods:GetLeft() return 0 end
function methods:GetTop() return 0 end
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
function methods:Enable() self.enabled = true end
function methods:Disable() self.enabled = false end

function CreateFrame(kind, name, parent)
    local widget = newWidget(kind or "Frame")
    widget.name = name
    widget.parent = parent
    if name then _G[name] = widget end
    return widget
end
UIParent = newWidget("Frame")
UISpecialFrames = {}
C_Timer = { After = function() end }

local tipLines = {}
GameTooltip = {
    SetOwner = function() end,
    AddLine = function(_, text) tipLines[#tipLines + 1] = text end,
    AddDoubleLine = function() end,
    Show = function() end,
    Hide = function() end,
}

local settings = {}
local ns = {}
function ns:DB() return settings end
function ns:Money(value) return tostring(value) .. "c" end
function ns:SetQuantity() end
function ns:ItemIcon() return 12345 end
function ns:ItemName(id) return "item " .. tostring(id) end
function ns:AgeText(seconds) return tostring(seconds) .. "s" end
function ns:AddCloseButton() return newWidget("Button") end
ns.Auction = { IsOpen = function() return true end }
ns.Price = { scanning = false }
ns.Market = { ScanBill = function(_, bill) ns.scanned = bill end }

-- The session module is tested on its own; here it is a fixed source.
local function view(overrides)
    local base = {
        name = "Green Lens", matches = true, recipeID = 1,
        bill = { recipeID = 1, name = "Green Lens", crafts = 45, outputCount = 45,
            outputItemID = 200 },
        projection = { route = "sell", receive = 7041000, gross = 7411579,
            cut = 0.05, uncertain = false, materials = 6200000, materialsKnown = true,
            outputCount = 45, outputItemID = 200, crafts = 45 },
        spent = 5124000, unpriced = 0, count = 13, startedAt = 1700000000,
        duration = 1920, receive = 7041000, profit = 1917000,
        purchases = {
            { itemID = 101, quantity = 180, copper = 3024000, at = 1700000010 },
            { itemID = 102, quantity = 300, copper = 2100000, at = 1700000200,
                estimate = true },
        },
    }
    for key, value in pairs(overrides or {}) do base[key] = value end
    return base
end

local current
local history, totals = {}, { count = 0, spend = 0, receive = 0, priced = 0, profit = 0 }
ns.Session = {
    Money = function(value) return ("%dg %ds"):format(
        math.floor((tonumber(value) or 0) / 10000), math.floor((tonumber(value) or 0) % 10000 / 100)) end,
    SpentText = function(_, data)
        local amount = tonumber(data.spent) or tonumber(data.spend) or 0
        if amount <= 0 and (data.unpriced or 0) > 0 then return "?" end
        return ns.Session.Money(amount)
    end,
    ClockText = function() return "19:42" end,
    Cost = function(_, entry) return entry.spend or entry.spent end,
    CostText = function(self, entry) return self:SpentText(entry) end,
    WhenText = function() return "Tue 19:42" end,
    Current = function() return current end,
    Active = function() return current ~= nil end,
    History = function() return history end,
    HistoryTotals = function() return totals end,
    Bill = function() return nil end,
    Purchases = function(_, data)
        local list = {}
        for _, line in ipairs(data.purchases or {}) do list[#list + 1] = line end
        table.sort(list, function(a, b) return (a.copper or -1) > (b.copper or -1) end)
        return list
    end,
    TooltipLines = function() return { "Spent this visit: 512g 40s" } end,
    ClearHistory = function() ns.cleared = true end,
}

assert(loadfile("SessionUI.lua"))("CraftPlan", ns)
local UI = ns.SessionUI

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
local function rowTexts()
    -- Rows are the widgets that carry a cell table; each entry is that row's
    -- cells, in column order.
    local list = {}
    for _, widget in ipairs(created) do
        if type(widget.text) == "table" and widget.shown ~= false then
            local cells = {}
            for index, cell in ipairs(widget.text) do cells[index] = cell.text end
            if cells[1] then list[#list + 1] = cells end
        end
    end
    return list
end

local tests = {}

function tests.history_restores_saved_position_on_first_open()
    settings.sessionPoint = { x = 974, y = 410 }
    UI:Toggle("history")
    local anchor = rawget(CraftPlanSessionFrame, "anchor")
    UI:Close()
    settings.sessionPoint = nil
    check(anchor and anchor[1] == "TOPLEFT" and anchor[2] == UIParent
        and anchor[3] == "BOTTOMLEFT" and anchor[4] == 974 and anchor[5] == 410,
        "a saved position must anchor the new session frame after reload")
end

function tests.history_empty_state()
    settings.sessionTab = "history"
    UI:Toggle()
    check(textMatching("No previous visits"), "the empty history is explained")
    check(textMatching("filed here"), "the empty history says what to do")
    check(_G.CraftPlanSessionFrame.height < 260, "the empty window is short")
end

function tests.history_lists_visits_newest_first()
    history = {
        { endedAt = 1000, name = "Older Plan", crafts = 10, spend = 10000, receive = 12000 },
        { endedAt = 2000, name = "Middle Plan", crafts = 20, spend = 20000, receive = 25000 },
        { endedAt = 3000, name = "Newest Plan", crafts = 45, spend = 5124000,
            receive = 7041000, gross = 7411579, cut = 0.05, outputCount = 45,
            purchases = { { itemID = 101, quantity = 180, copper = 3024000 } } },
    }
    totals = { count = 3, spend = 5154000, receive = 7077000, priced = 3, profit = 1923000 }
    UI:Refresh()

    check(textMatching("3 visits"), "the header counts the visits")
    check(textMatching("515g 40s"), "the header totals the spend")
    check(textMatching("Newest Plan"), "the newest visit is listed")
    check(textMatching("Older Plan"), "the oldest visit is listed")

    local rows = rowTexts()
    local newest, oldest
    for index, cells in ipairs(rows) do
        if cells[2] == "Newest Plan" then newest = index end
        if cells[2] == "Older Plan" then oldest = index end
    end
    check(newest and oldest and newest < oldest, "the newest visit comes first: "
        .. tostring(newest) .. " vs " .. tostring(oldest))
    check(_G.CraftPlanSessionFrame.height > 200, "the window grew for the rows")
    check(_G.CraftPlanSessionFrame.height < 260, "three visits do not need nine rows")
end

function tests.history_row_explains_itself()
    tipLines = {}
    for _, widget in ipairs(created) do
        if type(widget.tooltip) == "table" then
            widget.scripts.OnEnter(widget)
            break
        end
    end
    local joined = table.concat(tipLines, "\n")
    check(joined:find("Visit Tue 19:42", 1, true), "the tooltip names the visit")
    check(joined:find("before the 5%% cut"), "the tooltip shows the cut")
    check(joined:find("Purchases", 1, true), "the tooltip lists the purchases")
end

function tests.clearing_history_from_the_button()
    ns.cleared = nil
    local clear
    for _, widget in ipairs(created) do
        if widget.text == "Clear history" then clear = widget end
    end
    check(clear and clear.shown ~= false, "the clear button is offered on the history tab")
    clear.scripts.OnClick(clear)
    check(ns.cleared, "the button asks the session module to clear")
end

function tests.visit_tab_leads_with_spend_and_return()
    current = view()
    settings.sessionTab = "visit"
    UI:SetTab("visit")

    check(textMatching("Green Lens"), "the plan is named")
    check(textMatching("x45"), "the craft count is shown")
    check(textMatching("512g 40s"), "the spend is shown")
    check(textMatching("704g 10s"), "the return is shown")
    check(textMatching("+191g 70s"), "the cash profit is shown")
    check(textMatching("sell, 5% cut"), "the route and cut are named")
    check(textMatching("13 purchases"), "the purchase count is shown")
    check(textMatching("Started 19:42"), "the visit start is shown")

    local rows = rowTexts()
    check(rows[1] and (rows[1][1] == "item 101" or rows[1][1] == "item 102"),
        "the purchase rows are painted: " .. tostring(rows[1] and rows[1][1]))
end

function tests.estimated_purchase_is_marked()
    local data = view()
    data.purchases = { { itemID = 102, quantity = 300, copper = 900000,
        estimate = true, at = 1700000200 } }
    data.count, data.spent = 1, 900000
    data.projection.uncertain = true
    current = data
    UI:Refresh()
    check(textMatching("~90g 0s"), "an estimated cost carries a ~")
    check(textMatching("~704g 10s"), "an uncertain return carries a ~")
end

function tests.unpriced_purchase_is_not_shown_as_free()
    local data = view()
    data.spent, data.unpriced, data.count = 0, 1, 1
    data.purchases = { { itemID = 103, quantity = 5 } }
    data.projection, data.receive, data.profit = nil, nil, nil
    current = data
    UI:Refresh()
    check(textMatching("?"), "an unpriced purchase shows as ?")
    local status = textMatching("estimate")
    check(status, "the status line says the price is an estimate")
end

function tests.no_plan_leaves_the_return_open()
    local data = view()
    data.name, data.bill, data.projection = nil, nil, nil
    data.receive, data.profit = nil, nil
    current = data
    UI:Refresh()
    check(textMatching("No plan selected"), "the window says there is no plan")
    check(textMatching("no plan"), "the return is left unknown, not zero")
end

function tests.a_changed_plan_is_named()
    current = view({ matches = false, name = "Green Lens" })
    UI:Refresh()
    check(textMatching("plan changed since the first purchase"),
        "a mid-visit recipe change is called out")
end

function tests.no_visit_shows_the_empty_state()
    current = nil
    settings.sessionTab = "visit"
    UI:Refresh()
    check(textMatching("Nothing bought yet"), "the empty visit is explained")
    check(textMatching("first purchase"), "the empty visit says what starts it")
    check(_G.CraftPlanSessionFrame.height < 260, "the empty window is short")
end

function tests.scan_button_asks_the_market()
    ns.scanned = nil
    local scan
    for _, widget in ipairs(created) do
        if widget.text == "Scan prices" then scan = widget end
    end
    check(scan, "the scan button exists")
    scan.scripts.OnClick(scan)
    check(ns.scanned == nil, "with no plan and no session there is nothing to scan")
end

function tests.a_partial_batch_names_the_crafts_it_covers()
    local data = view()
    data.projection = { route = "sell", receive = 391166, gross = 411753,
        cut = 0.05, uncertain = false, crafts = 25, planCrafts = 45,
        partialBatch = true, outputCount = 25 }
    data.receive, data.profit = 391166, 391166 - 5124000
    data.batch = 25
    current = data
    settings.sessionTab = "visit"
    UI:Refresh()
    check(textMatching("bought for 25 of 45 crafts"), "the partial batch is named")
end

function tests.history_shows_the_share_of_the_plan()
    history = {
        { endedAt = 3000, name = "Green Lens", crafts = 25, planCrafts = 45,
            spend = 5124000, receive = 391166, outputCount = 25 },
    }
    totals = { count = 1, spend = 5124000, receive = 391166, priced = 1, profit = -4732834 }
    settings.sessionTab = "history"
    UI:Refresh()
    check(textMatching("25/45"), "the crafts column shows the share")

    tipLines = {}
    for _, widget in ipairs(created) do
        if type(widget.tooltip) == "table" and widget.text
            and widget.text[2] and widget.text[2].text == "Green Lens" then
            widget.scripts.OnEnter(widget)
            break
        end
    end
    local joined = table.concat(tipLines, "\n")
    check(joined:find("25 of the plan's 45 crafts", 1, true), joined)
end

local order = {
    "history_restores_saved_position_on_first_open",
    "history_empty_state",
    "history_lists_visits_newest_first",
    "history_row_explains_itself",
    "clearing_history_from_the_button",
    "visit_tab_leads_with_spend_and_return",
    "estimated_purchase_is_marked",
    "unpriced_purchase_is_not_shown_as_free",
    "no_plan_leaves_the_return_open",
    "a_changed_plan_is_named",
    "no_visit_shows_the_empty_state",
    "scan_button_asks_the_market",
    "a_partial_batch_names_the_crafts_it_covers",
    "history_shows_the_share_of_the_plan",
}

for _, name in ipairs(order) do
    local ok, message = pcall(tests[name])
    if ok then
        passed = passed + 1
    else
        failures = failures + 1
        print(("%s: %s"):format(name, tostring(message)))
    end
end

assert(failures == 0, failures .. " session UI check(s) failed")
print(passed .. " session UI checks passed")
