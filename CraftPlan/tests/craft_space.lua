-- Exercise the public mail planner with realistic occupied and empty bag slots.
local ns = {}
SlashCmdList = {}
function CreateFrame() return {SetScript = function() end} end
function GetTime() return 10 end
time = GetTime
for _, module in ipairs({"Core", "Bill", "Mail"}) do assert(loadfile(module .. ".lua"))("CraftPlan", ns) end
function ns:SelectedRecipeID() return 12622 end
NUM_BAG_SLOTS, Enum = 4, {BagIndex = {ReagentBag = 5}}
local recipe, bags, bagSizes, freeReports, stackSizes
local source = 10504
local function setup(requirements, stock, free, made)
    recipe = {name = "Green Lens", outputItemID = source, quantityMin = made or 1, reagentSlotSchematics = {}}
    for _, row in ipairs(requirements) do
        table.insert(recipe.reagentSlotSchematics, {quantityRequired = row[2], reagents = {{itemID = row[1]}}})
    end
    bags, bagSizes, freeReports = stock, {}, {}
    for id, data in pairs(stock) do
        bagSizes[id] = #data + (free[id] or 0)
        freeReports[id] = free[id] or 0
    end
    ns.Bill:Clear()
end
C_TradeSkillUI = {GetRecipeSchematic = function() return recipe end}
C_Container = {
    GetContainerNumSlots = function(bag) return bagSizes[bag] or 0 end,
    GetContainerNumFreeSlots = function(bag) return freeReports[bag] or 0, 0 end,
    GetContainerItemInfo = function(bag, slot)
        local row = bags[bag] and bags[bag][slot]
        if row then return {itemID = row[1], stackCount = row[2]} end
    end,
}
stackSizes = {[source] = 1}
C_Item = {GetItemMaxStackSizeByID = function(id) return stackSizes[id] or 20 end}
local function fit(expected, label)
    local batch, facts = ns.Mail:FitCrafts(999)
    local actual = batch and batch.crafts or 0
    assert(actual == expected, ("%s: expected %d crafts, got %d"):format(label, expected, actual))
    if batch then assert(ns.Mail:SlotForecast(ns.Mail:BuildPlan(actual)).allFits, label) end
    return facts
