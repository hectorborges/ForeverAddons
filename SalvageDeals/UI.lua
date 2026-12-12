--[[--------------------------------------------------------------------------
Salvage Deals - the window.

One screen: filter rail on the left, a ranked table in the middle, the selected
craft's materials and disenchant table underneath, and the price book's state at
the bottom.  Everything is driven by Model.visibleRows, so sorting, filtering
and refreshing can never disagree with each other.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Theme = ns.Theme
local C = Theme.color
local UI = {}
ns.UI = UI

local PAD = 14
local HEADER_H = 84
local TOOLBAR_H = 30
local COLUMNS_H = 22
local FOOTER_H = 30
local SIDEBAR_W = 184
local DETAIL_H = 146          -- height with four rows: the smallest the panel gets
local DETAIL_ROWS = 8         -- every recipe in the catalogue fits (the widest has 8)
local DETAIL_ROW_H = 18
local DETAIL_HEAD = 48        -- summary line, then the column headers
local DETAIL_TAIL = 26        -- footer line and the action buttons
local ROW_H = 22
local MIN_W = 900
local MIN_H = 600

local SHORT_PROFESSION = {
    ["Alchemy"] = "Alchemy",
    ["Blacksmithing"] = "Blacksmith",
    ["Cooking"] = "Cooking",
    ["Enchanting"] = "Enchant",
    ["Engineering"] = "Engineering",
    ["First Aid"] = "First Aid",
    ["Fishing"] = "Fishing",
    ["Herbalism"] = "Herbalism",
    ["Leatherworking"] = "Leatherwork",
    ["Mining"] = "Mining",
    ["Skinning"] = "Skinning",
    ["Tailoring"] = "Tailoring",
}

local COLUMNS = {
    { key = "rank",   label = "#",          width = 26,  align = "LEFT" },
    { key = "item",   label = "CRAFTED ITEM", width = 250, align = "LEFT", sort = "name" },
    { key = "prof",   label = "PROFESSION", width = 104, align = "LEFT" },
    { key = "kind",   label = "KIND",       width = 46,  align = "LEFT", sort = "kind" },
    { key = "cost",   label = "COST",       width = 86,  align = "RIGHT", sort = "cost" },
    { key = "value",  label = "DE VALUE",   width = 88,  align = "RIGHT", sort = "value" },
    { key = "profit", label = "PROFIT",     width = 98,  align = "RIGHT", sort = "profit" },
    { key = "margin", label = "MARGIN",     width = 74,  align = "RIGHT", sort = "margin" },
    { key = "best",   label = "BEST",       width = 50,  align = "RIGHT", sort = "best" },
    { key = "dot",    label = "",           width = 14,  align = "LEFT" },
}

--------------------------------------------------------------------------------
-- Layout helpers
--------------------------------------------------------------------------------

local function ColumnLayout(width)
    local fixed = 0
    for _, column in ipairs(COLUMNS) do
        if column.key ~= "item" then fixed = fixed + column.width end
    end
    local itemWidth = math.max(140, width - fixed)
    local positions, x = {}, 0
    for _, column in ipairs(COLUMNS) do
        local columnWidth = (column.key == "item") and itemWidth or column.width
        positions[column.key] = { x = x, width = columnWidth }
        x = x + columnWidth
    end
    return positions, itemWidth
end

--- Copper value from "1g 50s 20c", "150" (gold) or "2s 40c".
local function ParseMoneyInput(text)
    text = tostring(text or ""):lower()
    local gold = tonumber(text:match("([%d%.]+)%s*g"))
    local silver = tonumber(text:match("([%d%.]+)%s*s"))
    local copper = tonumber(text:match("([%d%.]+)%s*c"))
    if not gold and not silver and not copper then
        local plain = tonumber(text:match("^%s*([%d%.]+)"))
        return plain and ns.Round(plain * 10000) or 0
    end
    return ns.Round((gold or 0) * 10000 + (silver or 0) * 100 + (copper or 0))
end

UI.ParseMoney = ParseMoneyInput

local function Truncate(text, maxChars)
    text = text or ""
    if #text <= maxChars then return text end
    return text:sub(1, math.max(1, maxChars - 1)) .. "..."
end

--------------------------------------------------------------------------------
-- Tooltip
--------------------------------------------------------------------------------

local tooltipLines = {}

local function GetTooltip()
    if UI.tooltip then return UI.tooltip end

    local tip = CreateFrame("Frame", "SalvageDealsTooltip", UIParent)
    tip:SetFrameStrata("TOOLTIP")
    tip:SetSize(280, 60)
    tip:EnableMouse(false)
    Theme.Skin(tip, { corners = false, sheenHeight = 24 })
    tip:Hide()

    tip.texts = {}
    tip.title = Theme.Label(tip, "", Theme.font.label)
    tip.title:SetPoint("TOPLEFT", 10, -8)
    tip.title:SetPoint("TOPRIGHT", -10, -8)
    tip.title:SetTextColor(Theme.RGBA(C.goldBright))

    for index = 1, 22 do
        local line = Theme.Label(tip, "", Theme.font.body)
        line:SetPoint("TOPLEFT", 10, 0)
        line:SetPoint("TOPRIGHT", -10, 0)
        line:SetHeight(13)
        tip.texts[index] = line
    end

    UI.tooltip = tip
    return tip
end

--- lines: array of { text, color, font, gap }
function UI:ShowTooltip(anchor, title, lines)
    if ns:Settings().tooltips == false then return end
    local tip = GetTooltip()

    tip.title:SetText(title or "")
    local y = -26
    local used = 0
    for _, entry in ipairs(lines or {}) do
        used = used + 1
        local line = tip.texts[used]
        if not line then break end
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", 10, y)
        line:SetPoint("TOPRIGHT", -10, y)
        line:SetText(entry.text or "")
        line:SetTextColor(Theme.RGBA(entry.color or C.text))
        if entry.font then line:SetFontObject(entry.font) end
        line:Show()
        y = y - (entry.gap or 13)
    end
    for index = used + 1, #tip.texts do
        tip.texts[index]:Hide()
    end

    local height = -y + 8
    tip:SetHeight(math.max(34, height))
    tip:ClearAllPoints()
    tip:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 6, -4)
    tip:Show()

    -- Keep it on screen.
    local screenWidth = UIParent:GetWidth()
    local left = tip:GetLeft() or 0
    if left < 4 then
        tip:ClearAllPoints()
        tip:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -6, -4)
    end
    local right = tip:GetRight() or 0
    if right > screenWidth - 4 then
        tip:ClearAllPoints()
        tip:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", -4, -4)
    end
end

function UI:HideTooltip()
    if UI.tooltip then UI.tooltip:Hide() end
end

--------------------------------------------------------------------------------
-- Row pool
--------------------------------------------------------------------------------

local function CreateRow(parent)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H)

    local bg = row:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(1, 1, 1, 0.018)
    row.bg = bg

    local hover = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    hover:SetAllPoints()
    hover:SetColorTexture(Theme.RGBA(C.rowHover))
    hover:Hide()
    row.hoverTexture = hover

    local accent = row:CreateTexture(nil, "ARTWORK")
    accent:SetPoint("TOPLEFT", 0, 0)
    accent:SetPoint("BOTTOMLEFT", 0, 0)
    accent:SetWidth(2)
    accent:SetColorTexture(Theme.RGBA(C.goldBright))
    accent:Hide()
    row.accent = accent

    row.rank = Theme.Label(row, "", Theme.font.body, C.textFaint)
    row.rank:SetJustifyH("RIGHT")

    row.icon = Theme.Icon(row, 16)

    row.name = Theme.Label(row, "", Theme.font.body, C.text)
    row.name:SetWordWrap(false)

    row.itemLevel = Theme.Label(row, "", Theme.font.body, C.textFaint)
    row.itemLevel:SetJustifyH("LEFT")

    row.prof = Theme.Label(row, "", Theme.font.body, C.textDim)

    row.kind = Theme.Label(row, "", Theme.font.body, C.textDim)

    row.cost = Theme.Label(row, "", Theme.font.body, C.text)
    row.cost:SetJustifyH("RIGHT")

    row.value = Theme.Label(row, "", Theme.font.body, C.textDim)
    row.value:SetJustifyH("RIGHT")

    row.profitBar = row:CreateTexture(nil, "ARTWORK")
    row.profitBar:SetHeight(14)
    row.profitBar:SetColorTexture(0.361, 0.827, 0.435, 0.10)

    row.profit = Theme.Label(row, "", Theme.font.body, C.text)
    row.profit:SetJustifyH("RIGHT")

    row.margin = Theme.Label(row, "", Theme.font.body, C.textDim)
    row.margin:SetJustifyH("RIGHT")

    row.best = Theme.Label(row, "", Theme.font.body, C.textDim)
    row.best:SetJustifyH("RIGHT")

    row.dot = row:CreateTexture(nil, "ARTWORK")
    row.dot:SetSize(6, 6)
    row.dot:SetColorTexture(1, 1, 1, 1)

    row:SetScript("OnEnter", function(self)
        if not self.row then return end
        self.hoverTexture:Show()
        if UI.selectedEntry ~= self.row then
            UI:ShowRowTooltip(self)
        end
    end)
    row:SetScript("OnLeave", function(self)
        self.hoverTexture:Hide()
        UI:HideTooltip()
    end)
    row:SetScript("OnClick", function(self, button)
        if not self.row then return end
        if button == "RightButton" then
            local item = self.row.item
            local link = ns:ItemLink(item.id)
            if ChatFrame1EditBox then
                ChatFrame1EditBox:Show()
                ChatFrame1EditBox:SetText(link)
                ChatFrame1EditBox:HighlightText()
            end
            UI:SetStatus("Item link ready in the chat box.", "info")
            return
        end
        if IsShiftKeyDown() then
            local link = ns:ItemLink(self.row.item.id)
            local chat = ChatFrame1EditBox
            if chat and chat:IsShown() then
                chat:Insert(link)
            else
                UI:SetStatus("Shift-click with the chat box open inserts the link.", "info")
            end
            return
        end
        UI:SelectRow(self.row)
    end)

    -- Right-click must reach the row, so the row is a Button with both buttons.
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    return row
end

local POOL_SIZE = 42

function UI:AcquireRow(index)
    self.rowPool = self.rowPool or {}
    local row = self.rowPool[index]
    if not row then
        row = CreateRow(self.list.content)
        self.rowPool[index] = row
    end
    return row
end

function UI:LayoutRow(row, width, positions)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", self.list.content, "TOPLEFT", 0, -row.offset)
    row:SetPoint("RIGHT", self.list.content, "RIGHT", 0, 0)

    local itemPos = positions.item
    row.rank:ClearAllPoints()
    row.rank:SetPoint("RIGHT", row, "LEFT", positions.rank.x + positions.rank.width - 6, 0)
    row.rank:SetWidth(positions.rank.width)

    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", row, "LEFT", positions.item.x + 2, 0)

    row.name:ClearAllPoints()
    row.name:SetPoint("LEFT", row, "LEFT", positions.item.x + 24, 0)
    local entry = row.row
    if type(entry) ~= "table" then entry = nil end
    local suffix = (entry and entry.itemLevel) and ("· " .. entry.itemLevel) or ""
    row.itemLevel:SetText(suffix)
    local nameWidth = math.max(60, itemPos.width - 90)
    row.name:SetWidth(nameWidth)
    row.itemLevel:ClearAllPoints()
    row.itemLevel:SetPoint("LEFT", row.name, "RIGHT", 6, 0)

    row.prof:ClearAllPoints()
    row.prof:SetPoint("LEFT", row, "LEFT", positions.prof.x, 0)
    row.prof:SetWidth(positions.prof.width - 4)

    row.kind:ClearAllPoints()
    row.kind:SetPoint("LEFT", row, "LEFT", positions.kind.x, 0)
    row.kind:SetWidth(positions.kind.width - 4)

    row.cost:ClearAllPoints()
    row.cost:SetPoint("RIGHT", row, "LEFT", positions.cost.x + positions.cost.width - 6, 0)
    row.cost:SetWidth(positions.cost.width)

    row.value:ClearAllPoints()
    row.value:SetPoint("RIGHT", row, "LEFT", positions.value.x + positions.value.width - 6, 0)
    row.value:SetWidth(positions.value.width)

    row.profit:ClearAllPoints()
    row.profit:SetPoint("RIGHT", row, "LEFT", positions.profit.x + positions.profit.width - 6, 0)
    row.profit:SetWidth(positions.profit.width)
    row.profitBar:ClearAllPoints()
    row.profitBar:SetPoint("RIGHT", row, "LEFT", positions.profit.x + positions.profit.width - 2, 0)
    row.profitBar:SetWidth(0)

    row.margin:ClearAllPoints()
    row.margin:SetPoint("RIGHT", row, "LEFT", positions.margin.x + positions.margin.width - 2, 0)
    row.margin:SetWidth(positions.margin.width)

    row.best:ClearAllPoints()
    row.best:SetPoint("RIGHT", row, "LEFT", positions.best.x + positions.best.width - 2, 0)
    row.best:SetWidth(positions.best.width)

    row.dot:ClearAllPoints()
    row.dot:SetPoint("LEFT", row, "LEFT", positions.dot.x + 4, 0)
