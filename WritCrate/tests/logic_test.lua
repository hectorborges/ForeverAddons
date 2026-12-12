-- Offline logic tests for WritCrate.
--
-- Loads the addon's data and calculation modules against a stubbed client and
-- checks the numbers the window would show: cheapest bundle selection, cost,
-- cost per reputation, sorting, and the route-to-target planning.
local failures, checks = 0, 0

local function check(condition, label)
  checks = checks + 1
  if not condition then
    failures = failures + 1
    print("FAIL  " .. label)
  end
end

local function equal(actual, expected, label)
  checks = checks + 1
  if actual ~= expected then
    failures = failures + 1
    print(string.format("FAIL  %s  (expected %s, got %s)", label, tostring(expected), tostring(actual)))
  end
end

local function near(actual, expected, label)
  checks = checks + 1
  if type(actual) ~= "number" or math.abs(actual - expected) > 0.01 then
    failures = failures + 1
    print(string.format("FAIL  %s  (expected %.2f, got %s)", label, expected, tostring(actual)))
  end
end

--------------------------------------------------------------------------------
-- Stubbed client
--------------------------------------------------------------------------------

local completed = {}
-- Standing 9,200 inside 9,000..21,000 is Honored, which is reaction 6.
local faction = { name = "Azeroth Commerce Authority", reaction = 6, currentStanding = 9200,
  currentReactionThreshold = 9000, nextReactionThreshold = 21000 }

UIParent = {}

function CreateFrame()
  return {
    RegisterEvent = function() end,
    SetScript = function() end,
    HookScript = function() end,
  }
end

function GetTime() return 100 end
function UnitFactionGroup() return "Alliance" end
function UnitLevel() return 60 end
function GetItemInfo() return nil end
function GetItemCount() return 0 end
-- Daily reset in 10 hours, so "today" started 14 hours ago.
function GetQuestResetTime() return 36000 end
time = os.time
QUESTS_DONE = {}

C_Item = nil
C_QuestLog = {
  IsQuestFlaggedCompleted = function(id) return completed[id] and true or false end,
  IsOnQuest = function() return false end,
}
C_Reputation = {
  GetFactionDataByID = function() return faction end,
}
C_CurrencyInfo = {
  GetCurrencyInfo = function(id) return { quantity = 45, iconFileID = 1 } end,
}
C_Timer = { After = function(_, fn) end }
GameTooltip = { Hide = function() end }
DEFAULT_CHAT_FRAME = { AddMessage = function() end }

--------------------------------------------------------------------------------
-- Load the addon modules the way the client does: (addonName, sharedTable)
--------------------------------------------------------------------------------

local NS = {}
local ADDON = "WritCrate"

for _, name in ipairs({"Data.lua", "Core.lua", "Price.lua", "Reputation.lua", "Options.lua", "Ledger.lua"}) do
  local path = AddonDir .. "/" .. name
  local chunk = assert(loadfile(path))
  chunk(ADDON, NS)
end

local W = NS

--------------------------------------------------------------------------------
-- Setup
--------------------------------------------------------------------------------

WritCrateDB = nil
W.InitializeDB()
W.db.useAuctionator = false
W.db.priceOverrides = {
  [264049] = 100000, -- the Azure Silk Hood writ itself, 10g
  [7048] = 50000,    -- Azure Silk Hood, 5g
  [248683] = 5000,   -- Waylaid Crate: Apprentice Ore, 50s
  [2770] = 100,      -- Copper Ore, 1s
  [2771] = 300,      -- Tin Ore, 3s
}
W.db.repBonus = 0
W.BuildOrders()
W.BuildWritIndex()

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------