end
-- Counts from the reported inventory. There are only seven ordinary empty
-- slots. The client can report 26 more in a reagent bag with a zero family.
local ingredients = {{4304,8,252}, {1529,3,93}, {7909,3,95}, {10286,2,68}, {8153,2,68}}
local fullStacks = {}
for _, row in ipairs(ingredients) do
    for i = 1, math.ceil(12 * row[2] / 20) do fullStacks[#fullStacks+1] = {row[1],20} end
end
setup(ingredients, {[0]=fullStacks}, {[0]=8})
for crafts = 1, 12 do
    local expected = 0
    for _, row in ipairs(ingredients) do expected = expected + math.floor(crafts * row[2] / 20) end
    local forecast = ns.Mail:SlotForecast(ns.Mail:BuildPlan(crafts))
    assert(forecast.releasedSlots == expected, ("craft %d: expected %d ordinary stacks emptied, got %d")
        :format(crafts, expected, forecast.releasedSlots))
end
-- Alternating between two ranks can leave one partial stack per rank.
-- At 43 units consumed from full 10-unit stacks, at least three are empty.
stackSizes[90101], stackSizes[90102] = 10, 10
local ranks = {}
for i = 1, 3 do
    ranks[#ranks+1] = {90101,10}
    ranks[#ranks+1] = {90102,10}
end
setup({{90101,1}}, {[0]=ranks}, {[0]=50})
recipe.reagentSlotSchematics[1].reagents[2] = {itemID=90102}
local rankFit = ns.Mail:SlotForecast(ns.Mail:BuildPlan(43))
assert(rankFit.releasedSlots == 3, "mixed 10-unit stacks release at least three slots after 43 units")
local stock = {[0] = {}, [1] = {}, [5] = {}}
for _, ingredient in ipairs(ingredients) do
    local remaining = ingredient[3]
    while remaining > 0 do
        local bag = #stock[5] < 6 and 5 or (#stock[0] < 9 and 0 or 1)
        local amount = math.min(20, remaining)
        table.insert(stock[bag], {ingredient[1], amount})
        remaining = remaining - amount
    end
end
setup(ingredients, stock, {[0]=7,[5]=26})
local facts = fit(8, "separate reagent bag and finished gear")
assert(facts.maxCrafts == 31 and facts.free == 7, "ingredient cap and general space are distinct")
-- A 26-slot profession bag can occupy a regular equipment position.
bags[3], bags[5] = bags[5], nil
bagSizes[3], bagSizes[5], freeReports[3], freeReports[5] = bagSizes[5], 0, 26, 0
C_Container.ContainerIDToInventoryID = function(bag) return 19 + bag end
GetInventoryItemID = function(_, slot) if slot == 22 then return 99999 end end
C_Item.GetItemInfoInstant = function(id)
    if id == 99999 then return id, "Container", "Herb Bag", "INVTYPE_BAG", 1, 1, 2 end
    if id == source then return id, "Armor", "Cloth", "INVTYPE_HEAD", 1, 4, 1 end
end
fit(8, "equipped specialty bag with zero family report")

-- The free-slot total itself can be stale just after collecting mail.
freeReports[0] = 16
fit(8, "occupied ordinary slots are unavailable")
-- Gear with different random properties cannot share a stack by base item ID.
C_Item.GetItemInfoInstant = function(id)
    if id == source then return id, "Armor", "Cloth", "INVTYPE_HEAD", 1, 4, 1 end
end
local lens = source
source, stock[0][1] = 60504, {60504,1}
stackSizes[source] = 20
setup(ingredients, {[0]=stock[0], [1]=stock[1], [5]=stock[3]}, {[0]=7,[5]=26})
fit(8, "equipment outputs are separate even with a coarse base-item stack limit")
source, C_Item.GetItemInfoInstant = lens, nil

-- A craft producing multiple items can need space before it empties its inputs.
setup({{4304,3}}, {[0]={{4304,1},{4304,1},{4304,1}}}, {[0]=2}, 3)
fit(0, "three nonstacking outputs cannot start with two empty slots")
recipe.quantityMin, recipe.quantityMax = 1, 3
C_TradeSkillUI.GetRecipeNumItemsProduced = function() return 1, 1 end
ns.Bill:Clear()
fit(0, "a minimum-yield API response cannot erase the schematic upper yield")
C_TradeSkillUI.GetRecipeNumItemsProduced = nil
-- Six separate one-unit stacks do guarantee six releases, regardless of order.
setup({{4304,1}}, {[0]={{4304,1},{4304,1},{4304,1},{4304,1},{4304,1},{4304,1}}}, {[0]=2})
fit(6, "genuinely reusable slots increase the batch")

-- The last Wildvine attachment opens a new stack. All five requirements and
-- their ordinary partial stacks match a Green Lens batch, with 21 ordinary
-- slots still empty after picking up that attachment in the reagent bag.
local mail = ns.Mail
local function attachment(id, count)
    return {count=count, stacks={{itemID=id, count=count, index=1, slot=1}}}
end
local materials = {}
for _, ingredient in ipairs(ingredients) do materials[ingredient[1]] = true end
C_Item.GetItemInfo = function(id)
    return "item", nil,nil,nil,nil,nil,nil,20,nil,nil,nil,nil,nil,nil,nil,nil, materials[id] or false
end
local layout = {[0]={}, [1]={}, [2]={}, [4]={}, [5]={}}
local empty = {[0]=6, [1]=4, [2]=3, [4]=8, [5]=14}
local ordinaryBag = 0
for _, row in ipairs(ingredients) do
    local units = row[1] == 8153 and 26 or row[3]
    while units > 0 do
        if #layout[ordinaryBag] == 10 then ordinaryBag = ordinaryBag + 1 end
        table.insert(layout[ordinaryBag], {row[1], math.min(20, units)})
        units = units - 20
    end
end
setup(ingredients, layout, empty)
mail.items, mail.lastScan = {[8153]=attachment(8153,20)}, GetTime()
fit(23, "14-slot reagent bag accepts the incoming Wildvine stack")
local forecast = mail:SlotForecast(mail:BuildPlan(20))
assert(forecast.pull == 0 and forecast.specialtyPull == 1 and forecast.freeAfter == 21)
assert(forecast.reagentFree == 14 and forecast.reagentCapacity == 14)
assert(forecast.ordinaryAfterCraft > 1 and mail:SlotForecast(mail:BuildPlan(23)).allFits)
-- Some clients expose the actual free-slot list before updating the total.
freeReports[0] = 4
C_Container.GetContainerFreeSlots = function(bag)
    if bag == 0 then return {11,12,13,14,15,16} end
end
fit(23, "free-slot list reconciles a low backpack count")
C_Container.GetContainerFreeSlots = nil
-- Once collected, the projection must agree with the actual occupied slots.
local last = layout[ordinaryBag]
last[#last][2] = 20
layout[5], empty[5] = {{8153,6}}, 13
setup(ingredients, layout, empty)
mail.items = {}
fit(23, "gear capacity after pickup with 21 ordinary slots and extra reagents")
-- A nearly empty stack layout can support more than 20 from the same 21
-- ordinary slots. Here consuming leather guarantees space before cast 21.
layout = {[0]={},[1]={},[2]={},[3]={},[4]={},[5]={}}
for i = 1, 24 do
    table.insert(layout[i <= 12 and 0 or 1], {4304, 8})
end
for _, row in ipairs(ingredients) do
    if row[1] ~= 4304 then
        local units = row[2] * 24
        while units > 0 do
            local bag = #layout[5] < 14 and 5 or 2
            table.insert(layout[bag], {row[1], math.min(20, units)})
            units = units - 20
        end
    end
end
-- Split six leather stacks to exercise the same forecast with partial stacks.
for i = 1, 6 do
    layout[0][i][2] = 4
    table.insert(layout[2], {4304,4})
end
setup(ingredients, layout, {[0]=4,[1]=4,[3]=7,[4]=6})
fit(24, "earlier ordinary stack releases allow 24 lenses from 21 empty slots")

-- Different characters have different size bags and profession restrictions.
local wildvine, jade = 8153, 1529
local families = {[wildvine]=32, [jade]=512, [90001]=32}
C_Item.GetItemFamily = function(id) return families[id] end
C_Item.GetItemInfoInstant = function(id)
    if id == 90001 then return id, "Container", "Herb Bag", "INVTYPE_BAG", 1, 1, 2 end
end
GetInventoryItemID = function(_, slot) if slot == 22 then return 90001 end end
local function newStacks(ordinary, special)
    local f = mail:SlotForecast(mail:BuildPlan(3))
    assert(f.pull == ordinary and f.specialtyPull == special,
        ("expected ordinary/specialty %d/%d got %d/%d"):format(ordinary, special, f.pull, f.specialtyPull))
    return f
end
setup({{wildvine,1},{jade,1}}, {[0]={}, [3]={}}, {[0]=5, [3]=12})
mail.items = {[wildvine]=attachment(wildvine,20), [jade]=attachment(jade,20)}
newStacks(1, 1) -- Wildvine fits the herb bag, Jade needs ordinary space.
source, stackSizes[90001] = 90001, 1
setup({{wildvine,1},{jade,1}}, {[0]={}, [3]={}}, {[0]=5, [3]=12})
fit(3, "a crafted herb bag cannot go inside another herb bag")
source = lens
setup({{wildvine,1},{jade,1}}, {[0]={}, [3]={}, [5]={}}, {[0]=5, [3]=12, [5]=1})
newStacks(0, 2) -- Use the herb pouch and the last universal reagent slot.
setup({{wildvine,1},{jade,1}}, {[0]={}, [5]={}}, {[0]=5, [5]=1})
newStacks(1, 1) -- Two ingredients cannot both claim the one remaining slot.
setup({{wildvine,6},{jade,1}}, {[0]={}, [5]={{wildvine,16}}}, {[0]=5, [5]=0})
mail.items[wildvine] = attachment(wildvine,4)
assert(newStacks(1, 0).takes == 2) -- A full pouch can still absorb a matching partial stack.
-- Reagent bags in regular slots still have their own limits when the bag
-- family is zero. Known contents also establish eligibility during login.
C_Item.GetItemInfoInstant = function(id)
    if id == 90001 then return id, "Container", "Reagent Bag", "INVTYPE_BAG", 1, 1, 11 end
end
setup({{wildvine,1},{jade,1}}, {[0]={},[3]={}}, {[0]=5,[3]=8})
assert(newStacks(0, 2).reagentCapacity == 8)
local info = C_Item.GetItemInfo
C_Item.GetItemInfo = function() end
setup({{wildvine,9},{jade,1}}, {[0]={}, [5]={{wildvine,20}}}, {[0]=5,[5]=13})
newStacks(1, 1) -- Only Wildvine has been seen in this pouch.
C_Item.GetItemInfo = info

-- A carried reagent bag can have a separate index even with a stale legacy
-- count. The intervening bank containers must never contribute empty slots.
Enum.BagIndex.ReagentBag, NUM_TOTAL_EQUIPPED_BAG_SLOTS = 9, 4
setup({{wildvine,1},{jade,1}}, {[0]={}, [6]={}, [9]={}}, {[0]=5,[6]=30,[9]=14})
local separate = newStacks(0, 2)
assert(separate.reagentCapacity == 14 and separate.free == 5)
Enum.BagIndex.ReagentBag, NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5, nil

-- Compatible crafted materials can occupy and reuse reagent slots. The
-- cast that opens a slot must first put its product somewhere physical.
source, materials[80001], stackSizes[80001] = 80001, true, 1
mail.items = {}
setup({{jade,1}}, {[0]={}, [5]={{jade,1},{jade,1},{jade,1}}}, {[0]=1, [5]=1})
fit(3, "finished reagents reuse emptied reagent bag slots")
setup({{jade,1}}, {[0]={}, [5]={{jade,1}}}, {[0]=1, [5]=0})
fit(0, "a newly empty reagent slot cannot move a finished item out of the ordinary spare")
source = lens

-- Enumerate every possible remaining stack layout for small batches. Check
-- space for the next cast as well as the spare in every completed state.
math.randomseed(7321)
for trial = 1, 120 do
    local stacks, initial, total = {}, {}, 0
    local free = math.random(1, 6)
    local per, made = math.random(1, 3), math.random(1, 3)
    source = 20000 + trial
    local outputSize = math.random(1, 4)
    stackSizes[source] = outputSize
    local heldOutput = math.random(0, outputSize)
    for i = 1, math.random(1, 4) do
        local n = math.random(1, 4)
        initial[i] = n
        stacks[#stacks+1] = {4304,n}
        total = total + n
    end
    if heldOutput > 0 then stacks[#stacks+1] = {source,heldOutput} end
    setup({{4304,per}}, {[0]=stacks}, {[0]=free}, made)
    local mostOccupied = {}
    -- Enumerate all stack orders, exhausting each selected stack before the next.
    local function layouts(used, remaining, occupied)
        mostOccupied[remaining] = math.max(mostOccupied[remaining] or 0, occupied)
        for i, count in ipairs(initial) do
            if not used[i] then
                for spent = 1, count-1 do
                    local left = remaining - spent
                    mostOccupied[left] = math.max(mostOccupied[left] or 0, occupied)
                end
                used[i] = true
                layouts(used, remaining-count, occupied-1)
                used[i] = nil
            end
        end
    end
    layouts({}, total, #initial)
    local expected = 0
    for n = 1, math.floor(total/per) do
        local used = math.ceil((heldOutput+n*made)/outputSize) - math.ceil(heldOutput/outputSize)
        local before = used + mostOccupied[total-(n-1)*per] - #initial
        local after = used + mostOccupied[total-n*per] - #initial
        if before > free or after >= free then break end
        expected = n
    end
    fit(expected, "enumerated stack layouts " .. trial)
end
print("Green Lens, cast-time space, and 120 exhaustive stack-layout comparisons passed")
