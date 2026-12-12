-- WritCrate: the window.
local ADDON, W = ...

local UI = {}
W.UI = UI

local ROW_HEIGHT = 22
local PAD = 12

-- Shared strings and cycles.  Declared up here because both the settings panel
-- and the grouping code use them, and a local declared further down would not
-- be visible to the functions above it.
local SEP = " · "
local ARROW = " \226\150\190"
local GROUP_MODES = {"hand", "zone", "none"}
local GROUP_LABELS = { hand = "hand-in NPC", zone = "zone", none = "off" }
local HIDE_MODES = {"today", "ever", "none"}
local HIDE_LABELS = { today = "hide today", ever = "hide ever", none = "show all" }

local BACKDROP = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

local COLORS = {
  bg = {0.06, 0.07, 0.09, 0.96},
  panel = {0.10, 0.11, 0.14, 0.9},
  border = {0.24, 0.26, 0.31, 1},
  text = {0.86, 0.88, 0.92},
  dim = {0.58, 0.62, 0.70},
  gold = {1.00, 0.82, 0.25},
  green = {0.42, 0.86, 0.48},
  red = {0.94, 0.42, 0.40},
  blue = {0.45, 0.70, 1.00},
  accent = {0.20, 0.82, 0.56},
}

local function skin(frame, color, borderColor)
  color = color or COLORS.panel
  frame:SetBackdrop(BACKDROP)
  frame:SetBackdropColor(color[1], color[2], color[3], color[4] or 1)
  local border = borderColor or COLORS.border
  frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or 1)
  return frame
end

local function text(parent, template, size, align)
  local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
  local _, currentSize = fs:GetFont()
  if size and currentSize then fs:SetFont(fs:GetFont(), size, "") end
  if align then fs:SetJustifyH(align) end
  fs:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
  return fs
end

local function button(parent, label, width, height, onClick)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(width, height or 22)
  skin(b, {0.16, 0.18, 0.22, 1})
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.label:SetPoint("CENTER", 0, 0)
  b.label:SetText(label or "")
  b:RegisterForClicks("AnyUp")
  b:SetScript("OnEnter", function(self)
    self:SetBackdropColor(0.22, 0.26, 0.32, 1)
  end)
  b:SetScript("OnLeave", function(self)
    self:SetBackdropColor(0.16, 0.18, 0.22, 1)
  end)
  if onClick then b:SetScript("OnClick", onClick) end
  function b:SetLabel(value) self.label:SetText(value or "") end
  function b:Enable(enabled)
    if enabled then
      self:EnableMouse(true)
      self.label:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
    else
      self:EnableMouse(false)
      self.label:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
    end
  end
  return b
end

local function checkbox(parent, label, get, set)
  local box = CreateFrame("Button", nil, parent)
  box:SetSize(18, 18)
  box.border = box:CreateTexture(nil, "BORDER")
  box.border:SetAllPoints()
  box.border:SetColorTexture(0.35, 0.38, 0.44, 1)
  box.fill = box:CreateTexture(nil, "ARTWORK")
  box.fill:SetPoint("TOPLEFT", 2, -2)
  box.fill:SetPoint("BOTTOMRIGHT", -2, 2)
  box.fill:SetColorTexture(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
  box.label = text(box, "GameFontHighlightSmall")
  box.label:SetPoint("LEFT", 24, 0)
  box.label:SetText(label)
  function box:Sync()
    self.fill:SetShown(get() and true or false)
  end
  box:SetScript("OnClick", function(self)
    set(not get())
    self:Sync()
  end)
  return box
end

--------------------------------------------------------------------------------
-- Column geometry (both tabs share the same widths)
--------------------------------------------------------------------------------

local function columnsFor(kind)
  return W.COLUMNS[kind] or W.COLUMNS.writs
end

local function layoutColumns()
  local offsets, x = {}, 0
  for index, col in ipairs(W.COLUMNS.writs) do
    offsets[index] = x
    x = x + col.width
  end
  return offsets, x
end

--------------------------------------------------------------------------------
-- Row construction
--------------------------------------------------------------------------------

local function createRow(parent)
  local row = CreateFrame("Button", nil, parent)
  row:SetHeight(ROW_HEIGHT)
  row:RegisterForClicks("AnyUp")

  row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
  row.highlight:SetAllPoints()
  row.highlight:SetColorTexture(1, 1, 1, 0.07)

  row.selected = row:CreateTexture(nil, "BACKGROUND")
  row.selected:SetAllPoints()
  row.selected:SetColorTexture(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 0.16)
  row.selected:Hide()

  -- Group header look, toggled on for the rows that carry a group instead of a
  -- writ (see UpdateVisibleRows).
  row.headerBg = row:CreateTexture(nil, "BACKGROUND")
  row.headerBg:SetAllPoints()
  row.headerBg:SetColorTexture(0.15, 0.17, 0.21, 0.95)
  row.headerBg:Hide()

  row.headerText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.headerText:SetPoint("LEFT", 26, 0)
  row.headerText:SetPoint("RIGHT", -8, 0)
  row.headerText:SetJustifyH("LEFT")
  row.headerText:SetWordWrap(false)
  row.headerText:Hide()

  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  row.icon:SetPoint("LEFT", 2, 0)
  row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  local offsets = layoutColumns()
  row.cells = {}
  for index, col in ipairs(W.COLUMNS.writs) do
    local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("LEFT", offsets[index] + (index == 1 and 22 or 0), 0)
    fs:SetWidth(col.width - (index == 1 and 24 or 4))
    fs:SetJustifyH(col.align or "LEFT")
    fs:SetWordWrap(false)
    row.cells[index] = fs
  end

  row.buy = CreateFrame("Button", nil, row, "BackdropTemplate")
  row.buy:SetSize(22, 18)
  row.buy:SetPoint("RIGHT", -2, 0)
  skin(row.buy, {0.14, 0.30, 0.22, 1}, {0.24, 0.55, 0.36, 1})
  row.buy.label = row.buy:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.buy.label:SetPoint("CENTER", 0, 0)
  row.buy.label:SetText("$")
  row.buy.label:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])
  row.buy:SetScript("OnEnter", function(self)
    self:SetBackdropColor(0.20, 0.45, 0.30, 1)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Buy what this needs", 1, 0.82, 0.25)
    GameTooltip:AddLine("Sends the items to the auction house.", 0.85, 0.88, 0.94, true)
    GameTooltip:Show()
  end)
  row.buy:SetScript("OnLeave", function(self)
    self:SetBackdropColor(0.14, 0.30, 0.22, 1)
    GameTooltip:Hide()
  end)
  row.buy:SetScript("OnClick", function()
    if row.rowData then
      if W.Buy then W.Buy:BuyRow(row.rowData) end
    end
  end)
  row.buy:Hide()

  row:SetScript("OnEnter", function(self)
    if not self.rowData then return end
    UI:ShowRowTooltip(self)
  end)
  row:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- Rows are buttons, so the wheel lands on them rather than the scroll frame.
  row:EnableMouseWheel(true)
  row:SetScript("OnMouseWheel", function(_, delta) UI:ScrollBy(delta) end)

  return row
end

--------------------------------------------------------------------------------
-- Creation
--------------------------------------------------------------------------------

