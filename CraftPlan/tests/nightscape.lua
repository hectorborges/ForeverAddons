-- Offline replay of the Nightscape Pants order. All prices in copper.
-- Snapshot taken 147 seconds before the quoted purchase.
local db = { ahCut=5, salvager=true, salvagerBonus=0.5, minROI=0, profitRisk=10,
    vendor = { [4291] = {price=405, stack=1} } }
local ns, state, held = {}, {}, {}
local now, wallet, count = 1000, 1300000, 131
function time() return 1800000000 + now end
function GetTime() return now end
function GetMoney() return wallet end
function GetItemInfo(id)
    if id == 8193 then return "Nightscape Pants","item:8193",2,46,1,"Armor","Leather",1,"",1,8708,4,2 end
end
function CreateFrame() return {RegisterEvent=function() end, SetScript=function() end} end
function ns:DB() return db end
function ns:CharState() return state end
function ns:SelectedRecipeID() return 10548 end
function ns:Quantity() return count end
function ns:Salvager() return db.salvager end
function ns:SalvagerBonus() return db.salvagerBonus end
function ns:ItemName(id) return tostring(id) end
function ns:CountItem(id) return held[id] or 0 end
function ns:IncludeBank() return false end
function ns:Print(text) self.message = text end
function ns:Money(value) return tostring(value) end
function ns:AgeText(n) return tostring(n) end
function ns:RequestRefresh() end
ns.Incoming = { Record=function(_,id,n) held[id]=(held[id] or 0)+n end }
function ns.Incoming:Outstanding() return 0 end
C_TradeSkillUI = {GetRecipeSchematic = function(id)
    return {name="Nightscape Pants",recipeID=id,outputItemID=8193,quantityMin=1,reagentSlotSchematics={
        {quantityRequired=14,reagents={{itemID=4304}}},
        {quantityRequired=4,reagents={{itemID=4291}}},
    }}
end}
local orders, confirmations = 0, 0
C_AuctionHouse = {
    StartCommoditiesPurchase=function() orders=orders+1 end,
    ConfirmCommoditiesPurchase=function(id,n)
        confirmations=confirmations+1
        ns.Auction:OnPurchaseCall(id,n)
        ns.Auction:OnPurchaseSucceeded(id,n)
    end,
}
for _, name in ipairs({"Bill","Price","Auction","Vendor","Market","Disenchant","Profit","Session"}) do
    assert(loadfile(name..".lua"))("CraftPlan",ns)
end
local function listing(id, unit)
    ns.Price.books[id]={levels=type(unit)=="table" and unit or {{unit,40000}},commodity=true,at=GetTime()}
    ns.Price:Touch()
end
local function close(a,b) assert(math.abs(a-b)<0.00001,tostring(a).." ~= "..tostring(b)) end
local function bill() return ns.Bill:Build(10548,count) end
local P, A, S = ns.Profit, ns.Auction, ns.Session
local levels = {
    {566,411},{567,11},{568,137},{569,96},{570,82},{572,272},
    {575,94},{578,121},{579,744},{580,1594},{584,631},{585,999},
    {586,882},{587,600},{588,695},{589,1057},{590,418},{591,200},
    {593,121},{594,1207},{600,1181},{615,1611},{619,380},{620,2666},
    {623,1304},{624,269},{625,736},{628,888},{629,612},{630,774},
    {647,1},{648,365},{650,3177},{660,620},{670,1042},{672,1000},
    {675,780},{679,620},{690,867},{700,1759},{721,531},{725,1811},
    {748,1420},{761,1760},{768,66},{790,11},{800,370},{930,32},
    {1000,12},{5900,10},{9330,35},{10234,40},{10235,40},{10236,60},
    {11663,60},{55000,1}
}
listing(4304, levels)
listing(11176,2194)
listing(11175,16999)
listing(11178,12000)
listing(8193,9196)
now = now + 147
ns.Price:Stop("done")
-- A live commodity event can precede usable key metadata. Normal guarded
-- buying should still request the correct quote and never auto-confirm.
local describe, isOpen = A.Describe, A.IsOpen
function A:Describe() return false, {itemID=4304} end
function A:IsOpen() return true end
assert(A:Click(4304,1834,false) and orders==1 and confirmations==0)
A:OnPriceUpdated(573,1050805)
assert(A:PendingQuote() and not A.quote.manual)
A:Clear()
A.Describe,A.IsOpen,orders=describe,isOpen,0
local scan = P:Analyze(bill())
assert(scan.bestRoute == "disenchant")
close(ns.Market:Depth(levels),37283)
close(ns.Price:CostFor(4304,1834),1050805)
close(scan.inputs[1].unit,572.95801526718)
close(scan.fullCost,1263025)
close(scan.deGross,1400468.6)
close(scan.deNet,1330445.17)
close(scan.deProfit,67420.17)
-- A later change in the input book must not quietly move the benchmark.
listing(4304,{{580,5000}})
assert(not A:RequestQuote(4304,1834) and orders==0)
listing(4304,levels)
close(scan.disenchant.perItem[11176],1.5)
close(scan.disenchant.perItem[11175],0.4)
close(scan.disenchant.perItem[11178],0.05)
local best = assert(P:BestCrafts(bill()))
assert(best.crafts==134)
close(best.fullCost,1292203)
close(best.profit,68710.38)

