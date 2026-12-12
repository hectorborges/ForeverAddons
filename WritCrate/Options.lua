-- WritCrate: turns the raw game data into priced, sortable rows.
local ADDON, W = ...

-- Merchant's Favor paid per crate, indexed by crate quality (1 or 2).
W.FAVOR = {
  Apprentice = {5, 10},
  Journeyman = {10, 20},
  Expert = {15, 30},
  Artisan = {20, 40},
}

-- Gold paid per crate in copper, indexed by quality.  These are silver-scale
-- rewards (250 copper = 2s 50c), kept for the tooltip only: they never drive a
-- sort, because favor is the real reward.
W.CRATE_GOLD = {
  Apprentice = {250, 500},
  Journeyman = {500, 1000},
  Expert = {750, 1500},
  Artisan = {1000, 2000}, -- unconfirmed; extrapolated from the tier pattern
}

local KIND_WRITS, KIND_CRATES = "writs", "crates"

function W.CrateFavor(family, quality)
  local amounts = W.FAVOR[family]
  if not amounts then return nil end
  return amounts[quality] or amounts[1]
end

function W.CrateGold(family, quality)
  local amounts = W.CRATE_GOLD[family]
  if not amounts then return nil end
  return amounts[quality] or amounts[1]
end

--------------------------------------------------------------------------------
-- Order construction
--------------------------------------------------------------------------------

W.Orders = { writs = {}, crates = {} }

