-- Saved December 15 prices, observations and settings. No character data.
local _, ns = ...
local s, prices, model, ui = ns:Settings(), ns.Prices, ns.Model, ns.UI
local function near(a,b) assert(a and math.abs(a-b)<1e-6, tostring(a).." vs "..b) end
local function listing(id,price,qty)
    prices:Set(id,{low=price,levels={{price=price,qty=qty or 100}},complete=true},"passive")
end
local function run(widget,event)
    widget:GetScript(event)(widget)
end
local function visible(id)
    for _,row in ipairs(model:Visible()) do
        if row.kind == "buy" and row.itemID == id then return row end
    end
end
local function buy(id) return assert(model:RowByKey("buy:"..id)) end
s.minMargin, s.minProfit, s.autoScan, s.knownOnly = 0.05, 100, false, true
s.salvager, s.salvagerBonus, s.cut, s.sort = true, 0.5, 0.05, "best"
ns.Catalog:Load()
ui:OnLogin()
local targets = {}
for _,id in ipairs(ns.Catalog:PricePlan(false)) do targets[id] = true end
assert(targets[7944] and targets[7946] and targets[11175] and targets[11176] and targets[11178])
local measurements = ns:Measured()
measurements[7944] = {casts=2,mats={[11176]=2,[11175]=2}}
measurements[7946] = {casts=2,mats={[11178]=1,[11175]=1}}
listing(11175,17875)
listing(11176,2045)
listing(11178,9895)
listing(7946,24900,8)
listing(7944,30000,1)
model:Rebuild()
assert(not visible(7944) and visible(7946), "a bad deal must stay out of the list")

