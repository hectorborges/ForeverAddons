-- WritCrate: shared namespace, saved variables, and small helpers.
local ADDON, W = ...

W.ADDON = ADDON or "WritCrate"
W.VERSION = "1.3.2"

local floor, ceil = math.floor, math.ceil
local min, max = math.min, math.max
local format = string.format

W.floor, W.ceil, W.min, W.max, W.format = floor, ceil, min, max, format

--------------------------------------------------------------------------------
-- Chat output
--------------------------------------------------------------------------------

local PREFIX = "|cff33d17aWritCrate|r: "

function W.Print(message)
  local frame = DEFAULT_CHAT_FRAME or ChatFrame1
  if frame then frame:AddMessage(PREFIX .. tostring(message)) end
end

--- Registers events but never lets a name this client does not know abort the
--- file.  RegisterEvent raises an error for an unknown event, and because the
--- addon's .toc loads files in order a raise here would stop every later file -
--- including the one that defines the slash command.
function W.Watch(frame, ...)
  for index = 1, select("#", ...) do
    local event = select(index, ...)
    pcall(frame.RegisterEvent, frame, event)
  end
  return frame
end

--------------------------------------------------------------------------------
-- Saved variables
--------------------------------------------------------------------------------

local defaults = {
  sortKey = { writs = "ratio", crates = "ratio" },
  sortDesc = { writs = false, crates = false },
  -- Absolute reputation / favor target the player is working towards.
  goal = {},
  -- The writ itself is a tradeable item: count it in the price unless the
  -- player says otherwise.
  includeWritItem = true,
  -- Items already in bags are free, so the price only covers the shortfall.
  subtractOwned = true,
  -- Which turned-in writs to hide: "today", "ever" or "none".
  hideDone = "today",
  -- How the writ list is grouped: by hand-in NPC, by zone, or not at all.
  groupBy = "hand",
  -- Turn-in filter: nil, or { scope = "zone"|"hand", value = "..." }.
  location = nil,
  -- Turn-in history: questID -> { count, last }.
  turnedIn = {},
  useAuctionator = true,
  priceOverrides = {},
  point = nil,
  width = 880,
  height = 580,
  tab = "writs",
  buyMode = "queue",
  showMinimap = true,
  minimapAngle = 220,
  seen = false,
}

local function copyDefaults(destination, source)
  for key, value in pairs(source) do
    if type(value) == "table" then
      if type(destination[key]) ~= "table" then destination[key] = {} end
      copyDefaults(destination[key], value)
    elseif destination[key] == nil then
      destination[key] = value
    end
  end
end

function W.InitializeDB()
  WritCrateDB = WritCrateDB or {}
  copyDefaults(WritCrateDB, defaults)
  W.db = WritCrateDB
  -- Guard against a corrupt or half-written save.
  if type(W.db.sortKey) ~= "table" then W.db.sortKey = { writs = "ratio", crates = "ratio" } end
  if type(W.db.sortDesc) ~= "table" then W.db.sortDesc = { writs = false, crates = false } end
  for _, kind in ipairs({"writs", "crates"}) do
    W.db.sortKey[kind] = W.db.sortKey[kind] or "ratio"
    W.db.sortDesc[kind] = W.db.sortDesc[kind] and true or false
  end
  -- Migrate the old boolean "hide completed" setting.
  if W.db.hideCompleted ~= nil then
    if W.db.hideCompleted == false then W.db.hideDone = "none" end
    W.db.hideCompleted = nil
  end
  if W.db.hideDone ~= "today" and W.db.hideDone ~= "ever" and W.db.hideDone ~= "none" then
    W.db.hideDone = "today"
  end
  if type(W.db.turnedIn) ~= "table" then W.db.turnedIn = {} end
end

--------------------------------------------------------------------------------
-- Formatting
--------------------------------------------------------------------------------

--- Turns copper into the familiar gold/silver/copper text.
function W.Money(copper)
  if type(copper) ~= "number" then return "—" end
  local negative = copper < 0
  local value = floor(math.abs(copper) + 0.5)
  local gold = floor(value / 10000)
  local silver = floor((value % 10000) / 100)
  local rest = value % 100
  local text
  if gold > 0 then
    text = silver > 0 and format("%dg %ds", gold, silver) or format("%dg", gold)
  elseif silver > 0 then
    text = rest > 0 and format("%ds %dc", silver, rest) or format("%ds", silver)
  else
    text = format("%dc", rest)
  end
  if negative then return "-" .. text end
  return text
