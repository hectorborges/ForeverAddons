-- Run from CraftPlan under Lua 5.1. Exercise the real login and profession hooks.
local ns, frames, timers = {}, {}, {}
function CreateFrame()
    local f = { events={}, visible=false, scripts={}, children={} }
    function f:IsShown() return self.visible end
    function f:RegisterEvent(e) self.events[e]=true end
    function f:SetScript(e, cb) self.scripts[e]=cb end
    function f:HookScript(e, cb) self.scripts[e]=cb end
    function f:GetChildren() return unpack(self.children) end
    frames[#frames+1]=f
    return f
end
local function fire(event, arg)
    for _, f in ipairs(frames) do
        if f.events[event] then f.scripts.OnEvent(f,event,arg) end
    end
end
function hooksecurefunc(object, name, hook)
    local original=assert(object[name])
    object[name]=function(...)
        local result=original(...)
        hook(...)
        return result
    end
end
C_Timer={After=function(_,cb) timers[#timers+1]=cb end}
local function settle()
    for _=1,10 do
        if #timers==0 then return end
        local pending=timers
        timers={}
        for _,cb in ipairs(pending) do cb() end
    end
    error("refresh loop")
end
local lens, shot = 12622, 3920
local player, faction
UnitName=function() return player end
UnitFactionGroup=function() return faction end
GetRealmName=function() return "Example" end
GetTime=function() return 100 end
time=GetTime
SlashCmdList={}
local api={
    GetRecipeSchematic=function(id) return {recipeID=id, name=tostring(id)} end,
    OpenRecipe=function() end,
}
local mode=... or "fresh"
if mode=="fresh" then C_TradeSkillUI=api end
assert(loadfile("Core.lua"))("CraftPlan",ns)
assert(loadfile("Price.lua"))("CraftPlan",ns)
local displayed
ns.UI={Refresh=function() displayed=ns:SelectedRecipeID() end}
if mode=="returning" then
    CraftPlanDB={charState={["Friend-Example"]={recipe=lens}}, prices={
        Alliance={[42]={levels={{100,10}}, at=90,commodity=true}},
    }}
end
fire("ADDON_LOADED","CraftPlan")
player,faction="Friend","Alliance"
fire("PLAYER_LOGIN")
if mode=="returning" then
    assert(ns:SelectedRecipeID()==lens, "restore this character's recipe after identity becomes available")
    assert(ns.Price:UnitPrice(42)==100, "restore this faction's saved prices")
else
    assert(ns:SelectedRecipeID()==nil,"fresh install should start without a plan")
end
C_TradeSkillUI=api
local frame,page,form,preview=CreateFrame(),CreateFrame(),CreateFrame(),CreateFrame()
ProfessionsFrame=frame
frame.CraftingPage=page
page.SchematicForm=form
page.children={form,preview}
function form:Init(info) api.GetRecipeSchematic(info.recipeID,false); self.recipeInfo=info end
function form:GetRecipeInfo() return self.recipeInfo end
function preview:SetRecipeSchematic(schematic) end
fire("ADDON_LOADED","Blizzard_Professions")
frame.visible=true
frame.scripts.OnShow()
form:Init({recipeID=lens})
settle()
assert(ns:SelectedRecipeID()==lens,"follow the displayed recipe")
api.GetRecipeSchematic(shot,false) -- a delayed tooltip or tracker read
preview:SetRecipeSchematic({recipeID=shot})
settle()
assert(ns:SelectedRecipeID()==lens and ns:CharState().recipe==lens,"unrelated lookup replaced Green Lens")
form:Init({recipeID=shot})
settle()
assert(displayed==shot,"real selection changes still repaint")
ns:DB().pinned=lens
assert(ns:SelectedRecipeID()==lens)
ns:DB().pinned=nil
assert(ns:SelectedRecipeID()==shot)
frame.visible=false
if frame.scripts.OnHide then frame.scripts.OnHide() end
api.GetRecipeSchematic(lens,false)
assert(ns:SelectedRecipeID()==shot,"last selection survives closing professions")
api.OpenRecipe(lens)
settle()
assert(ns:SelectedRecipeID()==lens,"late-loaded explicit OpenRecipe hook")
-- A replacement crafting page may expose its selection on the page itself.
page.SchematicForm=nil
function page:SelectRecipe(info) self.selected = info end
fire("TRADE_SKILL_LIST_UPDATE")
frame.visible=true
page:SelectRecipe({recipeID=shot})
api.GetRecipeSchematic(lens,false)
settle()
assert(displayed==shot and ns:CharState().recipe==shot,"page selection works without a named form")
assert(loadfile("Bill.lua"))("CraftPlan", ns)
assert(loadfile("Salvage.lua"))("CraftPlan", ns)
ns:RememberPlan({ recipeID = lens, outputItemID = 10504, name = "Green Lens" })
api.GetRecipeSchematic = function() end
assert(ns.Salvage:OutputItemID() == nil, "unloaded new recipe must not target the previous output")
page:SelectRecipe({ recipeID = lens })
api.GetRecipeSchematic = function(id) return { recipeID = id, name = "Green Lens" } end
assert(ns.Salvage:OutputItemID() == 10504 and ns.Salvage:OutputItemID() == 10504,
    "a partial read must preserve the remembered output of the same recipe")
print(mode.." profile selection checks passed")
