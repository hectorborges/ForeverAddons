-- Headless smoke test for the window.
--
-- There is no client here, so frames are stubs: any unknown method is a no-op
-- and any unknown field is a callable stub.  That is enough to run Create,
-- Refresh, every sort key, tab switching, selection and the detail pane, which
-- is where a typo would otherwise only show up in game.
local failures, checks = 0, 0

local function check(condition, label)
  checks = checks + 1
  if not condition then
    failures = failures + 1
    print("FAIL  " .. label)
  end
end

local function step(label, fn)
  local ok, error = pcall(fn)
  checks = checks + 1
  if not ok then
    failures = failures + 1
    print("FAIL  " .. label .. "  ->  " .. tostring(error))
  end
end

--------------------------------------------------------------------------------
-- Widget stub
--------------------------------------------------------------------------------

local function callable()
  local stub
  stub = setmetatable({}, {
    __index = function() return stub end,
    __call = function() return nil end,
    __tostring = function() return "<stub>" end,
  })
  return stub
end

local function widget(overrides)
  -- A frame only has SetBackdrop if it was created with BackdropTemplate.
  -- Modelling that rule is what catches "skinned a plain frame" bugs.
  local BACKDROP_METHODS = {
    SetBackdrop = true,
    SetBackdropColor = true,
    SetBackdropBorderColor = true,
  }
  local defaults = {
    GetWidth = function() return 820 end,
    GetHeight = function() return 300 end,
    GetFrameLevel = function() return 1 end,
    GetFrameStrata = function() return "MEDIUM" end,
    IsShown = function() return false end,
    IsVisible = function() return false end,
    GetVerticalScroll = function() return 0 end,
    GetFont = function() return "Fonts\\FRIZQT__.TTF", 12 end,
    GetText = function() return "" end,
    GetPoint = function() return "CENTER", "UIParent", "CENTER", 0, 0 end,
    GetName = function() return "WritCrateStub" end,
    CreateFontString = function() return widget() end,
    CreateTexture = function() return widget() end,
    CreateFrame = function() return widget() end,
    -- Keep scripts so start-up events can be replayed below.
    SetScript = function(self, name, handler) rawset(self, name, handler) end,
    RegisterEvent = function(_, event)
      if not KNOWN_EVENTS[event] then
        REJECTED_EVENTS[#REJECTED_EVENTS + 1] = tostring(event)
        error("Attempt to register unknown event: " .. tostring(event), 0)
      end
    end,
  }
  local object
  object = setmetatable({}, {
    __index = function(_, key)
      local override = overrides and overrides[key]
      if override ~= nil then return override end
      if BACKDROP_METHODS[key] and not (overrides and overrides.backdrop) then return nil end
      local default = defaults[key]
      if default then return default end
      return callable()
    end,
    __newindex = function(_, key, value) rawset(object, key, value) end,
  })
  return object
end

UIParent = widget()
Minimap = widget()
GameTooltip = widget()
CREATED = {}
SLASH_WRITCRATE1, SLASH_WRITCRATE2 = nil, nil

-- The client throws on an event name it does not know, which silently kills
-- the rest of that file.  This set was checked against what the other addons
-- installed on this client actually register, so a name outside it is a bug.
-- Deliberately global: widget() is defined further up and cannot close over a
-- local declared here.
KNOWN_EVENTS = {}
for _, name in ipairs({
  "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_MONEY",
  "BAG_UPDATE_DELAYED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP",
  "GET_ITEM_INFO_RECEIVED", "AUCTION_HOUSE_CLOSED",
  "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
  "AUCTION_HOUSE_BROWSE_FAILURE", "AUCTION_HOUSE_PURCHASE_COMPLETED",
  "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
  "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_FAILED",
}) do
  KNOWN_EVENTS[name] = true
end
REJECTED_EVENTS = {}
SlashCmdList = {}
FACTION_STANDING_LABEL1 = "Hated"
FACTION_STANDING_LABEL2 = "Hostile"
FACTION_STANDING_LABEL3 = "Unfriendly"
FACTION_STANDING_LABEL4 = "Neutral"
FACTION_STANDING_LABEL5 = "Friendly"
FACTION_STANDING_LABEL6 = "Honored"
FACTION_STANDING_LABEL7 = "Revered"
FACTION_STANDING_LABEL8 = "Exalted"

function CreateFrame(_, _, _, template)
  local created = widget({ backdrop = type(template) == "string" and template:find("Backdrop") ~= nil })
  CREATED[#CREATED + 1] = created
  return created
end

function GetTime() return 100 end
function UnitFactionGroup() return "Alliance" end
function UnitLevel() return 60 end
function GetItemInfo() return nil end
function GetItemCount() return 0 end
function EasyMenu() end
function GetQuestResetTime() return 36000 end
function GetCursorPosition() return 0, 0 end
time = os.time

C_Item = nil
C_QuestLog = {
  IsQuestFlaggedCompleted = function() return false end,
  IsOnQuest = function() return false end,
}
C_Reputation = {
  GetFactionDataByID = function()
    return { name = "Azeroth Commerce Authority", reaction = 6, currentStanding = 9200,
      currentReactionThreshold = 9000, nextReactionThreshold = 21000 }
  end,
}
C_CurrencyInfo = {
  GetCurrencyInfo = function() return { quantity = 45, iconFileID = 1 } end,
}
C_Timer = { After = function(_, fn) end }
DEFAULT_CHAT_FRAME = { AddMessage = function() end }

--------------------------------------------------------------------------------
-- Load every addon file in .toc order
--------------------------------------------------------------------------------

local NS = {}
local CHUNK_ORDER = {
  "Data.lua", "Core.lua", "Price.lua", "Reputation.lua",
  "Options.lua", "Ledger.lua", "Buy.lua", "UI.lua", "Minimap.lua", "Main.lua",
}

for _, name in ipairs(CHUNK_ORDER) do
  local chunk = assert(loadfile(AddonDir .. "/" .. name))
  chunk("WritCrate", NS)
end

local W = NS

--------------------------------------------------------------------------------
-- Exercise the window
--------------------------------------------------------------------------------

WritCrateDB = nil

--- Replays the client's start-up events on every frame that registered a
--- handler, which is how Main.lua and Price.lua are actually driven.
local function fire(event, ...)
  local delivered = 0
  for _, frame in ipairs(CREATED) do
    if type(frame.OnEvent) == "function" then
      local ok, error = pcall(frame.OnEvent, frame, event, ...)
      checks = checks + 1
      if not ok then
        failures = failures + 1
        print(string.format("FAIL  %s handler  ->  %s", event, tostring(error)))
      end
      delivered = delivered + 1
    end
  end
  return delivered
end

step("ADDON_LOADED", function()
  check(fire("ADDON_LOADED", "WritCrate") > 0, "at least one frame handled ADDON_LOADED")
end)
check(W.db ~= nil, "database created by ADDON_LOADED")
check(#W.Orders.writs == 150, "catalogue built by ADDON_LOADED")

step("PLAYER_LOGIN", function() fire("PLAYER_LOGIN") end)
step("ignores another addon's ADDON_LOADED", function() fire("ADDON_LOADED", "SomeOtherAddon") end)
check(W.Minimap ~= nil, "minimap module present")
check(#REJECTED_EVENTS == 0, "every registered event exists on this client"
  .. (#REJECTED_EVENTS > 0 and (" (" .. table.concat(REJECTED_EVENTS, ", ") .. ")") or ""))
check(SlashCmdList["WRITCRATE"] ~= nil, "slash command registered")

-- Turn-in tracking through the window.
step("record a turn-in", function() W.Ledger:Mark(94249) end)
step("refresh with a turned-in writ", function() W.UI:Refresh() end)
step("cycle hide mode", function() W.UI:CycleHideDone() end)
check(W.db.hideDone ~= nil, "hide mode is set")
step("cycle hide mode again", function() W.UI:CycleHideDone() end)
step("clear history", function() W.UI:ClearHistory() end)
check(W.Ledger:EntryCount() == 0, "history is empty")

step("minimap button", function() W.Minimap:Create() end)
step("minimap toggle", function() W.Minimap:Toggle() end)
step("minimap toggle back", function() W.Minimap:Toggle() end)

step("orders build", function() W.BuildOrders() end)

-- Some prices so the list is not entirely unpriced.
W.db.useAuctionator = false
W.db.priceOverrides = { [7048] = 50000, [264049] = 100000, [248683] = 5000, [2770] = 100, [2771] = 300 }

step("window creates", function() W.UI:Create() end)
check(W.UI.frame ~= nil, "frame exists")
check(W.UI.ready == true, "window finished building")
check(W.UI.settings ~= nil, "settings panel exists")

step("window shows and refreshes", function() W.UI:Show() end)
check(W.UI.rows ~= nil and #W.UI.rows > 0, "writs listed after refresh")

step("visible rows render", function() W.UI:UpdateVisibleRows() end)
check(#W.UI.rowPool > 0, "row pool is populated")

-- Sorting by every column must not error and must move the list.
local sorts = {"name", "level", "cost", "rep", "ratio", "needCount", "totalToGoal"}
for _, key in ipairs(sorts) do
  step("sort by " .. key, function() W.UI:SortBy(key) end)
  step("reverse " .. key, function() W.UI:SortBy(key) end)
end

step("select a row", function() W.UI:Select(W.UI.rows[1]) end)
check(W.UI.selected ~= nil, "a row is selected")
step("detail pane renders", function() W.UI:UpdateDetail() end)

local selectedID = W.UI.selected.id
step("refresh keeps the selection", function() W.UI:Refresh() end)
check(W.UI.selected ~= nil and W.UI.selected.id == selectedID, "selection survives a refresh")

step("crates tab", function() W.UI:SetTab("crates") end)
check(W.UI.kind == "crates", "crate tab active")
step("crate rows render", function() W.UI:UpdateVisibleRows() end)
step("sort crates by favor", function() W.UI:SortBy("favor") end)
step("sort crates by ratio", function() W.UI:SortBy("ratio") end)
step("select a crate", function() W.UI:Select(W.UI.rows[1]) end)

step("buy items for selection", function()
  local items = W.Buy:Items(W.UI.selected)
  check(#items > 0, "selection needs at least one item")
end)

step("back to writs", function() W.UI:SetTab("writs") end)
step("settings toggle", function() W.UI:ToggleSettings() end)
step("goal menu builds", function() W.UI:ToggleGoalMenu(W.UI.goalButton) end)

--------------------------------------------------------------------------------
-- Grouping by turn-in hand and the location filter
--------------------------------------------------------------------------------

W.db.hideDone = "none"
step("refresh ungrouped baseline", function() W.UI:SetTab("writs") end)
check(W.db.groupBy == "hand", "grouping defaults to hand-in NPC")
check(W.UI.display ~= nil, "display list built")
check(W.UI.groups ~= nil and #W.UI.groups > 1, "groups were built")

local headers, listed = 0, 0
for _, entry in ipairs(W.UI.display) do
  if entry.group then headers = headers + 1 else listed = listed + 1 end
end
check(headers == #W.UI.groups, "one heading per group")
check(listed == #W.UI.rows, "every writ appears exactly once in the display")

for index = 2, #W.UI.groups do
  local previous, current = W.UI.groups[index - 1], W.UI.groups[index]
  check(previous.zone < current.zone or (previous.zone == current.zone and previous.hand <= current.hand),
    "groups run zone by zone")
end

step("render headings", function() W.UI:UpdateVisibleRows() end)
check(W.UI.rowPool[1] ~= nil, "pool exists for headings")
check(W.UI.display[1].group ~= nil, "the list starts with a heading")
check(W.UI.display[2].row ~= nil, "the heading is followed by a writ")

-- Focus the busiest hand.
local target
for _, group in ipairs(W.UI.groups) do
  if not target or #group.rows > #target.rows then target = group end
end
check(target ~= nil, "a hand group exists")
local targetRows = #target.rows
check(targetRows > 1, "the busiest hand takes more than one writ")

step("focus that hand", function() W.UI:FocusGroup(target) end)
check(W.db.location ~= nil and W.db.location.scope == "hand", "filter scoped to the hand")
check(W.db.location.value == target.hand, "filter carries the hand name")
check(#W.UI.rows == targetRows, "only that hand's writs are listed")
-- Long NPC names are shortened with an ellipsis so the button stays readable.
local filterLabel = (W.UI:LocationLabel():gsub("\226\128\166$", ""))
check(target.hand:find(filterLabel, 1, true) == 1, "the filter button shows the hand")

step("clear the filter", function() W.UI:SetLocation(nil) end)
check(#W.UI.rows == 150, "every writ is back")

step("focus a zone", function() W.UI:SetLocation("zone", "Winterspring") end)
check(#W.UI.rows == 8, "Winterspring's writs")
check(W.UI:LocationLabel() == "Winterspring", "button shows the zone")
step("clear again", function() W.UI:SetLocation(nil) end)

step("group by zone", function() W.UI:CycleGroupBy() end)
check(W.db.groupBy == "zone", "grouped by zone")
check(#W.UI.groups == 31, "31 zone groups")
step("grouping off", function() W.UI:CycleGroupBy() end)
check(W.db.groupBy == "none", "grouping off")
check(#W.UI.display == #W.UI.rows, "no headings when grouping is off")
step("group by hand again", function() W.UI:CycleGroupBy() end)
check(W.db.groupBy == "hand", "grouped by hand again")

--------------------------------------------------------------------------------
-- Scrolling
--------------------------------------------------------------------------------

local scrollValues = {}
W.UI.scrollBar = {
  SetValue = function(_, value) scrollValues[#scrollValues + 1] = value end,
  GetValue = function() return 0 end,
}

-- ROW_HEIGHT is 22 in UI.lua; the stub reports a 300px viewport.
local expectedMax = math.max(0, #W.UI.display * 22 - 300)

scrollValues = {}
step("wheel down scrolls", function() W.UI:ScrollBy(-1) end)
check(#scrollValues == 1, "the scroll position moved")
check(scrollValues[1] == 66, "one notch is three rows")

scrollValues = {}
step("wheel up at the top stays at the top", function() W.UI:ScrollBy(1) end)
check(scrollValues[1] == 0, "cannot scroll above the first row")

scrollValues = {}
step("wheel down past the end clamps", function() W.UI:ScrollBy(-10000) end)
check(scrollValues[1] == expectedMax, "clamped to the last screen")
W.UI.scrollBar = nil

--------------------------------------------------------------------------------
-- Clicking a single needed item: trade goods buy at once, stack-listed items
-- are looked up first and bought on the next click (PlaceBid is protected and
-- only works inside a click, and a search answers in an event).
--------------------------------------------------------------------------------

AuctionHouseFrame = widget({ IsShown = function() return true end })

-- Self-contained fixture: this block runs before the route-choice tests, so it
-- sets up its own commodity map.
COMMODITY = { [2770] = true, [264049] = false, [7048] = false }
QUEUED = {}
local SEARCHES, BIDS = {}, {}
-- Cold cache: the client has no results until it has been asked to search.
local HAS_RESULTS = false
C_AuctionHouse = {
  MakeItemKey = function(itemID) return { itemID = itemID } end,
  -- An item the addon has never classified answers nil, exactly like the client.
  GetItemKeyInfo = function(key)
    local known = COMMODITY[key.itemID]
    if known == nil then return nil end
    return { isCommodity = known }
  end,
  IsThrottledMessageSystemReady = function() return true end,
  StartCommoditiesPurchase = function(itemID, qty) QUEUED[#QUEUED + 1] = { itemID = itemID, qty = qty } end,
  ConfirmCommoditiesPurchase = function() end,
  SendSearchQuery = function(key)
    SEARCHES[#SEARCHES + 1] = key.itemID
    if key.itemID == 264049 then HAS_RESULTS = true end
  end,
  GetNumItemSearchResults = function(key)
    if key.itemID ~= 264049 then return 0 end
    return HAS_RESULTS and 3 or 0
  end,
  GetItemSearchResultInfo = function(key, index)
    local prices = { 90000, 45000, 120000 }
    return { auctionID = 1000 + index, quantity = 1, buyoutAmount = prices[index] }
  end,
  PlaceBid = function(auctionID, price) BIDS[#BIDS + 1] = { auctionID = auctionID, price = price } end,
}

W.db.hideDone = "none"
step("select a writ", function()
  W.UI:SetTab("writs")
  W.UI:Select(W.UI.rows[1])
end)
local lineButton = W.UI.linePool[1].button
check(lineButton.entry ~= nil, "the detail line knows which item it is")
check(type(lineButton.entry.itemID) == "number", "the line carries an item id")

W.Buy.listing, W.Buy.awaiting = nil, nil
SEARCHES, BIDS = {}, {}
step("first click on a stack-listed writ looks it up", function()
  lineButton.OnClick(lineButton, "LeftButton")
end)
check(#SEARCHES == 1, "the item was searched for")
check(W.Buy.awaiting ~= nil, "the addon is waiting on that search")
check(#BIDS == 0, "nothing was bought yet")

step("the search answers", function() W.Buy:OnBrowseResults() end)
check(W.Buy.listing ~= nil, "the cheapest listing was remembered")
check(W.Buy.listing.price == 45000, "it is the cheapest buyout, not the first")
check(W.Buy.listing.auctionID == 1002, "with the right auction id")
check(tostring(W.Buy.status or ""):find("again", 1, true) ~= nil, "the status asks for one more click")

step("second click buys it", function()
  lineButton.OnClick(lineButton, "LeftButton")
end)
check(#BIDS == 1, "the bid was placed")
check(BIDS[1] and BIDS[1].auctionID == 1002, "on the listing that was priced")
check(BIDS[1] and BIDS[1].price == 45000, "at the price that was shown")
check(W.Buy.listing == nil, "the held listing is released after buying")

-- A trade good on the same panel still buys in one click.
QUEUED = {}
step("a trade good buys at once", function()
  W.Buy:BuyItem(2770, 20, "Copper Ore")
end)
check(#QUEUED == 1, "the commodity was bought straight away")

-- An item the client cannot classify: the search finds no stacks, so the next
-- click buys it by quantity instead.
local UNKNOWN_ITEM = 999999
SEARCHES = {}
step("an unknown item is looked up too", function()
  W.Buy.listing, W.Buy.awaiting, W.Buy.commodityReady = nil, nil, nil
  -- Through the click entry point, because routing an unclassified item to the
  -- Auctionator list instead of a look-up was the bug.
  W.Buy:BuyItem(UNKNOWN_ITEM, 2, "Mystery Item")
end)
check(#SEARCHES == 1 and SEARCHES[1] == UNKNOWN_ITEM, "the unknown item was searched for")
check(W.Buy.awaiting ~= nil, "the addon is waiting on that search")
check(W.Buy:IsCommodity(UNKNOWN_ITEM) == nil, "the client cannot classify it")

step("an early answer with no results does not give up", function()
  W.Buy:OnBrowseResults(false)
end)
check(W.Buy.awaiting ~= nil, "still waiting, results may arrive in pieces")

step("the final check concludes", function() W.Buy:OnBrowseResults(true) end)
check(W.Buy.commodityReady ~= nil, "it falls back to a market purchase")
check(W.Buy.commodityReady.qty == 2, "with the quantity that was asked for")
check(tostring(W.Buy.status or ""):find("market", 1, true) ~= nil, "the status says market")

QUEUED = {}
step("the next click buys it by quantity", function()
  W.Buy:BuyAuction(UNKNOWN_ITEM, 2, "Mystery Item")
end)
check(#QUEUED == 1, "the commodity purchase was started")
check(QUEUED[1] and QUEUED[1].itemID == UNKNOWN_ITEM, "for the right item")
check(W.Buy.commodityReady == nil, "the fallback is released after use")
W.Buy:Cancel()

-- Results left over from an earlier search: the click buys without searching.
W.Buy.listing, W.Buy.awaiting, W.Buy.commodityReady = nil, nil, nil
SEARCHES, BIDS = {}, {}
step("a cached search result buys on the click", function()
  W.Buy:BuyItem(264049, 1, "Craftsman's Writ: Azure Silk Hood")
end)
check(#SEARCHES == 0, "no new search was sent")
check(#BIDS == 1, "it bought straight away")
check(BIDS[1] and BIDS[1].price == 45000, "at the cheapest cached price")
W.Buy:Cancel()

--------------------------------------------------------------------------------
-- Slash commands for the new controls
--------------------------------------------------------------------------------
step("/wc group", function() SlashCmdList["WRITCRATE"]("group") end)
check(W.db.groupBy == "zone", "/wc group cycles the grouping")
step("/wc all", function() SlashCmdList["WRITCRATE"]("all") end)
check(W.db.location == nil, "/wc all clears the filter")
W.db.groupBy = "hand"
W.db.hideDone = "today"
step("refresh after grouping tests", function() W.UI:Refresh() end)
step("custom goal dialog", function() W.UI:CreateCustomGoalDialog() end)
step("copy box", function() W.UI:ShowCopyBox("1x Copper Ore") end)
step("manual price dialog", function() W.UI:PromptPrice(7048) end)
check(W.UI.priceDialog ~= nil, "price dialog exists")

-- Search filters the list.
step("search", function()
  W.UI.filter.search = "silk"
  W.UI:Refresh()
end)
check(#W.UI.rows > 0, "search returns rows")
check(#W.UI.rows < 150, "search narrows the list")
step("clear search", function()
  W.UI.filter.search = ""
  W.UI:Refresh()
end)

-- Slash commands.
step("/wc sort cost", function() SlashCmdList["WRITCRATE"]("sort cost") end)
check(W.db.sortKey.writs == "cost", "slash sort applied")
step("/wc prices", function() SlashCmdList["WRITCRATE"]("prices") end)
step("/wc writs", function() SlashCmdList["WRITCRATE"]("writs") end)
step("/wc help", function() SlashCmdList["WRITCRATE"]("help") end)
step("compartment click", function() WritCrate_CompartmentOnClick() end)
step("window hides", function() W.UI:Hide() end)

-- Buy module plumbing without an auction house.
step("buy refuses without the auction house", function()
  W.Buy:BuyRow(W.UI.rows[1])
end)
check(W.Buy.status ~= nil, "buy reports why it refused")
step("copy list without the auction house", function() W.Buy:CopyList(W.UI.rows[1]) end)

--------------------------------------------------------------------------------
-- Auctionator list hand-off: the two call shapes, and total failure
--------------------------------------------------------------------------------

AuctionHouseFrame = widget({ IsShown = function() return true end })
local listRow = W.UI.rows[1]
local calls = {}
Auctionator = { API = { v1 = {} } }

-- 1. MultiSearchAdvanced exists and accepts the structured terms.
Auctionator.API.v1.MultiSearchAdvanced = function(caller, terms)
  calls[#calls + 1] = { call = "advanced", caller = caller, terms = terms }
  return true
end

step("list sent through MultiSearchAdvanced", function()
  check(W.Buy:OpenList(W.Buy:Items(listRow)) == true, "advanced list accepted")
end)
check(#calls == 1 and calls[1].call == "advanced", "the advanced call was used first")
check(type(calls[1].terms) == "table" and calls[1].terms[1].searchString ~= nil,
  "structured terms carry searchString")
check(calls[1].caller == "WritCrate", "the caller id is the addon name")
check(W.Buy.lastListError == nil, "no error recorded on success")

-- 2. Only MultiSearch exists, and it wants plain strings.
calls = {}
Auctionator.API.v1.MultiSearchAdvanced = nil
Auctionator.API.v1.MultiSearch = function(caller, terms)
  calls[#calls + 1] = { call = "plain", terms = terms }
  return true
end

step("list falls back to MultiSearch", function()
  check(W.Buy:OpenList(W.Buy:Items(listRow)) == true, "plain list accepted")
end)
check(#calls == 1 and calls[1].call == "plain", "the plain call was used")
check(type(calls[1].terms[1]) == "string", "plain terms are item name strings")

-- 3. Nothing works: the failure reason must survive for /wc debug.
calls = {}
Auctionator.API.v1.MultiSearch = function() error("no auction house", 0) end

step("both list calls fail", function()
  check(W.Buy:OpenList(W.Buy:Items(listRow), true) == false, "open list reports failure")
end)
check(W.Buy.lastListError ~= nil, "the failure reason is kept")
check(tostring(W.Buy.lastListError):find("no auction house", 1, true) ~= nil,
  "the reason includes the underlying error")

check(W.Buy:ListCapabilities() ~= "not installed", "capabilities are reported")
Auctionator = nil

--------------------------------------------------------------------------------
-- Route choice: the queue may only be used when every item is bulk-buyable,
-- otherwise it buys the trade goods and silently drops the writ.
--------------------------------------------------------------------------------

local QUEUED = {}
COMMODITY = { [2770] = true, [264049] = false, [7048] = false }
C_AuctionHouse = {
  MakeItemKey = function(itemID) return { itemID = itemID } end,
  GetItemKeyInfo = function(key) return { isCommodity = COMMODITY[key.itemID] == true } end,
  IsThrottledMessageSystemReady = function() return true end,
  StartCommoditiesPurchase = function(itemID, qty) QUEUED[#QUEUED + 1] = { itemID = itemID, qty = qty } end,
  ConfirmCommoditiesPurchase = function() end,
  SendSearchQuery = function() end,
}

-- A writ row exactly as the addon builds it: the writ itself, plus its goods.
local mixed = { lines = {
  { itemID = 264049, qty = 1, name = "Craftsman's Writ: Azure Silk Hood" },
  { itemID = 7048, qty = 1, name = "Azure Silk Hood" },
} }

local listCalls = 0
Auctionator = { API = { v1 = {
  MultiSearchAdvanced = function() listCalls = listCalls + 1; return true end,
} } }

QUEUED = {}
step("a writ basket goes to the list, not the queue", function() W.Buy:BuyRow(mixed, true) end)
check(#QUEUED == 0, "the queue was not used (it would have dropped the writ)")
check(listCalls == 1, "the whole basket went to Auctionator")

-- A basket of nothing but trade goods is fine for the queue.
local bulk = { lines = {
  { itemID = 2770, qty = 20, name = "Copper Ore" },
} }
QUEUED = {}
step("an all-commodity basket uses the queue", function() W.Buy:BuyRow(bulk, true) end)
check(#QUEUED == 1, "the queue bought the trade good")
check(QUEUED[1] and QUEUED[1].itemID == 2770, "the right item was requested")
check(QUEUED[1] and QUEUED[1].qty == 20, "with the right quantity")

-- If the list refuses, buying the trade goods is still progress.
local brokenCalls = 0
Auctionator = { API = { v1 = {
  MultiSearchAdvanced = function() brokenCalls = brokenCalls + 1; error("refused", 0) end,
} } }
W.Buy:Cancel()
QUEUED = {}
local partial = { lines = {
  { itemID = 264049, qty = 1, name = "Craftsman's Writ: Azure Silk Hood" },
  { itemID = 2770, qty = 3, name = "Copper Ore" },
} }
step("a refused list falls back to buying the trade goods", function() W.Buy:BuyRow(partial, true) end)
check(brokenCalls >= 1, "the list was tried first")
check(#QUEUED == 1, "the trade good was bought anyway")
check(W.Buy.lastListError ~= nil, "the failure reason is kept for /wc debug")
W.Buy:Cancel()

-- Without Auctionator there is nothing better: buy what can be bought and say
-- plainly what has been left behind.
Auctionator = nil
local potion = { lines = {
  { itemID = 264049, qty = 1, name = "Craftsman's Writ: Azure Silk Hood" },
  { itemID = 2770, qty = 5, name = "Copper Ore" },
} }
W.Buy:Cancel()
QUEUED = {}
step("mixed basket, no Auctionator: queue what it can", function() W.Buy:BuyRow(potion, true) end)
check(#QUEUED == 1, "the trade good was queued")
check(W.Buy.skippedItems ~= nil and #W.Buy.skippedItems == 1, "the writ is recorded as left over")
step("finish the queue", function()
  W.Buy.quote = { itemID = 2770, qty = 5, total = 500 }
  W.Buy:Confirm()
end)
check(tostring(W.Buy.status or ""):find("by hand", 1, true) ~= nil,
  "the status says the writ still needs buying")
W.Buy:Cancel()

print(string.format("%d checks, %d failures", checks, failures))
if failures > 0 then error(string.format("%d check(s) failed", failures)) end
print("ALL UI CHECKS PASSED")
