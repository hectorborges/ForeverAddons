-- More Info side panel and max-from-DE-value buttons.
local function eq(a,b)
    assert(a==b,tostring(a).." vs "..tostring(b).." / "..tostring(Q.note))
end
local function lot(id,u,q) return {auctionID=id,buyoutAmount=u,quantity=q or 1} end
local function current(id) fire("ITEM_SEARCH_RESULTS_UPDATED",ah.MakeItemKey(id or 7944)) end
local function run(cmd) SlashCmdList.QUICKBUY(cmd) end
local asked={}
local function lastAsked()
    local a=asked[#asked]
    assert(a,"Salvage Deals value was not requested")
    return a
end
local value={gross=12400,net=11780,complete=true,missing={},rows={}}
local sapi={
    version=1,
    Settings=function() return {cut=0.05,buySeconds=2,deSeconds=3} end,
    DisenchantValue=function(itemID,cut)
        asked[#asked+1]={itemID=itemID,cut=cut}
        return value,{itemID=itemID,source="table"},nil
    end,
    ItemName=function(id) return "Material "..tostring(id) end,
}
_G.SalvageDealsAPI=sapi
QuickBuyDB={visible=true}
fire("PLAYER_LOGIN");fire("AUCTION_HOUSE_SHOW")
click(Q.moreInfo)
assert(Q.infoFrame:IsShown())
eq(Q.infoRows.gold:GetText(),Q.coins(gold))
-- A cap and listings at 50s, 1g 10s and 1g 12s, with only 2g of gold.
gold=20000
items={lot(1,5000),lot(2,11000),lot(3,11200)}
run("7944");current()
assert(Q.book)
eq(Q.infoName:GetText(),"Dazzling Mithril Rapier")
eq(Q.infoRows.max:GetText(),"No limit")
eq(Q.infoRows.estimatedCount:GetText(),"0 bought")
eq(Q.infoRows.estimated:GetText(),"0g 00s 00c")
eq(Q.infoRows.canBuy:GetText(),"2")
eq(Q.infoRows.cost:GetText(),"1g 60s 00c")
eq(Q.infoRows.price:GetText(),"0g 50s 00c")
eq(Q.infoRows.value:GetText(),"1g 17s 80c")
eq(Q.infoRows.profit:GetText(),"+0g 67s 80c")
eq(Q.infoRows.margin:GetText(),"+136%")
-- Profit-based, not gross sale value: 6780c net profit, not 11780c gross.
eq(Q.infoRows.gph:GetText(),"488.16g/h")
eq(Q.infoRows.totalProfit:GetText(),"+0g 75s 60c")
eq(lastAsked().itemID,7944);eq(lastAsked().cut,0.05)
-- 10s and 5s below the Salvage Deals value, not fixed flat caps.
click(Q.max10);eq(Q.cap,10780);eq(Q.limit:GetText(),"1g 07s 80c")
eq(Q.infoRows.max:GetText(),"1g 07s 80c")
eq(Q.infoRows.canBuy:GetText(),"1")
eq(Q.infoRows.cost:GetText(),"0g 50s 00c")
eq(Q.infoRows.totalProfit:GetText(),"+0g 67s 80c")
click(Q.max5);eq(Q.cap,11280);eq(Q.limit:GetText(),"1g 12s 80c")
eq(Q.infoRows.canBuy:GetText(),"2")
eq(Q.infoRows.totalProfit:GetText(),"+0g 75s 60c")
-- Current gold changes the affordable count and the max-buy profit.
gold=100;fire("PLAYER_MONEY")
eq(Q.infoRows.gold:GetText(),"0g 01s 00c")
eq(Q.infoRows.canBuy:GetText(),"0")
eq(Q.infoRows.cost:GetText(),"0g 00s 00c")
eq(Q.infoRows.totalProfit:GetText(),"0g 00s 00c")
gold=20000;fire("PLAYER_MONEY")
-- Each submitted buy adds its actual cost to the running total.
local before=#bids
wheel();eq(#bids,before+1)
eq(Q.infoRows.estimatedCount:GetText(),"1 bought")
eq(Q.infoRows.estimated:GetText(),"+0g 67s 80c")
wheel();eq(#bids,before+2)
eq(Q.infoRows.estimatedCount:GetText(),"2 bought")
eq(Q.infoRows.estimated:GetText(),"+0g 75s 60c")
-- Refreshing the same search keeps the running total.
run("7944")
eq(Q.infoRows.estimatedCount:GetText(),"2 bought")
eq(Q.infoRows.estimated:GetText(),"+0g 75s 60c")
current()
-- Partial and missing DE values are marked and never used for a quick max.
value.complete=false;value.missing={4304}
fire("PLAYER_MONEY")
eq(Q.infoRows.value:GetText(),"~1g 17s 80c")
assert(Q.infoRows.profit:GetText():find("^~+"),"partial profit is marked")
assert(Q.infoRows.estimated:GetText():find("^~"),"partial running total is marked")
assert(Q.infoNote:GetText():find("Partial DE value",1,true))
local cap=Q.cap
click(Q.max10);eq(Q.cap,cap)
assert(Q.note:find("missing material prices",1,true))
_G.SalvageDealsAPI=nil
fire("PLAYER_MONEY")
eq(Q.infoRows.value:GetText(),"-")
eq(Q.infoRows.estimated:GetText(),"-")
assert(Q.infoNote:GetText():find("Salvage Deals needed",1,true))
click(Q.max10);eq(Q.cap,cap)
assert(Q.note:find("Salvage Deals is not active",1,true))
-- A different search starts a fresh running total.
_G.SalvageDealsAPI=sapi;value.complete=true;value.missing={}
run("8193")
eq(Q.infoRows.estimatedCount:GetText(),"0 bought")
eq(Q.infoRows.estimated:GetText(),"0g 00s 00c")
-- The side channel closes with the same button and with the main panel.
click(Q.moreInfo);assert(not Q.infoFrame:IsShown())
click(Q.moreInfo);assert(Q.infoFrame:IsShown())
Q.panel:Hide();assert(not Q.infoFrame:IsShown())
print("More Info panel, Salvage Deals value and quick max buttons passed")