function UI:Create()
  if self.frame then return self.frame end

  local frame = CreateFrame("Frame", "WritCrateFrame", UIParent, "BackdropTemplate")
  frame:SetSize(W.db.width or 880, W.db.height or 580)
  frame:SetFrameStrata("DIALOG")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relativePoint, x, y = self:GetPoint()
    W.db.point = { point, relativePoint, x, y }
  end)
  skin(frame, COLORS.bg)

  self.filter = { search = "", location = W.db.location }
  -- self.frame is only published once the window is complete, so a build error
  -- can never leave a half-made frame for the refresh timer to trip over.

  -- Title ------------------------------------------------------------------
  local titleBar = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  titleBar:SetPoint("TOPLEFT", 0, 0)
  titleBar:SetPoint("TOPRIGHT", 0, 0)
  titleBar:SetHeight(28)
  skin(titleBar, {0.13, 0.15, 0.19, 1})

  local title = text(titleBar, "GameFontNormal", 14)
  title:SetPoint("LEFT", PAD, 0)
  title:SetText("WritCrate")
  title:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])

  local subtitle = text(titleBar, "GameFontHighlightSmall", 11)
  subtitle:SetPoint("LEFT", title, "RIGHT", 8, 0)
  subtitle:SetText("cheapest reputation & favor")
  subtitle:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
  self.subtitle = subtitle

  local close = button(titleBar, "x", 20, 18, function() UI:Hide() end)
  close:SetPoint("RIGHT", -6, 0)

  local gear = button(titleBar, "Settings", 62, 18, function() UI:ToggleSettings() end)
  gear:SetPoint("RIGHT", close, "LEFT", -6, 0)

  -- Standing ---------------------------------------------------------------
  local standing = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  standing:SetPoint("TOPLEFT", PAD, -34)
  standing:SetPoint("TOPRIGHT", -PAD, -34)
  standing:SetHeight(62)
  skin(standing, COLORS.panel)
  self.standing = standing

  self.factionName = text(standing, "GameFontNormalSmall", 12)
  self.factionName:SetPoint("TOPLEFT", 10, -8)
  self.factionName:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])

  self.standingText = text(standing, "GameFontHighlightSmall", 12)
  self.standingText:SetPoint("TOPRIGHT", -10, -8)
  self.standingText:SetJustifyH("RIGHT")

  self.bar = CreateFrame("StatusBar", nil, standing)
  self.bar:SetPoint("TOPLEFT", 10, -30)
  self.bar:SetPoint("TOPRIGHT", -10, -30)
  self.bar:SetHeight(14)
  self.bar:SetStatusBarTexture("Interface\\RaidFrame\\Raid-Bar-Hp-Fill")
  self.bar:SetStatusBarColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3])
  local barBG = self.bar:CreateTexture(nil, "BACKGROUND")
  barBG:SetAllPoints()
  barBG:SetColorTexture(0.05, 0.06, 0.08, 1)
  self.bar.text = self.bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  self.bar.text:SetPoint("CENTER", 0, 0)
  self.bar.text:SetTextColor(0.95, 0.97, 1)

  self.goalButton = button(standing, "Target", 150, 18, function(self)
    UI:ToggleGoalMenu(self)
  end)
  self.goalButton:SetPoint("BOTTOMRIGHT", -10, 6)

  self.availableText = text(standing, "GameFontHighlightSmall", 11)
  self.availableText:SetPoint("BOTTOMLEFT", 10, 8)
  self.availableText:SetPoint("RIGHT", self.goalButton, "LEFT", -8, 0)
  self.availableText:SetJustifyH("LEFT")
  self.availableText:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])

  -- Tabs and search --------------------------------------------------------
  local tabs = CreateFrame("Frame", nil, frame)
  tabs:SetPoint("TOPLEFT", PAD, -102)
  tabs:SetPoint("TOPRIGHT", -PAD, -102)
  tabs:SetHeight(24)
  self.tabs = tabs

  self.tabButtons = {}
  local previous
  for _, kind in ipairs({"writs", "crates"}) do
    local label = kind == "writs" and "Craftsman's Writs" or "Waylaid Crates"
    local tab = button(tabs, label, 140, 22, function() UI:SetTab(kind) end)
    if previous then
      tab:SetPoint("LEFT", previous, "RIGHT", 4, 0)
    else
      tab:SetPoint("LEFT", 0, 0)
    end
    previous = tab
    self.tabButtons[kind] = tab
  end

  -- SearchBoxTemplate is not present on every client; a plain input box still
  -- works if it is missing.
  local ok, search = pcall(CreateFrame, "EditBox", "WritCrateSearch", tabs, "SearchBoxTemplate")
  if not ok or not search then
    search = CreateFrame("EditBox", "WritCrateSearch", tabs, "InputBoxTemplate")
  end
  self.search = search
  search:SetSize(160, 22)
  search:SetPoint("RIGHT", -70, 0)
  search:SetAutoFocus(false)
  search:SetScript("OnTextChanged", function(self)
    UI.filter.search = self:GetText()
    UI:Refresh()
  end)
  search:SetScript("OnEscapePressed", function(self)
    self:SetText("")
    self:ClearFocus()
  end)

  self.countText = text(tabs, "GameFontHighlightSmall", 11)
  self.countText:SetPoint("RIGHT", -4, 0)
  self.countText:SetJustifyH("RIGHT")

  -- Turn-in filter: pick one zone (or one hand) and work through it.
  self.locationButton = button(tabs, "All turn-ins \226\150\190", 168, 22, function(self)
    UI:ToggleLocationMenu(self)
  end)
  self.locationButton:SetPoint("RIGHT", search, "LEFT", -6, 0)
  self.locationButton:RegisterForClicks("LeftButtonUp")

  -- Column headers ---------------------------------------------------------
  local header = CreateFrame("Frame", nil, frame)
  header:SetPoint("TOPLEFT", PAD, -130)
  header:SetPoint("TOPRIGHT", -PAD, -130)
  header:SetHeight(20)
  self.header = header

  local offsets = layoutColumns()
  self.headerButtons = {}
  for index, col in ipairs(W.COLUMNS.writs) do
    local sort = CreateFrame("Button", nil, header)
    sort:SetPoint("LEFT", offsets[index], 0)
    sort:SetWidth(col.width)
    sort:SetHeight(18)
    sort.label = sort:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    sort.label:SetPoint("LEFT", 2, 0)
    sort.label:SetJustifyH(col.align or "LEFT")
    sort.label:SetWidth(col.width - 12)
    sort.label:SetText(col.label)
    sort.label:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
    sort.arrow = sort:CreateTexture(nil, "OVERLAY")
    sort.arrow:SetSize(8, 8)
    sort.arrow:SetPoint("RIGHT", -2, 0)
    sort.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    sort.arrow:Hide()
    sort:SetScript("OnClick", function() UI:SortBy(col.key) end)
    sort:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine(col.label, 1, 0.82, 0.25)
      GameTooltip:AddLine("Click to sort. Again to reverse.", 0.85, 0.88, 0.94, true)
      GameTooltip:Show()
    end)
    sort:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.headerButtons[index] = sort
  end

  -- List -------------------------------------------------------------------
  local scroll = CreateFrame("ScrollFrame", "WritCrateScroll", frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", PAD, -152)
  scroll:SetPoint("BOTTOMRIGHT", -PAD + 6, 200)
  self.scroll = scroll

  local content = CreateFrame("Frame", nil, scroll)
  content:SetWidth(10)
  content:SetHeight(10)
  scroll:SetScrollChild(content)
  self.content = content

  -- Rows are pooled and repositioned instead of built once per order.
  self.rowPool = {}

  -- UIPanelScrollFrameTemplate wires its own scrollbar to the scroll frame in
  -- an OnValueChanged handler.  That handler must be *hooked*, never replaced:
  -- replacing it leaves the bar moving while the list stays put.
  local scrollBar = scroll.ScrollBar or _G["WritCrateScrollScrollBar"]
  self.scrollBar = scrollBar
  if scrollBar then
    scrollBar:SetValue(0)
    scrollBar:HookScript("OnValueChanged", function()
      UI:UpdateVisibleRows()
    end)
  end

  -- The wheel has to be enabled, and it has to be enabled again on every row:
  -- the rows are buttons sitting on top of the scroll frame, so they are what
  -- receives the wheel when the cursor is over the list.
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, delta) UI:ScrollBy(delta) end)
  scroll:HookScript("OnScrollRangeChanged", function()
    UI:UpdateVisibleRows()
  end)

  -- Detail -----------------------------------------------------------------
  local detail = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  detail:SetPoint("BOTTOMLEFT", PAD, 32)
  detail:SetPoint("BOTTOMRIGHT", -PAD, 32)
  detail:SetHeight(160)
  skin(detail, COLORS.panel)
  self.detail = detail

  self.detailIconBorder = detail:CreateTexture(nil, "BACKGROUND")
  self.detailIconBorder:SetPoint("TOPLEFT", 8, -8)
  self.detailIconBorder:SetSize(40, 40)
  self.detailIconBorder:SetColorTexture(0.22, 0.24, 0.29, 1)

  self.detailIcon = detail:CreateTexture(nil, "ARTWORK")
  self.detailIcon:SetSize(36, 36)
  self.detailIcon:SetPoint("TOPLEFT", 10, -10)
  self.detailIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

  self.detailTitle = text(detail, "GameFontNormal", 13)
  self.detailTitle:SetPoint("TOPLEFT", self.detailIcon, "TOPRIGHT", 10, -2)
  self.detailTitle:SetWidth(430)
  self.detailTitle:SetJustifyH("LEFT")

  self.detailSub = text(detail, "GameFontHighlightSmall", 11)
  self.detailSub:SetPoint("TOPLEFT", self.detailTitle, "BOTTOMLEFT", 0, -3)
  self.detailSub:SetWidth(430)
  self.detailSub:SetJustifyH("LEFT")
  self.detailSub:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])

  self.linePool = {}
  for index = 1, 5 do
    local line = {}
    line.icon = detail:CreateTexture(nil, "ARTWORK")
    line.icon:SetSize(14, 14)
    line.icon:SetPoint("TOPLEFT", 12, -52 - (index - 1) * 17)
    line.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    line.name = text(detail, "GameFontHighlightSmall", 11)
    line.name:SetPoint("LEFT", line.icon, "RIGHT", 4, 0)
    line.name:SetWidth(250)
    line.name:SetJustifyH("LEFT")

    line.price = text(detail, "GameFontHighlightSmall", 11)
    line.price:SetPoint("LEFT", line.name, "RIGHT", 6, 0)
    line.price:SetPoint("RIGHT", detail, "RIGHT", -226, 0)
    line.price:SetPoint("TOP", line.name, "TOP", 0, 0)
    line.price:SetJustifyH("RIGHT")

    -- Lights up red while the item is being looked up and green once a price is
    -- held, so it is obvious when the next click buys.  BORDER layer: above the
    -- panel backdrop, below the text.
    line.tint = detail:CreateTexture(nil, "BORDER")
    line.tint:SetPoint("TOPLEFT", line.icon, "TOPLEFT", -4, 3)
    line.tint:SetPoint("BOTTOMRIGHT", line.name, "BOTTOMRIGHT", 4, -3)
    line.tint:Hide()

    -- Click area over the name part of the line: left buys just this item,
    -- right sets a manual price.  It is created last and anchored top-left to
    -- top-right of the name, so it is one line tall and cannot stretch over
    -- the lines below it.
    line.button = CreateFrame("Button", nil, detail)
    line.button:SetPoint("TOPLEFT", line.icon, "TOPLEFT", -2, 2)
    line.button:SetPoint("TOPRIGHT", line.name, "TOPRIGHT", 0, 2)
    line.button:SetHeight(15)
    line.button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    line.button.highlight = line.button:CreateTexture(nil, "HIGHLIGHT")
    line.button.highlight:SetAllPoints()
    line.button.highlight:SetColorTexture(1, 1, 1, 0.08)
    line.button:SetScript("OnClick", function(self, mouse)
      local entry = self.entry
      if not entry or type(entry.itemID) ~= "number" then return end
      if mouse == "RightButton" then
        UI:PromptPrice(entry.itemID)
      elseif entry.qty and entry.qty > 0 and W.Buy then
        W.Buy:BuyItem(entry.itemID, entry.qty, entry.name)
      else
        W.Print("you already have that one")
      end
    end)
    line.button:SetScript("OnEnter", function(self)
      local entry = self.entry
      if not entry then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(W.ItemName(entry.itemID, entry.name), 1, 0.82, 0.25)
      if entry.total then
        GameTooltip:AddLine(string.format("%d for %s", entry.qty or 0, W.Money(entry.total)),
          0.85, 0.88, 0.94)
      end
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("Left click: buy just this item", 0.55, 0.75, 1)
      GameTooltip:AddLine("  trade goods buy at once; a stack-listed one", 0.45, 0.6, 0.8)
      GameTooltip:AddLine("  is priced first, then a second click buys it", 0.45, 0.6, 0.8)
      GameTooltip:AddLine("Right click: set a manual price", 0.55, 0.75, 1)
      GameTooltip:Show()
    end)
    line.button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    line.button:Hide()

    self.linePool[index] = line
  end

  -- Right side of the detail pane: totals and the buy controls.
  self.totalText = text(detail, "GameFontNormal", 13)
  self.totalText:SetPoint("TOPRIGHT", -12, -12)
  self.totalText:SetWidth(210)
  self.totalText:SetJustifyH("RIGHT")
  self.totalText:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])

  self.totalSub = text(detail, "GameFontHighlightSmall", 11)
  self.totalSub:SetPoint("TOPRIGHT", self.totalText, "BOTTOMRIGHT", 0, -3)
  self.totalSub:SetWidth(210)
  self.totalSub:SetJustifyH("RIGHT")
  self.totalSub:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])

  self.buyAll = button(detail, "Buy all", 200, 26, function()
    if UI.selected and W.Buy then W.Buy:BuyRow(UI.selected, true) end
  end)
  self.buyAll:SetPoint("BOTTOMRIGHT", -12, 10)
  self.buyAll.label:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])

  self.listButton = button(detail, "Auctionator list", 200, 20, function()
    if UI.selected and W.Buy then W.Buy:OpenList(W.Buy:Items(UI.selected)) end
  end)
  self.listButton:SetPoint("BOTTOMRIGHT", self.buyAll, "TOPRIGHT", 0, 4)

  self.copyButton = button(detail, "Copy list", 200, 18, function()
    if UI.selected and W.Buy then W.Buy:CopyList(UI.selected) end
  end)
  self.copyButton:SetPoint("BOTTOMRIGHT", self.listButton, "TOPRIGHT", 0, 4)

  -- Footer -----------------------------------------------------------------
  self.footer = text(frame, "GameFontHighlightSmall", 11)
  self.footer:SetPoint("BOTTOMLEFT", PAD, 12)
  self.footer:SetPoint("BOTTOMRIGHT", -PAD, 12)
  self.footer:SetJustifyH("LEFT")
  self.footer:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])

  -- Settings popup ---------------------------------------------------------
  self:CreateSettings(frame)

  -- Placement --------------------------------------------------------------
  local point = W.db.point
  if point and point[1] then
    frame:SetPoint(point[1], UIParent, point[2] or point[1], point[3] or 0, point[4] or 0)
  else
    frame:SetPoint("CENTER")
  end

  frame:Hide()
  -- Escape closes it, like any Blizzard window.
  if UISpecialFrames then
    local listed = false
    for _, name in ipairs(UISpecialFrames) do
      if name == "WritCrateFrame" then listed = true end
    end
    if not listed then table.insert(UISpecialFrames, "WritCrateFrame") end
  end

  self.frame, self.ready = frame, true
  return frame