end

--------------------------------------------------------------------------------
-- Row contents
--------------------------------------------------------------------------------

local CONFIDENCE_COLOR = { C.red, C.amber, C.green }

function UI:FillRow(row, entry, index, positions, maxProfit)
    row.row = entry
    row.offset = (index - 1) * ROW_H
    row:SetHeight(ROW_H)

    row.bg:SetColorTexture(1, 1, 1, (index % 2 == 0) and 0.037 or 0.018)
    row.profitBar:SetWidth(0)

    row.rank:SetText(tostring(entry.rank or index))

    row.icon:SetItem(entry.itemID)

    local r, g, b = ns.QualityColor(entry.quality)
    row.name:SetText(Truncate(entry.name or "?", math.floor((positions.item.width - 90) / 6.2)))
    row.name:SetTextColor(r, g, b)

    row.prof:SetText(SHORT_PROFESSION[entry.profession] or entry.profession or "")

    local buying = entry.kind == "buy"
    row.kind:SetText(buying and "Buy" or "Craft")
    row.kind:SetTextColor(Theme.RGBA(buying and C.goldDim or C.textFaint))

    row.cost:SetText(ns.Money(entry.cost))
    row.cost:SetTextColor(Theme.RGBA(entry.costComplete and C.text or C.amber))

    if entry.value then
        local amber = (ns:Settings().view ~= "vendor") and entry.flags.dePartial
        row.value:SetText(ns.Money(entry.value))
        row.value:SetTextColor(Theme.RGBA(amber and C.amber or C.textDim))
    else
        row.value:SetText("?")
        row.value:SetTextColor(Theme.RGBA(C.textFaint))
    end

    if entry.profit then
        row.profit:SetText(ns.MoneySigned(entry.profit))
        local color = (entry.profit >= 0) and C.green or C.red
        row.profit:SetTextColor(Theme.RGBA(color))
        if maxProfit and maxProfit > 0 and entry.profit > 0 then
            local fraction = ns.Clamp(entry.profit / maxProfit, 0, 1)
            row.profitBar:SetWidth(math.max(2, (positions.profit.width - 10) * fraction))
            row.profitBar:SetColorTexture(0.361, 0.827, 0.435, 0.11)
        end
    else
        row.profit:SetText("-")
        row.profit:SetTextColor(Theme.RGBA(C.textFaint))
    end

    if entry.margin then
        row.margin:SetText(ns.Percent(entry.margin))
        local color = (entry.margin >= 0) and C.greenDim or C.red
        row.margin:SetTextColor(Theme.RGBA(color))
    else
        row.margin:SetText("-")
        row.margin:SetTextColor(Theme.RGBA(C.textFaint))
    end

    -- BEST: profit times margin, as a score out of the best row on screen, so
    -- the column compares the rows you are actually looking at.
    if entry.best and self.maxBest and self.maxBest > 0 then
        local score = ns.Clamp(entry.best / self.maxBest, 0, 1)
        row.best:SetText(tostring(math.floor(score * 100 + 0.5)))
        local color = (score >= 0.75 and C.green) or (score >= 0.40 and C.gold) or C.textDim
        row.best:SetTextColor(Theme.RGBA(color))
    else
        row.best:SetText("-")
        row.best:SetTextColor(Theme.RGBA(C.textFaint))
    end

    row.dot:SetColorTexture(Theme.RGBA(CONFIDENCE_COLOR[entry.confidence or 1] or C.amber))

    if self.selectedEntry ~= nil and row.row == self.selectedEntry then
        row.accent:Show()
        row.bg:SetColorTexture(1, 0.82, 0.4, 0.085)
    else
        row.accent:Hide()
    end
    row:Show()
end

--------------------------------------------------------------------------------
-- Tooltip content
--------------------------------------------------------------------------------

