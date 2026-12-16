-- End-to-end selected batch, auction quotes and receipt accounting.
local _, ns = ...
local plan, buyer, prices, ui = ns.Plan, ns.Purchase, ns.Prices, ns.UI
local db = ns:Settings()
db.minMargin, db.autoScan = 0.05, false
local wallet, thread, cpROI, cpRisk = 1300000,405,0,10
function GetMoney() return wallet end
local function near(a,b) assert(a and math.abs(a-b)<1e-5, tostring(a).." vs "..b) end
local function listing(id,price,qty)
    local levels = type(price)=="table" and price or {{price=price,qty=qty or 5000}}
    prices:Set(id,{levels=levels,low=levels[1].price,complete=true},"scan")
end
local function click(button) button:GetScript("OnClick")(button) end
local function phase(id,expected)
    local selected,state = buyer:State(id)
    assert(selected==expected, tostring(selected).." expected "..expected.." "..(state and state.reason or ""))
    return state
end
local booked, tracked = 0,false
_G.CraftPlanPricing = {
    Limits=function() return cpROI,cpRisk,0,0 end,
    VendorPrice=function(id) if id==4291 then return thread,true,1 end end,
    BeginReceipt=function() assert(not tracked) tracked=true return true end,
    EndReceipt=function(ok,id,n,cost,planned)
        assert(tracked)
        tracked=false
        if ok then
            assert(id==4304 and n==1834 and cost==1052810 and planned==1050805)
            booked=booked+1
        end
    end
}
ns.Catalog:Load()
listing(11176,2194)
listing(11175,16999)
listing(11178,12000)
listing(4291,449)
listing(8193,9196,300)
-- Only a minimum plus total quantity is available on the first browse.
prices:Set(4304,{summary=true,low=200,levels={{price=200,qty=37289}},complete=true},"browse")
assert(prices:Depth(4304,1834)==nil)
assert(prices:Affordable(4304,600)==0)
ns.Model:Rebuild()
local function pants() return assert(ns.Model:Row(5685)) end
local row = pants()
assert(row.flags.summary and not row.costComplete)
ui:Show()
ui:SelectRow(row)
assert(not ui.deal)
buyer:Click(4304,14,row)
assert(not MockPurchases.quote)
click(ui.frame.detail.verify)
assert(prices:IsScanning() and prices:State().total==4, "Verify must search leather and the three DE outputs")
assert(LastMockSearch()==4304)
SetMockCommodity(4304,{{579,2000},{566,411}})
local driver=prices.driver
driver:GetScript("OnEvent")(driver,"COMMODITY_SEARCH_RESULTS_UPDATED",4304)
near(prices:Depth(4304,412),411*566+579)
prices:Cancel()
assert(not prices:IsScanning())
-- Exact first nine tiers plus the next one, sufficient for the wallet cap.
local function leather()
    local levels={}
    for _,v in ipairs({{566,411},{567,11},{568,137},{569,96},{570,82},{572,272},
        {575,94},{578,121},{579,744},{580,1594}}) do
        levels[#levels+1]={price=v[1],qty=v[2]}
    end
    listing(4304,levels)
end
leather()
ns.Model:Rebuild()
row=pants()
near(row.cost,14*566+4*405)
near(row.value,10156.07)
assert(row.reagentLines[2].vendor)
plan:Select(row,131)
ui:SelectRow(row)
local function select131()
    plan:Select(row,131)
    ui:RefreshDetail()
    return ui.deal
end
-- 5% ROI on each additional craft cuts off before the 5s79c tier.
assert(ui.bestDeal and ui.bestDeal.count==78 and not ui.deal)
near(ui.bestDeal.cost,747712)
near(ui.bestDeal.profit,44461.46)
click(ui.frame.detail.useBest)
assert(ui.deal.count==78 and ui.frame.detail.leftRows[1].clickCount==1092)
db.minMargin=0
local scan = select131()
near(scan.cost,1263025)
near(scan.profit,67420.17)
assert(ui.bestDeal.count==134)
near(ui.bestDeal.profit,68710.38)
local detail=ui.frame.detail
local mat = detail.leftRows[1]
assert(mat.clickCount==1834 and not detail.leftRows[2].clickItem)
click(mat)
assert(MockPurchases.quote.quantity==1834)
buyer:OnQuote(580,1057548)
phase(4304,"failed")
assert(not MockPurchases.confirm and booked==0)
click(mat)
buyer:OnQuote(575,1052810)
local state=phase(4304,"ready")
near(state.result.cost,1265030)
near(state.result.profit,65415.17)
cpROI=10
click(mat)
phase(4304,"failed")
assert(not MockPurchases.confirm)
cpROI=0
select131()
click(mat)
buyer:OnQuote(575,1052810)
cpRisk=2
click(mat)
phase(4304,"failed")
assert(not MockPurchases.confirm)
cpRisk=10
select131()
click(mat)
buyer:OnQuote(575,1052810)
prices.generation=(prices.generation or 0)+1
click(mat)
phase(4304,"failed")
assert(not MockPurchases.confirm)
select131()
click(mat)
buyer:OnQuote(575,1052810)
click(mat)
assert(MockPurchases.confirm.quantity==1834 and booked==1 and not tracked)
near(ui.deal.cost,1265030)
near(ui.deal.cash,212220)
assert(prices:Unit(4304)==579 and prices:Get(4304).levels[1].qty==134)
assert(mat.clickCount==0)
click(mat)
assert(booked==1)
ui:SelectRow(nil)
ui:SelectRow(row)
assert(ui.deal.count==131 and detail.leftRows[1].clickCount==0)
near(ui.deal.cost,1265030)
click(detail.single)
-- Vendor pricing can make exactly the same quote fail on a thinner margin.
thread,wallet=500,1400000
db.minProfit=0
leather()
select131()
click(mat)
buyer:OnQuote(575,1052810)
phase(4304,"failed")
assert(booked==1)
-- A bought item is checked against its own selected exit. No fallback
-- to one item on a zero-profit book. No reliance on other add-ons.
_G.CraftPlanPricing=nil
listing(8193,12000,100)
ns.Model:Rebuild()
local buy=ns.Model:RowByKey("buy:8193")
ui:SelectRow(buy)
assert(ui:BuyQuantity(buy)==0)
listing(8193,{{price=5000,qty=4},{price=10500,qty=50}})
ui:RefreshDetail()
assert(ui:BuyQuantity(buy)==4)
click(detail.buyItem)
buyer:OnQuote(9900,39600)
phase(8193,"failed")
assert(not plan.active.paid[8193])
prices:Get(8193).at=time()-601
ui:RefreshDetail()
assert(ui:BuyQuantity(buy)==0)
-- Two higher quotes must share a single profit allowance.
db.view="vendor"
listing(101,1000,20)
listing(102,1000,20)
ui:SelectRow(nil)
local test={key="two",kind="craft",vendorValue=3000,
    reagentLines={{itemID=101,count=1},{itemID=102,count=1}}}
buyer:Click(101,1,test)
buyer:OnQuote(1060,1060)
buyer:Click(101,1,test)
buyer:Click(102,1,test)
buyer:OnQuote(1060,1060)
phase(102,"failed")
assert(plan.active.paid[101].cost==1060 and not plan.active.paid[102])
db.profitRisk=100
_G.CraftPlanPricing={Limits=function() return 0,100,0,2100 end}
buyer:Click(102,1,test)
buyer:OnQuote(1060,1060)
phase(102,"failed")
assert(not plan.active.paid[102], "a partial order cannot restart the batch budget")
_G.CraftPlanPricing=nil
-- Preserve acquisition tiers after purchase. The second craft becomes a
-- loss even though the average of the two remains profitable.
listing(101,{{price=1000,qty=1},{price=1950,qty=1}})
listing(102,1000,20)
plan:Select(test,2,true)
buyer:Click(101,2,test)
buyer:OnQuote(1475,2950)
buyer:Click(101,2,test)
db.profitRisk=100
buyer:Click(102,2,test)
buyer:OnQuote(1060,2120)
phase(102,"failed")
assert(plan.active.paid[101].cost==2950 and not plan.active.paid[102])
-- A single-item listing that moves between quote and click is never bid.
SetMockItemAuctions(5507,{{1000,1,9001}})
SetMockAuctionInfo(9001,{quantity=1,buyoutAmount=1000})
listing(5507,1000,1)
local one={key="one",kind="buy",itemID=5507,vendorValue=3000,
    reagentLines={{itemID=5507,count=1}}}
buyer:Click(5507,1,one)
buyer:CheckResults(true)
phase(5507,"ready")
SetMockAuctionInfo(9001,{quantity=1,buyoutAmount=3300})
buyer:Click(5507,1,one)
phase(5507,"failed")
assert(not MockPurchases.bid)
return "Salvage Deals batch, Nightscape, both purchase paths and profit limits passed"
