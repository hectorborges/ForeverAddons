-- Run from CraftPlan with Lua 5.1: lua tests/schematic_build.lua
--
-- A recipe schematic saved on another client build is not trusted.  The
-- December 8 2026 hotfix changed the reagents of 191 recipes; a schematic read
-- before it would bill the new recipe with the old materials.
local ns = {}
local state = {}

ns.ClientBuild = function() return "71346" end
ns.CharState = function() return state end
ns.SelectedRecipeID = function() return 42 end
ns.IncludeBank = function() return false end
ns.CheckMail = function() return false end
ns.CountItem = function(_, itemID) return 0 end
ns.ItemName = function(itemID) return "Item " .. tostring(itemID) end
ns.DB = function() return {} end
ns.Mail = { Available = function(_, itemID) return 0 end }
ns.Incoming = { Outstanding = function(_, itemID) return 0 end }

assert(loadfile("Bill.lua"))("CraftPlan", ns)
local Bill = ns.Bill

-- 1. Saved by the previous build, client silent: nothing to bill.
state.schematic = {
    recipeID = 42, name = "Old Recipe", outputItemID = 50, numMade = 1,
    slots = { { itemIDs = { 1 }, quantity = 9 } }, build = "71309",
}
_C_TradeSkillUI = nil
C_TradeSkillUI = nil
assert(Bill:Fetch(42) == nil, "a schematic from another build is ignored")

-- 2. Saved by this build, client silent: the saved copy is the fallback.
state.schematic.build = "71346"
local saved = assert(Bill:Fetch(42), "a schematic from this build is kept")
assert(saved.slots[1].quantity == 9, "the saved reagent count is used")

-- 3. The live client always wins, whatever is saved.
state.schematic.build = "71309"
C_TradeSkillUI = {
    GetRecipeSchematic = function()
        return {
            name = "New Recipe", recipeID = 42, outputItemID = 50,
            reagentSlotSchematics = {
                { quantityRequired = 4, reagents = { { itemID = 1 } } },
            },
        }
    end,
}
Bill.cache = {}
local live = assert(Bill:Fetch(42), "the client answers")
assert(live.slots[1].quantity == 4, "the live reagent count wins over the old saved one")
assert(live.build == "71346", "and the new read is stamped with this build")

print("schematic build checks passed")