function UI:ShowRowTooltip(row)
    local entry = row.row
    if not entry then return end

    local lines = {}
    local function add(text, color, gap) lines[#lines + 1] = { text = text, color = color, gap = gap } end

    if entry.kind == "buy" then
        add(("Bought at the auction house  ·  iLvl %d"):format(entry.itemLevel or 0), C.textDim)
    else
        add(("%s  ·  iLvl %d"):format(entry.profession or "?", entry.itemLevel or 0), C.textDim)
    end
    if entry.made and entry.made > 1 then
        add(("makes %s per craft"):format(entry.made), C.textDim)
    end
    add(" ", C.text, 6)

    add(("Cost   %s"):format(ns.MoneyExact(entry.cost)), C.text)
    if entry.breakEven and entry.breakEven > 0 then
        local floor = entry.marginFloor or 0
        if entry.stopPrice and floor > 0 then
            add(("Stop buying over   %s   (%d%% margin)"):format(
                ns.MoneyExact(entry.stopPrice), ns.Round(floor * 100)), C.goldBright)
            add(("    break-even   %s"):format(ns.MoneyExact(entry.breakEven)), C.textFaint, 11)
        else
            add(("Do not pay over   %s"):format(ns.MoneyExact(entry.breakEven)), C.goldDim)
            add("    no margin floor set - /sd margin 10 to hold one", C.textFaint, 11)
        end
        if entry.made > 1 and entry.buyLimit then
            add(("    Buy limit per item   %s"):format(ns.MoneyExact(entry.buyLimit)), C.goldDim)
        end
        if (entry.affordUnits or 0) > 0 then
            local book = ns.Prices:Get(entry.itemID)
            if book and book.summary then
                add(("    Up to %d listed. Check exact prices before buying."):format(
                    entry.affordUnits), C.amber, 11)
            else
                add(("    %d listed at or below that   %s"):format(
                    entry.affordUnits, ns.Money(entry.affordCost or 0)), C.textFaint, 11)
            end
        end
    end
    if entry.kind == "buy" then
        add("    one, at the auction house price", C.textDim, 11)
    end
    for index, line in ipairs(entry.reagentLines) do
        if entry.kind == "buy" then break end
        if index > 4 then
            add(("    + %d more materials"):format(#entry.reagentLines - 4), C.textFaint, 11)
            break
        end
        local name = ns:ItemName(line.itemID)
        local amount = line.cost and ns.Money(line.cost) or "no price"
        add(("    %dx %s   %s"):format(line.count, Truncate(name, 22), amount),
            line.cost and C.textDim or C.amber, 11)
    end

    add(" ", C.text, 6)
    if ns:Settings().view == "vendor" then
        add(("Vendor pays   %s"):format(ns.MoneyExact(entry.vendorValue or 0)), C.text)
        if entry.sellProfit then
            add(("Sell on AH   %s net  ->  %s"):format(
                ns.Money(entry.sellNet), ns.MoneySigned(entry.sellProfit)), C.textDim)
        end
    elseif entry.deNet then
        local cut = ns:Settings().cut or ns.DEFAULT_CUT
        add(("Disenchant   %s net  (after %g%% auction house cut)"):format(
            ns.MoneyExact(entry.deNet), cut * 100), C.text)
        if entry.salvager then
            add(("    Arcane Salvager (%g%% chance of one extra dust or essence)"):format(
                (entry.salvagerBonus or 0.5) * 100), C.textFaint, 11)
        end
        for index, line in ipairs(entry.de.rows or {}) do
            if index > 3 then break end
            local chance = line.chance and ("%.1f%%"):format(line.chance) or ""
            add(("    %.2fx %s   %s"):format(line.perCast, Truncate(ns:ItemName(line.itemID), 20), chance),
                C.textDim, 11)
        end
        local source = entry.deEstimate and entry.deEstimate.source == "measured"
            and ("measured from %d casts"):format(entry.deEstimate.samples or 0)
            or ("Classic table · iLvl %s"):format(entry.deEstimate and entry.deEstimate.range or "?")
        add("    " .. source, C.textFaint, 11)
        local note = entry.deEstimate and entry.deEstimate.note
        if note then
            add("    " .. Truncate(note, 64), C.textFaint, 11)
        end
    else
        add("Disenchant   no verified table", C.amber)
    end

    add(" ", C.text, 7)
    if entry.profit then
        add(("Profit   %s   (%s)"):format(ns.MoneySigned(entry.profit), ns.Percent(entry.margin)),
            entry.profit >= 0 and C.green or C.red)
    end
    if ns:Settings().view ~= "vendor" then
        if entry.sellProfit then
            add(("Sell on AH   %s net  ->  %s"):format(ns.Money(entry.sellNet), ns.MoneySigned(entry.sellProfit)),
                entry.sellProfit >= 0 and C.text or C.textDim)
        end
        if entry.vendorProfit then
            add(("Vendor floor   %s"):format(ns.MoneySigned(entry.vendorProfit)), C.textFaint)
        end
    end

    if entry.flags.thin then
        add("A listing too thin to cover the recipe - the cost is an estimate.", C.amber, 11)
    end
    if entry.flags.summary then
        add("Browse shows the lowest price only. Scan this recipe to verify the quantity.", C.amber, 11)
    end
    if entry.flags.dePartial and ns:Settings().view ~= "vendor" then
        add("Some disenchant material has no price yet.", C.amber, 11)
    end
    if entry.priceAge and entry.priceAge > 0 then
        add(("Prices checked %s."):format(ns.Age(entry.priceAge)), C.textFaint, 11)
    end

    add("Click to pin  ·  Shift-click for a link", C.textFaint, 11)

    self:ShowTooltip(row, entry.name, lines)
end

--------------------------------------------------------------------------------
-- Detail panel
--------------------------------------------------------------------------------

local function CreateDetail(parent)
    local detail = CreateFrame("Frame", nil, parent)
    detail:SetHeight(DETAIL_H)

    detail.divider = Theme.Divider(detail)
    detail.divider:SetPoint("TOPLEFT")
    detail.divider:SetPoint("TOPRIGHT")

    detail.title = Theme.Label(detail, "Select a craft to see its materials and disenchants.",
        Theme.font.body, C.textFaint)
    detail.title:SetPoint("TOPLEFT", 2, -10)

    detail.summary = Theme.Label(detail, "", Theme.font.body, C.text)
    detail.summary:SetPoint("TOPLEFT", 2, -10)

    detail.leftHeader = Theme.Label(detail, "MATERIALS  ·  cost to buy", Theme.font.body, C.goldDim)
    detail.leftHeader:SetPoint("TOPLEFT", 2, -32)

    detail.rightHeader = Theme.Label(detail, "DISENCHANTS INTO  ·  value per disenchant", Theme.font.body, C.goldDim)
    detail.rightHeader:SetPoint("TOPLEFT", 2, -32)

    local function CreateDetailLine()
        -- A button, not a plain frame: a material row buys that material when
        -- it is clicked (see Purchase.lua), so it has to take clicks and show a
        -- hover highlight.
        local line = CreateFrame("Button", nil, detail)
        line:SetHeight(18)
        line:RegisterForClicks("LeftButtonUp")
        line.highlight = line:CreateTexture(nil, "HIGHLIGHT")
        line.highlight:SetAllPoints()
        line.highlight:SetColorTexture(Theme.RGBA(C.gold, 0.10))
        line.icon = Theme.Icon(line, 14)
        line.icon:SetPoint("LEFT", 4, 0)
        line.name = Theme.Label(line, "", Theme.font.body, C.textDim)
        line.name:SetPoint("LEFT", 24, 0)
        line.amount = Theme.Label(line, "", Theme.font.body, C.textFaint)
        line.amount:SetPoint("LEFT", 150, 0)
        line.chance = Theme.Label(line, "", Theme.font.body, C.textFaint)
        line.chance:SetPoint("LEFT", 196, 0)
        line.value = Theme.Label(line, "", Theme.font.body, C.textDim)
        line.value:SetJustifyH("RIGHT")
        line:Hide()

        line:SetScript("OnClick", function(self)
            if self.clickItem and ns.Purchase then
                ns.Purchase:Click(self.clickItem, self.clickCount or 1)
            end
        end)
        line:SetScript("OnEnter", function(self)
            if not self.tipLines then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(self.tipTitle or "", 1, 0.82, 0.4)
            for _, text in ipairs(self.tipLines) do
                GameTooltip:AddLine(text, 1, 1, 1, true)
            end
            GameTooltip:Show()
        end)
        line:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return line
    end

    detail.leftRows = {}
    for index = 1, DETAIL_ROWS do
        detail.leftRows[index] = CreateDetailLine()
    end
    detail.rightRows = {}
    for index = 1, 4 do
        detail.rightRows[index] = CreateDetailLine()
    end

    detail.footer = Theme.Label(detail, "", Theme.font.body, C.textFaint)
    detail.footer:SetPoint("BOTTOMLEFT", 2, 6)
    detail.footer:SetPoint("RIGHT", detail, "RIGHT", -220, 0)

    detail.actions = CreateFrame("Frame", nil, detail)
    detail.actions:SetPoint("BOTTOMRIGHT", -2, 3)

    return detail
end

--------------------------------------------------------------------------------
-- Frame construction
--------------------------------------------------------------------------------

--- A window bigger than the screen loses its bottom half; fit it to the client.
local function FittedSize()
    local settings = ns:Settings()
    local uiWidth = (UIParent.GetWidth and UIParent:GetWidth()) or 1010
    local uiHeight = (UIParent.GetHeight and UIParent:GetHeight()) or 660
    local width = math.min(settings.width or 1010, math.max(900, uiWidth - 40))
    local height = math.min(settings.height or 660, math.max(600, uiHeight - 60))
    return width, height
end

local function CreateMainFrame()
    local frame = CreateFrame("Frame", "SalvageDealsFrame", UIParent)
    frame:SetSize(FittedSize())
    -- The auction house is a full-screen frame; a DIALOG panel can sit under it
    -- and stop receiving clicks while still being painted.  Go above it.
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(240)
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    Theme.Skin(frame, { sheenHeight = 160 })

    local point = ns:Settings().point or { "CENTER", "CENTER", 0, 0 }
    local uiScale = UIParent:GetEffectiveScale() or 1
    frame:SetPoint(point[1] or "CENTER", UIParent, point[2] or "CENTER",
        (point[3] or 0) / uiScale, (point[4] or 0) / uiScale)
    table.insert(UISpecialFrames, "SalvageDealsFrame")

    frame:SetScript("OnDragStart", function(self)
        if self.resizing then return end
        self:StartMoving()
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local settings = ns:Settings()
        local scale = UIParent:GetEffectiveScale() or 1
        local left = (self:GetLeft() or 0) / scale
        local bottom = (self:GetBottom() or 0) / scale
        settings.point = { "BOTTOMLEFT", "BOTTOMLEFT", ns.Round(left), ns.Round(bottom) }
    end)

    -- Header ------------------------------------------------------------
    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(HEADER_H)
    frame.header = header

    local headerBand = header:CreateTexture(nil, "BACKGROUND")
    headerBand:SetAllPoints()
    headerBand:SetColorTexture(Theme.RGBA(C.header, 0.65))

    local headerLine = Theme.Divider(header, 0.9)
    headerLine:SetPoint("BOTTOMLEFT")
    headerLine:SetPoint("BOTTOMRIGHT")

    local logoBorder = CreateFrame("Frame", nil, header)
    logoBorder:SetSize(30, 30)
    logoBorder:SetPoint("TOPLEFT", 14, -13)
    local borderTexture = logoBorder:CreateTexture(nil, "BACKGROUND")
    borderTexture:SetAllPoints()
    borderTexture:SetColorTexture(Theme.RGBA(C.borderSoft, 0.9))
    local logo = logoBorder:CreateTexture(nil, "ARTWORK")
    logo:SetPoint("TOPLEFT", 1, -1)
    logo:SetPoint("BOTTOMRIGHT", -1, 1)
    logo:SetTexture("Interface\\Icons\\Trade_Enchanting")
    logo:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    frame.logo = logo

    local title = Theme.Label(header, "SALVAGE DEALS", Theme.font.label, C.goldBright)
    title:SetPoint("TOPLEFT", 54, -12)
    local subtitle = Theme.Label(header, "craft it, break it, sell what falls out", Theme.font.body, C.textDim)
    subtitle:SetPoint("TOPLEFT", 55, -31)

    local viewSalvage = Theme.Chip(header, "Salvage deals", 106)
    viewSalvage:SetPoint("TOPLEFT", 54, -45)
    viewSalvage:SetScript("OnClick", function()
        ns:SetSetting("view", "salvage")
        UI:RefreshView()
        UI:RefreshSidebar()
    end)
    frame.viewSalvage = viewSalvage

    local viewVendor = Theme.Chip(header, "Vendor flips", 98)
    viewVendor:SetPoint("TOPLEFT", viewSalvage, "TOPRIGHT", 6, 0)
    viewVendor:SetScript("OnClick", function()
        ns:SetSetting("view", "vendor")
        UI:RefreshView()
        UI:RefreshSidebar()
    end)
    frame.viewVendor = viewVendor

    local coverage = Theme.Label(header, "", Theme.font.body, C.textFaint)
    coverage:SetPoint("TOPRIGHT", -44, -14)
    coverage:SetJustifyH("RIGHT")
    header.coverage = coverage

    local profitable = Theme.Label(header, "", Theme.font.body, C.green)
    profitable:SetPoint("TOPRIGHT", -44, -31)
    profitable:SetJustifyH("RIGHT")
    header.profitable = profitable

    local close = Theme.IconButton(header, 18)
    close:SetPoint("TOPRIGHT", -12, -12)
    close:SetScript("OnClick", function() UI:Hide() end)

    -- Sidebar -----------------------------------------------------------
    local sidebar = CreateFrame("Frame", nil, frame)
    sidebar:SetPoint("TOPLEFT", PAD, -(HEADER_H + 10))
    sidebar:SetWidth(SIDEBAR_W)
    frame.sidebar = sidebar

    local professionLabel = Theme.Label(sidebar, "PROFESSION", Theme.font.body, C.goldDim)
    professionLabel:SetPoint("TOPLEFT", 0, 0)

    sidebar.professionChips = {}
    local professionHolder = CreateFrame("Frame", nil, sidebar)
    professionHolder:SetPoint("TOPLEFT", 0, -16)
    professionHolder:SetWidth(SIDEBAR_W)
    professionHolder:SetHeight(160)
    sidebar.professionHolder = professionHolder
    sidebar.professionList = Theme.List(professionHolder)

    local qualityLabel = Theme.Label(sidebar, "QUALITY", Theme.font.body, C.goldDim)
    qualityLabel:SetPoint("TOPLEFT", 0, -16)
    sidebar.qualityLabel = qualityLabel

    sidebar.qualityChips = {}
    local qualityHolder = CreateFrame("Frame", nil, sidebar)
    qualityHolder:SetWidth(SIDEBAR_W)
    qualityHolder:SetHeight(20)
    sidebar.qualityHolder = qualityHolder

    local filterLabel = Theme.Label(sidebar, "ONLY SHOW", Theme.font.body, C.goldDim)
    sidebar.filterLabel = filterLabel

    local function Toggle(label, key, width)
        local chip = Theme.Chip(sidebar, label, width or SIDEBAR_W)
        chip:SetScript("OnClick", function()
            local settings = ns:Settings()
            ns:SetSetting(key, not settings[key])
            UI:RefreshSidebar()
        end)
        return chip
    end

    sidebar.toggleProfitable = Toggle("Profitable crafts", "onlyProfitable")
    sidebar.toggleKnown = Toggle("Recipes I know", "knownOnly")
    sidebar.toggleInGame = Toggle("Released only", "inGameOnly")
    sidebar.toggleThin = Toggle("Hide thin markets", "hideThin")

    -- A tick box rather than a chip: this is not a filter, it is the assumption
    -- the profit is worked out with.  On by default, since that is how the
    -- player disenchants greens.
    local salvager = Theme.Check(sidebar, "Arcane Salvager", SIDEBAR_W - 12)
    salvager.onToggle = function(checked)
        ns:SetSetting("salvager", checked)
        UI:RefreshSidebar()
    end
    salvager.onTooltip = function(tip)
        local bonus = tonumber(ns:Settings().salvagerBonus) or 0.5
        tip:SetText("Arcane Salvager", 1, 0.82, 0.4)
        tip:AddLine("Greens only. When dust or essence drops, it has a chance to drop one more unit; the ranking counts that extra material as value. Shards, and blue or purple items, are unaffected.", 1, 1, 1, true)
        tip:AddLine(("Chance used: %g%%. /sd salvager bonus <pct> changes it."):format(bonus * 100), 0.8, 0.8, 0.8, true)
        tip:AddLine("Turn it off to rank greens without the buff.", 0.8, 0.8, 0.8, true)
    end
    sidebar.salvagerCheck = salvager

    local minLabel = Theme.Label(sidebar, "MIN PROFIT", Theme.font.body, C.goldDim)
    minLabel:SetPoint("TOPLEFT", 0, -16)
    sidebar.minLabel = minLabel

    sidebar.minBox = Theme.EditBox(sidebar, SIDEBAR_W, 20, "1s")
    sidebar.minBox.box:SetNumeric(false)
    sidebar.minBox.box:SetScript("OnEnterPressed", function(self)
        ns:SetSetting("minProfit", ParseMoneyInput(self:GetText()))
        UI:RefreshFooter()
        self:ClearFocus()
    end)

    local maxLabel = Theme.Label(sidebar, "BUDGET PER CRAFT", Theme.font.body, C.goldDim)
    sidebar.maxLabel = maxLabel

    sidebar.maxBox = Theme.EditBox(sidebar, SIDEBAR_W, 20, "no limit")
    sidebar.maxBox.box:SetScript("OnEnterPressed", function(self)
        ns:SetSetting("maxCost", ParseMoneyInput(self:GetText()))
        UI:RefreshFooter()
        self:ClearFocus()
    end)

    -- Toolbar -----------------------------------------------------------
    local toolbar = CreateFrame("Frame", nil, frame)
    toolbar:SetPoint("TOPLEFT", SIDEBAR_W + PAD + 18, -(HEADER_H + 10))
    toolbar:SetPoint("TOPRIGHT", -PAD, -(HEADER_H + 10))
    toolbar:SetHeight(TOOLBAR_H)
    frame.toolbar = toolbar

    local search = Theme.EditBox(toolbar, 232, 22, "Search item, reagent, profession")
    search:SetPoint("LEFT", 0, 0)
    search.box:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        if text ~= "" then search.hint:Hide() else search.hint:Show() end
        if (ns:Settings().search or "") == text then return end
        ns:Settings().search = text
        ns:QueueRebuild(0.12)
    end)
    frame.search = search

    -- Margin floor, next to the search: the default "deals only" view hides
    -- anything that returns less than 10% on its material cost.
    local marginLabel = Theme.Label(toolbar, "MARGIN >=", Theme.font.body, C.textFaint)
    marginLabel:SetPoint("LEFT", 240, 0)
    marginLabel:SetWidth(64)

    local marginBox = Theme.EditBox(toolbar, 52, 22, "10")
    marginBox:SetPoint("LEFT", 306, 0)
    marginBox.box:SetScript("OnEnterPressed", function(self)
        local percent = tonumber((self:GetText() or ""):match("([%d%.]+)"))
        ns:SetSetting("minMargin", percent and (percent / 100) or 0)
        UI:RefreshFooter()
        self:ClearFocus()
    end)
    frame.marginBox = marginBox

    local marginPercent = Theme.Label(toolbar, "%", Theme.font.body, C.textFaint)
    marginPercent:SetPoint("LEFT", 362, 0)

    local scan = Theme.Button(toolbar, "Scan prices", 104, 22)
    scan:SetPoint("RIGHT", -2, 0)
    scan:SetScript("OnClick", function() UI:Scan() end)
    frame.scanButton = scan

    local stop = Theme.Button(toolbar, "Stop", 52, 22)
    stop:SetPoint("RIGHT", scan, "LEFT", -6, 0)
    stop:SetScript("OnClick", function() ns.Prices:Cancel() end)
    frame.stopButton = stop

    local refresh = Theme.Button(toolbar, "Refresh", 64, 22)
    refresh:SetPoint("RIGHT", stop, "LEFT", -6, 0)
    refresh:SetScript("OnClick", function()
        ns:QueueRebuild(0)
        UI:SetStatus("Recalculated with the prices already known.", "info")
    end)
    frame.refreshButton = refresh

    -- Column header -----------------------------------------------------
    local columns = CreateFrame("Frame", nil, frame)
    columns:SetPoint("TOPLEFT", toolbar, "BOTTOMLEFT", 0, -6)
    columns:SetPoint("TOPRIGHT", toolbar, "BOTTOMRIGHT", 0, -6)
    columns:SetHeight(COLUMNS_H)
    frame.columns = columns

    local columnLine = Theme.Divider(columns, 0.6)
    columnLine:SetPoint("BOTTOMLEFT")
    columnLine:SetPoint("BOTTOMRIGHT")

    local headers = {}
    for _, column in ipairs(COLUMNS) do
        local headerButton = CreateFrame("Button", nil, columns)
        headerButton:SetHeight(COLUMNS_H)
        local label = Theme.Label(headerButton, column.label, Theme.font.body, C.textFaint)
        label:SetAllPoints()
        label:SetJustifyH(column.align == "RIGHT" and "RIGHT" or "LEFT")
        headerButton.label = label

        local underline = headerButton:CreateTexture(nil, "ARTWORK")
        underline:SetPoint("BOTTOMLEFT", 0, 1)
        underline:SetPoint("BOTTOMRIGHT", 0, 1)
        underline:SetHeight(1)
        underline:SetColorTexture(Theme.RGBA(C.goldBright, 1))
        underline:Hide()
        headerButton.underline = underline

        if column.sort then
            headerButton:SetScript("OnClick", function()
                local settings = ns:Settings()
                if settings.sort == column.sort then
                    settings.desc = not settings.desc
                else
                    settings.sort = column.sort
                    settings.desc = true
                end
                ns.Events:Fire(ns.EVENT.SETTINGS, "sort")
                ns:QueueRebuild(0)
                UI:RefreshColumns()
            end)
            headerButton:SetScript("OnEnter", function() label:SetTextColor(Theme.RGBA(C.gold)) end)
            headerButton:SetScript("OnLeave", function() UI:RefreshColumns() end)
        end

        headers[column.key] = headerButton
    end
    frame.headers = headers

    -- List ---------------------------------------------------------------
    local listHolder = CreateFrame("Frame", nil, frame)
    listHolder:SetPoint("TOPLEFT", columns, "BOTTOMLEFT", 0, -2)
    listHolder:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(PAD + 4), DETAIL_H + FOOTER_H + 6)
    frame.listHolder = listHolder

    UI.list = Theme.List(listHolder)

    -- Detail -------------------------------------------------------------
    local detail = CreateDetail(frame)
    detail:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, FOOTER_H + 2)
    detail:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, FOOTER_H + 2)
    frame.detail = detail

    -- Footer -------------------------------------------------------------
    local footer = CreateFrame("Frame", nil, frame)
    footer:SetPoint("BOTTOMLEFT", 1, 1)
    footer:SetPoint("BOTTOMRIGHT", -1, 1)
    footer:SetHeight(FOOTER_H)
    frame.footer = footer

    local footerBand = footer:CreateTexture(nil, "BACKGROUND")
    footerBand:SetAllPoints()
    footerBand:SetColorTexture(Theme.RGBA(C.bar, 0.8))

    local footerTop = Theme.Divider(footer, 0.7)
    footerTop:SetPoint("TOPLEFT")
    footerTop:SetPoint("TOPRIGHT")

    local status = Theme.Label(footer, "", Theme.font.body, C.textDim)
    status:SetPoint("LEFT", 14, 0)
    status:SetPoint("RIGHT", -240, 0)
    status:SetJustifyH("LEFT")
    frame.status = status

    local book = Theme.Label(footer, "", Theme.font.body, C.textFaint)
    book:SetPoint("RIGHT", -14, 0)
    book:SetJustifyH("RIGHT")
    frame.book = book

    local progress = CreateFrame("Frame", nil, footer)
    progress:SetPoint("BOTTOMLEFT", 2, 1)
    progress:SetPoint("BOTTOMRIGHT", -2, 1)
    progress:SetHeight(2)
    progress:SetFrameLevel(footer:GetFrameLevel() + 2)
    local progressBg = progress:CreateTexture(nil, "BACKGROUND")
    progressBg:SetAllPoints()
    progressBg:SetColorTexture(1, 1, 1, 0.03)
    local progressFill = progress:CreateTexture(nil, "ARTWORK")
    progressFill:SetPoint("TOPLEFT")
    progressFill:SetPoint("BOTTOMLEFT")
    progressFill:SetWidth(0)
    progressFill:SetColorTexture(Theme.RGBA(C.gold, 0.8))
    progress.fill = progressFill
    progress:Hide()
    frame.progress = progress

    -- Empty state --------------------------------------------------------
    local empty = CreateFrame("Frame", nil, listHolder)
    empty:SetAllPoints()
    empty:Hide()
    local emptyTitle = Theme.Label(empty, "NO PRICES YET", Theme.font.label, C.goldDim)
    emptyTitle:SetPoint("TOP", 0, -70)
    local emptyText = Theme.Label(empty,
        "Prices come from the auction house itself - this client has no price feed.\n" ..
        "Open the auction house anywhere, then press Scan prices.",
        Theme.font.body, C.textDim)
    emptyText:SetPoint("TOP", emptyTitle, "BOTTOM", 0, -10)
    emptyText:SetJustifyH("CENTER")
    local emptyButton = Theme.Button(empty, "Scan prices", 120, 24)
    emptyButton:SetPoint("TOP", emptyText, "BOTTOM", 0, -14)
    emptyButton:SetScript("OnClick", function() UI:Scan() end)
    frame.empty = empty

    -- Resize grip --------------------------------------------------------
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    -- Three hairline steps, drawn rather than borrowed from a template that may
    -- not exist on this client.
    for index = 1, 3 do
        local step = grip:CreateTexture(nil, "ARTWORK")
        step:SetSize(index * 3, 1)
        step:SetPoint("BOTTOMRIGHT", -1, 1 + (index - 1) * 3)
        step:SetColorTexture(Theme.RGBA(C.goldDim, 0.55))
    end
    grip:SetScript("OnMouseDown", function(self)
        self:GetParent().resizing = true
        local scale = UIParent:GetEffectiveScale()
        self.startX, self.startY = GetCursorPosition()
        self.startX, self.startY = self.startX / scale, self.startY / scale
        self.startW = frame:GetWidth()
        self.startH = frame:GetHeight()
    end)
    grip:SetScript("OnMouseUp", function(self)
        frame.resizing = false
        local settings = ns:Settings()
        settings.width = ns.Round(frame:GetWidth())
        settings.height = ns.Round(frame:GetHeight())
    end)
    grip:SetScript("OnUpdate", function(self)
        if not frame.resizing then return end
        local scale = UIParent:GetEffectiveScale()
        local x, y = GetCursorPosition()
        x, y = x / scale, y / scale
        local width = ns.Clamp(self.startW + (x - self.startX), MIN_W, 1600)
        local height = ns.Clamp(self.startH - (y - self.startY), MIN_H, 1000)
        frame:SetSize(width, height)
        UI:Layout()
    end)

    frame.grip = grip
    return frame