end

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

function UI:CreateSettings(parent)
  if self.settings then return end
  local panel = CreateFrame("Frame", "WritCrateSettings", parent, "BackdropTemplate")
  panel:SetSize(300, 292)
  panel:SetPoint("TOPRIGHT", -6, -30)
  panel:SetFrameStrata("DIALOG")
  panel:SetFrameLevel(parent:GetFrameLevel() + 8)
  skin(panel, {0.09, 0.10, 0.13, 0.99})
  panel:Hide()
  self.settings = panel

  local heading = text(panel, "GameFontNormalSmall", 12)
  heading:SetPoint("TOPLEFT", 10, -10)
  heading:SetText("Options")
  heading:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])

  local entries = {
    {"Count the writ/crate itself", function() return W.db.includeWritItem end, function(v) W.db.includeWritItem = v; UI:Refresh() end},
    {"Skip items already in my bags", function() return W.db.subtractOwned end, function(v) W.db.subtractOwned = v; UI:Refresh() end},
    {"Use Auctionator prices", function() return W.db.useAuctionator end, function(v) W.db.useAuctionator = v; W.InvalidatePrices(); UI:Refresh() end},
    {"Buy through the commodity queue", function() return W.db.buyMode == "queue" end, function(v) W.db.buyMode = v and "queue" or "list" end},
    {"Show the minimap button", function() return W.db.showMinimap ~= false end, function(v) W.db.showMinimap = v; if W.Minimap then W.Minimap:UpdateVisibility() end end},
  }

  local previous
  panel.checks = {}
  for _, entry in ipairs(entries) do
    local box = checkbox(panel, entry[1], entry[2], entry[3])
    if previous then
      box:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -7)
    else
      box:SetPoint("TOPLEFT", 12, -32)
    end
    box:Sync()
    panel.checks[#panel.checks + 1] = box
    previous = box
  end

  -- Turn-in history controls ------------------------------------------------
  local hideLabel = text(panel, "GameFontHighlightSmall", 11)
  hideLabel:SetPoint("TOPLEFT", 12, -166)
  hideLabel:SetText("Already turned in:")

  local hideButton = button(panel, "hide today", 128, 18, function()
    UI:CycleHideDone()
  end)
  hideButton:SetPoint("LEFT", hideLabel, "RIGHT", 8, 0)
  panel.hideButton = hideButton

  local bonusLabel = text(panel, "GameFontHighlightSmall", 11)
  bonusLabel:SetPoint("TOPLEFT", 12, -194)
  bonusLabel:SetText("Reputation bonus %:")

  local bonus = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  bonus:SetSize(46, 20)
  bonus:SetPoint("LEFT", bonusLabel, "RIGHT", 8, 0)
  bonus:SetAutoFocus(false)
  bonus:SetNumeric(true)
  bonus:SetMaxLetters(2)
  bonus:SetText("")
  bonus:SetScript("OnEnterPressed", function(self)
    local value = tonumber(self:GetText()) or 0
    W.db.repBonus = math.max(0, math.min(100, value))
    self:ClearFocus()
    UI:Refresh()
  end)
  bonus:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  panel.bonus = bonus

  local groupLabel = text(panel, "GameFontHighlightSmall", 11)
  groupLabel:SetPoint("TOPLEFT", 12, -222)
  groupLabel:SetText("Group by:")

  local groupButton = button(panel, "hand-in NPC", 118, 18, function()
    UI:CycleGroupBy()
  end)
  groupButton:SetPoint("LEFT", groupLabel, "RIGHT", 8, 0)
  panel.groupButton = groupButton

  local reset = button(panel, "Reset prices", 118, 18, function()
    W.db.priceOverrides = {}
    W.InvalidatePrices()
    UI:Refresh()
    W.Print("manual prices cleared")
  end)
  reset:SetPoint("BOTTOMLEFT", 12, 10)

  local history = button(panel, "Clear history", 118, 18, function()
    UI:ClearHistory()
  end)
  history:SetPoint("LEFT", reset, "RIGHT", 6, 0)

  local info = text(panel, "GameFontHighlightSmall", 10)
  info:SetPoint("TOPRIGHT", -12, -194)
  info:SetJustifyH("RIGHT")
  info:SetText("right-click a price\nto set it")
  info:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
end

function UI:CycleHideDone()
  local current = W.db.hideDone or "today"
  local index = 1
  for i, mode in ipairs(HIDE_MODES) do
    if mode == current then index = i end
  end
  W.db.hideDone = HIDE_MODES[(index % #HIDE_MODES) + 1]
  if self.settings and self.settings.hideButton then
    self.settings.hideButton:SetLabel(HIDE_LABELS[W.db.hideDone])
  end
  self:Refresh()
  W.Print("writs already turned in: " .. HIDE_LABELS[W.db.hideDone])
end

function UI:ClearHistory()
  local count = W.Ledger:EntryCount()
  W.Ledger:ClearAll()
  self:Refresh()
  W.Print(string.format("turn-in history cleared (%d writs)", count))
end

function UI:ToggleSettings()
  local panel = self.settings
  if not panel then return end
  if panel:IsShown() then
    panel:Hide()
  else
    panel.bonus:SetText(W.db.repBonus and W.db.repBonus > 0 and tostring(W.db.repBonus) or "")
    panel.hideButton:SetLabel(HIDE_LABELS[W.db.hideDone or "today"] or "hide today")
    if panel.groupButton then
      panel.groupButton:SetLabel(GROUP_LABELS[self:GroupMode()] or "hand-in NPC")
    end
    for _, box in ipairs(panel.checks) do box:Sync() end
    panel:Show()
  end
end

--------------------------------------------------------------------------------
-- Sorting, tabs, filters
--------------------------------------------------------------------------------

function UI:CurrentKind()
  return W.db.tab == "crates" and "crates" or "writs"
end

function UI:SetTab(kind)
  W.db.tab = kind
  self.selected = nil
  self.scroll:SetVerticalScroll(0)
  self:Refresh()
end

function UI:SortBy(key)
  local kind = self:CurrentKind()
  if W.db.sortKey[kind] == key then
    W.db.sortDesc[kind] = not W.db.sortDesc[kind]
  else
    W.db.sortKey[kind] = key
    W.db.sortDesc[kind] = false
  end
  self.scroll:SetVerticalScroll(0)
  self:Refresh()
end

function UI:Filter()
  return self.filter or {}
end

--------------------------------------------------------------------------------
-- Manual prices
--------------------------------------------------------------------------------

function UI:CreatePriceDialog()
  if self.priceDialog then return self.priceDialog end

  local dialog = CreateFrame("Frame", "WritCratePrice", UIParent, "BackdropTemplate")
  dialog:SetSize(300, 122)
  dialog:SetPoint("CENTER")
  dialog:SetFrameStrata("DIALOG")
  skin(dialog, {0.09, 0.10, 0.13, 1})

  local heading = text(dialog, "GameFontNormalSmall", 12)
  heading:SetPoint("TOPLEFT", 12, -12)
  heading:SetText("Manual price")
  heading:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])

  dialog.hint = text(dialog, "GameFontHighlightSmall", 11)
  dialog.hint:SetPoint("TOPLEFT", 12, -32)
  dialog.hint:SetWidth(276)
  dialog.hint:SetJustifyH("LEFT")
  dialog.hint:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])

  local box = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
  box:SetSize(90, 20)
  box:SetPoint("TOPLEFT", 16, -74)
  box:SetAutoFocus(false)
  box:SetNumeric(false)
  dialog.box = box

  local function apply(clear)
    if not dialog.itemID then return end
    if clear then
      W.SetPriceOverride(dialog.itemID, nil)
    else
      local gold = tonumber(box:GetText()) or 0
      W.SetPriceOverride(dialog.itemID, gold > 0 and math.floor(gold * 10000 + 0.5) or nil)
    end
    dialog:Hide()
    UI:Refresh()
  end

  box:SetScript("OnEnterPressed", function() apply(false) end)
  box:SetScript("OnEscapePressed", function(self)
    dialog:Hide()
    self:ClearFocus()
  end)

  local ok = button(dialog, "Set (gold)", 84, 20, function() apply(false) end)
  ok:SetPoint("LEFT", box, "RIGHT", 8, 0)

  local clear = button(dialog, "Clear", 60, 18, function() apply(true) end)
  clear:SetPoint("BOTTOMRIGHT", -12, 12)

  dialog:Hide()
  self.priceDialog = dialog
  return dialog