-- The older visit valued thread at 5s before the 4s05c vendor was learned.
-- Same leather quote, much thinner margin. The default guard stops it here.
wallet = 1400000 -- isolate price protection from the 130g wallet limit
db.vendor[4291].price = 500
ns.Price:Touch()
ns.Price:Stop("done")
close(P:Analyze(bill()).deProfit,17640.17)
local oldOffer = {itemID=4304,quantity=1834,totalPrice=1052810}
assert(not P:CheckOrder(4304,1834,oldOffer))
oldOffer.totalPrice=1052569
assert(P:CheckOrder(4304,1834,oldOffer))
oldOffer.totalPrice=1052570
assert(not P:CheckOrder(4304,1834,oldOffer))
db.vendor[4291].price = 405
wallet = 1300000
ns.Price:Touch()
ns.Price:Stop("done")
oldOffer.totalPrice=1057547
assert(P:CheckOrder(4304,1834,oldOffer))

-- A larger ROI requirement blocks the batch even if owned stock is free.
db.minROI, db.ownedFree = 10, true
assert(not A:RequestQuote(4304,1834) and orders==0)
db.minROI = 0
assert(A:RequestQuote(4304,1834),ns.message)
A:OnPriceUpdated(580,1057548) -- 6743c above the book, over 10% of profit
assert(not A:PendingQuote() and confirmations == 0 and not S:Active())
assert(A:RequestQuote(4304,1834),ns.message)
A:OnPriceUpdated(575,1052810)
local order = assert(A:PendingQuote(),ns.message)
close(P:Analyze(bill(),false,order).deProfit,65415.17)
close(order.expectedProfit,65415.17)
close(order.protectedProfit,60678.153)
assert(order.route=="disenchant")
db.profitRisk = 2
assert(not A:Confirm(order) and confirmations == 0 and not S:Active())
db.profitRisk = 10
assert(A:RequestQuote(4304,1834),ns.message)
A:OnPriceUpdated(575,1052810)
order = assert(A:PendingQuote())
ns.Price:Stop("done")
assert(not A:Confirm(order) and confirmations==0, "a new scan retires the old quote")
assert(A:RequestQuote(4304,1834),ns.message)
A:OnPriceUpdated(575,1052810)
order = assert(A:PendingQuote(), ns.message)
assert(A:Confirm(order),ns.message)
assert(not A:Confirm(order))
A:OnPurchaseSucceeded(4304,1834)
assert(held[4304]==1834 and confirmations==1)
local visit=assert(S:Current())
close(visit.spent,1052810)
close(visit.cost.vendor,212220)
close(visit.cost.total,1265030)
close(visit.profit,65415)
close(visit.purchases[1].planned,1050805)
assert(visit.count==1)
close(ns.Market:Depth(ns.Price:Known(4304).levels),35449)
close(ns.Price:CostFor(4304,1834),1064010)
local saved = S:Close("closed",true)
close(S:HistoryTotals().profit,65415)
close(S:HistoryTotals().spend,1265030)
ns.Price:Clear()
ns.Price:Restore()
close(ns.Price:UnitPrice(4304),579)
local actual=P:Analyze(bill())
close(actual.fullCost,1265030)
close(actual.cashCost,212220)
close(actual.deProfit,65415.17)
close(actual.deMargin*100,5.1710370505)
close(P:BestCrafts(bill(),131).profit,actual.deProfit)
-- Upgrade the previous version's AH-only row once, even after a reload.
saved.cost, saved.accountingVersion, state.sessions.stock = nil,nil,nil
state.schematic=ns.Bill:Fetch(10548)
S:Restore()
S:Restore()
close(saved.spend,1052810)
close(saved.cost.total,1265030)
assert(#saved.purchases==1 and saved.cost.estimated)
-- Merchant checkout goes through the same confirmation guard as the AH.
local purchased = 0
MerchantFrame = { IsVisible = function() return true end }
function GetMerchantNumItems() return 1 end
function GetMerchantItemID() return 4291 end
function GetMerchantItemInfo() return "Silken Thread",0,405,1,-1,true end
function BuyMerchantItem(index,units) purchased = purchased+units end
assert(ns.Vendor:Click(4291,524))
db.minROI = 10
assert(not ns.Vendor:Confirm() and purchased==0)
db.minROI = 0
assert(ns.Vendor:Click(4291,524))
assert(ns.Vendor:Confirm() and purchased==524)
held[4291]=524
close(S:Cost(saved),1265030)
close(saved.cost.supplies[1].paid,212220)
close(P:Analyze(bill()).fullCost,1265030)
close(P:Analyze(bill(),true).cashCost,0)
count=135
local more=P:Analyze(bill())
close(more.fullCost,1265030+56*579+16*405)
close(more.cashCost,56*579+16*405)
close(P:BestCrafts(bill(),135).profit,more.deProfit)
held = {}
S:ReconcileStock()
assert(not next(S:Basis(bill())), "consumed receipts must not reappear")

-- A cheap first craft cannot subsidize a steep second one.
state,held,count={}, {},2
listing(4304,{{100,14},{600,14}})
ns.Price:Stop("done")
db.minROI = 10
assert(P:Analyze(bill()).deMargin>0.10)
local cap,_,_,spend=P:BestCrafts(bill())
assert(cap.crafts==1 and spend.crafts==1)
assert(not A:RequestQuote(4304,28))
count=1
assert(A:RequestQuote(4304,14),ns.message)
A:OnPriceUpdated(100,1400)
local fresh=assert(A:PendingQuote())
now=now+601
assert(not A:Confirm(fresh))
assert(not A:RequestQuote(4304,14))
assert(confirmations==1)
-- Salvage Deals hands off a successful commodity quote to the same ledger.
-- The secure post-hook and late event must not add a second estimate.
local bridge = CraftPlanPricing
local minimum, risk = bridge.Limits()
assert(minimum==10 and risk==10 and bridge.VendorPrice(4291)==405)
assert(bridge.BeginReceipt())
A:OnPurchaseCall(4304,14)
bridge.EndReceipt(false,4304,14,1403,1400)
assert(not S:Active() and not A.confirming)
assert(bridge.BeginReceipt())
A:OnPurchaseCall(4304,14)
bridge.EndReceipt(true,4304,14,1403,1400)
A:OnPurchaseSucceeded(4304,14)
local linked=assert(S:Current())
assert(linked.count==1 and linked.spent==1403 and linked.purchases[1].planned==1400)
assert(not linked.purchases[1].estimate and not A.confirming)
-- No priced output, as with a direct enchant. A manual request must never
-- turn into a persistent bypass or spend on the first click.
state,held,count={}, {},1
local build = ns.Bill.Build
function ns.Bill:Build(...)
    local b = build(self,...)
    b.outputItemID=nil
    return b
end
listing(4304,100)
assert(not A:RequestQuote(4304,14) and ns.message:find("No sellable output"))
ns.Price.books[4304]=nil
assert(not A:RequestQuote(4304,14) and ns.message:find("No price for 4304"))
local function manual()
    assert(A:RequestQuote(4304,14,true),ns.message)
    A:OnPriceUpdated(100,1400)
end
db.ceilingOn,db.ceilingTotalCopper=true,1399
manual()
assert(not A:PendingQuote() and ns.message:find("ceiling"))
db.ceilingOn=false
manual()
assert(A:PendingQuote().manual and confirmations==1)
count=2
assert(not A:Confirm() and confirmations==1)
count=1
manual()
wallet=1399
assert(not A:Confirm() and confirmations==1)
wallet=1300000
manual()
assert(A:Confirm() and confirmations==2)
assert(not A:RequestQuote(4304,14))
print("Nightscape Pants replay, manual checkout and price guards passed")
