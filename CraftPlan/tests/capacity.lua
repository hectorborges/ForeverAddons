-- Run from CraftPlan with Lua 5.1.
local ns = {}
function CreateFrame() return { SetScript = function() end } end
SlashCmdList = {}
GetTime = function() return 0 end
time = function() return 10 end
assert(loadfile("Core.lua"))("CraftPlan", ns)
assert(loadfile("Bill.lua"))("CraftPlan", ns)
assert(loadfile("Mail.lua"))("CraftPlan", ns)
local recipe = {name = "Batch", outputItemID = 20, quantityMin = 1, quantityMax = 1,
    reagentSlotSchematics = {{ quantityRequired = 1, reagents = {{itemID = 10}} }}}
C_TradeSkillUI = {GetRecipeSchematic = function() return recipe end}
function ns:SelectedRecipeID() return 42 end
local mail = ns.Mail
local free, held, outputSize = 4, 0, 1
C_Container = {
    GetContainerNumFreeSlots = function(bag) return bag == 0 and free or 0, 0 end,
    GetContainerNumSlots = function(bag) return bag == 0 and (free + (held > 0 and 1 or 0)) or 0 end,
    GetContainerItemInfo = function(bag, slot)
        if bag == 0 and slot == 1 and held > 0 then return {itemID=10, stackCount=held} end
    end,
}
C_Item = {
    GetItemCount = function(id, bank, uses, reagentBank)
        if id ~= 10 then return 0 end
        return held + (reagentBank and 100 or 0)
    end,
    GetItemInfo = function(id)
        return "item", nil,nil,nil,nil,nil,nil, id == 20 and outputSize or 20
    end,
}
ItemUtil = {GetCraftingReagentCount=function() return held+100 end}
assert(ns:CountItem(10,false)==0, "bag-only count leaked bank stock")
mail.items = {[10] = {count=20, stacks={{count=20,index=1,slot=0}}}}
local function fit(expected)
    local v = mail:FitCrafts(999)
    assert((v and v.crafts or 0)==expected, ("max expected %d got %s"):format(expected, v and v.crafts or "nil"))
    if v then assert(mail:SlotForecast(mail:BuildPlan(expected)).allFits) end
end
fit(2) -- one incoming reagent stack, two gear pieces, one spare slot
held, free = 2, 2
fit(1) -- accessible stored units can be spent before a bag stack
ItemUtil = nil
C_Item.GetItemCount = function(id) return id == 10 and held or 0 end
fit(2) -- both held reagents consumed and their slot released on the last craft
free, held = 1, 0
fit(0)
free = 11
recipe.quantityMin, recipe.quantityMax = 2, 3
ns.Bill:Clear()
assert(ns.Bill:Build(42, 5).outputCount == 10, "schematic yield lost")
fit(3) -- reserve space for the upper yield
recipe.reagentSlotSchematics[2] = {quantityRequired=2, reagents={{currencyID=9}}}
C_CurrencyInfo = {GetCurrencyInfo=function() return {quantity=3} end}
ns.Bill:Clear()
fit(1)

-- Three, two and two units are available as whole stacks. Greedy takes
-- three plus two. Taking two plus two frees the reagent slot on the last
-- craft and leaves room for all four pieces of gear.
recipe.reagentSlotSchematics[2] = nil
recipe.quantityMin, recipe.quantityMax = 1, 1
ns.Bill:Clear()
held, free = 0, 5
mail.items[10] = {count=7,stacks={{count=3,index=1,slot=0},{count=2,index=2,slot=0},{count=2,index=3,slot=0}}}
fit(4)
assert(mail:BuildPlan(4).rows[1].taken==4)
-- Repeated currency slots draw from one balance.
local currencySlot = {quantityRequired=2, reagents={{currencyID=9}}}
recipe.reagentSlotSchematics[2], recipe.reagentSlotSchematics[3] = currencySlot, currencySlot
ns.Bill:Clear()
fit(0)