end

function UI:PromptPrice(itemID)
  if type(itemID) ~= "number" then return end
  local dialog = self:CreatePriceDialog()
  dialog.itemID = itemID
  dialog.hint:SetText(string.format("%s — price in gold, e.g. 12.5", W.ItemName(itemID)))
  local existing = W.GetPriceOverride(itemID)
  dialog.box:SetText(existing and string.format("%.2f", existing / 10000) or "")
  dialog:Show()
  dialog.box:SetFocus()
  dialog.box:HighlightText()
end

--------------------------------------------------------------------------------
-- Turn-in grouping and the location filter
--
-- Writs are handed in at 101 different NPCs across 31 zones, so doing them in
-- one flat list means flying back and forth.  Grouping puts every writ for the
-- same hand under one heading, cheapest first inside it, and the headings are
-- ordered by zone so the route reads top to bottom.
--------------------------------------------------------------------------------

function UI:GroupMode()
  local mode = W.db.groupBy
  if mode ~= "hand" and mode ~= "zone" and mode ~= "none" then return "hand" end
  return mode
end

function UI:CycleGroupBy()
  local current = self:GroupMode()
  local index = 1
  for i, mode in ipairs(GROUP_MODES) do
    if mode == current then index = i end
  end
  W.db.groupBy = GROUP_MODES[(index % #GROUP_MODES) + 1]
  if self.settings and self.settings.groupButton then
    self.settings.groupButton:SetLabel(GROUP_LABELS[W.db.groupBy] or "hand-in NPC")
  end
  self:Refresh()
  W.Print("grouping writs by " .. (GROUP_LABELS[W.db.groupBy] or "?"))
end

function UI:SetLocation(scope, value)
  if scope and value then
    W.db.location = { scope = scope, value = value }
  else
    W.db.location = nil
  end
  self.filter.location = W.db.location
  self.selected = nil
  if self.scroll then self.scroll:SetVerticalScroll(0) end
  self:Refresh()
end

function UI:FocusGroup(group)
  if not group then return end
  if group.mode == "zone" then
    self:SetLocation("zone", group.zone)
  else
    self:SetLocation("hand", group.hand)
  end
end

function UI:LocationLabel()
  local location = W.db.location
  if not location or not location.value then return "All turn-ins" end
  local label = location.value
  if #label > 19 then label = label:sub(1, 18) .. "\226\128\166" end
  return label
end

function UI:ToggleLocationMenu(anchor)
  local locations = W.Locations()
  local items = {
    {
      text = "All turn-ins",
      notCheckable = true,
      func = function() UI:SetLocation(nil) end,
    },
    { text = " ", notClickable = true, notCheckable = true, isTitle = true },
  }

  local current = W.db.location
  for _, zone in ipairs(locations.zones) do
    local ticked = current and current.scope == "zone" and current.value == zone.value
    items[#items + 1] = {
      text = string.format("%s%s  (%d writs, %d hands)", ticked and "* " or "", zone.label, zone.count, zone.hands),
      notCheckable = true,
      func = function() UI:SetLocation("zone", zone.value) end,
    }
  end

  if not self.locationMenu then
    self.locationMenu = CreateFrame("Frame", "WritCrateLocationMenu", UIParent, "UIDropDownMenuTemplate")
  end
  EasyMenu(items, self.locationMenu, anchor, 0, 0, "MENU", 1)
end

--- Turns the sorted rows into what the list actually draws: group headings
--- interleaved with their writs.
function UI:BuildDisplay()
  local display = {}
  self.groups = nil
  local mode = self:GroupMode()

  if self.kind ~= "writs" or mode == "none" then
    for _, row in ipairs(self.rows or {}) do display[#display + 1] = { row = row } end
    return display
  end

  local order, index = {}, {}
  for _, row in ipairs(self.rows or {}) do
    local key = (mode == "zone") and row.zoneKey or row.groupKey
    local group = index[key]
    if not group then
      group = {
        mode = mode,
        key = key,
        rows = {},
        hands = {},
        handCount = 0,
        rep = 0,
        cost = 0,
        priced = 0,
        zone = row.zone or "Unknown zone",
        hand = row.hand or "Unknown hand",
        x = row.x,
        y = row.y,
      }
      index[key] = group
      order[#order + 1] = group
    end
    if not group.hands[row.hand or "?"] then
      group.hands[row.hand or "?"] = true
      group.handCount = group.handCount + 1
    end
    group.rows[#group.rows + 1] = row
    group.rep = group.rep + (row.rep or 0)
    if row.cost then
      group.cost = group.cost + row.cost
      group.priced = group.priced + 1
    end
  end

  -- Zone first, then hand: one trip per zone, no zig-zagging between them.
  table.sort(order, function(a, b)
    if a.zone ~= b.zone then return a.zone < b.zone end
    return a.hand < b.hand
  end)
  self.groups = order

  for _, group in ipairs(order) do
    display[#display + 1] = { group = group }
    for _, row in ipairs(group.rows) do display[#display + 1] = { row = row } end
  end
  return display
end

--- "Spek · Dustwallow Marsh · 3 writs · 585 rep · 1,240g"
local function groupHeadline(group)
  local who = group.mode == "zone" and group.zone or group.hand
  local where
  if group.mode == "zone" then
    where = string.format("%d hands", group.handCount)
  elseif group.x and group.x > 0 then
    where = string.format("%s (%.1f, %.1f)", group.zone, group.x, group.y)
  else
    where = group.zone
  end

  local text = string.format("|cffffd24f%s|r", who) .. SEP .. where
  text = text .. SEP .. string.format("%d writ%s", #group.rows, #group.rows == 1 and "" or "s")
  text = text .. SEP .. string.format("%s rep", W.Comma(group.rep))
  if group.priced > 0 then
    text = text .. SEP .. W.Money(group.cost)
    if group.priced < #group.rows then
      text = text .. string.format(" (%d unpriced)", #group.rows - group.priced)
    end
  end
  return text
end

function UI:RenderGroupHeader(row, group)
  row.icon:Hide()
  row.buy:Hide()
  row.selected:Hide()
  for _, cell in ipairs(row.cells) do cell:Hide() end

  row.headerBg:Show()
  row.headerText:SetText(groupHeadline(group))
  row.headerText:Show()

  row:SetScript("OnClick", function(_, mouse)
    if mouse == "RightButton" then
      local text
      if group.mode == "zone" then
        text = "/way " .. group.zone
      else
        text = W.WaypointText(group.rows[1])
      end
      if text then
        UI:ShowCopyBox(text)
        W.Print("waypoint copied: " .. text)
      end
    else
      UI:FocusGroup(group)
    end
  end)

  row:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(group.mode == "zone" and group.zone or group.hand, 1, 0.82, 0.25)
    if group.mode ~= "zone" then
      GameTooltip:AddLine(group.zone or "", 0.85, 0.88, 0.94)
    end
    GameTooltip:AddLine(string.format("%d writs · %s reputation · %s", #group.rows,
      W.Comma(group.rep), group.priced > 0 and W.Money(group.cost) or "no prices"), 0.85, 0.88, 0.94)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Left click: show only this", 0.55, 0.75, 1)
    GameTooltip:AddLine("Right click: copy a /way waypoint", 0.55, 0.75, 1)
    GameTooltip:Show()
  end)
  row:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

--- Puts a writ row back to normal after a header used the same frame.
local function StandardRow(row)
  row.headerBg:Hide()
  row.headerText:Hide()
  row.icon:Show()
  for _, cell in ipairs(row.cells) do cell:Show() end
end

--------------------------------------------------------------------------------
-- Goal menu
--------------------------------------------------------------------------------

function UI:CreateCustomGoalDialog()
  if self.goalDialog then return self.goalDialog end
  local dialog = CreateFrame("Frame", "WritCrateGoal", UIParent, "BackdropTemplate")
  dialog:SetSize(280, 120)
  dialog:SetPoint("CENTER")
  dialog:SetFrameStrata("DIALOG")
  skin(dialog, {0.09, 0.10, 0.13, 1})

  local heading = text(dialog, "GameFontNormalSmall", 12)
  heading:SetPoint("TOPLEFT", 12, -12)
  heading:SetText("Set a target")
  heading:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])

  local hint = text(dialog, "GameFontHighlightSmall", 11)
  hint:SetPoint("TOPLEFT", 12, -34)
  hint:SetWidth(256)
  hint:SetJustifyH("LEFT")
  hint:SetText("Absolute total to reach. Reputation: 3000 Friendly, 9000 Honored, 21000 Revered, 42000 Exalted.")
  hint:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])

  local box = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
  box:SetSize(120, 20)
  box:SetPoint("TOPLEFT", 16, -84)
  box:SetAutoFocus(false)
  box:SetNumeric(true)
  dialog.box = box

  box:SetScript("OnEnterPressed", function(self)
    local value = tonumber(self:GetText())
    W.SetGoal(UI:CurrentKind(), value)
    dialog:Hide()
    UI:Refresh()
  end)
  box:SetScript("OnEscapePressed", function(self)
    dialog:Hide()
    self:ClearFocus()
  end)

  local ok = button(dialog, "Set", 60, 20, function()
    local value = tonumber(box:GetText())
    W.SetGoal(UI:CurrentKind(), value)
    dialog:Hide()
    UI:Refresh()
  end)
  ok:SetPoint("LEFT", box, "RIGHT", 10, 0)

  local clear = button(dialog, "Default", 70, 18, function()
    W.SetGoal(UI:CurrentKind(), nil)
    dialog:Hide()
    UI:Refresh()
  end)
  clear:SetPoint("BOTTOMRIGHT", -12, 10)

  dialog:Hide()
  self.goalDialog = dialog
  return dialog
end

function UI:ToggleGoalMenu(anchor)
  local state = W.StateFor(self:CurrentKind())
  local items = {}
  for _, target in ipairs(state.targets or {}) do
    items[#items + 1] = {
      text = string.format("%s  (+%s)", target.label, W.Comma(target.value - (state.standing or state.amount or 0))),
      notCheckable = true,
      func = function()
        W.SetGoal(UI:CurrentKind(), target.value)
        UI:Refresh()
      end,
    }
  end
  items[#items + 1] = { text = "Custom amount…", notCheckable = true, func = function()
    local dialog = UI:CreateCustomGoalDialog()
    dialog.box:SetText("")
    dialog:Show()
    dialog.box:SetFocus()
  end }
  items[#items + 1] = { text = "Use the next rank", notCheckable = true, func = function()
    W.SetGoal(UI:CurrentKind(), nil)
    UI:Refresh()
  end }

  if not self.goalMenu then
    self.goalMenu = CreateFrame("Frame", "WritCrateGoalMenu", UIParent, "UIDropDownMenuTemplate")
  end
  EasyMenu(items, self.goalMenu, anchor, 0, 0, "MENU", 1)
end

--------------------------------------------------------------------------------
-- Refresh
--------------------------------------------------------------------------------

function UI:Refresh()
  -- ready means the whole window exists; without it a refresh would walk
  -- fields that Create has not reached yet.
  if not self.ready or not self.frame then return end
  if not W.db then return end

  local kind = self:CurrentKind()
  local state = W.StateFor(kind)
  self.state = state
  self.filter.location = W.db.location
  self.rows = W.Rows(kind, state, self:Filter())
  self.kind = kind

  -- Rows are rebuilt on every refresh, so re-attach the selection to the new
  -- object; otherwise the highlight and the detail pane go stale.
  local previous = self.selected
  self.selected = nil
  if previous then
    for _, row in ipairs(self.rows) do
      if row.id == previous.id and row.kind == previous.kind then
        self.selected = row
        break
      end
    end
  end

  self:UpdateTabs()
  self:UpdateStanding(kind, state)
  self:UpdateHeader(kind)
  self:UpdateList()
  self:UpdateDetail()
  self:UpdateFooter(kind, state)
end

function UI:UpdateTabs()
  local kind = self:CurrentKind()
  for key, tab in pairs(self.tabButtons) do
    if key == kind then
      tab:SetBackdropColor(COLORS.accent[1] * 0.35, COLORS.accent[2] * 0.35, COLORS.accent[3] * 0.35, 1)
      tab:SetBackdropBorderColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
      tab.label:SetTextColor(1, 1, 1)
    else
      tab:SetBackdropColor(0.16, 0.18, 0.22, 1)
      tab:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 1)
      tab.label:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
    end
  end
  self.countText:SetText(string.format("%d listed", #(self.rows or {})))
  if self.locationButton then
    -- The filter only means something for writs; crates have no hand-in NPC.
    self.locationButton:SetShown(self:CurrentKind() == "writs")
    self.locationButton:SetLabel(self:LocationLabel() .. ARROW)
  end
end

function UI:UpdateStanding(kind, state)
  self.factionName:SetText(kind == "crates" and "Merchant's Favor" or W.FactionName())

  if state.reason then
    self.standingText:SetText(state.text or "Unavailable")
    self.standingText:SetTextColor(COLORS.red[1], COLORS.red[2], COLORS.red[3])
    self.bar:SetMinMaxValues(0, 1)
    self.bar:SetValue(0)
    self.bar.text:SetText(state.reason)
    self.goalButton:SetLabel("Target")
    self.availableText:SetText("")
    return
  end

  local rankLabel = state.rankName or state.goalLabel or ""
  if kind == "writs" then
    self.standingText:SetText(string.format("%s · %s", rankLabel, state.text))
  else
    self.standingText:SetText(state.text)
  end
  self.standingText:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])

  local span = math.max(1, (state.max or 1) - (state.min or 0))
  local value = math.max(0, math.min(span, (state.standing or state.amount or 0) - (state.min or 0)))
  self.bar:SetMinMaxValues(0, span)
  self.bar:SetValue(value)

  if state.missing and state.missing > 0 then
    self.bar.text:SetText(string.format("%s to go", W.Comma(state.missing)))
    self.bar:SetStatusBarColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3])
  else
    self.bar.text:SetText(state.exalted and "Exalted" or "Target reached")
    self.bar:SetStatusBarColor(0.35, 0.65, 0.45)
  end

  local targetLabel = state.goalLabel or "Target"
  self.goalButton:SetLabel(targetLabel .. " ▾")

  if kind == "writs" then
    local available, count = W.MaxAvailableRep()
    local mode = W.db.hideDone or "today"
    local scope = mode == "today" and "today" or (mode == "ever" and "not yet turned in" or "listed")
    local done = W.Ledger:EntryCount()
    if state.missing and state.missing > 0 and mode ~= "none" and available < state.missing then
      self.availableText:SetText(string.format("Only %s rep left %s (%d writs) — not enough",
        W.Comma(available), scope, count))
      self.availableText:SetTextColor(COLORS.red[1], COLORS.red[2], COLORS.red[3])
    else
      self.availableText:SetText(string.format("%s rep %s · %d writs · %d in history",
        W.Comma(available), scope, count, done))
      self.availableText:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
    end
  else
    self.availableText:SetText("Crates pay favor, not reputation · 50 rep per crate via Crate Return")
    self.availableText:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
  end
end

function UI:UpdateHeader(kind)
  local columns = columnsFor(kind)
  local sortKey, descending = W.db.sortKey[kind], W.db.sortDesc[kind]
  for index, sort in ipairs(self.headerButtons) do
    local col = columns[index]
    sort.label:SetText(col and col.label or "")
    if col and col.key == sortKey then
      sort.label:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
      sort.arrow:Show()
      sort.arrow:SetRotation(descending and 0 or math.pi)
    else
      sort.label:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
      sort.arrow:Hide()
    end
  end
end

function UI:UpdateList()
  local rows = self.rows or {}
  self.display = self:BuildDisplay()

  local width = self.scroll:GetWidth()
  self.content:SetWidth(math.max(10, width))
  self.content:SetHeight(math.max(ROW_HEIGHT, #self.display * ROW_HEIGHT))

  -- Cheap ratio colouring: green is good value, red is not.
  local minRatio, maxRatio
  for _, row in ipairs(rows) do
    if row.ratio then
      minRatio = minRatio and math.min(minRatio, row.ratio) or row.ratio
      maxRatio = maxRatio and math.max(maxRatio, row.ratio) or row.ratio
    end
  end
  self.minRatio, self.maxRatio = minRatio, maxRatio

  self:UpdateVisibleRows()
end

local function ratioColor(ratio, minRatio, maxRatio)
  if not ratio or not minRatio or not maxRatio then return COLORS.text end
  if maxRatio <= minRatio then return COLORS.green end
  local t = (ratio - minRatio) / (maxRatio - minRatio)
  if t < 0.33 then return COLORS.green end
  if t < 0.66 then return COLORS.gold end
  return COLORS.red
end

--- Text and colour for one cell; the index matches W.COLUMNS[kind] order.
local function CellValue(data, index, kind, minRatio, maxRatio)
  if index == 1 then
    if data.completed then return data.name, COLORS.dim end
    local quality = kind == "writs" and 3 or (data.quality or 1)
    local r, g, b = W.QualityColor(quality)
    return data.name, {r, g, b}
  elseif index == 2 then
    if not data.level then return nil, COLORS.dim end
    if W.PlayerLevel() > 0 and W.PlayerLevel() < data.level then
      return tostring(data.level), COLORS.red
    end
    return tostring(data.level), COLORS.dim
  elseif index == 3 then
    if data.cost then return W.Money(data.cost), COLORS.text end
    return "no price", COLORS.dim
  elseif index == 4 then
    if kind == "writs" then
      return data.rep and tostring(data.rep) or nil, COLORS.blue
    end
    return data.favor and tostring(data.favor) or nil, COLORS.blue
  elseif index == 5 then
    if not data.ratio then return "—", COLORS.dim end
    return W.Money(data.ratio), ratioColor(data.ratio, minRatio, maxRatio)
  elseif index == 6 then
    return data.needCount and tostring(data.needCount) or "—", COLORS.text
  elseif index == 7 then
    return data.totalToGoal and W.Money(data.totalToGoal) or "—", COLORS.gold
  elseif index == 8 then
    if kind == "writs" then
      if data.doneToday then return "today", COLORS.green end
      if (data.timesDone or 0) > 0 then return data.timesDone .. "×", COLORS.dim end
      if data.flagged then return "done", COLORS.red end
      return "—", COLORS.dim
    end
    return data.gold and W.Money(data.gold) or nil, COLORS.dim
  end
end

--- Scrolls the list by whole rows.  Works whether or not the client gave the
--- template a scrollbar.
function UI:ScrollBy(delta)
  if not delta or delta == 0 then return end
  local rows = #(self.display or {})
  local viewport = self.scroll:GetHeight() or 0
  local maximum = math.max(0, (rows * ROW_HEIGHT) - viewport)
  local current = self.scroll:GetVerticalScroll() or 0
  local target = math.max(0, math.min(maximum, current - (delta * ROW_HEIGHT * 3)))

  if self.scrollBar then
    self.scrollBar:SetValue(target)
  else
    self.scroll:SetVerticalScroll(target)
  end
  self:UpdateVisibleRows()
end

function UI:UpdateVisibleRows()
  if not self.display then return end

  local offset = self.scroll:GetVerticalScroll() or 0
  local height = self.scroll:GetHeight() or 0
  local first = math.floor(offset / ROW_HEIGHT) + 1
  local visible = math.ceil(height / ROW_HEIGHT) + 2

  -- Grow the pool if the window is tall enough to need more rows.
  while #self.rowPool < visible do
    local row = createRow(self.content)
    self.rowPool[#self.rowPool + 1] = row
  end

  local kind = self.kind or "writs"
  local minRatio, maxRatio = self.minRatio, self.maxRatio

  for index, row in ipairs(self.rowPool) do
    local dataIndex = first + index - 1
    local entry = self.display[dataIndex]
    if entry then
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", 0, -((dataIndex - 1) * ROW_HEIGHT))
      row:SetPoint("TOPRIGHT", 0, -((dataIndex - 1) * ROW_HEIGHT))
      row:Show()

      if entry.group then
        row.rowData = nil
        self:RenderGroupHeader(row, entry.group)
      else
        local data = entry.row
        row.rowData = data
        StandardRow(row)
        row.icon:SetTexture(W.ItemIcon(data.iconID))

        for cellIndex in ipairs(row.cells) do
          local value, colour = CellValue(data, cellIndex, kind, minRatio, maxRatio)
          local cell = row.cells[cellIndex]
          cell:SetText(value or "")
          local c = colour or COLORS.text
          cell:SetTextColor(c[1], c[2], c[3])
        end

        row.selected:SetShown(UI.selected == data)
        row.buy:SetShown(data.cost ~= nil)

        -- A pooled frame may have last been a group header, so every script is
        -- reattached here rather than once at creation.
        row:SetScript("OnClick", function(_, mouse)
          if mouse == "RightButton" then
            if W.Buy then W.Buy:BuyRow(data) end
          else
            UI:Select(data)
          end
        end)
        row:SetScript("OnEnter", function(self)
          if self.rowData then UI:ShowRowTooltip(self) end
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
      end
    else
      row.rowData = nil
      row:Hide()
    end
  end
end

--------------------------------------------------------------------------------
-- Selection and detail
--------------------------------------------------------------------------------

function UI:Select(data)
  self.selected = data
  self:UpdateVisibleRows()
  self:UpdateDetail()
end

function UI:UpdateDetail()
  local row = self.selected
  local detail = self.detail
  if not row then
    self.detailTitle:SetText("Pick a row")
    self.detailTitle:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
    self.detailSub:SetText("Cheapest options are at the top: click a column header to sort by anything else.")
    self.detailIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
    self.totalText:SetText("")
    self.totalSub:SetText("")
    for _, line in ipairs(self.linePool) do
      line.icon:Hide()
      line.name:Hide()
      line.price:Hide()
      line.tint:Hide()
      line.button.entry = nil
      line.button:Hide()
    end
    self.buyAll:Enable(false)
    self.listButton:Enable(false)
    self.copyButton:Enable(false)
    return
  end

  local order = row.order
  local iconID = order and (row.kind == "writs" and order.writItemID or order.id)
  self.detailIcon:SetTexture(W.ItemIcon(iconID))

  self.detailTitle:SetText(row.name)
  local r, g, b = W.QualityColor(row.kind == "writs" and 3 or row.quality)
  self.detailTitle:SetTextColor(r, g, b)

  local parts = {}
  if row.kind == "writs" then
    parts[#parts + 1] = string.format("+%d reputation", row.rep or 0)
    if order.level then parts[#parts + 1] = "level " .. order.level end
    if order.hand then parts[#parts + 1] = order.hand end
    if order.zone then
      local place = order.zone
      if order.x and order.x > 0 then
        place = string.format("%s (%.1f, %.1f)", place, order.x, order.y)
      end
      parts[#parts + 1] = place
    end
    local status, state = W.Ledger:Status(order.questID)
    if status then
      parts[#parts + 1] = state == "today" and ("|cff33d17a" .. status .. "|r")
        or ("|cffff9a3c" .. status .. "|r")
    end
    if row.active then parts[#parts + 1] = "|cff66ff88in your quest log|r" end
  else
    parts[#parts + 1] = string.format("+%d Merchant's Favor", row.favor or 0)
    parts[#parts + 1] = order.family
    parts[#parts + 1] = string.format("%d bundle options", #(order.bundles or {}))
  end
  self.detailSub:SetText(table.concat(parts, " · "))
  self.detailSub:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])

  -- Purchase lines
  for index, line in ipairs(self.linePool) do
    local entry = (row.lines or {})[index]
    if entry then
      line.icon:SetTexture(W.ItemIcon(entry.itemID))
      line.icon:Show()

      -- What the buy button is doing with this particular item.
      local lookup
      if W.Buy then
        if W.Buy.awaiting and W.Buy.awaiting.itemID == entry.itemID then
          lookup = "awaiting"
        elseif W.Buy.listing and W.Buy.listing.itemID == entry.itemID then
          lookup = "ready"
        elseif W.Buy.commodityReady and W.Buy.commodityReady.itemID == entry.itemID then
          lookup = "market"
        end
      end

      if entry.qty and entry.qty > 0 then
        line.name:SetText(string.format("%d × %s", entry.qty, W.ItemName(entry.itemID, entry.name)))
        line.name:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
      else
        line.name:SetText(string.format("have %d × %s", entry.owned or 0, W.ItemName(entry.itemID, entry.name)))
        line.name:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])
      end
      line.name:Show()

      if entry.total then
        line.price:SetText(string.format("%s  (%s each)", W.Money(entry.total), W.Money(entry.unit)))
        line.price:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
      else
        line.price:SetText("no price")
        line.price:SetTextColor(COLORS.red[1], COLORS.red[2], COLORS.red[3])
      end

      if lookup == "awaiting" then
        line.price:SetText("looking up…")
        line.name:SetTextColor(COLORS.red[1], COLORS.red[2], COLORS.red[3])
        line.price:SetTextColor(COLORS.red[1], COLORS.red[2], COLORS.red[3])
        line.tint:SetColorTexture(0.90, 0.22, 0.22, 0.26)
        line.tint:Show()
      elseif lookup == "ready" then
        line.price:SetText(string.format("click to buy · %s", W.Money(W.Buy.listing.price)))
        line.name:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])
        line.price:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])
        line.tint:SetColorTexture(0.22, 0.85, 0.35, 0.26)
        line.tint:Show()
      elseif lookup == "market" then
        line.price:SetText("click to buy at market")
        line.name:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])
        line.price:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])
        line.tint:SetColorTexture(0.22, 0.85, 0.35, 0.26)
        line.tint:Show()
      else
        line.tint:Hide()
      end

      line.price:Show()
      line.button.entry = entry
      line.button:Show()
    else
      line.icon:Hide()
      line.name:Hide()
      line.price:Hide()
      line.tint:Hide()
      line.button.entry = nil
      line.button:Hide()
    end
  end

  -- Totals
  if row.cost then
    self.totalText:SetText(W.Money(row.cost))
    local bits = {}
    if row.kind == "writs" then
      bits[#bits + 1] = string.format("%d rep", row.rep or 0)
      if row.ratio then bits[#bits + 1] = string.format("%s per rep", W.Money(row.ratio)) end
    else
      bits[#bits + 1] = string.format("%d favor", row.favor or 0)
      if row.ratio then bits[#bits + 1] = string.format("%s per favor", W.Money(row.ratio)) end
      if row.best then bits[#bits + 1] = "best bundle: " .. W.ItemName(row.best.itemID, row.best.name) end
    end
    self.totalSub:SetText(table.concat(bits, " · "))
  else
    self.totalText:SetText("no price")
    self.totalSub:SetText("right-click a price column or set a manual price in Settings")
  end

  self.buyAll:Enable(row.cost ~= nil)
  self.listButton:Enable(row.cost ~= nil and W.Buy:HasAuctionatorList())
  self.copyButton:Enable(true)
end

function UI:UpdateFooter(kind, state)
  if W.Buy and W.Buy.status then
    self.footer:SetText(W.Buy.status)
    if W.Buy.statusError then
      self.footer:SetTextColor(COLORS.red[1], COLORS.red[2], COLORS.red[3])
    else
      self.footer:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
    end
    return
  end

  local plan = W.Plan(kind, self.rows or {}, state)
  if plan.complete and plan.count > 0 then
    self.footer:SetText(string.format("Cheapest route to %s: %d %s for %s",
      state.goalLabel or "the target", plan.count, kind == "crates" and "crates" or "writs", W.Money(plan.cost)))
    self.footer:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])
  elseif plan.count > 0 then
    self.footer:SetText(string.format("Priced options cover %d %s for %s; %s still short",
      plan.count, kind == "crates" and "crates" or "writs", W.Money(plan.cost), W.Comma(plan.remaining)))
    self.footer:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
  else
    self.footer:SetText("No prices yet — open the auction house once with Auctionator installed, or set prices by hand.")
    self.footer:SetTextColor(COLORS.dim[1], COLORS.dim[2], COLORS.dim[3])
  end
end

function UI:SetBuyStatus(message, isError)
  self.footer:SetText(message or "")
  if isError then
    self.footer:SetTextColor(COLORS.red[1], COLORS.red[2], COLORS.red[3])
  else
    self.footer:SetTextColor(COLORS.green[1], COLORS.green[2], COLORS.green[3])
  end
end

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

function UI:ShowRowTooltip(row)
  local data = row.rowData
  if not data then return end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  GameTooltip:AddLine(data.name, 1, 0.82, 0.25, true)

  local order = data.order
  if data.kind == "writs" then
    GameTooltip:AddDoubleLine("Reputation", tostring(data.rep or 0) .. " · " .. W.FactionName(),
      0.85, 0.88, 0.94, 0.45, 0.70, 1.00)
    if order.level then
      GameTooltip:AddDoubleLine("Requires level", tostring(order.level), 0.85, 0.88, 0.94, 1, 1, 1)
    end
    if order.zone then
      GameTooltip:AddDoubleLine("Turn in", order.zone, 0.85, 0.88, 0.94, 1, 1, 1)
    end
    if data.completed then
      GameTooltip:AddLine("Already turned in. Pick another one from the list.",
        1, 0.45, 0.4, true)
    end
  else
    GameTooltip:AddDoubleLine("Merchant's Favor", tostring(data.favor or 0),
      0.85, 0.88, 0.94, 0.45, 0.70, 1.00)
    if data.gold then
      GameTooltip:AddDoubleLine("Also pays", W.Money(data.gold) .. " (estimate)",
        0.85, 0.88, 0.94, 0.8, 0.8, 0.8)
    end
    GameTooltip:AddLine("Only one bundle is needed, so only the cheapest is priced.", 0.65, 0.7, 0.8, true)
  end

  for _, line in ipairs(data.lines or {}) do
    GameTooltip:AddDoubleLine(string.format("%d × %s", line.qty, W.ItemName(line.itemID, line.name)),
      line.total and W.Money(line.total) or "no price", 0.8, 0.85, 0.9, 1, 1, 1)
  end

  GameTooltip:AddLine(" ")
  if data.cost then
    GameTooltip:AddDoubleLine("Total", W.Money(data.cost))
    if data.ratio then
      GameTooltip:AddDoubleLine(data.kind == "writs" and "Per reputation" or "Per favor", W.Money(data.ratio))
    end
    if data.needCount then
      GameTooltip:AddDoubleLine("To target", string.format("%d × = %s", data.needCount, W.Money(data.totalToGoal or 0)))
    end
  else
    GameTooltip:AddLine("No price known for this one yet.", 1, 0.6, 0.4, true)
  end
  GameTooltip:AddLine("Left click to inspect · right click to buy", 0.55, 0.6, 0.68)
  GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Copy box
--------------------------------------------------------------------------------

function UI:ShowCopyBox(value)
  if not self.copyBox then
    local box = CreateFrame("Frame", "WritCrateCopy", UIParent, "BackdropTemplate")
    box:SetSize(300, 190)
    box:SetPoint("CENTER")
    box:SetFrameStrata("DIALOG")
    skin(box, {0.09, 0.10, 0.13, 1})

    local heading = text(box, "GameFontNormalSmall", 12)
    heading:SetPoint("TOPLEFT", 10, -10)
    heading:SetText("Shopping list")
    heading:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])

    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 10, -32)
    scroll:SetPoint("BOTTOMRIGHT", -30, 40)

    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetFontObject("ChatFontNormal")
    edit:SetWidth(250)
    edit:SetAutoFocus(false)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    scroll:SetScrollChild(edit)
    box.edit = edit

    local close = button(box, "Close", 70, 20, function() box:Hide() end)
    close:SetPoint("BOTTOMRIGHT", -10, 10)
    box:Hide()
    self.copyBox = box
  end

  self.copyBox.edit:SetText(value or "")
  self.copyBox:Show()
  self.copyBox.edit:HighlightText()
  self.copyBox.edit:SetFocus()
end

--------------------------------------------------------------------------------
-- Show / hide
--------------------------------------------------------------------------------

function UI:Show()
  self:Create()
  self.frame:Show()
  self:Refresh()
end

function UI:Hide()
  if self.frame then
    self.frame:Hide()
    GameTooltip:Hide()
  end
  if self.settings then self.settings:Hide() end
  if self.copyBox then self.copyBox:Hide() end
  if self.goalDialog then self.goalDialog:Hide() end
  if self.priceDialog then self.priceDialog:Hide() end
end

function UI:Toggle()
  if self.frame and self.frame:IsShown() then
    self:Hide()
  else
    self:Show()
  end
end

function W.Refresh()
  if W.UI and W.UI.ready and W.UI.frame and W.UI.frame:IsShown() then
    W.UI:Refresh()
  end
end
