-- Heavy Mithril Breastplate, using the quoted buyout and material prices.
local _, ns = ...
local s, ui = ns:Settings(), ns.UI
s.view, s.cut, s.salvager, s.salvagerBonus = "discover", 0.05, true, 0.5
ns.Catalog:Load()
ui:OnLogin()
local prices = {[7930]=8687, [11176]=1997, [11175]=17339, [11178]=9764}
for id, price in pairs(prices) do
    ns.Prices:Set(id, {low=price, complete=true, levels={{price=price,qty=1}}}, "scan")
end
local function selectBuy()
    ns.Model:Rebuild()
    return assert(ns.Model:RowByKey("buy:7930"))
end
local function near(v,n) assert(math.abs(v-n)<1e-6, tostring(v).." vs "..n) end
local row = selectBuy()
near(row.deGross,10419.3)
near(row.deNet,9898.335)
near(row.profit,1211.335)
assert(("%.2f"):format(row.margin*100)=="13.94")
ui:Show()
ui:SelectRow(row)
local title = ui.frame.detail.rightHeader:GetText()
assert(title:find("1g 4s 19c gross - 5% AH = 98s 98c net",1,true),title)
assert(ui.frame.headers.value.label:GetText()=="DE NET")
near(assert(ui.deal).profit,1211.335)
s.salvager=false
row = selectBuy()
near(row.deGross,7936.525)
near(row.profit,-1147.30125)
assert(not ns.Plan:Evaluate(row,ns.Plan:Select(row)))
ui:Hide()
s.salvager=true
selectBuy()

-- A completed browse followed by an empty search is still a priced book.
SetMockCommodity(991234,{})
assert(ns.Prices:Enqueue({991234},"replace",3210))
local driver=ns.Prices.driver
driver:GetScript("OnEvent")(driver,"COMMODITY_SEARCH_RESULTS_UPDATED",991234)
FlushMockTimers()
local msg=ui.frame.status:GetText()
assert(msg:find("3210 browse prices, 0/1 extra prices, 1 without buyouts",1,true),msg)
assert(ns.Prices:Enqueue({991234},"replace"))
FlushMockTimers()
msg=ui.frame.status:GetText()
assert(msg:find("search",1,true) and not msg:find("browse",1,true) and not msg:find("without buyouts",1,true),msg)

if not __SD_BUDDY_DIR then return "Breastplate EV and scan counts passed (standalone)" end
-- Exercise the actual companion files when both addons are installed.
local buddy={IsForever=true,L={["Disenchant results:"]="DE"}}
local link="|Hitem:7930:0|h[Heavy Mithril Breastplate]|h"
SetMockItem(link,{name="Heavy Mithril Breastplate",class=4,quality=2,itemLevel=46})
Enum.ItemQuality.Good=2
Enum.ItemQuality.Standard=1
HIGHLIGHT_FONT_COLOR_CODE="|cffffffff"
GetCoinTextureString=function(n) return tostring(n) end
Auctionator={API={v1={GetAuctionPriceByItemID=function(_,id) return prices[id] end}}}
local callbacks={}
Item={CreateFromItemID=function(_,id)
    return {
        ContinueOnItemLoad=function(_,cb) callbacks[#callbacks+1]=cb end,
        GetItemName=function() return tostring(id) end,
        GetItemIcon=function() return 1 end,
        GetItemQualityColor=function() return {hex="|cffffffff"} end,
    }
end}
for _,file in ipairs({"Materials","PriceSources","GetTooltipLineData","AddDisenchantInfo","DisenchantResults/Uncommon"}) do
    assert(loadfile(__SD_BUDDY_DIR.."/"..file..".lua"))("DisenchantBuddy",buddy)
end
local function show()
    local lines={}
    local tip={
        AddLine=function(_,text) lines[text]=true end,
        AddDoubleLine=function(_,left,right)
            lines[left:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r","")]=right
        end,
        Show=function() end,
    }
    buddy.AddDisenchantInfo(tip,link)
    for i=#callbacks,1,-1 do callbacks[i]() end
    callbacks={}
    return lines
end
local lines=show()
assert(lines["Base DE (gross)"]:find("79s 37c",1,true))
assert(lines["Arcane Salvager 50% (gross)"]:find("1g 4s 19c",1,true))
assert(lines["Salvager net after 5% AH"]:find("98s 98c",1,true))
assert(not lines["Salvage Deals net (check prices)"])
prices[11175]=16000
assert(show()["Salvage Deals net (check prices)"]:find("98s 98c",1,true))
prices[11175]=nil
assert(not show()["Salvager net after 5% AH"])
prices[11175]=17339
s.salvager=false
selectBuy()
assert(show()["Base net after 5% AH"]:find("75s 40c",1,true))
s.cut,s.salvager,s.salvagerBonus=0,true,0.25
selectBuy()
lines=show()
assert(lines["Arcane Salvager 25% (gross)"]==lines["Salvager net after 0% AH"])
assert(not lines["Salvage Deals net (check prices)"])
SalvageDealsAPI=nil
assert(show()["Salvager net after 5% AH"]:find("98s 98c",1,true))
DisenchantBuddy_Profile={ShowAveragePrice=false}
assert(not show()["Base DE (gross)"])
return "Breastplate, scan counts and Disenchant Buddy gross/net comparison passed"