-- Four stacks of 20 are spent four units per craft. With one more incoming
-- stack, 18 slots remain. One leather stack empties every five crafts.
local oldCount, oldSlots, oldItem = C_Item.GetItemCount, C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo
local function inventory(bags, bank)
    C_Container.GetContainerNumSlots = function(bag) return #(bags[bag] or {}) + (bag == 0 and free or 0) end
    C_Container.GetContainerItemInfo = function(bag, slot)
        local stack = bags[bag] and bags[bag][slot]
        if stack then return {itemID=stack[1], stackCount=stack[2]} end
    end
    C_Item.GetItemCount = function(id)
        local qty = bank and bank[id] or 0
        for _, bag in pairs(bags) do
            for _, stack in ipairs(bag) do
                if stack[1]==id then qty = qty + stack[2] end
            end
        end
        return qty
    end
end
recipe.reagentSlotSchematics = {
    {quantityRequired=4,reagents={{itemID=10}}},
    {quantityRequired=1,reagents={{itemID=11}}}
}
ns.Bill:Clear()
mail.items = {[11]={count=20,stacks={{count=20,index=1,slot=0}}}}
free = 19
inventory({[0]={{10,20},{10,20},{10,20},{10,20}}})
fit(20)
local forecast = mail:SlotForecast(mail:BuildPlan(20))
assert(forecast.pull==1 and forecast.freeAfter==18 and forecast.total==18 and forecast.releasedSlots==5)
free = 21
fit(20)
-- The same five stacks can all arrive from the mailbox.
inventory({})
free = 23
mail.items[10] = {count=80, stacks={}}
for i=1,4 do mail.items[10].stacks[i]={count=20,index=i+1,slot=0} end
fit(20)
forecast = mail:SlotForecast(mail:BuildPlan(20))
assert(forecast.pull==5 and forecast.freeAfter==18 and forecast.total==22 and forecast.releasedSlots==5)
free = 25
fit(20)
-- The last craft empties two stacks. One less free slot leaves enough
-- room at the end but fails at craft 19, so 20 must be rejected.
free = 21
assert(not mail:SlotForecast(mail:BuildPlan(20)).allFits)
mail.items[10] = nil
-- The full and partial stacks can all stay occupied at this batch size.
inventory({[0]={{10,1},{10,20},{10,20}}})
free = 5
fit(3)
-- Off-bag units and materials in a specialty bag cannot release general slots.
inventory({[0]={{10,20},{10,20}}, [1]={{10,20}}}, {[10]=20})
local oldFree = C_Container.GetContainerNumFreeSlots
C_Container.GetContainerNumFreeSlots = function(bag) return bag==0 and free or 0, bag==1 and 32 or 0 end
free = 12
fit(10) -- specialty and stored units can be spent before general slots are freed
C_Container.GetContainerNumFreeSlots = oldFree
C_Item.GetItemCount, C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = oldCount,oldSlots,oldItem

-- Compare the button to an exhaustive whole-attachment search for small bags.
recipe.reagentSlotSchematics[2], recipe.reagentSlotSchematics[3] = nil, nil
math.randomseed(1729)
for trial = 1, 150 do
    local per = math.random(1, 4)
    recipe.reagentSlotSchematics[1].quantityRequired = per
    ns.Bill:Clear()
    free, held = math.random(1, 8), math.random(0, 9)
    local stacks, total = {}, 0
    for i = 1, math.random(1, 7) do
        local count = math.random(1, 9)
        total = total + count
        stacks[i] = {count=count, index=i, slot=0}
    end
    mail.items[10] = {count=total, stacks=stacks}
    local expected = 0
    for mask = 0, 2^#stacks-1 do
        local picked = 0
        for i, stack in ipairs(stacks) do
            if math.floor(mask / 2^(i-1)) % 2 == 1 then picked = picked + stack.count end
        end
        local stock = held + picked
        local reagentSlots = math.ceil(stock / 20)
        local newSlots = reagentSlots - math.ceil(held / 20)
        if newSlots < free then
            for n = 1, math.floor(stock / per) do
                -- A packed pull consumes full stacks first and leaves the partial stack last.
                local stillOccupied = math.min(stock - n * per, reagentSlots - math.floor(n * per / 20))
                local before = math.min(stock - (n-1) * per, reagentSlots - math.floor((n-1) * per / 20))
                if n + before - math.ceil(held / 20) > free then break end
                if n + stillOccupied - math.ceil(held / 20) >= free then break end
                expected = math.max(expected, n)
            end
        end
    end
    fit(expected)