equal(#W.Orders.writs, 150, "150 writs in the catalogue")
equal(#W.Orders.crates, 30, "30 crate types in the catalogue")

local byQuest = {}
for _, order in ipairs(W.Orders.writs) do byQuest[order.questID] = order end
local azure = byQuest[94249]
check(azure ~= nil, "Azure Silk Hood writ present")
equal(azure.baseRep, 175, "Azure Silk Hood pays 175 reputation")
equal(azure.level, 10, "Azure Silk Hood requires level 10")
equal(azure.itemID, 7048, "Azure Silk Hood needs item 7048")

local crate = nil
for _, order in ipairs(W.Orders.crates) do
  if order.id == 248683 then crate = order end
end
check(crate ~= nil, "Apprentice Ore crate present")
equal(#crate.bundles, 2, "Apprentice Ore crate has two bundles")

--------------------------------------------------------------------------------
-- Prices
--------------------------------------------------------------------------------

local price, source = W.Price(7048)
equal(price, 50000, "manual price is used")
equal(source, "manual", "manual price reports its source")

--------------------------------------------------------------------------------
-- Standing
--------------------------------------------------------------------------------

local state = W.ReputationState()
equal(state.factionID, 2586, "Alliance faction id")
equal(state.standing, 9200, "standing read from the client")
equal(state.rankName, "Honored", "rank name")
equal(state.goal, 21000, "goal defaults to the next rank")
equal(state.missing, 11800, "reputation still missing")
equal(state.gained, 200, "progress inside the current rank")

local favorState = W.FavorState()
equal(favorState.amount, 45, "favor balance read from the currency")
equal(favorState.goal, 60, "favor goal is the next price milestone")
equal(favorState.missing, 15, "favor still missing")

--------------------------------------------------------------------------------
-- Writs: cost, ratio, sorting
--------------------------------------------------------------------------------

local rows = W.Rows("writs", state, {})

-- Only Azure Silk Hood has prices, so it is the only priced row and the only
-- row that can carry a cost.
local priced = 0
local azureRow
for _, row in ipairs(rows) do
  if row.cost then
    priced = priced + 1
    if row.id == 94249 then azureRow = row end
  end
end
equal(priced, 1, "only the writ with prices is priced")
check(azureRow ~= nil, "Azure Silk Hood row found")

-- 1 x writ (10g) + 1 x hood (5g)
equal(azureRow.cost, 150000, "writ cost includes the writ and the item")
equal(azureRow.rep, 175, "reputation applied")
near(azureRow.ratio, 150000 / 175, "cost per reputation")
equal(azureRow.needCount, math.ceil(11800 / 175), "writs needed for the target")
equal(azureRow.totalToGoal, azureRow.needCount * 150000, "cost to reach the target")

-- Unpriced rows must sink below priced ones.
equal(rows[1].id, 94249, "the priced row sorts first")

--------------------------------------------------------------------------------
-- Without the writ itself
--------------------------------------------------------------------------------

W.db.includeWritItem = false
rows = W.Rows("writs", state, {})
for _, row in ipairs(rows) do
  if row.id == 94249 then azureRow = row end
end
equal(azureRow.cost, 50000, "the writ item can be excluded")
W.db.includeWritItem = true

--------------------------------------------------------------------------------
-- Turn-in history
--------------------------------------------------------------------------------

local ledger = W.Ledger
local now = time()

equal(ledger:Count(94249), 0, "nothing recorded yet")
equal(ledger:DoneToday(94249), false, "not done today")
check(ledger:Status(94249) == nil, "no status for an untouched writ")

-- Turned in four hours ago: inside today's quest day (which started 14h ago).
equal(ledger:Mark(94249, now - 4 * 3600), true, "mark accepts a known writ quest")
equal(ledger:Count(94249), 1, "counted once")
equal(ledger:DoneToday(94249), true, "counted as done today")
equal(ledger:Mark(94249, now - 3 * 3600), true, "marking again is allowed")
equal(ledger:Count(94249), 2, "counted twice")

-- An unknown quest id must not pollute the history.
equal(ledger:Mark(999999, now), false, "unknown quests are ignored")
equal(ledger:EntryCount(), 1, "one writ in the history")

-- A turn-in from before the daily reset is history, not "today".
ledger:Unmark(94249)
ledger:Mark(94249, now - 20 * 3600)
equal(ledger:DoneToday(94249), false, "a turn-in before the reset is not today")
equal(ledger:Count(94249), 1, "but it is still counted")
check(ledger:Status(94249) ~= nil, "status exists for a stale turn-in")

-- Filtering follows the hide mode.
W.db.hideDone = "today"
rows = W.Rows("writs", state, {})
local found = false
for _, row in ipairs(rows) do
  if row.id == 94249 then found = true end
end
equal(found, true, "done-before-reset writs stay listed in 'today' mode")

ledger:Mark(94249, now - 60)
W.db.hideDone = "today"
rows = W.Rows("writs", state, {})
found = false
for _, row in ipairs(rows) do
  if row.id == 94249 then found = true end
end
equal(found, false, "a writ done today is hidden in 'today' mode")
equal(#rows, 149, "one writ hidden")

W.db.hideDone = "ever"
rows = W.Rows("writs", state, {})
found = false
for _, row in ipairs(rows) do
  if row.id == 94249 then found = row.doneToday end
end
equal(found, false, "hidden in 'ever' mode too")

W.db.hideDone = "none"
rows = W.Rows("writs", state, {})
found = false
for _, row in ipairs(rows) do
  if row.id == 94249 then found = row end
end
check(found ~= nil, "shown in 'none' mode")
equal(found.doneToday, true, "and still marked as done today")
equal(found.timesDone, 2, "the row carries the turn-in count")
equal(#rows, 150, "nothing hidden")

-- The client flag is a fallback for writs finished before the addon existed.
ledger:ClearAll()
W.db.hideDone = "ever"
completed[94249] = true
rows = W.Rows("writs", state, {})
found = false
for _, row in ipairs(rows) do
  if row.id == 94249 then found = true end
end
equal(found, false, "a client-flagged writ is hidden in 'ever' mode")
completed[94249] = nil
W.db.hideDone = "today"

ledger:ClearAll()
equal(ledger:EntryCount(), 0, "history cleared")

--------------------------------------------------------------------------------
-- Crates: only the cheapest bundle counts
--------------------------------------------------------------------------------

local crateRows = W.Rows("crates", favorState, {})
local crateRow
for _, row in ipairs(crateRows) do
  if row.id == 248683 then crateRow = row end
end
check(crateRow ~= nil, "crate row found")
equal(crateRow.favor, 5, "Apprentice Ore pays 5 favor")
equal(crateRow.best.itemID, 2770, "cheapest bundle is Copper Ore")
equal(crateRow.best.qty, 20, "bundle size honoured")
equal(crateRow.best.total, 2000, "cheapest bundle cost")
-- crate 50s + 20 copper ore at 1s
equal(crateRow.cost, 7000, "crate cost includes the empty crate")
near(crateRow.ratio, 7000 / 5, "cost per favor")
equal(crateRow.needCount, math.ceil(15 / 5), "crates needed for the favor target")
equal(crateRows[1].id, 248683, "the priced crate sorts first")

--------------------------------------------------------------------------------
-- Reputation bonus
--------------------------------------------------------------------------------

W.db.repBonus = 10
rows = W.Rows("writs", state, {})
for _, row in ipairs(rows) do
  if row.id == 94249 then azureRow = row end
end
equal(azureRow.rep, 192, "10% reputation bonus applied (175 -> 192)")
W.db.repBonus = 0
-- Rebuild at the normal bonus: the rows above still carry the boosted value.
rows = W.Rows("writs", state, {})

--------------------------------------------------------------------------------
-- Planning the route to the target
--------------------------------------------------------------------------------

local plan = W.Plan("writs", rows, state)
equal(plan.complete, false, "one priced writ cannot cover 11,800 reputation")
equal(plan.count, 1, "the plan uses the only priced writ once")
equal(plan.cost, 150000, "the plan totals the writ cost")
equal(plan.remaining, 11800 - 175, "the plan reports what is left over")

local covered = W.Plan("writs", rows, { missing = 100, goal = 9200, goalLabel = "Custom" })
equal(covered.complete, true, "a plan that covers the gap completes")
equal(covered.count, 1, "one writ covers 100 reputation")

--------------------------------------------------------------------------------
-- Reputation availability
--------------------------------------------------------------------------------

local available, count = W.MaxAvailableRep()
equal(count, 150, "every unfinished writ is available")
equal(available, W.TotalWritRep(), "total reputation matches the catalogue")
equal(W.TotalWritRep(), 34875, "150 writs give 34,875 reputation")

--------------------------------------------------------------------------------
-- Money formatting
--------------------------------------------------------------------------------

equal(W.Money(0), "0c", "zero copper")
equal(W.Money(250), "2s 50c", "silver and copper")
equal(W.Money(150000), "15g", "whole gold")
equal(W.Money(123456), "12g 34s", "gold and silver")
equal(W.Money(nil), "—", "missing price renders as a dash")
equal(W.Comma(1234567), "1,234,567", "thousands separators")

--------------------------------------------------------------------------------
-- Filtering
--------------------------------------------------------------------------------

rows = W.Rows("writs", state, { search = "silk" })
check(#rows > 0, "search finds silk writs")
for _, row in ipairs(rows) do
  check(row.name:lower():find("silk", 1, true) ~= nil, "search result matches: " .. row.name)
end

--------------------------------------------------------------------------------
-- Turn-in locations
--------------------------------------------------------------------------------

local locations = W.Locations()
check(locations ~= nil, "locations built")
equal(#locations.zones, 31, "31 turn-in zones")
equal(#locations.hands, 101, "101 turn-in hands")

local total = 0
for _, zone in ipairs(locations.zones) do total = total + zone.count end
equal(total, 150, "every writ belongs to a zone")

-- Sorted alphabetically by zone, and hands sorted zone-then-name.
check(locations.zones[1].label <= locations.zones[#locations.zones].label, "zones are sorted")
for index = 2, #locations.hands do
  local previous, current = locations.hands[index - 1], locations.hands[index]
  check(previous.zone < current.zone
    or (previous.zone == current.zone and previous.label <= current.label),
    "hands are sorted by zone then name")
end

-- The 5-writ hands from the data should be present.
local spek
for _, hand in ipairs(locations.hands) do
  if hand.label == "Spek" then spek = hand end
end
check(spek ~= nil, "Spek is a turn-in hand")
equal(spek.count, 5, "Spek takes 5 writs")
equal(spek.zone, "Riverglades", "Spek's zone")

-- Filtering by zone, then by hand.
W.db.location = { scope = "zone", value = "Winterspring" }
rows = W.Rows("writs", state, { location = W.db.location })
equal(#rows, 8, "Winterspring has 8 writs")
for _, row in ipairs(rows) do
  equal(row.zone, "Winterspring", "zone filter keeps only that zone")
end

W.db.location = { scope = "hand", value = "Spek" }
rows = W.Rows("writs", state, { location = W.db.location })
equal(#rows, 5, "Spek's 5 writs")
for _, row in ipairs(rows) do
  equal(row.hand, "Spek", "hand filter keeps only that hand")
end

W.db.location = nil
rows = W.Rows("writs", state, {})
equal(#rows, 150, "no filter shows everything")

-- Waypoint text for TomTom and friends.
local waypoint = W.WaypointText({ zone = "Dustwallow Marsh", x = 76.9, y = 54.1 })
equal(waypoint, "/way Dustwallow Marsh 76.9 54.1", "waypoint text")
equal(W.WaypointText({ zone = "Desolace" }), "/way Desolace", "waypoint without coordinates")

print(string.format("%d checks, %d failures", checks, failures))
if failures > 0 then error(string.format("%d check(s) failed", failures)) end
print("ALL TESTS PASSED")