-- A new browse minimum supersedes a recently priced expensive auction.
SetMockBrowse({{{itemKey={itemID=7944},minPrice=24998,totalQuantity=21}}})
assert(ns.FastScan:Start({7944}))
local driver=ns.FastScan.driver
driver:GetScript("OnEvent")(driver,"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
FlushMockTimers()
assert(not ns.FastScan:IsRunning() and prices:Unit(7944)==24998)
model:Rebuild()
local rapier, hammer = assert(visible(7944)), assert(visible(7946))
for _,row in ipairs({rapier,hammer}) do
    assert(row.deEstimate.source=="table" and row.salvager and row.deEstimate.sampleNote)
    near(row.deNet,(1.5*17875 + 0.4*2045 + 0.05*9895)*0.95)
    near(row.stopPrice,26718.9875 / 1.05)
    near(row.seconds,5)
    near(row.gph,(26718.9875-row.cost)/10000*720)
    assert(#model.WhyExcluded(row,s)==0)
end
near(rapier.profit,1720.9875)
near(hammer.profit,1818.9875)
assert(rapier.flags.verifyBuy and rapier.affordUnits==0)
assert(not ns.Plan:Evaluate(rapier,ns.Plan:Select(rapier)), "browse totals cannot fund a batch")
local deal = assert(ns.Plan:Evaluate(hammer,ns.Plan:Select(hammer)))
assert(deal.count==8)
near(deal.profit,8*hammer.profit)

-- No recipe knowledge required. Both rows still have to clear the filters.
s.salvager = false
model:Rebuild()
near(buy(7944).deNet,(1.125*17875+0.30*2045+0.05*9895)*0.95)
assert(not visible(7944) and not visible(7946))
s.salvager, s.minMargin = true, 0.07
model:Rebuild()
assert(not visible(7944) and visible(7946))
s.minMargin=0.05
model:Rebuild()

-- GOLD/H is the next column after BEST at the minimum and saved widths.
ui:Show()
for _,width in ipairs({666,774,950}) do
    ui.frame.listHolder:SetWidth(width)
    ui:Layout()
    local p=ui.positions
    assert(p.gph.x==p.best.x+p.best.width and p.gph.x+p.gph.width<=width-10)
end
local head=ui.frame.headers.gph
run(head,"OnEnter")
assert(ui.tooltip:IsShown())
run(head,"OnLeave")
run(head,"OnClick")
model:Rebuild()
assert(s.sort=="gph" and model:Visible()[1].itemID==7946)
assert(ui:AcquireRow(1).gph:GetText()=="130.97g")
run(head,"OnClick")
model:Rebuild()
assert(model:Visible()[1].itemID==7944 and ui:AcquireRow(1).gph:GetText()=="123.91g")
run(ui:AcquireRow(1),"OnClick")
assert(ui.selectedEntry.itemID==7944 and not ui.deal)
SlashCmdList.SALVAGEDEALS("why runed mithril hammer")
SlashCmdList.SALVAGEDEALS("time 5 15 4")
SlashCmdList.SALVAGEDEALS("time 0 1 2")
SlashCmdList.SALVAGEDEALS("sort gph")
model:Rebuild()
near(buy(7944).gph,1720.9875*0.36/9)
assert(s.craftSeconds==15 and s.desc)
local scanAll = prices.ScanAll
local incremental
prices.ScanAll = function(_,onlyMissing) incremental = onlyMissing end
run(ui.frame.scanButton,"OnClick")
assert(incremental==false,"the button refreshes recent prices too")
SlashCmdList.SALVAGEDEALS("scan")
assert(incremental==true,"slash scan can still fill gaps")
prices.ScanAll = scanAll
ui:Hide()

-- Discovery has its own scope. Even a restrictive saved profile must not
-- hide profitable leads or silently relax any actual purchase checks.
local frame=ui.frame
local finder=frame.finder
s.search, s.profession, s.quality, s.showBuys = "old search", "Cooking", 4, false
s.minMargin, s.minProfit, s.maxCost, s.hideThin = 0.25, 3000, 100, true
s.sort, s.desc = "best", false
prices:Set(4304,{low=200,units=37289,summary=true,levels={{price=200,qty=37289}}},"browse")
listing(4291,405)
model:Rebuild()
assert(#model:Visible()==0)
SlashCmdList.SALVAGEDEALS("top")
model:Rebuild()
assert(s.view=="discover" and finder:IsShown() and not frame.sidebar:IsShown())
assert(model:ListControls().sort=="gph" and model:ListControls().desc)
assert(visible(7946) and visible(7944) and visible(7946).limitIssue)
assert(#model.WhyExcluded(visible(7946),s)==0)
assert(not ns.Plan:Evaluate(visible(7946),ns.Plan:Select(visible(7946))))
local found={}
for _,id in ipairs(ns.Catalog:PricePlan(false)) do found[id]=true end
assert(found[7946] and found[7944],"buys must also be included in discovery scans")
local pants=model:Row(5685)
assert(pants.previewGph and not pants.gph and not pants.costComplete and not pants.recipe.learned)
near(pants.previewGph, (pants.deNet - 4420)*0.36/19)
local last=math.huge
for _,row in ipairs(model:Visible()) do
    local rank=row.gph or row.previewGph or -math.huge
    assert(rank<=last,"both routes must rank together")
    last=rank
end
run(finder.routes.craft,"OnClick")
model:Rebuild()
assert(not visible(7944) and model:Visible()[1]==model:Row(5685))
assert(ui:AcquireRow(1).gph:GetText():sub(1,1)=="~")
run(finder.routes.buy,"OnClick")
model:Rebuild()
assert(visible(7944) and visible(7946))
frame.search.box:SetText("no such item")
run(frame.search.box,"OnTextChanged")
model:Rebuild()
assert(#model:Visible()==0 and frame.empty:IsShown())
run(finder.routes[""],"OnClick")
model:Rebuild()
assert(visible(7946) and model:ListControls().search=="" and model:ListControls().kind=="")
assert(s.search=="old search" and s.sort=="best" and s.desc==false)
assert(s.minMargin==0.25 and s.maxCost==100 and s.minProfit==3000)
local queued
local enqueue=prices.Enqueue
prices.Enqueue=function(_,ids) queued=ids return true end
run(finder.verify,"OnClick")
assert(#queued==2 and ((queued[1]==7944 and queued[2]==4304) or (queued[2]==7944 and queued[1]==4304)))
local many={}
for i=1,15 do many[i]={kind="buy",itemID=700000+i} end
ns.Plan:VerifyTop(many)
assert(#queued==10 and queued[10]==700010)
assert(not MockPurchases.bid and not MockPurchases.quote and not MockPurchases.confirm)
prices.Enqueue=enqueue
-- A cheap first unit must not set the craft's actual hourly profit.
prices:Set(4304,{low=200,complete=true,levels={{price=200,qty=1},{price=579,qty=13}}},"scan")
model:Rebuild()
pants=model:Row(5685)
assert(not pants.previewGph and pants.cost==9347 and pants.limitIssue)
near(pants.gph,(pants.deNet-9347)*0.36/19)
assert(not ns.Plan:Evaluate(pants,ns.Plan:Select(pants)))
finder.times.buySeconds:SetText("2")
run(finder.times.buySeconds,"OnEnterPressed")
model:Rebuild()
near(visible(7946).gph,1818.9875*0.36/6)
run(frame.viewSalvage,"OnClick")
model:Rebuild()
assert(s.view=="salvage" and #model:Visible()==0 and frame.search.box:GetText()=="old search")
assert(not s.showBuys and s.profession=="Cooking" and s.quality==4)
run(frame.viewDiscover,"OnClick")
model:Rebuild()
assert(visible(7946))
ui:Hide()

-- A third green uses the same rule even if all saved casts lacked a mode.
measurements[8193]={casts=120,mats={[11176]=120}}
assert(ns.Disenchant:Estimate(8193).salvager)
local bag=1
C_Container.GetContainerNumSlots=function(b) return b==0 and 1 or 0 end
C_Container.GetContainerItemInfo=function() return {itemID=8193,stackCount=bag} end
ns.Learn:OnCastStart(13262)
bag=0
s.salvager=false
ns.Learn:OnLoot("You receive loot: |Hitem:11176|h[Dream Dust]|h|r x2.")
local entry=measurements[8193]
assert(entry.casts==121 and entry.byMode.salvager.mats[11176]==2)
entry.byMode.salvager={casts=99,mats={[11176]=198}}
s.salvager=true
assert(ns.Disenchant:Estimate(8193).source=="table")
entry.byMode.salvager={casts=100,mats={[11176]=200}}
local observed=ns.Disenchant:Estimate(8193)
assert(observed.source=="measured" and observed.samples==100 and not observed.salvager)
near(observed.perCastTotal,2)
s.salvager=false
assert(ns.Disenchant:Estimate(8193).source=="table","never mix Salvager modes")
ns:PriceBook()[11178]=nil
model:Rebuild()
assert(buy(7946).flags.dePartial and not buy(7946).gph)
return "Mithril flips, discovery, purchase limits, price tiers, verification, samples and GOLD/H passed"
