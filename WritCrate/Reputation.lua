-- WritCrate: live standing, targets, and how much is still missing.
--
-- Writs feed reputation with the trade faction of the player's side:
--   Alliance  2586  Azeroth Commerce Authority
--   Horde     2587  Durotar Supply and Logistics
-- Crates pay Merchant's Favor, a currency, so they are tracked the same way.
local ADDON, W = ...

W.FACTION_ALLIANCE = 2586
W.FACTION_HORDE = 2587

-- Lifetime reputation needed for each rank, classic values.
local RANK_STARTS = {-42000, -6000, -3000, 0, 3000, 9000, 21000, 42000}
local RANK_FALLBACK = {"Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted"}

-- Merchant's Favor currency on the Forever client.
W.FAVOR_CURRENCY = 3402

-- Merchant's Favor has no ranks.  These are the prices of the things players
-- actually save up for (recipes 30-360, certifications 1000, toy 1200,
-- Minimule 1500, Pack Kodo 6000), used as handy targets.
W.FAVOR_LADDER = {
  {value = 30, label = "cheapest recipes"},
  {value = 60, label = "Friendly recipes"},
  {value = 90, label = "Honored recipes"},
  {value = 120, label = "Honored recipes"},
  {value = 180, label = "Honored recipes"},
  {value = 240, label = "upper recipes"},
  {value = 360, label = "Engineering recipes"},
  {value = 1000, label = "profession certification"},
  {value = 1200, label = "Advertising License"},
  {value = 1500, label = "Packmule Treat"},
  {value = 6000, label = "Pack Kodo"},
}

-- Reputation that is available exactly once per character, independent of how
-- many writs or crates you are willing to buy.
W.ONE_TIME_REP = {
  {label = "Shipping Label", rep = 2000, favor = 50, source = "your first stocked crate"},
  {label = "You're Hired!", rep = 3000, favor = 25, source = "3 stocked crates"},
  {label = "Special Deliveries", rep = 4000, favor = 30, source = "3 Craftsman's Writs"},
}

function W.RankName(rank)
  local label = _G["FACTION_STANDING_LABEL" .. tostring(rank)]
  return label or RANK_FALLBACK[rank] or "?"
end

function W.FactionID()
  local group = UnitFactionGroup and UnitFactionGroup("player")
  if group == "Alliance" then return W.FACTION_ALLIANCE end
  if group == "Horde" then return W.FACTION_HORDE end
end

function W.FactionName()
  if W.factionName then return W.factionName end
  local id = W.FactionID()
  if not id then return "Reputation" end
  local name
  local data = C_Reputation and C_Reputation.GetFactionDataByID
  if data then
    local ok, info = pcall(data, id)
    if ok and type(info) == "table" and info.name then name = info.name end
  end
  if not name and GetFactionInfoByID then
    local ok, infoName = pcall(GetFactionInfoByID, id)
    if ok and type(infoName) == "string" then name = infoName end
  end
  name = name or (id == W.FACTION_ALLIANCE and "Azeroth Commerce Authority" or "Durotar Supply and Logistics")
  W.factionName = name
  return name
end

--- Reputation gain bonus in percent (legacy perks and the like), player set.
function W.RepBonus()
  local value = W.db and W.db.repBonus
  if type(value) == "number" and value >= 0 and value <= 100 then return value end
  return 0
end

--- Applies the configured reputation bonus to a base gain.
function W.ApplyRepBonus(base)
  if type(base) ~= "number" or base <= 0 then return base end
  return math.floor(base * (100 + W.RepBonus()) / 100)
end

--------------------------------------------------------------------------------
-- Standing
--------------------------------------------------------------------------------

local function factionInfo(id)
  local data = C_Reputation and C_Reputation.GetFactionDataByID
  if data then
    local ok, info = pcall(data, id)
    if ok and type(info) == "table" and info.name then
      return {
        name = info.name,
        reaction = info.reaction,
        standing = info.currentStanding,
        min = info.currentReactionThreshold,
        max = info.nextReactionThreshold,
        atWar = info.atWarWith,
      }
    end
  end
  local legacy = GetFactionInfoByID
  if legacy then
    local ok, name, _, reaction, low, high, value = pcall(legacy, id)
    if ok and type(name) == "string" then
      return { name = name, reaction = reaction, standing = value, min = low, max = high }
    end
  end
end

