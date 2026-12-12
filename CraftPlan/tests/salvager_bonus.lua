-- Run from CraftPlan with Lua 5.1: lua tests/salvager_bonus.lua
--
-- The Arcane Salvager's buff, on the disenchant estimate the profit is built
-- from: greens only, dust and essence only, and only the published table.

local function eq(actual, expected, label)
    assert(actual == expected, ("%s: expected %s, got %s"):format(
        label, tostring(expected), tostring(actual)))
end

local function near(actual, expected, label)
    assert(type(actual) == "number" and math.abs(actual - expected) < 1e-9,
        ("%s: expected %s, got %s"):format(label, tostring(expected), tostring(actual)))
end

local database = { salvager = true, salvagerBonus = 0.5 }
local measured
local ns = {
    DB = function() return database end,
    Salvager = function() return database.salvager ~= false end,
    SalvagerBonus = function() return database.salvagerBonus or 0.5 end,
}

function GetItemInfo(id)
    -- A green and a blue armour item in the same 16-20 bracket, so the only
    -- difference between them is quality.
    if id == 502 then return "Green armor", "item:502", 2, 17, 1, "Armor", "", 1, "", 1, 0, 4, 0 end
    if id == 501 then return "Blue armor", "item:501", 3, 17, 1, "Armor", "", 1, "", 1, 0, 4, 0 end
end

assert(loadfile("Disenchant.lua"))("CraftPlan", ns)
local de = ns.Disenchant

local function estimate(id)
    return assert(de:Estimate(id))
end

local DUST, ESSENCE, SHARD = 10940, 10939, 10978

--------------------------------------------------------------------------------
-- The plain table first
--------------------------------------------------------------------------------

database.salvager = false
de:Invalidate()
local plain = estimate(502)
eq(plain.salvageBoosted, false, "a green item without the buff is not marked")
near(plain.perItem[DUST], 1.875, "plain dust per disenchant")
near(plain.perItem[ESSENCE], 0.3, "plain essence per disenchant")
near(plain.perItem[SHARD], 0.05, "plain shard per disenchant")

--------------------------------------------------------------------------------
-- With the buff on
--------------------------------------------------------------------------------

database.salvager = true
de:Invalidate()
local boosted = estimate(502)
eq(boosted.salvageBoosted, true, "a green item with the buff says so")
near(boosted.salvagerBonus, 0.5, "and carries the chance used")

near(boosted.perItem[DUST] - plain.perItem[DUST], 0.375,
    "75% dust chance adds 0.375 per disenchant")
near(boosted.perItem[DUST], 2.25, "boosted dust per disenchant")

near(boosted.perItem[ESSENCE] - plain.perItem[ESSENCE], 0.1,
    "20% essence chance adds 0.100 per disenchant")
near(boosted.perItem[ESSENCE], 0.4, "boosted essence per disenchant")

near(boosted.perItem[SHARD], plain.perItem[SHARD], "shards are not boosted")

-- The displayed rows have to agree with the per-item map the profit uses.
local dustRow
for _, row in ipairs(boosted.rows or {}) do
    if row.itemID == DUST then dustRow = row end
end
near(dustRow and dustRow.perItem, 2.25, "the dust row shows the boosted amount")

--------------------------------------------------------------------------------
-- The chance is a setting
--------------------------------------------------------------------------------

database.salvagerBonus = 0.25
de:Invalidate()
local quarter = estimate(502)
near(quarter.perItem[DUST] - plain.perItem[DUST], 0.75 * 0.25,
    "a 25% chance adds half as much dust")
database.salvagerBonus = 0.5
de:Invalidate()

--------------------------------------------------------------------------------
-- Blues and purples are untouched
--------------------------------------------------------------------------------

database.salvager = false
de:Invalidate()
local plainBlue = estimate(501)
database.salvager = true
de:Invalidate()
local boostedBlue = estimate(501)
eq(boostedBlue.salvageBoosted, false, "a blue item is never boosted")
near(boostedBlue.perItem[SHARD], plainBlue.perItem[SHARD], "and its shard is unchanged")
near(boostedBlue.perItem[DUST] or 0, plainBlue.perItem[DUST] or 0,
    "with no dust difference either")

--------------------------------------------------------------------------------
-- Measured results are what actually dropped, buff or not
--------------------------------------------------------------------------------

ns.Salvage = {
    AverageYield = function(_, id)
        if id == 502 then return { [DUST] = 4, [SHARD] = 0.1 }, 3 end
    end,
}
de:Invalidate()
local seen = estimate(502)
eq(seen.source, "measured", "the cast log wins over the table")
eq(seen.salvageBoosted, false, "and the buff is not added on top of it")
near(seen.perItem[DUST], 4, "the measured average is used as-is")

print("salvager_bonus.lua: all assertions passed")