function W.BuildOrders()
  local writs, crates = {}, {}

  for _, row in ipairs(W.WRITS or {}) do
    local quest, label, writItem, reqItem, qty, rep, level, zone, reqName =
      row[1], row[2], row[3], row[4], row[5], row[6], row[7], row[8], row[9]
    local hand, x, y = row[10], row[11], row[12]
    writs[#writs + 1] = {
      kind = KIND_WRITS,
      id = quest,
      questID = quest,
      name = label,
      writItemID = writItem,
      itemID = reqItem,
      reqName = reqName or label,
      qty = qty or 1,
      baseRep = rep or 0,
      level = level,
      zone = zone ~= "" and zone or nil,
      hand = (hand and hand ~= "") and hand or nil,
      x = x or 0,
      y = y or 0,
    }
  end

  for _, row in ipairs(W.CRATES or {}) do
    local itemID, family, quality, tier, label, bundleRows = row[1], row[2], row[3], row[4], row[5], row[6]
    local bundles = {}
    for _, entry in ipairs(bundleRows or {}) do
      bundles[#bundles + 1] = { qty = entry[1], itemID = entry[2] }
    end
    crates[#crates + 1] = {
      kind = KIND_CRATES,
      id = itemID,
      name = label,
      family = family,
      quality = quality,
      tier = tier,
      bundles = bundles,
    }
  end

  W.Orders.writs = writs
  W.Orders.crates = crates
  W.locationCache = nil
end

--------------------------------------------------------------------------------
-- Where writs are handed in
--------------------------------------------------------------------------------

--- Every turn-in zone and hand, with how many writs go to each.  Built once
--- from the catalogue; the window uses it for the location filter and for the
--- group headers.
function W.Locations()
  if W.locationCache then return W.locationCache end

  local zones, hands = {}, {}
  for _, order in ipairs(W.Orders.writs or {}) do
    local zoneName = order.zone or "Unknown zone"
    local zone = zones[zoneName]
    if not zone then
      zone = { value = zoneName, label = zoneName, count = 0, hands = 0 }
      zones[zoneName] = zone
    end
    zone.count = zone.count + 1

    local handName = order.hand or "Unknown hand"
    local hand = hands[handName]
    if not hand then
      hand = { value = handName, label = handName, zone = zoneName, x = order.x, y = order.y, count = 0 }
      hands[handName] = hand
      zone.hands = zone.hands + 1
    end
    hand.count = hand.count + 1
  end

  local zoneList, handList = {}, {}
  for _, zone in pairs(zones) do zoneList[#zoneList + 1] = zone end
  for _, hand in pairs(hands) do handList[#handList + 1] = hand end
  table.sort(zoneList, function(a, b) return a.label < b.label end)
  table.sort(handList, function(a, b)
    if a.zone ~= b.zone then return a.zone < b.zone end
    return a.label < b.label
  end)

  W.locationCache = { zones = zoneList, hands = handList }
  return W.locationCache
end

--- The /way line for a writ's turn-in, for TomTom and friends.
function W.WaypointText(row)
  if not row or not row.zone then return nil end
  local x, y = row.x or 0, row.y or 0
  if x <= 0 and y <= 0 then return "/way " .. row.zone end
  return string.format("/way %s %.1f %.1f", row.zone, x, y)
end

function W.OrderCount(kind)
  local orders = W.Orders[kind]
  return orders and #orders or 0
end

--------------------------------------------------------------------------------
-- Pricing helpers
--------------------------------------------------------------------------------

--- One line of "you need this, it costs that".
local function needLine(itemID, qty, name, owned)
  local unit, source = W.Price(itemID)
  local line = {
    itemID = itemID,
    qty = qty,
    owned = owned or 0,
    name = name or W.ItemName(itemID),
    unit = unit,
    source = source,
  }
  line.total = unit and (unit * qty) or nil
  return line
end

--- Cost of the writ/crate item itself, unless the player already has one.
local function containerLine(order, itemID, defaultName)
  if not W.db.includeWritItem then return nil end
  local owned = W.Count(itemID)
  if owned > 0 then return needLine(itemID, 0, defaultName, owned) end
  return needLine(itemID, 1, defaultName, 0)
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

local function sumLines(lines)
  local total, priced, unpriced = 0, true, false
  for _, line in ipairs(lines) do
    if line.qty > 0 then
      if line.total then
        total = total + line.total
      else
        unpriced = true
        priced = false
      end
    end
  end
  if not priced then return nil, true end
  return total, false
end

local function buildWritRow(order, state)
  local id = order.questID
  local row = {
    kind = KIND_WRITS,
    id = order.id,
    order = order,
    name = order.name,
    iconID = order.writItemID,
    level = order.level,
    zone = order.zone,
    hand = order.hand,
    x = order.x,
    y = order.y,
    groupKey = order.hand or "unknown",
    zoneKey = order.zone or "unknown",
    rep = W.ApplyRepBonus(order.baseRep),
    timesDone = W.Ledger:Count(id),
    lastDone = W.Ledger:Last(id),
    doneToday = W.Ledger:DoneToday(id),
    flagged = W.IsQuestCompleted(id),
    active = W.IsQuestActive(id),
  }
  row.completed = row.doneToday or row.flagged

  local lines = {}
  local writLine = containerLine(order, order.writItemID, "Craftsman's Writ: " .. order.name)
  if writLine and writLine.qty > 0 then lines[#lines + 1] = writLine end

  local ownedReq = W.db.subtractOwned and W.Count(order.itemID) or 0
  local needQty = math.max(0, order.qty - ownedReq)
  lines[#lines + 1] = needLine(order.itemID, needQty, order.reqName, ownedReq)

  row.lines = lines
  row.cost, row.unpriced = sumLines(lines)
  row.ready = not row.unpriced and row.cost ~= nil

  if row.cost and row.rep and row.rep > 0 then
    row.ratio = row.cost / row.rep
  end

  if state and state.missing and state.missing > 0 and row.rep and row.rep > 0 then
    row.needCount = math.ceil(state.missing / row.rep)
    if row.cost then row.totalToGoal = row.needCount * row.cost end
  end

  return row
end

local function buildCrateRow(order, state)
  local row = {
    kind = KIND_CRATES,
    id = order.id,
    order = order,
    name = order.name,
    iconID = order.id,
    family = order.family,
    quality = order.quality,
    level = order.tier,
    favor = W.CrateFavor(order.family, order.quality),
    gold = W.CrateGold(order.family, order.quality),
  }

  -- Only one bundle is required, so each bundle is its own option and the
  -- cheapest one is the crate's price.
  local options = {}
  for _, bundle in ipairs(order.bundles) do
    local unit, source = W.Price(bundle.itemID)
    options[#options + 1] = {
      itemID = bundle.itemID,
      qty = bundle.qty,
      name = W.ItemName(bundle.itemID),
      unit = unit,
      source = source,
      total = unit and (unit * bundle.qty) or nil,
    }
  end
  row.options = options

  local cheapest
  for _, option in ipairs(options) do
    if option.total and (not cheapest or option.total < cheapest.total) then cheapest = option end
  end
  row.best = cheapest

  local lines = {}
  local crateLine = containerLine(order, order.id, "Waylaid Crate: " .. order.name)
  if crateLine and crateLine.qty > 0 then lines[#lines + 1] = crateLine end
  if cheapest then
    lines[#lines + 1] = {
      itemID = cheapest.itemID,
      qty = cheapest.qty,
      name = cheapest.name,
      unit = cheapest.unit,
      total = cheapest.total,
      source = cheapest.source,
    }
  end
  row.lines = lines

  local containerCost = crateLine and crateLine.qty > 0 and crateLine.total or 0
  if containerCost and cheapest and cheapest.total then
    row.cost = containerCost + cheapest.total
    row.ratio = row.favor and row.favor > 0 and (row.cost / row.favor) or nil
  else
    row.unpriced = true
  end

  if state and state.missing and state.missing > 0 and row.favor and row.favor > 0 then
    row.needCount = math.ceil(state.missing / row.favor)
    if row.cost then row.totalToGoal = row.needCount * row.cost end
  end

  return row
end

--------------------------------------------------------------------------------
-- Filtering and sorting
--------------------------------------------------------------------------------

function W.Matches(row, kind, filter)
  local order = row.order
  if kind == KIND_WRITS then
    if W.Ledger and W.Ledger:IsDone(order, W.db.hideDone) then return false end
    if filter.hideAboveLevel and order.level and W.PlayerLevel() < order.level then return false end
  end
  if filter.family and kind == KIND_CRATES and order.family ~= filter.family then return false end
  if filter.minRep and (row.rep or 0) < filter.minRep then return false end
  local location = filter.location
  if location and kind == KIND_WRITS and location.value then
    if location.scope == "hand" then
      if row.groupKey ~= location.value then return false end
    elseif row.zoneKey ~= location.value then
      return false
    end
  end
  if filter.search and filter.search ~= "" then
    local needle = filter.search:lower()
    if not row.name:lower():find(needle, 1, true) then return false end
  end
  return true
end

--- Sort keys offered per tab, in display order.  Both tabs use the same
--- widths so one set of geometry serves the header and the rows.
W.COLUMNS = {
  writs = {
    { key = "name", width = 244, label = "Writ", align = "LEFT" },
    { key = "level", width = 38, label = "Lvl", align = "CENTER" },
    { key = "cost", width = 92, label = "Cost", align = "RIGHT" },
    { key = "rep", width = 60, label = "Rep", align = "RIGHT" },
    { key = "ratio", width = 106, label = "Cost/Rep", align = "RIGHT" },
    { key = "needCount", width = 66, label = "# Need", align = "RIGHT" },
    { key = "totalToGoal", width = 106, label = "Total", align = "RIGHT" },
    { key = "timesDone", width = 62, label = "Done", align = "CENTER" },
  },
  crates = {
    { key = "name", width = 244, label = "Crate", align = "LEFT" },
    { key = "level", width = 38, label = "Lvl", align = "CENTER" },
    { key = "cost", width = 92, label = "Cost", align = "RIGHT" },
    { key = "favor", width = 60, label = "Favor", align = "RIGHT" },
    { key = "ratio", width = 106, label = "Cost/Favor", align = "RIGHT" },
    { key = "needCount", width = 66, label = "# Crates", align = "RIGHT" },
    { key = "totalToGoal", width = 106, label = "Total", align = "RIGHT" },
    { key = "gold", width = 62, label = "Pays", align = "RIGHT" },
  },
}

function W.SortRows(rows, key, descending)
  key = key or "ratio"
  table.sort(rows, function(a, b)
    local left, right = a[key], b[key]
    if left == nil and right == nil then return a.name < b.name end
    if left == nil then return false end
    if right == nil then return true end
    if left == right then return a.name < b.name end
    if descending then return left > right end
    return left < right
  end)
  return rows
end

--------------------------------------------------------------------------------
-- The whole view
--------------------------------------------------------------------------------

--- Builds the unpriced rows once; W.Rows prices and sorts them on demand.
function W.Rows(kind, state, filter)
  filter = filter or {}
  local orders = W.Orders[kind] or {}
  local rows = {}
  local builder = kind == KIND_CRATES and buildCrateRow or buildWritRow
  for _, order in ipairs(orders) do
    local row = builder(order, state)
    if W.Matches(row, kind, filter) then rows[#rows + 1] = row end
  end
  W.SortRows(rows, W.db.sortKey[kind], W.db.sortDesc[kind])
  return rows
end

--- Greedy cheapest route to the current goal: buy the best value first until
--- the missing amount is covered.  Writs are one-time, so each row is used
--- once; crates can be repeated, so the last row may be multiplied.
function W.Plan(kind, rows, state)
  local plan = { count = 0, cost = 0, rows = {}, complete = false, remaining = state and state.missing or 0 }
  if not state or not state.missing or state.missing <= 0 then
    plan.complete = true
    return plan
  end

  local remaining = state.missing
  local gainKey = kind == KIND_CRATES and "favor" or "rep"
  local repeatable = kind == KIND_CRATES

  for _, row in ipairs(rows) do
    if remaining <= 0 then break end
    local gain = row[gainKey]
    if gain and gain > 0 and row.cost then
      local times = 1
      if repeatable then
        times = math.ceil(remaining / gain)
        if times > 1000 then times = 1000 end
      end
      plan.rows[#plan.rows + 1] = { row = row, times = times }
      plan.count = plan.count + times
      plan.cost = plan.cost + (row.cost * times)
      remaining = remaining - (gain * times)
    end
  end

  plan.remaining = math.max(0, remaining)
  plan.complete = remaining <= 0
  return plan
end

--------------------------------------------------------------------------------
-- How much is still on the table
--------------------------------------------------------------------------------

--- Reputation still obtainable from writs this character has not completed.
--- Writs are one-time since the December 2026 hotfix, so this is a hard cap.
function W.AvailableRep(rows)
  local total, count = 0, 0
  for _, row in ipairs(rows or {}) do
    if not row.completed and row.rep and row.rep > 0 then
      total = total + row.rep
      count = count + 1
    end
  end
  return total, count
end

--- Reputation from every writ still available under the current "hide done"
--- policy, regardless of the row filters.  Used to tell the player when the
--- goal is simply unreachable.
function W.MaxAvailableRep()
  local total, count = 0, 0
  local mode = W.db and W.db.hideDone
  for _, order in ipairs(W.Orders.writs or {}) do
    local done = W.Ledger and W.Ledger:IsDone(order, mode)
    if not done then
      total = total + W.ApplyRepBonus(order.baseRep)
      count = count + 1
    end
  end
  return total, count
end

function W.TotalWritRep()
  if W.totalWritRep then return W.totalWritRep end
  local total = 0
  for _, order in ipairs(W.Orders.writs or {}) do total = total + (order.baseRep or 0) end
  W.totalWritRep = total
  return total
end