--- Everything the header needs about where the player stands.
function W.ReputationState()
  local id = W.FactionID()
  local state = { factionID = id, name = W.FactionName(), targets = {}, kind = "reputation" }
  if not id then
    state.text = "Set your faction first"
    state.reason = "No faction"
    return state
  end

  local info = factionInfo(id)
  if not info or type(info.standing) ~= "number" or type(info.reaction) ~= "number" then
    state.text = "Reputation unavailable"
    state.reason = "The client did not return faction data"
    return state
  end

  state.standing = info.standing
  state.reaction = info.reaction
  state.rankName = W.RankName(info.reaction)
  state.min = info.min or RANK_STARTS[info.reaction] or 0
  state.max = info.max or RANK_STARTS[info.reaction + 1] or state.min
  state.exalted = info.reaction >= 8

  for rank = math.max(1, info.reaction + 1), 8 do
    local value = (rank == info.reaction + 1) and state.max or RANK_STARTS[rank]
    if type(value) == "number" then
      state.targets[#state.targets + 1] = { value = value, label = W.RankName(rank), rank = rank }
    end
  end

  local saved = W.db and W.db.goal and W.db.goal.reputation
  local goal
  if type(saved) == "number" and saved > state.standing then goal = saved end
  if not goal and state.targets[1] then goal = state.targets[1].value end
  if not goal then goal = state.standing end

  state.goal = goal
  state.missing = math.max(0, goal - state.standing)
  state.gained = math.max(0, state.standing - state.min)
  state.span = math.max(1, state.max - state.min)

  for _, target in ipairs(state.targets) do
    if target.value == goal then state.goalLabel = target.label end
  end
  state.goalLabel = state.goalLabel or "Custom"

  if state.exalted and state.missing == 0 then
    state.text = "Exalted · maximum reputation"
  else
    state.text = string.format("%s / %s · %s",
      W.Comma(state.gained), W.Comma(state.goal - state.min), state.goalLabel)
  end
  return state
end

--------------------------------------------------------------------------------
-- Merchant's Favor
--------------------------------------------------------------------------------

function W.FavorAmount()
  local get = C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo
  if not get then return nil end
  local ok, info = pcall(get, W.FAVOR_CURRENCY)
  if not ok or type(info) ~= "table" then return nil end
  if type(info.quantity) ~= "number" then return nil end
  return info.quantity, info.iconFileID
end

function W.FavorState()
  local state = { kind = "favor", name = "Merchant's Favor", targets = {} }
  local amount, icon = W.FavorAmount()
  if type(amount) ~= "number" then
    state.text = "Favor balance unavailable"
    state.reason = "The client did not return the currency"
    return state
  end

  state.amount = amount
  state.icon = icon

  local nextGoal
  for _, entry in ipairs(W.FAVOR_LADDER) do
    if entry.value > amount then
      state.targets[#state.targets + 1] = { value = entry.value, label = entry.label }
      if not nextGoal then nextGoal = entry.value end
    end
  end

  local saved = W.db and W.db.goal and W.db.goal.favor
  local goal
  if type(saved) == "number" and saved > amount then goal = saved end
  goal = goal or nextGoal or W.FAVOR_LADDER[#W.FAVOR_LADDER].value

  state.goal = goal
  state.missing = math.max(0, goal - amount)
  state.gained = amount
  state.min = 0
  state.max = math.max(goal, amount)

  local label
  for _, entry in ipairs(W.FAVOR_LADDER) do
    if entry.value == goal then label = entry.label end
  end
  state.goalLabel = label or "target"

  state.text = string.format("%s / %s Favor", W.Comma(amount), W.Comma(goal))
  return state
end

--- The state that belongs to a tab key ("writs" or "crates").
function W.StateFor(kind)
  if kind == "crates" then return W.FavorState() end
  return W.ReputationState()
end

--- Sets the goal by absolute value; nil clears it back to the default.
function W.SetGoal(kind, value)
  if not W.db then return end
  W.db.goal = W.db.goal or {}
  if type(value) == "number" and value > 0 then
    W.db.goal[kind == "crates" and "favor" or "reputation"] = value
  else
    W.db.goal[kind == "crates" and "favor" or "reputation"] = nil
  end
end

--------------------------------------------------------------------------------
-- Showing the bar
--------------------------------------------------------------------------------

function W.RefreshFactionName()
  W.factionName = nil
  return W.FactionName()
end
