-- Run from CraftPlan with Lua 5.1: lua tests/panel.lua
--
-- A headless pass over the main panel: build it, paint it with and without a
-- plan, and check the line that reports the auction house visit.  The widgets
-- are stubs, so this checks the glue and the layout arithmetic, not the pixels.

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
function methods:HookScript(name, fn) self.scripts[name] = fn end
function methods:SetText(text) self.text = text end
function methods:GetText() return self.text end
function methods:HasFocus() return false end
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
    -- ButtonFrameTemplate always carries one; the panel hides it on purpose.
    widget.CloseButton = newWidget("Button")
    if name then _G[name] = widget end
    return widget
end
UIParent = newWidget("Frame")
UISpecialFrames = {}
C_Timer = { After = function() end }
function GetTime() return 100 end

GameTooltip = {
    SetOwner = function() end,
    AddLine = function() end,
    AddDoubleLine = function() end,
    SetItemByID = function() return true end,
    Show = function() end,
    Hide = function() end,
}

local settings = { qty = 45, checkMail = true }
local billOn = true
local ns = {}
function ns:DB() return settings end
function ns:SelectedRecipeID() return 1 end
function ns:Quantity() return settings.qty end
function ns:ItemName(id) return "item " .. tostring(id) end
function ns:ItemIcon() return 12345 end
function ns:CheckMail() return true end
function ns:SetCheckMail() end
function ns:AgeText(seconds) return tostring(seconds) .. "s" end
function ns:Money(value) return ("%dg %ds"):format(
    math.floor((tonumber(value) or 0) / 10000), math.floor((tonumber(value) or 0) % 10000 / 100)) end
function ns:Print() end
function ns:RequestRefresh() end

ns.Bill = {}
function ns.Bill:Build(recipeID, crafts)
    if not billOn then return nil end
    return {
        recipeID = 1, name = "Green Lens", crafts = crafts, outputCount = crafts,
        outputItemID = 200, missingCount = 2,
        entries = {
            { itemID = 101, itemIDs = { 101 }, name = "Jade", quantity = 15,
                have = 2, mail = 0, incoming = 15, inMail = 15, effective = 17,
                missing = 0 },
            { itemID = 102, itemIDs = { 102 }, name = "Thick Leather",
                quantity = 150, have = 0, mail = 0, incoming = 0, inMail = 0,
                effective = 0, missing = 150 },
        },
    }
end

ns.Market = {
    Analyze = function()
        return { entries = {}, byItem = {}, priced = 1, cost = 1234,
            missingCount = 1, lowballCount = 0, partialCount = 0, cappedCount = 0 }
    end,
    Insight = function() return "+18% - Jade", { 1, 0.78, 0.28 } end,
    Money = function(_, value) return ("%dg %ds"):format(
        math.floor((tonumber(value) or 0) / 10000), math.floor((tonumber(value) or 0) % 10000 / 100)) end,
    DeltaText = function() return "+18%" end,
    DeltaColor = function() return { 1, 0.78, 0.28 } end,
    ScanBill = function() end,
    LegendLines = function() return {} end,
    Legend = function() end,
}
ns.Market.Money = function(self, value)
    return ("%dg %ds"):format(
        math.floor((tonumber(value) or 0) / 10000), math.floor((tonumber(value) or 0) % 10000 / 100))
end

ns.Profit = {
    Analyze = function() return { available = false } end,
    BestLabel = function() return nil end,
    TooltipLines = function() return {} end,
}
ns.Price = {
    scanning = false, FRESH_FOR = 600,
    EnsureFor = function() end,
    CostFor = function(_, itemID, quantity) return quantity * 100, false end,
    Age = function() return 60 end,
    UnitPrice = function() return 100 end,
}
ns.Auction = {
    GetActivity = function() return nil end,
    IsOpen = function() return true end,
    PendingQuote = function() return nil end,
    pending = nil,
}

local sessionView
ns.Session = {
    Money = function(value) return ("%dg %ds"):format(
        math.floor((tonumber(value) or 0) / 10000), math.floor((tonumber(value) or 0) % 10000 / 100)) end,
    Current = function() return sessionView end,
    TooltipLines = function() return { "Spent this visit: 512g 40s" } end,
}

assert(loadfile("UI.lua"))("CraftPlan", ns)
local UI = ns.UI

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

local tests = {}

function tests.panel_builds_without_a_plan()
    billOn = false
    sessionView = nil
    UI:Toggle()
    check(_G.CraftPlanFrame, "the panel frame was created")
    check(_G.CraftPlanFrame.shown, "the panel is shown")
    check(textMatching("No recipe selected"), "the empty panel says to pick a recipe")
    check(_G.CraftPlanFrame.height == 176, "the empty panel keeps room for the session line")
end

function tests.no_session_paints_nothing()
    check(textMatching("SPENT") == nil, "no visit, no spend line")
end

function tests.spent_and_return_are_reported()
    sessionView = {
        name = "Green Lens", bill = { crafts = 45 }, spent = 5124000,
        receive = 7041000, profit = 1917000, projection = { uncertain = false },
        count = 13, unpriced = 0, matches = true,
    }
    billOn = true
    UI:Refresh()
    local line = textMatching("SPENT 512g 40s")
    check(line, "the spend is on the panel")
    check(line.text:find("RETURNS 704g 10s", 1, true), "the return is on the panel: " .. line.text)
    check(_G.CraftPlanFrame.height == 144 + 2 * 32 + 62, "two reagents size the panel")
end

function tests.an_estimated_return_is_marked()
    sessionView.projection.uncertain = true
    UI:Refresh()
    check(textMatching("RETURNS ~704g 10s"), "an uncertain return carries a ~")
end

function tests.no_price_leaves_the_return_open()
    sessionView.receive, sessionView.profit, sessionView.projection = nil, nil, nil
    UI:Refresh()
    check(textMatching("RETURNS --"), "an unpriced plan says so instead of showing 0")
end

function tests.a_session_without_a_plan_still_reports_the_spend()
    billOn = false
    sessionView.bill = nil
    UI:Refresh()
    check(textMatching("SPENT 512g 40s"), "money spent is shown even with no plan")
    check(textMatching("no plan"), "and says why the return is missing")
    check(_G.CraftPlanFrame.height == 176, "the empty panel keeps its height")
    billOn = true
end

local order = {
    "panel_builds_without_a_plan",
    "no_session_paints_nothing",
    "spent_and_return_are_reported",
    "an_estimated_return_is_marked",
    "no_price_leaves_the_return_open",
    "a_session_without_a_plan_still_reports_the_spend",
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

assert(failures == 0, failures .. " panel check(s) failed")
print(passed .. " panel checks passed")
