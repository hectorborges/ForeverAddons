-- WritCrate: start-up, slash commands, and keeping the window honest.
local ADDON, W = ...

local events = CreateFrame("Frame")
-- Every event here is one other addons on this client also use; an unknown
-- event name makes RegisterEvent throw and would stop this file loading.
W.Watch(events,
  "ADDON_LOADED",
  "PLAYER_LOGIN",
  "PLAYER_ENTERING_WORLD",
  "PLAYER_MONEY",
  "BAG_UPDATE_DELAYED",
  "QUEST_TURNED_IN",
  "QUEST_LOG_UPDATE",
  "PLAYER_LEVEL_UP",
  "GET_ITEM_INFO_RECEIVED")

local refreshQueued = false

--- Coalesces the burst of bag/quest events into one redraw.
local function queueRefresh()
  if refreshQueued then return end
  refreshQueued = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0.2, function()
      refreshQueued = false
      W.InvalidateCounts()
      if W.Refresh then W.Refresh() end
    end)
  else
    refreshQueued = false
    W.InvalidateCounts()
    if W.Refresh then W.Refresh() end
  end
end

events:SetScript("OnEvent", function(_, event, ...)
  if event == "ADDON_LOADED" then
    local name = ...
    if name ~= W.ADDON then return end
    W.InitializeDB()
    W.BuildOrders()
    W.BuildWritIndex()
    W.InvalidatePrices()
    -- Say hello here rather than at login: this fires even if something later
    -- goes wrong, so the addon can never load silently.
    if W.db.seenVersion ~= W.VERSION then
      W.db.seenVersion = W.VERSION
      W.Print(string.format("v%s loaded. |cffffff00/wc|r or |cffffff00/wrc|r, or click the coin on the minimap.",
        W.VERSION))
    end
    return
  end

  if event == "PLAYER_LOGIN" then
    if not W.db then W.InitializeDB() end
    if not (W.Orders.writs and #W.Orders.writs > 0) then W.BuildOrders() end
    W.BuildWritIndex()
    W.RefreshFactionName()
    W.InvalidateCounts()
    if W.Minimap then
      local ok, error = pcall(W.Minimap.Create, W.Minimap)
      if not ok then W.Print("|cffff5555minimap button failed: " .. tostring(error) .. "|r") end
    end
    return
  end

  if event == "QUEST_TURNED_IN" then
    -- A finished writ changes the cheapest list immediately.
    W.InvalidateCounts()
    queueRefresh()
    return
  end

  if event == "QUEST_LOG_UPDATE" then
    if W.UI and W.UI.frame and W.UI.frame:IsShown() then queueRefresh() end
    return
  end

  if event == "PLAYER_MONEY" or event == "PLAYER_LEVEL_UP"
    or event == "BAG_UPDATE_DELAYED" or event == "PLAYER_ENTERING_WORLD"
    or event == "GET_ITEM_INFO_RECEIVED" then
    queueRefresh()
  end
end)

--------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------

local function printHelp()
  W.Print("|cffffff00Aliases|r: /wc · /wrc · /writcrate")
  W.Print("|cffffff00Open it|r: click the coin beside the minimap, or type /wc.")
  W.Print("|cffffff00Reading it|r: cheapest first is cost per reputation. Click a column header to sort by cost, rep, level, # needed or the total to your target; click again to reverse.")
  W.Print("|cffffff00Doing one|r: click a row to see exactly what to buy, then |cff33d17aBuy all|r (or right-click the row).")
  W.Print("|cffffff00One trip at a time|r: writs are grouped by the NPC who takes them, cheapest first inside each group, and groups run zone by zone. Click a group heading to show only that hand.")
  W.Print("|cffffff00Not repeating a writ|r: turned-in writs are recorded automatically and greyed out. The Done column shows the count; the target list hides them according to the setting.")
  W.Print("|cffffff00Commands|r:")
  W.Print("  /wc — open or close")
  W.Print("  /wc writs | crates — switch tab")
  W.Print("  /wc sort <cost|rep|favor|ratio|level|name|total|done>")
  W.Print("  /wc hide — cycle which turned-in writs are hidden (today / ever / show all)")
  W.Print("  /wc group — cycle grouping (hand-in NPC / zone / off)")
  W.Print("  /wc all — clear the turn-in filter")
  W.Print("  /wc mark — record the selected writ as turned in by hand")
  W.Print("  /wc unmark — remove the selected writ from history")
  W.Print("  /wc minimap — show or hide the minimap button")
  W.Print("  /wc prices — which price source is in use")
  W.Print("  /wc debug — what the addon thinks its state is")
  W.Print("  /wc reset — forget manual prices and settings")
end

local function sortCommand(key)
  local kind = W.UI:CurrentKind()
  if key == "total" then key = "totalToGoal" end
  if key == "done" then key = "timesDone" end
  if key == "favor" and kind == "writs" then key = "rep" end
  if key == "rep" and kind == "crates" then key = "favor" end
  local valid = false
  for _, col in ipairs(W.COLUMNS[kind]) do
    if col.key == key then valid = true end
  end
  if not valid then
    W.Print("no such sort key: " .. tostring(key))
    return
  end
  W.db.sortKey[kind] = key
  W.db.sortDesc[kind] = false
  if W.UI.frame and W.UI.frame:IsShown() then W.UI:Refresh() end
  W.Print("sorting by " .. key)
end

--- The writ on the selected row, if there is one.
local function selectedWrit()
  local row = W.UI.selected
  if not row or row.kind ~= "writs" then
    W.Print("select a writ row first")
    return nil
  end
  return row.order
end

local function priceReport()
  if W.HasAuctionator() and W.AuctionatorEnabled() then
    W.Print("prices come from Auctionator's last scan")
  elseif W.HasAuctionator() then
    W.Print("Auctionator is installed but its prices are switched off in Settings")
  else
    W.Print("Auctionator is not installed: set prices by hand in Settings")
  end
  local overrides = W.OverrideCount()
  if overrides > 0 then W.Print(overrides .. " manual price" .. (overrides == 1 and "" or "s") .. " set") end
  if W.Buy and W.Buy:HasAuctionatorList() then
    W.Print("Auctionator shopping lists are available")
  else
    W.Print("Auctionator shopping lists are unavailable; the client's own buy is used instead")
  end
end

SLASH_WRITCRATE1 = "/wrc"
SLASH_WRITCRATE2 = "/writcrate"
SLASH_WRITCRATE3 = "/wc"

--- Opens or closes the window.  Any Lua error is reported in chat, so the
--- command can never appear to do nothing.
function W.Open(command)
  if not W.db then W.InitializeDB() end
  if not (W.Orders.writs and #W.Orders.writs > 0) then W.BuildOrders() end
  if not W.UI then
    W.Print("|cffff5555the window module did not load|r. Try /reload.")
    return false
  end

  local ok, error
  if command == "toggle" then
    ok, error = pcall(W.UI.Toggle, W.UI)
  else
    ok, error = pcall(W.UI.Show, W.UI)
  end

  if not ok then
    W.Print("|cffff5555could not open the window:|r " .. tostring(error))
    W.Print("run |cffffff00/wc debug|r and paste what it says.")
    return false
  end
  return true
end

local function debugReport()
  W.Print("|cffffff00WritCrate debug|r")
  W.Print("  version " .. tostring(W.VERSION) .. " · interface 16001")
  W.Print("  saved variables: " .. (WritCrateDB and "present" or "missing"))
  W.Print("  catalogue: " .. #(W.Orders.writs or {}) .. " writs, " .. #(W.Orders.crates or {}) .. " crates")
  W.Print("  window: " .. (W.UI and W.UI.frame and "built" or "not built"))
  W.Print("  minimap: " .. (W.Minimap and W.Minimap:Exists() and "built" or "not built"))
  W.Print("  faction id: " .. tostring(W.FactionID()) .. " · standing: " .. tostring(W.ReputationState().text))
  W.Print("  hide mode: " .. tostring(W.db and W.db.hideDone) .. " · history: "
    .. tostring(W.Ledger and W.Ledger:EntryCount() or 0) .. " writs")
  W.Print("  Auctionator: " .. (W.HasAuctionator() and "found" or "not installed")
    .. " · prices: " .. (W.HasPriceSource() and "available" or "none"))
  if W.Buy then
    W.Print("  list API: " .. W.Buy:ListCapabilities())
    if W.Buy.lastListError then
      W.Print("  last list error: " .. tostring(W.Buy.lastListError))
    end
  end
  W.Print("  tab: " .. tostring(W.db and W.db.tab) .. " · rows: "
    .. tostring(W.UI and W.UI.rows and #W.UI.rows or 0))
  W.Print("  slash command: " .. (SlashCmdList and SlashCmdList["WRITCRATE"] and "registered" or "|cffff5555MISSING|r"))
end

local function handleSlash(input)
  local command, argument = tostring(input or ""):match("^(%S*)%s*(.-)$")
  command = (command or ""):lower()
  argument = (argument or ""):lower()

  if command == "" then
    W.Open("toggle")
  elseif command == "writs" or command == "crates" then
    W.db.tab = command
    W.Open("show")
  elseif command == "sort" then
    sortCommand(argument)
  elseif command == "hide" then
    W.Open("show")
    W.UI:CycleHideDone()
  elseif command == "group" then
    W.Open("show")
    W.UI:CycleGroupBy()
  elseif command == "all" then
    W.Open("show")
    W.UI:SetLocation(nil)
    W.Print("showing every turn-in")
  elseif command == "mark" then
    local order = selectedWrit()
    if order then
      if W.Ledger:Mark(order.questID) then
        W.UI:Refresh()
        W.Print("recorded " .. order.name .. " as turned in")
      else
        W.Print("could not record " .. order.name)
      end
    end
  elseif command == "unmark" then
    local order = selectedWrit()
    if order then
      W.Ledger:Unmark(order.questID)
      W.UI:Refresh()
      W.Print("removed " .. order.name .. " from the history")
    end
  elseif command == "minimap" then
    W.Minimap:Create()
    W.Minimap:Toggle()
  elseif command == "debug" then
    debugReport()
  elseif command == "prices" then
    priceReport()
  elseif command == "reset" then
    WritCrateDB = nil
    W.InitializeDB()
    W.InvalidatePrices()
    W.BuildOrders()
    W.BuildWritIndex()
    if W.UI.frame then W.UI:Refresh() end
    W.Print("settings, manual prices and turn-in history cleared")
  elseif command == "help" then
    printHelp()
  else
    printHelp()
  end
end

--- Every slash command goes through a pcall: a Lua error prints in chat rather
--- than making the command look dead.
SlashCmdList["WRITCRATE"] = function(input)
  local ok, error = pcall(handleSlash, input)
  if not ok then W.Print("|cffff5555error:|r " .. tostring(error)) end
end

--------------------------------------------------------------------------------
-- Addon compartment (the small icon next to the minimap)
--------------------------------------------------------------------------------

function WritCrate_CompartmentOnClick()
  W.Open("toggle")
end

function WritCrate_CompartmentOnEnter(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:AddLine("WritCrate", 1, 0.82, 0.25)
  GameTooltip:AddLine("Cheapest Craftsman's Writs and Waylaid Crates.", 0.85, 0.88, 0.94, true)
  GameTooltip:Show()
end

function WritCrate_CompartmentOnLeave()
  GameTooltip:Hide()
end