end

--------------------------------------------------------------------------------
-- Refresh
--------------------------------------------------------------------------------

function UI:Layout()
    local width = self.frame.listHolder:GetWidth()
    local positions = ColumnLayout(width)
    self.positions = positions

    for _, column in ipairs(COLUMNS) do
        local headerButton = self.frame.headers[column.key]
        local pos = positions[column.key]
        headerButton:ClearAllPoints()
        headerButton:SetPoint("TOPLEFT", self.frame.columns, "TOPLEFT", pos.x, 0)
        headerButton:SetWidth(pos.width)
        headerButton:SetHeight(COLUMNS_H)
        headerButton.label:ClearAllPoints()
        headerButton.label:SetAllPoints()
        headerButton.label:SetJustifyH(column.align == "RIGHT" and "RIGHT" or "LEFT")
        headerButton.underline:ClearAllPoints()
        headerButton.underline:SetPoint("BOTTOMLEFT", 0, 1)
        headerButton.underline:SetPoint("BOTTOMRIGHT", 0, 1)
        headerButton.underline:SetHeight(1)
    end

    self.list:SetWidth2(width)

    -- Sidebar vertical rhythm: the profession list takes the space that is
    -- left, so it scrolls instead of growing under the detail panel.
    local sidebar = self.frame.sidebar
    local frameHeight = self.frame:GetHeight() or 660
    local available = frameHeight - (HEADER_H + 10) - ((self.detailHeight or DETAIL_H) + FOOTER_H + 8)
    local listHeight = math.max(44, available - 290)
    sidebar.professionHolder:SetHeight(listHeight)
    sidebar.professionList.scroll:SetHeight(listHeight)
    sidebar.professionList:SetWidth2(SIDEBAR_W - 12)

    local y = 0
    for _, chip in ipairs(sidebar.professionChips) do
        chip:ClearAllPoints()
        chip:SetPoint("TOPLEFT", sidebar.professionList.content, "TOPLEFT", 0, y)
        chip:SetWidth(SIDEBAR_W - 12)
        y = y - 20
    end
    sidebar.professionList:SetHeight2(math.max(1, (#sidebar.professionChips) * 20 + 2))

    local qualityY = -16 - listHeight - 12
    sidebar.qualityLabel:ClearAllPoints()
    sidebar.qualityLabel:SetPoint("TOPLEFT", 0, qualityY)
    sidebar.qualityHolder:ClearAllPoints()
    sidebar.qualityHolder:SetPoint("TOPLEFT", 0, qualityY - 18)
    local filterY = qualityY - 44
    sidebar.filterLabel:ClearAllPoints()
    sidebar.filterLabel:SetPoint("TOPLEFT", 0, filterY)
    local toggleY = filterY - 18
    for _, chip in ipairs({ sidebar.toggleProfitable, sidebar.toggleKnown, sidebar.toggleInGame, sidebar.toggleThin }) do
        chip:ClearAllPoints()
        chip:SetPoint("TOPLEFT", 0, toggleY)
        toggleY = toggleY - 22
    end
    sidebar.salvagerCheck:ClearAllPoints()
    sidebar.salvagerCheck:SetPoint("TOPLEFT", 0, toggleY - 2)
    toggleY = toggleY - 24
    sidebar.minLabel:ClearAllPoints()
    sidebar.minLabel:SetPoint("TOPLEFT", 0, toggleY - 6)
    sidebar.minBox:ClearAllPoints()
    sidebar.minBox:SetPoint("TOPLEFT", 0, toggleY - 24)
    sidebar.maxLabel:ClearAllPoints()
    sidebar.maxLabel:SetPoint("TOPLEFT", 0, toggleY - 50)
    sidebar.maxBox:ClearAllPoints()
    sidebar.maxBox:SetPoint("TOPLEFT", 0, toggleY - 68)

    self:LayoutRows()
    self:RefreshColumns()
end

--- Tabs and the column that changes meaning with them.
function UI:RefreshView()
    if not self.frame then return end
    local view = (ns:Settings().view == "vendor") and "vendor" or "salvage"
    if self.frame.viewSalvage then self.frame.viewSalvage:SetActive(view ~= "vendor") end
    if self.frame.viewVendor then self.frame.viewVendor:SetActive(view == "vendor") end
    self:RefreshColumns()
end

function UI:RefreshColumns()
    local settings = ns:Settings()
    for _, column in ipairs(COLUMNS) do
        local headerButton = self.frame.headers[column.key]
        if headerButton then
            local active = column.sort and settings.sort == column.sort
            if active then headerButton.underline:Show() else headerButton.underline:Hide() end
            headerButton.label:SetTextColor(Theme.RGBA(active and C.gold or C.textFaint))
            local label = column.label
            if column.key == "value" then
                label = (settings.view == "vendor") and "VENDOR" or "DE VALUE"
            end
            if active then
                headerButton.label:SetText(label .. (settings.desc == false and " ^" or ""))
            else
                headerButton.label:SetText(label)
            end
        end
    end
end

--- Only the rows inside the viewport exist; the list can hold 1,500 crafts
--- without 1,500 frames.
function UI:RenderWindow()
    local entries = self.entries or {}
    local positions = self.positions or ColumnLayout(self.frame.listHolder:GetWidth())
    local offset = self.list.scroll:GetVerticalScroll() or 0
    local first = math.floor(offset / ROW_H) + 1
    local viewHeight = self.list.scroll:GetHeight() or 300
    local needed = math.ceil(viewHeight / ROW_H) + 2

    local width = self.frame.listHolder:GetWidth()
    local used = 0
    for index = 1, POOL_SIZE do
        local row = self:AcquireRow(index)
        local entryIndex = first + index - 1
        local entry = entries[entryIndex]
        if entry and index <= needed then
            row.offset = (entryIndex - 1) * ROW_H
            row:SetParent(self.list.content)
            self:LayoutRow(row, width, positions)
            self:FillRow(row, entry, entryIndex, positions, self.maxProfit)
            used = used + 1
        else
            row:Hide()
        end
    end
    self.rowsUsed = used
end

function UI:LayoutRows()
    if self.positions then
        self:RenderWindow()
    end
end

--- How many to buy from the detail panel: as many as are listed under the stop
--- price (at least one), capped so one click is not a shopping spree.
function UI:BuyQuantity(entry)
    if not entry then return 1 end
    local room = math.floor(tonumber(entry.affordUnits) or 0)
    if room < 1 then room = 1 end
    return math.min(room, 40)
end

function UI:RefreshRows()
    local rows = ns.Model:Visible()
    local maxProfit, maxBest = 0, 0
    for index, entry in ipairs(rows) do
        entry.rank = index
        if entry.profit and entry.profit > maxProfit then maxProfit = entry.profit end
        if entry.best and entry.best > maxBest then maxBest = entry.best end
    end
    self.entries = rows
    self.maxProfit = maxProfit
    self.maxBest = maxBest

    -- The model builds fresh row tables on every rebuild, so the selection is
    -- resolved again by recipe id instead of holding a stale table.
    if self.selectedKey then
        self.selectedEntry = ns.Model:RowByKey(self.selectedKey)
        if not self.selectedEntry then self.selectedKey = nil end
    end
    if not self.selectedEntry and self.selectedRecipeID then
        self.selectedEntry = ns.Model:Row(self.selectedRecipeID)
        if not self.selectedEntry then self.selectedRecipeID = nil end
    end

    local width = self.frame.listHolder:GetWidth()
    self.positions = ColumnLayout(width)
    self.list:SetWidth2(width)
    self.list:SetHeight2(math.max(1, #rows * ROW_H + 2))
    self.list:ClampScroll()
    self:RenderWindow()

    self:RefreshView()
    self:RefreshDetail()
    self:RefreshHeader()
    self.frame.empty:SetShown((ns.Model:Counts().priced or 0) == 0)
end

function UI:RefreshHeader()
    local counts = ns.Model:Counts()
    local header = self.frame.header

    local priced, reagents = ns.Prices:Coverage()
    header.coverage:SetText(("%s deals  ·  %d/%d priced"):format(
        ns:Comma(counts.total or 0), priced, reagents))

    if counts.profitable and counts.profitable > 0 then
        header.profitable:SetText(("%d profitable now"):format(counts.profitable))
        header.profitable:SetTextColor(Theme.RGBA(C.green))
    else
        header.profitable:SetText("nothing profitable yet")
        header.profitable:SetTextColor(Theme.RGBA(C.textFaint))
    end

    self.frame.scanButton:SetEnabled2(ns.Prices:IsOpen() or ns.Prices:Available())
    self.frame.stopButton:SetShown(ns.Prices:IsScanning())
end

function UI:RefreshSidebar()
    local sidebar = self.frame.sidebar
    local settings = ns:Settings()
    local counts = ns.Catalog:ProfessionCounts()

    local chipCount = 0
    local chipParent = sidebar.professionList.content
    local function AddProfessionChip(name, label, count)
        chipCount = chipCount + 1
        local chip = sidebar.professionChips[chipCount]
        if not chip then
            chip = Theme.Chip(chipParent, label, SIDEBAR_W - 12)
            chip:SetScript("OnClick", function()
                ns:SetSetting("profession", name)
                UI:RefreshSidebar()
                UI:Layout()
            end)
            sidebar.professionChips[chipCount] = chip
        end
        chip.label:SetText(label)
        chip.count:SetText(count and tostring(count) or "")
        chip.value = name
        chip:SetActive(settings.profession == name)
        chip:Show()
    end

    local total = 0
    for _, count in pairs(counts) do total = total + count end
    AddProfessionChip("", "All professions", total)
    local names = {}
    for name in pairs(counts) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        AddProfessionChip(name, SHORT_PROFESSION[name] or name, counts[name])
    end
    for index = chipCount + 1, #sidebar.professionChips do
        sidebar.professionChips[index]:Hide()
    end

    -- Quality chips.
    local qualities = { { 2, "Uncommon" }, { 3, "Rare" }, { 4, "Epic" } }
    for _, entry in ipairs(qualities) do
        local quality = entry[1]
        local chip = sidebar.qualityChips[quality]
        if not chip then
            chip = Theme.Chip(sidebar.qualityHolder, entry[2], 52)
            chip:SetScript("OnClick", function()
                local current = ns:Settings().quality
                ns:SetSetting("quality", current == quality and 0 or quality)
                UI:RefreshSidebar()
            end)
            sidebar.qualityChips[quality] = chip
        end
        chip.value = quality
        chip:SetActive((settings.quality or 0) == quality)
    end
    local anyChip = sidebar.qualityChips[0]
    if not anyChip then
        anyChip = Theme.Chip(sidebar.qualityHolder, "Any", 52)
        anyChip:SetScript("OnClick", function()
            ns:SetSetting("quality", 0)
            UI:RefreshSidebar()
        end)
        sidebar.qualityChips[0] = anyChip
    end
    anyChip:SetActive((settings.quality or 0) == 0)

    local function PlaceQuality()
        local x = 0
        for _, key in ipairs({ 0, 2, 3, 4 }) do
            local chip = sidebar.qualityChips[key]
            chip:ClearAllPoints()
            chip:SetPoint("TOPLEFT", sidebar.qualityHolder, "TOPLEFT", x, 0)
            x = x + 54
        end
    end
    PlaceQuality()

    sidebar.toggleProfitable:SetActive(settings.onlyProfitable)
    sidebar.toggleKnown:SetActive(settings.knownOnly)
    sidebar.toggleInGame:SetActive(settings.inGameOnly ~= false)
    sidebar.toggleThin:SetActive(settings.hideThin)

    local bonus = tonumber(settings.salvagerBonus) or 0.5
    sidebar.salvagerCheck:SetLabel(("Arcane Salvager %g%%"):format(bonus * 100))
    sidebar.salvagerCheck:SetChecked(settings.salvager ~= false)

    if (settings.minProfit or 0) > 0 then
        sidebar.minBox.box:SetText((ns.MoneyExact(settings.minProfit):gsub("%s", "")))
        sidebar.minBox.hint:Hide()
    end
    if (settings.maxCost or 0) > 0 then
        sidebar.maxBox.box:SetText((ns.MoneyExact(settings.maxCost):gsub("%s", "")))
        sidebar.maxBox.hint:Hide()
    end

    if self.frame.marginBox then
        self.frame.marginBox.box:SetText(("%g"):format((settings.minMargin or 0) * 100))
        self.frame.marginBox.hint:Hide()
    end

    self:Layout()
end

function UI:RefreshFooter()
    local counts = ns.Model:Counts()
    local priced, reagents = ns.Prices:Coverage()
    local settings = ns:Settings()

    if ns.Prices:IsScanning() then
        local state = ns.Prices:State()
        local text, fraction
        if state.browse then
            -- One sweep of the auction house: there is no item counter to show,
            -- so report the page and how many listings are in hand.
            text = ("Browsing the auction house  ·  part %d/%d  ·  %d listings  ·  %d materials priced"):format(
                state.group or 1, state.groups or 1, state.rows or 0, state.done or 0)
            fraction = 0
        else
            text = ("Pricing %s  (%d/%d)"):format(state.currentName or "materials", state.done or 0, state.total or 0)
            fraction = (state.total or 0) > 0 and ((state.done or 0) / state.total) or 0
        end
        self.frame.book:SetText(text)
        local progress = self.frame.progress
        progress:Show()
        progress.fill:SetWidth(math.max(0, self.frame.footer:GetWidth() - 4) * ns.Clamp(fraction, 0, 1))
    else
        self.frame.progress:Hide()
        local lastScan = ns:DB().meta.lastScan
        local when = lastScan and lastScan > 0 and ns.Age(time() - lastScan) or "never"
        self.frame.book:SetText(("%d/%d priced  ·  last scan %s"):format(priced, reagents, when))
    end

    local floorBits = {}
    if (settings.minMargin or 0) > 0 then
        floorBits[#floorBits + 1] = ("margin >= %g%%"):format(settings.minMargin * 100)
    end
    if (settings.minProfit or 0) > 0 then
        floorBits[#floorBits + 1] = ("profit >= " .. ns.Money(settings.minProfit))
    end
    if (settings.maxCost or 0) > 0 then
        floorBits[#floorBits + 1] = ("cost <= " .. ns.Money(settings.maxCost))
    end
    if #floorBits > 0 then
        self.frame.book:SetText(self.frame.book:GetText()
            .. ("  ·  %s  ·  %d shown"):format(table.concat(floorBits, ", "), counts.visible or 0))
    end
    if settings.inGameOnly ~= false and (counts.notInGame or 0) > 0 then
        self.frame.book:SetText(self.frame.book:GetText()
            .. ("  ·  %d not released here"):format(counts.notInGame))
    end

    if self.frame.status and (self.frame.status:GetText() or "") == "" then
        if counts.visible and counts.visible > 0 then
            self:SetStatus(("%d deals ranked  ·  %s to buy every one"):format(
                counts.visible, ns.Money(counts.capital or 0)), "info")
        else
            self:SetStatus("Nothing matches the filters.", "info")
        end
    end
end

function UI:SetStatus(text, kind)
    local color = ({ good = C.green, warn = C.amber, error = C.red, info = C.textDim })[kind or "info"] or C.textDim
    self.frame.status:SetText(text or "")
    self.frame.status:SetTextColor(Theme.RGBA(color))
end

--------------------------------------------------------------------------------
-- Detail
--------------------------------------------------------------------------------

--- The detail panel grows with its content, so a recipe with eight materials
--- shows eight rows instead of a "(+4 more)" the player cannot open.
function UI:ApplyDetailHeight(rows)
    rows = ns.Clamp(tonumber(rows) or 4, 1, DETAIL_ROWS)
    local height = math.max(DETAIL_H, DETAIL_HEAD + rows * DETAIL_ROW_H + DETAIL_TAIL)
    if self.detailHeight == height then return end
    self.detailHeight = height
    if not self.frame then return end

    self.frame.detail:SetHeight(height)
    local listHolder = self.frame.listHolder
    listHolder:ClearAllPoints()
    listHolder:SetPoint("TOPLEFT", self.frame.columns, "BOTTOMLEFT", 0, -2)
    listHolder:SetPoint("BOTTOMRIGHT", self.frame, "BOTTOMRIGHT", -(PAD + 4), height + FOOTER_H + 6)
    self:Layout()
end

function UI:RefreshDetail()
    local detail = self.frame.detail
    local entry = self.selectedEntry
    if not entry then
        detail.summary:SetText("")
        detail.title:SetText("Select a craft to see its materials and disenchants.")
        detail.title:Show()
        detail.leftHeader:Hide()
        detail.rightHeader:Hide()
        detail.footer:SetText("")
        for _, line in ipairs(detail.leftRows) do line:Hide() end
        for _, line in ipairs(detail.rightRows) do line:Hide() end
        self:ApplyDetailHeight(4)
        return
    end

    detail.title:Hide()
    detail.leftHeader:Show()
    detail.rightHeader:Show()

    local r, g, b = ns.QualityColor(entry.quality)
    detail.summary:SetText(entry.kind == "buy"
        and ("%s  ·  buy it instead of making it"):format(entry.name)
        or ("%s  ·  %s"):format(entry.name, entry.profession or ""))
    detail.summary:SetTextColor(r, g, b)

    local width = math.max(400, detail:GetWidth() or 400)
    local leftWidth = math.floor(width * 0.5)
    local rightX = leftWidth + 8
    local rightWidth = width - rightX - 4

    detail.leftHeader:ClearAllPoints()
    detail.leftHeader:SetPoint("TOPLEFT", 2, -32)
    detail.rightHeader:ClearAllPoints()
    detail.rightHeader:SetPoint("TOPLEFT", rightX, -32)

    -- Materials ----------------------------------------------------------
    local leftNameWidth = math.max(80, leftWidth - 8 - 24 - 52 - 92)
    local leftAmountX = 24 + leftNameWidth + 6
    local shown = 0
    for index, reagent in ipairs(entry.reagentLines) do
        local line = detail.leftRows[index]
        if not line then break end
        shown = index
        line:Show()
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", 0, -DETAIL_HEAD - (index - 1) * DETAIL_ROW_H)
        line:SetWidth(leftWidth - 8)
        line.icon:SetItem(reagent.itemID)
        line.name:SetText(Truncate(ns:ItemName(reagent.itemID), math.floor(leftNameWidth / 6.2)))
        line.name:SetWidth(leftNameWidth)
        line.amount:SetText("x" .. tostring(reagent.count))
        line.amount:ClearAllPoints()
        line.amount:SetPoint("LEFT", leftAmountX, 0)
        line.amount:SetWidth(44)
        line.chance:SetText("")

        -- Click behaviour: the first click prices the material, the second one
        -- buys it.  The colour is the state, so a red row is mid-lookup and a
        -- green one has been bought.
        local phase, state
        if ns.Purchase then phase, state = ns.Purchase:State(reagent.itemID) end
        line.clickItem = reagent.itemID
        line.clickCount = reagent.count
        line.tipTitle = ns:ItemName(reagent.itemID)
        line.tipLines = {
            ("Need %d for this craft."):format(reagent.count),
        }
        local nameColor, valueColor = C.text, (reagent.missing and C.amber or C.textDim)
        if phase == "bought" then
            nameColor, valueColor = C.green, C.green
            line.tipLines[#line.tipLines + 1] = "Bought. Click to buy another."
        elseif phase == "ready" then
            nameColor, valueColor = C.red, C.red
            local amount = state and state.quote and state.quote.total
                or (state and state.listing and state.listing.price)
            line.tipLines[#line.tipLines + 1] = amount
                and ("Ready: %s — click again to buy."):format(ns.Money(amount))
                or "Ready — click again to buy."
        elseif phase == "looking" then
            nameColor, valueColor = C.red, C.red
            line.tipLines[#line.tipLines + 1] = "Pricing it at the auction house…"
        elseif phase == "lot" then
            nameColor, valueColor = C.amber, C.amber
            local lot = state and state.lot
            line.tipLines[#line.tipLines + 1] = lot
                and ("Only lots: %d for %s each. Click to open the search."):format(
                    lot.quantity, ns.Money(lot.price))
                or "Only lots are listed. Click to open the search."
        elseif phase == "failed" then
            nameColor, valueColor = C.amber, C.amber
            line.tipLines[#line.tipLines + 1] = "The auction house said no — click to retry."
        elseif not ns.Prices:IsOpen() then
            line.tipLines[#line.tipLines + 1] = "Open the auction house to buy this."
        else
            line.tipLines[#line.tipLines + 1] = "Click to price it. Click again to buy."
        end
        line.name:SetTextColor(Theme.RGBA(nameColor))

        if reagent.cost then
            line.value:SetText(ns.Money(reagent.cost))
        else
            line.value:SetText("no price")
            valueColor = C.amber
        end
        line.value:SetTextColor(Theme.RGBA(valueColor))
        line.value:ClearAllPoints()
        line.value:SetPoint("RIGHT", line, "RIGHT", -2, 0)
        line.value:SetWidth(86)
    end
    for index = shown + 1, #detail.leftRows do
        local line = detail.leftRows[index]
        line:Hide()
        line.clickItem, line.tipLines, line.tipTitle = nil, nil, nil
    end
    if #entry.reagentLines > shown then
        -- Not expected (the widest recipe in the catalogue has eight), but a
        -- newer catalogue must not silently swallow a material.
        detail.leftHeader:SetText(("MATERIALS  (+%d more)  ·  click to buy"):format(
            #entry.reagentLines - shown))
    else
        detail.leftHeader:SetText("MATERIALS  ·  click to buy")
    end

    -- Right-hand block ----------------------------------------------------
    local vendorView = (ns:Settings().view == "vendor")
    local deRows = (not vendorView) and ((entry.de and entry.de.rows) or {}) or {}
    local rightNameWidth = math.max(70, rightWidth - 24 - 44 - 46 - 86)
    local rightAmountX = 24 + rightNameWidth + 6
    local rightChanceX = rightAmountX + 44
    local used = 0

    for index = 1, #detail.rightRows do detail.rightRows[index]:Hide() end

    if vendorView then
        local line = detail.rightRows[1]
        line:Show()
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", rightX, -48)
        line:SetWidth(rightWidth)
        line.icon:SetItem(entry.itemID)
        line.name:SetText("Vendor pays, per item")
        line.name:SetWidth(rightNameWidth)
        line.name:SetTextColor(Theme.RGBA(C.text))
        line.amount:SetText(("x%g"):format(entry.made or 1))
        line.amount:SetTextColor(Theme.RGBA(C.textFaint))
        line.amount:ClearAllPoints()
        line.amount:SetPoint("LEFT", rightAmountX, 0)
        line.amount:SetWidth(40)
        line.chance:SetText("")
        line.value:SetText(ns.Money(entry.vendorValue or 0))
        line.value:SetTextColor(Theme.RGBA(C.textDim))
        line.value:ClearAllPoints()
        line.value:SetPoint("RIGHT", line, "RIGHT", -2, 0)
        line.value:SetWidth(82)
        line.clickItem, line.tipLines, line.tipTitle = nil, nil, nil
        detail.rightHeader:SetText("VENDOR PAYS")
        used = 1
    end

    for index, result in ipairs(deRows) do
        local line = detail.rightRows[index]
        if not line or index > 4 then break end
        used = index
        line:Show()
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", rightX, -48 - (index - 1) * 18)
        line:SetWidth(rightWidth)
        line.icon:SetItem(result.itemID)
        line.name:SetText(Truncate(ns:ItemName(result.itemID), math.floor(rightNameWidth / 6.2)))
        line.name:SetWidth(rightNameWidth)
        line.name:SetTextColor(Theme.RGBA(C.text))
        line.amount:SetText(("%.2fx"):format(result.perCast))
        line.amount:SetTextColor(Theme.RGBA(C.textFaint))
        line.amount:ClearAllPoints()
        line.amount:SetPoint("LEFT", rightAmountX, 0)
        line.amount:SetWidth(40)
        if result.chance and result.chance < 99.9 and not result.measured then
            line.chance:SetText(("%g%%"):format(result.chance))
        else
            line.chance:SetText("")
        end
        line.chance:ClearAllPoints()
        line.chance:SetPoint("LEFT", rightChanceX, 0)
        line.chance:SetWidth(42)
        line.value:SetText(result.unit and ns.Money(result.value) or "no price")
        line.value:SetTextColor(Theme.RGBA(result.unit and C.textDim or C.amber))
        line.value:ClearAllPoints()
        line.value:SetPoint("RIGHT", line, "RIGHT", -2, 0)
        line.value:SetWidth(82)

        -- The number in the value column is what one disenchant is worth, not
        -- the price of the material; say both so "0.05x 5% 3s 55c" is not read
        -- as "a Small Radiant Shard costs 3s 55c".
        line.clickItem = nil
        line.tipTitle = ns:ItemName(result.itemID)
        line.tipLines = {}
        if result.unit then
            line.tipLines[#line.tipLines + 1] = ("%s each at the auction house."):format(
                ns.Money(result.unit))
        else
            line.tipLines[#line.tipLines + 1] = "No price for this material yet."
        end
        line.tipLines[#line.tipLines + 1] = ("%.2f per disenchant%s."):format(
            result.perCast,
            (result.chance and result.chance < 99.9) and (" (%g%% chance)"):format(result.chance) or "")
        if result.unit then
            line.tipLines[#line.tipLines + 1] = ("Worth %s per disenchant."):format(ns.Money(result.value))
        end
    end
    if not vendorView then
        for index = used + 1, #detail.rightRows do
            detail.rightRows[index]:Hide()
        end
        if #deRows == 0 then
            detail.rightHeader:SetText("NO VERIFIED DISENCHANT TABLE")
        elseif #deRows > 4 then
            detail.rightHeader:SetText(("DISENCHANTS INTO  (+%d more)  ·  value per disenchant"):format(#deRows - 4))
        else
            detail.rightHeader:SetText("DISENCHANTS INTO  ·  value per disenchant")
        end
    end

    self:ApplyDetailHeight(math.max(shown, used, 1))

    local costText = entry.flags and entry.flags.unpriced and "?" or ns.Money(entry.cost)
    local totalText
    if vendorView then
        totalText = ("Cost %s  ·  vendor %s"):format(costText, ns.Money(entry.vendorValue or 0))
        if entry.profit then
            totalText = totalText .. ("  ·  profit %s (%s)"):format(
                ns.MoneySigned(entry.profit), ns.Percent(entry.margin))
        end
    else
        totalText = ("Cost %s  ·  DE %s net"):format(costText, entry.deNet and ns.Money(entry.deNet) or "?")
        if entry.profit then
            totalText = totalText .. ("  ·  profit %s (%s)"):format(
                ns.MoneySigned(entry.profit), ns.Percent(entry.margin))
        end
        if entry.deEstimate then
            local source = entry.deEstimate.source == "measured"
                and ("measured x%d"):format(entry.deEstimate.samples or 0)
                or ("table iLvl " .. tostring(entry.deEstimate.range or "?"))
            totalText = totalText .. ("  ·  %s"):format(source)
        end
    end
    local age = entry.priceAge or 0
    if entry.salvager then
        totalText = totalText .. ("  ·  salvager +%d%%"):format(
            ns.Round((entry.salvagerBonus or 0.5) * 100))
    end
    if entry.stopPrice and entry.stopPrice > 0 then
        totalText = totalText .. ("  ·  stop at %s (%d%% floor)"):format(
            ns.Money(entry.stopPrice), ns.Round((entry.marginFloor or 0) * 100))
    end
    totalText = totalText .. ("  ·  prices %s"):format(ns.Age(age))
    if entry.inGame == false then
        totalText = totalText .. (entry.sodOnly and "  ·  Season of Discovery only" or "  ·  not released here")
    end
    detail.footer:SetText(totalText)
    detail.footer:SetTextColor(Theme.RGBA((entry.profit or 0) >= 0 and C.greenDim or C.red))

    -- Actions
    if not detail.buyItem then
        local buyItem = Theme.Button(detail.actions, "Buy", 116, 20)
        buyItem:SetScript("OnClick", function()
            local entry = UI.selectedEntry
            if not entry or not ns.Purchase then return end
            ns.Purchase:Click(entry.itemID, UI:BuyQuantity(entry))
        end)
        detail.buyItem = buyItem
    end
    if not detail.searchItem then
        local searchItem = Theme.Button(detail.actions, "Search item", 92, 20)
        searchItem:SetScript("OnClick", function()
            if UI.selectedEntry then UI:SearchItem(UI.selectedEntry.itemID) end
        end)
        detail.searchItem = searchItem
        local searchMats = Theme.Button(detail.actions, "Search materials", 112, 20)
        searchMats:SetPoint("LEFT", searchItem, "RIGHT", 6, 0)
        searchMats:SetScript("OnClick", function()
            if UI.selectedEntry then UI:SearchMaterials(UI.selectedEntry) end
        end)
        detail.searchMats = searchMats
    end
    -- Only a buy row has something to buy here; the buy button carries the
    -- two-click state the material rows use.
    local buying = entry.kind == "buy"
    detail.buyItem:SetShown(buying)
    local offset = 0
    if buying then
        local quantity = self:BuyQuantity(entry)
        local phase = ns.Purchase and ns.Purchase:State(entry.itemID) or nil
        local label
        if phase == "looking" then
            label = "Pricing..."
        elseif phase == "ready" then
            label = ("Confirm buy x%d"):format(quantity)
        elseif phase == "bought" then
            label = ("Bought x%d"):format(quantity)
        elseif phase == "lot" then
            label = "Open search"
        elseif phase == "failed" then
            label = ("Retry x%d"):format(quantity)
        else
            label = ("Buy x%d"):format(quantity)
        end
        detail.buyItem:SetText(label)
        detail.buyItem:ClearAllPoints()
        detail.buyItem:SetPoint("LEFT", 0, 0)
        offset = 122
    end

    detail.actions:ClearAllPoints()
    detail.actions:SetPoint("BOTTOMRIGHT", -2, 3)
    detail.searchItem:ClearAllPoints()
    detail.searchItem:SetPoint("LEFT", offset, 0)
    detail.searchMats:ClearAllPoints()
    detail.searchMats:SetPoint("LEFT", detail.searchItem, "RIGHT", 6, 0)
    detail.actions:SetWidth(offset + 214)
    detail.actions:SetHeight(22)
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

function UI:SelectRow(entry)
    self.selectedEntry = entry
    self.selectedKey = entry and entry.key or nil
    self.selectedRecipeID = entry and entry.recipe and entry.recipe.recipeID or nil
    for _, row in ipairs(self.rowPool or {}) do
        if row.row == entry then row.accent:Show() else row.accent:Hide() end
    end
    self:HideTooltip()
    self:RefreshDetail()
    ns.Events:Fire(ns.EVENT.SELECTION, entry)
end

function UI:Auctionator()
    local addon = _G.Auctionator
    local api = addon and addon.API
    local version = api and api.v1
    if type(version) ~= "table" then return nil end
    if type(version.MultiSearchExact) ~= "function" and type(version.MultiSearch) ~= "function" then
        return nil
    end
    return version
end

function UI:SearchItem(itemID)
    local name = ns:ItemName(itemID)
    if not ns.Prices:IsOpen() then
        UI:SetStatus(("Open the auction house to search for %s."):format(name), "warn")
        return
    end

    local api = self:Auctionator()
    if api then
        local search = api.MultiSearchExact or api.MultiSearch
        if pcall(search, ADDON, { name }) then
            UI:SetStatus(("Searching Auctionator for %s."):format(name), "info")
            return
        end
    end

    local frame = _G.AuctionHouseFrame
    if frame and frame.SetSearchText and pcall(frame.SetSearchText, frame, name) then
        UI:SetStatus(("Searching the auction house for %s."):format(name), "info")
        return
    end
    UI:SetStatus("This client cannot start an auction house search.", "warn")
end

function UI:SearchMaterials(entry)
    -- Both halves of the row matter: what the craft eats and what the
    -- disenchant gives back.  Searching only the reagents left the player
    -- guessing what the materials it produces are worth.
    local names, seen = {}, {}
    local function add(itemID)
        itemID = tonumber(itemID)
        if not itemID or seen[itemID] then return end
        seen[itemID] = true
        names[#names + 1] = ns:ItemName(itemID)
    end
    for _, reagent in ipairs(entry.reagentLines or {}) do add(reagent.itemID) end
    for _, result in ipairs((entry.de and entry.de.rows) or {}) do add(result.itemID) end
    if #names == 0 then return end

    if not ns.Prices:IsOpen() then
        UI:SetStatus("Open the auction house to search for materials.", "warn")
        return
    end

    local api = self:Auctionator()
    if api then
        local search = api.MultiSearchExact or api.MultiSearch
        if pcall(search, ADDON, names) then
            UI:SetStatus(("Searching Auctionator for %d materials and disenchant materials."):format(#names), "info")
            return
        end
    end
    self:SearchItem(entry.reagentLines[1].itemID)
end

function UI:Scan()
    if ns.Prices:IsScanning() then
        ns:Notify("A scan is already running.", "warn")
        return
    end
    if not ns.Prices:IsOpen() then
        self:SetStatus("Open the auction house first - prices can only be read there.", "warn")
        return
    end
    local onlyMissing = (ns.Model:Counts().priced or 0) > 0
    ns.Prices:ScanAll(onlyMissing)
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

function UI:OnModelUpdated()
    if not self.frame or not self.frame:IsShown() then return end
    self:RefreshRows()
    self:RefreshFooter()
end

function UI:OnLogin()
    if not self.frame then
        self.frame = CreateMainFrame()
    end
    self:RefreshSidebar()
    ns.Events:On(ns.EVENT.PRICES_UPDATED, function()
        -- A single new price changes at most a few rows.  During a scan the
        -- table updates once a second; between scans, immediately.
        ns:QueueRebuild(ns.Prices:IsScanning() and 1.0 or 0.2)
    end)
    ns.Events:On(ns.EVENT.SCAN_STATE, function()
        if not self.frame then return end
        self:RefreshFooter()
        self:RefreshHeader()
    end)
end

function UI:OnAuctionHouseOpened()
    if not self.frame then return end
    self:RefreshHeader()

    local priced, total = ns.Prices:Coverage()
    if priced == 0 and total > 0 then
        if ns:Settings().autoScan ~= false and not ns.Prices:IsScanning() then
            -- An empty price book has nothing to lose: start the first scan and
            -- say so, instead of leaving an empty table and a hint.
            self:SetStatus("First scan - pricing the materials this ranking needs.", "info")
            C_Timer.After(1.0, function()
                if ns.Prices:IsOpen() and (ns.Prices:Coverage()) == 0 then
                    ns.Prices:ScanAll(false)
                end
            end)
        else
            self:SetStatus("Auction house open - press Scan prices to build the price book.", "warn")
        end
    elseif priced < total then
        self:SetStatus(("%d of %d materials priced - Scan prices fills the rest."):format(priced, total), "warn")
    end
end

function UI:Show()
    if not self.frame then
        self.frame = CreateMainFrame()
    end
    self.frame:SetFrameStrata("FULLSCREEN_DIALOG")
    self.frame:SetSize(FittedSize())
    self.frame:Show()
    self.frame:Raise()
    self:RefreshSidebar()
    ns:QueueRebuild(0)
    self:SetStatus("", "info")
end

function UI:Hide()
    if self.frame then self.frame:Hide() end
    self:HideTooltip()
end

function UI:Toggle()
    if self.frame and self.frame:IsShown() then
        self:Hide()
    else
        self:Show()
    end
end

--------------------------------------------------------------------------------
-- Small helpers used above
--------------------------------------------------------------------------------

function ns:Comma(value)
    value = ns.Round(tonumber(value) or 0)
    local text = tostring(value)
    local formatted = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    formatted = formatted:gsub("^,", "")
    return formatted
end

--------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------

local function PrintHelp()
    ns:Print("|cffd8b25c/sd|r - show or hide the window")
    ns:Print("|cffd8b25c/sd scan|r - price every material (auction house must be open)")
    ns:Print("|cffd8b25c/sd scan all|full|r - re-price everything, fast or one search at a time")
    ns:Print("|cffd8b25c/sd buys on|off|r - rank buying the item outright beside making it (default on)")
    ns:Print("|cffd8b25c/sd why <item>|r - explain why a row is not in the list, and its price ceiling")
    ns:Print("|cffd8b25c/sd stop|r - stop a running scan")
    ns:Print("|cffd8b25c/sd sort profit|margin|value|cost|floor|itemlevel|name|r")
    ns:Print("|cffd8b25c/sd view salvage|vendor|r - disenchant ranking or craft->vendor ranking")
    ns:Print("|cffd8b25c/sd margin 10|r - minimum margin on material cost (0 shows everything)")
    ns:Print("|cffd8b25c/sd cut 5|r - auction house cut used for the estimate")
    ns:Print("|cffd8b25c/sd epics one|classic|r - epic disenchant count (one crystal here)")
    ns:Print("|cffd8b25c/sd verify|r - re-read the open profession's recipes")
    ns:Print("|cffd8b25c/sd learn on|off|r - learn real disenchant results")
    ns:Print("|cffd8b25c/sd ingame on|off|r - hide unreleased crafts (SoD-only, removed)")
    ns:Print("|cffd8b25c/sd forget [name]|r - clear measured disenchant results (all, or one item)")
    ns:Print("|cffd8b25c/sd salvager on|off|r - count the Arcane Salvager buff on greens (default on)")
    ns:Print("|cffd8b25c/sd salvager bonus 50|r - the bonus chance the salvager uses, in percent")
    ns:Print("|cffd8b25c/sd prices|r - forget every stored price")
    ns:Print("|cffd8b25c/sd data|r - what the catalogue covers")
    ns:Print("|cffd8b25c/sd debug|r - client capabilities and scan state")
    ns:Print("|cffd8b25c/sd reset|r - restore defaults and put the window back in the middle")
end

local function HandleSlash(input)
    input = tostring(input or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local command, rest = input:match("^(%S*)%s*(.*)$")
    command = (command or ""):lower()
    rest = (rest or ""):lower()

    if command == "" then
        UI:Toggle()
    elseif command == "scan" then
        if rest == "all" then
            if ns.Prices:IsOpen() then
                ns.Prices:ScanAll(false)
            else
                ns:Print("open the auction house first.")
            end
        elseif rest == "full" or rest == "slow" or rest == "exact" then
            -- One throttled search per material: slow, but nothing is inferred
            -- from the browse list.
            if ns.Prices:IsOpen() then
                ns:Print("pricing every material one search at a time.")
                ns.Prices:Enqueue(ns.Catalog:PricePlan(false), "replace")
            else
                ns:Print("open the auction house first.")
            end
        else
            UI:Scan()
        end
    elseif command == "salvager" then
        local mode, value = (rest or ""):match("^(%S*)%s*(.*)$")
        mode, value = (mode or ""):lower(), tonumber(value)
        if mode == "on" or mode == "off" then
            ns:SetSetting("salvager", mode == "on")
        elseif mode == "bonus" and value then
            -- Percent, the way it is talked about: /sd salvager bonus 50.
            value = math.max(0, math.min(100, value))
            ns:SetSetting("salvagerBonus", value / 100)
        end
        local settings = ns:Settings()
        ns:Print(("the Arcane Salvager buff is %s, %g%% chance of one extra dust or essence on greens%s - /sd salvager on|off, /sd salvager bonus <pct>"):format(
            settings.salvager ~= false and "counted" or "ignored",
            (tonumber(settings.salvagerBonus) or 0.5) * 100,
            settings.salvager ~= false and "" or " (the bonus above only applies when it is counted)"))
    elseif command == "why" then
        local needle = lower(rest or "")
        if needle == "" then
            ns:Print("usage: /sd why <item name> - why is this row not in the list?")
            return
        end
        local settings = ns:Settings()
        local shown = 0
        for _, record in ipairs(ns.Catalog:Records()) do
            local item = ns:Item(record.itemID)
            local name = item and item.name or ""
            if name ~= "" and lower(name):find(needle, 1, true) then
                shown = shown + 1
                local row = ns.Model:Row(record.recipeID)
                ns:Print(("|cffd8b25c%s|r  (item %d, recipe %d, %s)"):format(
                    name, record.itemID, record.recipeID, tostring(record.profession)))
                if not row then
                    ns:Print("  the row was not built: no disenchant table and no vendor value, or no item data.")
                else
                    ns:Print(("  cost %s   %s %s   profit %s   margin %s"):format(
                        row.flags.unpriced and "?" or ns.Money(row.cost),
                        settings.view == "vendor" and "vendor" or "DE net",
                        row.value and ns.Money(row.value) or "?",
                        row.profit and ns.MoneySigned(row.profit) or "?",
                        row.margin and ns.Percent(row.margin) or "?"))
                    ns:Print(("  break-even %s   prices %s old"):format(
                        row.breakEven and ns.Money(row.breakEven) or "?",
                        ns.Age(row.priceAge or 0)))
                    local reasons = ns.Model.WhyExcluded(row, settings)
                    if #reasons == 0 then
                        ns:Print("  |cff6be88cin the list with the current filters.|r")
                    else
                        for _, reason in ipairs(reasons) do
                            ns:Print("  |cffff6b61hidden:|r " .. reason)
                        end
                        ns:Print("  (/sd why uses the filters as they are now; /sd margin 0 and /sd buys on widen them.)")
                    end
                end
                local buy = ns.Model:RowByKey("buy:" .. tostring(record.itemID))
                if buy then
                    ns:Print(("  buy row: cost %s, profit %s"):format(
                        ns.Money(buy.cost), buy.profit and ns.MoneySigned(buy.profit) or "?"))
                else
                    ns:Print("  no buy row: no auction price for the item (scan, then try again).")
                end
                if shown >= 5 then break end
            end
        end
        if shown == 0 then
            ns:Print(("nothing in the catalogue matches \"%s\"."):format(rest))
        end
    elseif command == "buys" then
        if rest == "on" or rest == "off" then
            ns:SetSetting("showBuys", rest == "on")
        end
        ns:Print("buying the item outright is "
            .. (ns:Settings().showBuys ~= false and "ranked beside crafting." or "hidden.")
            .. " - /sd buys on|off")
        ns:QueueRebuild(0)
    elseif command == "fast" then
        if rest == "off" or rest == "on" then
            ns:SetSetting("fastScan", rest == "on")
            ns:Print(rest == "on" and "full scans browse the auction house."
                or "full scans search every material individually.")
        else
            ns:Print("fast scans are " .. (ns:Settings().fastScan ~= false and "on" or "off") .. " - /sd fast on|off")
        end
    elseif command == "stop" then
        ns.Prices:Cancel()
    elseif command == "sort" then
        for _, key in ipairs(ns.Model.SortKeys) do
            if key == rest then
                ns:SetSetting("sort", key)
                ns:SetSetting("desc", true)
                UI:RefreshColumns()
                ns:Print("sorted by " .. key)
                return
            end
        end
        ns:Print("sort keys: " .. table.concat(ns.Model.SortKeys, ", "))
    elseif command == "epics" then
        local mode = (rest or ""):lower()
        if mode == "classic" or mode == "split" then
            ns:SetSetting("epicClassic", true)
        elseif mode == "one" or mode == "single" or mode == "1" then
            ns:SetSetting("epicClassic", false)
        end
        if mode == "classic" or mode == "split" or mode == "one" or mode == "single" or mode == "1" then
            ns:Print("epic iLvl 61+ disenchant: " .. (ns:Settings().epicClassic
                and "published Classic 1-2 Nexus Crystal split"
                or "always one Nexus Crystal (this server)"))
        else
            ns:Print(("epic iLvl 61+ disenchant is %s - /sd epics one|classic"):format(
                ns:Settings().epicClassic and "the Classic 1-2 split" or "always one crystal"))
        end
    elseif command == "view" then
        if rest == "vendor" or rest == "vendored" then
            ns:SetSetting("view", "vendor")
        elseif rest == "salvage" or rest == "disenchant" then
            ns:SetSetting("view", "salvage")
        end
        self:RefreshView()
        UI:RefreshSidebar()
        ns:Print("view: " .. ((ns:Settings().view == "vendor") and "vendor flips" or "salvage deals"))
    elseif command == "margin" then
        local percent = tonumber((rest or ""):match("([%d%.]+)"))
        if percent then
            ns:SetSetting("minMargin", percent / 100)
            UI:RefreshSidebar()
            ns:Print(("showing crafts with at least %g%% margin."):format(percent))
        else
            ns:Print(("margin floor is %g%% - /sd margin 10"):format((ns:Settings().minMargin or 0) * 100))
        end
    elseif command == "cut" then
        local value = tonumber(rest)
        if value and value >= 0 and value <= 50 then
            ns:SetSetting("cut", value / 100)
            ns:Print(("auction house cut set to %g%%."):format(value))
        else
            ns:Print("usage: /sd cut <0-50>")
        end
    elseif command == "verify" then
        local ok, count = ns.Catalog:VerifyOpenProfession(true)
        if ok then
            ns:Print(("reading %d recipes from the open profession window..."):format(count))
        else
            ns:Print("open a profession window first.")
        end
    elseif command == "learn" then
        ns:SetSetting("learn", rest ~= "off")
        ns:Print("learning real disenchants: " .. (rest ~= "off" and "on" or "off"))
    elseif command == "ingame" or command == "available" or command == "notyet" then
        local enable
        if rest == "on" or rest == "yes" or rest == "1" then
            enable = true
        elseif rest == "off" or rest == "no" or rest == "0" then
            enable = false
        else
            enable = ns:Settings().inGameOnly ~= true
        end
        ns:SetSetting("inGameOnly", enable)
        if ns.Model then ns.Model:Rebuild() end
        UI:RefreshSidebar()
        local counts = ns.Model:Counts()
        if enable then
            ns:Print(("showing only released crafts (%d hidden as unreleased).")
                :format(counts.notInGame or 0))
        else
            ns:Print(("showing every catalogued recipe, including %d that are unreleased.")
                :format(counts.notInGame or 0))
        end
    elseif command == "forget" then
        if rest == "" then
            ns.Learn:Reset()
        else
            local itemID = tonumber(rest)
            if not itemID then
                local needle = rest:lower()
                for candidate in pairs(ns:Measured()) do
                    if ns:ItemName(candidate):lower():find(needle, 1, true) then
                        itemID = candidate
                        break
                    end
                end
            end
            if itemID and ns.Learn:Forget(itemID) then
                ns:Print(("forgot measured results for %s."):format(ns:ItemName(itemID)))
            else
                ns:Print("no measured results matched that item.")
            end
        end
    elseif command == "prices" then
        ns.Prices:Clear()
        ns:Print("every stored price forgotten.")
    elseif command == "data" then
        local counts = ns.Model:Counts()
        local priced, reagents = ns.Prices:Coverage()
        ns:Print(("catalogue %s (%s): %d recipes, %d disenchantable, %d with a disenchant table."):format(
            ns.Data.stamp, ns.Data.source, #ns.Catalog:Records(), counts.total or 0,
            (counts.total or 0) - (counts.unknownDE or 0)))
        ns:Print(("client %s%s: %d disenchantable crafts are unreleased (not in this build, or Season of Discovery only)%s."):format(
            tostring(ns:ClientBuild() or "?"), ns:IsSoDRealm() and " (SoD realm)" or "",
            counts.notInGame or 0, (ns:Settings().inGameOnly ~= false) and " - hidden" or ""))
        ns:Print(("prices: %d of %d items known; %d ranked; %d profitable."):format(
            priced, reagents, counts.visible or 0, counts.profitable or 0))
    elseif command == "reset" then
        ns:ResetSettings()
        if UI.frame then
            UI.frame.search.box:SetText("")
            UI.frame:ClearAllPoints()
            UI.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
            UI.frame:SetSize(FittedSize())
            UI:RefreshSidebar()
            UI:RefreshColumns()
        end
        ns:Print("defaults restored (prices and learned results kept).")
    elseif command == "debug" then
        local function feature(name, api, key)
            if not api then return name .. "=missing" end
            return name .. "=" .. (type(api[key]) == "function" and "yes" or "no")
        end
        ns:Print(feature("TradeSkillUI", _G.C_TradeSkillUI, "GetRecipeSchematic") .. " "
            .. feature("TradeSkillRecipes", _G.C_TradeSkillUI, "GetAllRecipeIDs") .. " "
            .. feature("AuctionHouse", _G.C_AuctionHouse, "SendSearchQuery") .. " "
            .. feature("AuctionKeys", _G.C_AuctionHouse, "MakeItemKey") .. " "
            .. feature("Seasons", _G.C_Seasons, "GetActiveSeason") .. " "
            .. "sodRealm=" .. tostring(ns:IsSoDRealm()))
        local state = ns.Prices:State()
        ns:Print(("auction house open=%s available=%s scanning=%s (%d/%d)")
            :format(tostring(ns.Prices:IsOpen()), tostring(ns.Prices:Available()),
                tostring(state.running), state.done or 0, state.total or 0))
        local counts = ns.Model:Counts()
        local database = ns:DB()
        local priceCount, clientCount, measuredCount = 0, 0, 0
        for _ in pairs(database.prices) do priceCount = priceCount + 1 end
        for _ in pairs(database.client) do clientCount = clientCount + 1 end
        for _ in pairs(database.measured) do measuredCount = measuredCount + 1 end
        ns:Print(("catalogue=%d rows=%d unknownDE=%d priced=%d visible=%d profitable=%d")
            :format(#ns.Catalog:Records(), counts.total or 0, counts.unknownDE or 0,
                priceCount, counts.visible or 0, counts.profitable or 0))
        ns:Print(("saved: %d prices, %d verified recipes, %d measured items, %d scans")
            :format(priceCount, clientCount, measuredCount, database.meta.scans or 0))
    elseif command == "help" then
        PrintHelp()
    else
        ns:Print("unknown command - /sd help")
    end
end

--------------------------------------------------------------------------------
-- Public API for companion addons (Undercut Lab reads the price book through it)
--------------------------------------------------------------------------------

ns.API = {
    version = 1,

    -- price book
    Prices = ns.Prices,
    Price = function(itemID) return ns.Prices:Get(itemID) end,
    Unit = function(itemID) return ns.Prices:Unit(itemID) end,
    Depth = function(itemID, quantity) return ns.Prices:Depth(itemID, quantity) end,
    Age = function(itemID) return ns.Prices:Age(itemID) end,
    IsAuctionHouseOpen = function() return ns.Prices:IsOpen() end,
    IsScanning = function() return ns.Prices:IsScanning() end,
    ScanState = function() return ns.Prices:State() end,
    Coverage = function() return ns.Prices:Coverage() end,

    -- scanning (needs the auction house open)
    Scan = function(itemIDs, mode) return ns.Prices:Enqueue(itemIDs, mode or "replace") end,
    Refresh = function(itemIDs) return ns.Prices:Enqueue(itemIDs, "append") end,
    CancelScan = function() return ns.Prices:Cancel() end,

    -- catalogue and valuation
    Catalog = ns.Catalog,
    Model = ns.Model,
    ReagentIDs = function() return ns.Catalog:ReagentIDs() end,
    Rows = function() return ns.Model.rows end,
    DeRows = function() return ns.Model:DeRows() end,
    View = function() return ns.Model:View() end,

    -- the shared look, so a companion window matches this one
    Theme = ns.Theme,
    Events = ns.Events,
    Event = ns.EVENT,
    Settings = function() return ns:Settings() end,
    Money = function(copper) return ns.Money(copper) end,
    MoneyExact = function(copper) return ns.MoneyExact(copper) end,
    Item = function(itemID) return ns:Item(itemID) end,
    ItemName = function(itemID) return ns:ItemName(itemID) end,
    ItemLink = function(itemID) return ns:ItemLink(itemID) end,
    ItemIcon = function(itemID) return ns:ItemIcon(itemID) end,
    QualityColor = function(quality) return ns.QualityColor(quality) end,
    Print = function(message) ns:Print(message) end,
}
_G.SalvageDealsAPI = ns.API

SLASH_SALVAGEDEALS1 = "/sd"
SLASH_SALVAGEDEALS2 = "/salvagedeals"
SlashCmdList["SALVAGEDEALS"] = HandleSlash
