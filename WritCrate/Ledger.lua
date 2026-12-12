-- WritCrate: what has already been turned in.
--
-- The addon keeps its own history instead of relying on the client's
-- "quest completed" flag.  That flag is useless for repeatable turn-ins (it
-- says nothing about whether today's is done) and it is empty for anything
-- finished before the addon was installed.  Recording the turn-in ourselves
-- covers both cases: an exact count, the last time, and whether it has been
-- done since the daily reset.
local ADDON, W = ...

local Ledger = {}
W.Ledger = Ledger

local DAY = 86400

-- Quest id -> order, for the writs only.
local writByQuest = {}
local writQuestSet = {}

function W.BuildWritIndex()
  writByQuest, writQuestSet = {}, {}
  for _, order in ipairs(W.Orders.writs or {}) do
    writByQuest[order.questID] = order
    writQuestSet[order.questID] = true
  end
end

-- Cached for the current second: a refresh asks this once per row.
local dayStartCache, dayStartAt

--- Start of the current "quest day", from the client's own daily reset clock.
--- Returns 0 when the client cannot answer.
function Ledger:DayStart()
  local resetIn = GetQuestResetTime and GetQuestResetTime()
  if type(resetIn) ~= "number" then return 0 end
  local now = time()
  if dayStartAt == now and dayStartCache then return dayStartCache end
  dayStartCache, dayStartAt = now + resetIn - DAY, now
  return dayStartCache
end

function Ledger:Entries()
  W.db.turnedIn = W.db.turnedIn or {}
  return W.db.turnedIn
end

function Ledger:Get(id)
  if type(id) ~= "number" then return nil end
  return self:Entries()[id]
end

function Ledger:Count(id)
  local entry = self:Get(id)
  return entry and entry.count or 0
end

function Ledger:Last(id)
  local entry = self:Get(id)
  return entry and entry.last or nil
end

--- Has this been turned in since the last daily reset?
function Ledger:DoneToday(id)
  local last = self:Last(id)
  if not last then return false end
  local dayStart = self:DayStart()
  if dayStart <= 0 then return false end
  return last >= dayStart
end

--- Records one turn-in.  Called from QUEST_TURNED_IN.
function Ledger:Mark(id, at)
  if type(id) ~= "number" then return false end
  if not next(writQuestSet) then W.BuildWritIndex() end
  if not writQuestSet[id] then return false end
  local entries = self:Entries()
  local entry = entries[id]
  if not entry then
    entry = { count = 0 }
    entries[id] = entry
  end
  entry.count = (entry.count or 0) + 1
  entry.last = at or time()
  return true
end

--- Marks a writ as handed in without having seen the event, e.g. from the
--- right-click menu on a row.
function Ledger:MarkManual(id)
  return self:Mark(id)
end

function Ledger:Unmark(id)
  if type(id) ~= "number" then return end
  self:Entries()[id] = nil
end

function Ledger:ClearAll()
  W.db.turnedIn = {}
end

--- How many writs have a history entry.
function Ledger:EntryCount()
  local count = 0
  for _ in pairs(self:Entries()) do count = count + 1 end
  return count
end

--- How many writs in total have been recorded.
function Ledger:TotalWrits()
  local total = 0
  for _, entry in pairs(self:Entries()) do
    total = total + (entry.count or 0)
  end
  return total
end

--------------------------------------------------------------------------------
-- Is an order already done, under the current "hide" policy?
--------------------------------------------------------------------------------

--- mode: "today" (default), "ever", or "none".
function Ledger:IsDone(order, mode)
  if not order then return false end
  mode = mode or (W.db and W.db.hideDone) or "today"
  if mode == "none" then return false end

  local id = order.questID or order.id
  if self:DoneToday(id) then return true end
  if mode == "ever" then
    return self:Count(id) > 0 or W.IsQuestCompleted(id)
  end
  -- "today": a client flag means the client considers it done for good, so
  -- honour it too; it is the only signal for writs finished before install.
  return W.IsQuestCompleted(id)
end

--- Human readable status for a row or tooltip.
function Ledger:Status(id)
  local count = self:Count(id)
  if self:DoneToday(id) then
    return string.format("done today (%d× total)", count), "today"
  end
  if count > 0 then
    local last = self:Last(id)
    local ago = last and (time() - last) or 0
    local when
    if ago < 3600 then
      when = string.format("%d min ago", math.max(1, math.floor(ago / 60)))
    elseif ago < DAY then
      when = string.format("%d h ago", math.floor(ago / 3600))
    else
      when = string.format("%d days ago", math.floor(ago / DAY))
    end
    return string.format("%d× turned in, last %s", count, when), "before"
  end
  if W.IsQuestCompleted(id) then
    return "flagged complete by the client", "flagged"
  end
  return nil, "never"
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
W.Watch(events, "QUEST_TURNED_IN")
events:SetScript("OnEvent", function(_, event, questID)
  if event ~= "QUEST_TURNED_IN" or not W.db then return end
  if type(questID) ~= "number" then return end
  if not next(writQuestSet) then W.BuildWritIndex() end
  if W.Ledger:Mark(questID) then
    W.InvalidateCounts()
    if W.Refresh then W.Refresh() end
  end
end)