end
-- A separate reagent bag need not be adjacent to the last equipped bag.
Enum = {BagIndex = {ReagentBag = 8}}
NUM_BAG_SLOTS = 4
free = 4
C_Container.GetContainerNumFreeSlots = function(bag)
    if bag == 8 then return 10, 32 end
    if bag > 4 then return 40, 0 end -- bank bags
    return bag == 0 and 4 or 0, 0
end
assert(mail:FreeSlots()==4, "bank or specialty slots added to general space")

-- Independent inventory boundary: twenty complete sets of reagents are in
-- carried slots even while the profession-wide count cache answers zero.
NUM_BAG_SLOTS, Enum = 4, nil
recipe.outputItemID, recipe.quantityMin, recipe.quantityMax = 10504, 1, 1
recipe.reagentSlotSchematics = { { quantityRequired=4, reagents={{itemID=4304}} },
    { quantityRequired=2, reagents={{itemID=7909}} } }
ns.Bill:Clear()
mail.items, free = {}, 25
local carried = { [0]={{4304,20},{4304,20},{4304,20},{4304,20},{7909,20},{7909,20}} }
inventory(carried)
C_Item.GetItemCount = function() return 0 end
C_Container.GetContainerNumFreeSlots = function(bag) return bag == 0 and free or 0, 0 end
fit(20)
C_Item.GetItemCount = function(_, bank) return bank and 80 or 0 end
ns:DB().includeBank = true
inventory({[0]={{4304,20},{7909,20}}})
C_Item.GetItemCount = function(_, bank) return bank and 80 or 0 end
fit(5) -- stored reagents are unavailable at the mailbox

-- On another client the namespace exists but is still cold. The legacy
-- container API can identify the stack by its numeric ID without a link.
GetContainerNumSlots = function(bag) return bag==0 and 31 or 0 end
GetContainerItemInfo = function(bag, slot)
    local row = carried[bag] and carried[bag][slot]
    if row then return 999, row[2], nil, nil, nil, nil, nil, nil, nil, row[1] end
end
GetContainerNumFreeSlots = function(bag) return bag==0 and 25 or 0, 0 end
C_Container = { GetContainerNumSlots=function() return nil end,
    GetContainerItemInfo=function() end, GetContainerNumFreeSlots=function() end }
fit(20)

-- A warm stack-size-by-ID lookup can already answer on a fresh install
-- before full item info becomes available. Ten outputs fit in one new slot.
recipe.outputItemID = 70123
recipe.reagentSlotSchematics = {{quantityRequired=1, reagents={{itemID=4304}}}}
ns.Bill:Clear()
inventory({[0]={{4304,20}}})
C_Container.GetContainerNumFreeSlots = function(bag) return bag == 0 and 2 or 0, 0 end
C_Item.GetItemInfo = function() end
C_Item.GetItemMaxStackSizeByID = function(id) return id == 70123 and 10 or 20 end
GetContainerNumFreeSlots, GetContainerItemInfo, GetContainerNumSlots = nil, nil, nil
fit(10) -- craft 11 needs another output slot before the reagent stack empties
-- If the client is still resolving the output, do not promise room for
-- twenty unstackable items just because the schematic omitted the item ID.
function ns:SelectedRecipeID() return 43 end
recipe.outputItemID = nil
ns.Bill:Clear()
local unknown, details = mail:FitCrafts(999)
assert(unknown and unknown.crafts == 1 and details.incomplete, "unknown output needs conservative space")
C_TradeSkillUI.GetRecipeItemLink = function() return "item:70123" end
fit(10)
print("capacity checks and 150 exhaustive packing comparisons passed")