end

--- Full precision, for tooltips where the difference matters.
function W.MoneyExact(copper)
  if type(copper) ~= "number" then return "—" end
  local value = floor(math.abs(copper) + 0.5)
  local gold = floor(value / 10000)
  local silver = floor((value % 10000) / 100)
  local rest = value % 100
  return format("%d gold, %d silver, %d copper", gold, silver, rest)
end

function W.Comma(value)
  if type(value) ~= "number" then return "—" end
  local text = format("%d", floor(value + 0.5))
  local result = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  return (result:gsub("^,", ""))
end

--------------------------------------------------------------------------------
-- Item identity (independent of the item cache)
--------------------------------------------------------------------------------

local QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local iconRequested = {}

function W.ItemName(itemID, fallback)
  if type(itemID) ~= "number" then return fallback or "?" end
  local get = C_Item and C_Item.GetItemInfo or GetItemInfo
  if get then
    local ok, name = pcall(get, itemID)
    if ok and type(name) == "string" and name ~= "" then return name end
  end
  local known = W.MATERIALS and W.MATERIALS[itemID]
  if known then return known end
  return fallback or format("item %d", itemID)
end

function W.ItemIcon(itemID)
  if type(itemID) ~= "number" then return QUESTION_MARK end
  local get = C_Item and C_Item.GetItemIconByID
  if get then
    local ok, icon = pcall(get, itemID)
    if ok and type(icon) == "string" then return icon end
  end
  local info = GetItemInfo
  if info then
    local ok, _, _, _, _, _, _, _, _, icon = pcall(info, itemID)
    if ok and type(icon) == "string" then return icon end
  end
  W.RequestItem(itemID)
  return QUESTION_MARK
end

--- Asks the client to load an item once, so its name and icon turn up when the
--- client answers with GET_ITEM_INFO_RECEIVED.
function W.RequestItem(itemID)
  if type(itemID) ~= "number" or iconRequested[itemID] then return end
  iconRequested[itemID] = true
  local request = C_Item and C_Item.RequestLoadItemDataByID
  if request then pcall(request, itemID) end
end

--------------------------------------------------------------------------------
-- Bag counts
--------------------------------------------------------------------------------

local countCache = {}
local countStamp = -1

function W.InvalidateCounts()
  countStamp = GetTime()
end

--- How many of this item the player already has (bags, bank and reagents).
function W.Count(itemID)
  if type(itemID) ~= "number" then return 0 end
  local cached = countCache[itemID]
  if cached and cached.stamp == countStamp then return cached.value end

  local count = 0
  local get = C_Item and C_Item.GetItemCount or GetItemCount
  if get then
    local ok, value = pcall(get, itemID, true, false, true)
    if ok and type(value) == "number" then count = value end
  end
  countCache[itemID] = { value = count, stamp = countStamp }
  return count
end

--------------------------------------------------------------------------------
-- Quest helpers
--------------------------------------------------------------------------------

local function completedCheck()
  return C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted or IsQuestFlaggedCompleted
end

function W.IsQuestCompleted(questID)
  local check = completedCheck()
  if not check or type(questID) ~= "number" then return false end
  local ok, done = pcall(check, questID)
  return (ok and done) and true or false
end

function W.IsQuestActive(questID)
  local onQuest = C_QuestLog and C_QuestLog.IsOnQuest
  if not onQuest or type(questID) ~= "number" then return false end
  local ok, active = pcall(onQuest, questID)
  return (ok and active) and true or false
end

function W.PlayerLevel()
  local level = UnitLevel and UnitLevel("player")
  if type(level) ~= "number" or level < 0 then return 0 end
  return level
end

--------------------------------------------------------------------------------
-- Colour helpers
--------------------------------------------------------------------------------

local qualityColors = {
  [0] = {0.62, 0.62, 0.62},
  [1] = {1.00, 1.00, 1.00},
  [2] = {0.12, 1.00, 0.00},
  [3] = {0.00, 0.44, 0.87},
  [4] = {0.64, 0.21, 0.93},
  [5] = {1.00, 0.50, 0.00},
}

function W.QualityColor(quality)
  local color = qualityColors[quality or 1] or qualityColors[1]
  return color[1], color[2], color[3]
end

function W.HexColor(r, g, b)
  return format("|cff%02x%02x%02x", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
end
