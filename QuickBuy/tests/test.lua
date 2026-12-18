local function eq(a,b) assert(a==b,tostring(a).." vs "..tostring(b).." / "..tostring(Q.note)) end
local function lot(id,u,q) return {auctionID=id,buyoutAmount=u,quantity=q or 1} end
local function current(id) fire("ITEM_SEARCH_RESULTS_UPDATED",ah.MakeItemKey(id or 7944)) end
local function commodity() fire("COMMODITY_SEARCH_RESULTS_UPDATED",4304) end
local function run(cmd) SlashCmdList.QUICKBUY(cmd) end
eq(Q.price("2g 49s 98c"),24998);eq(Q.price("2.4998"),24998)
eq(Q.price("2.5g"),25000);eq(Q.price("24998c"),24998);eq(Q.price("20s"),2000)
QuickBuyDB={visible=true,order={name="Dazzling Mithril Rapier",key=ah.MakeItemKey(7944),
    qty=55,sent=55,cap=100,spent=1371257,balance=0}}
fire("PLAYER_LOGIN");fire("AUCTION_HOUSE_SHOW")
assert(Q.panel:IsShown() and not Q.qty and not Q.reset and not Q.maxButton)
eq(Q.limit:GetText(),"");eq(#queries,0);eq(#bids,0)
click(Q.max10);eq(Q.limit:GetText(),"");eq(Q.cap,nil)
assert(Q.note and Q.note:find("Search an item first.",1,true),"quick max needs a selected item")
for _,v in ipairs({{27500,10},{26500,20},{26400,7},{25099,3},{25098,1},{25050,1},
    {24998,24},{24898,6},{24897,27},{24896,3}}) do
    for i=1,v[2] do items[#items+1]=lot(#items+1,v[1]) end
end
eq(#items,102)
click(Q.find);current(8193);assert(not Q.book);current()
eq(#queries,1);eq(Q.cap,nil);eq(#bids,0)
for _,bad in ipairs({"1.12345","foo","-2","0g","1e9","2g3g","2c3s"}) do
    input(Q.limit,bad);assert(Q.invalidMax);wheel();eq(#bids,0)
end
input(Q.limit,"2g 49s 98c");eq(Q.cap,24998)
Q.limit.scripts.OnEnterPressed(Q.limit);eq(#queries,1)
local before=reads
for i=1,55 do wheel() end
eq(reads-before,55);eq(#queries,1);eq(#bids,55)
local ids,prev,spend={},0,0
for _,b in ipairs(bids) do
    assert(not ids[b.id] and b.total<=24998 and b.total>=prev)
    ids[b.id]=true;prev=b.total;spend=spend+b.total
end
eq(spend,1371257)
-- No quantity or prior balance limit. Five more qualify at exactly the cap.
for i=1,12 do wheel() end
eq(#bids,60);current();wheel();eq(#bids,60)
click(Q.clearMax);click(Q.pad);eq(#bids,61);eq(bids[61].total,25050);eq(#queries,1)
input(Q.limit,"1s");wheel();eq(#bids,61)
input(Q.limit,"");wheel();eq(#bids,62);eq(bids[62].total,25098)
click(Q.find);current();wheel();eq(#bids,63);assert(not ids[bids[63].id])
-- Do not substitute an unseen, higher price after a stale uncapped click.
items={lot(201,24999),lot(202,24998),lot(202,24998),lot(203,1),lot(204,99),lot(205,100,2),lot(206,0)}
items[4].containsOwnerItem=true;items[5].containsAccountItem=true
current();ready=false;wheel();eq(#bids,63)
ready=true;refuse="temporarily busy";click(Q.pad);eq(#bids,63)
refuse=false;items[2].buyoutAmount=26000;items[3].buyoutAmount=26000
wheel();eq(#bids,63);eq(Q:next().ref,201)
wheel();eq(#bids,64);eq(bids[64].id,201)
input(Q.limit,"2g49s98c")
items={lot(207,24500),lot(208,24600),lot(209,24998)};current()
items[1].buyoutAmount=25100;wheel();eq(bids[65].id,208)
table.remove(items,1);wheel();eq(bids[66].id,209)
wheel();eq(#bids,66)
items={lot(210,21000)};current()
advance(26);wheel();eq(#bids,66)
click(Q.find);current();fire("PLAYER_REGEN_DISABLED");wheel();eq(#bids,66)
-- Current gold is checked per click. No reset needed after adding funds.
gold=100;run("7944 2s");items={lot(220,200),lot(221,201)};current()
wheel();eq(#bids,66);gold=50000;wheel();eq(#bids,67);wheel();eq(#bids,67)
run("7944");current();wheel();eq(#bids,68);eq(Q.cap,nil)
items={lot(300,4000),lot(301,5000)}
current(8193);local nq=#queries;click(Q.import);eq(#queries,nq);eq(Q.o.key.itemID,8193)
click(Q.rows[1]);eq(Q.cap,4000);wheel();eq(bids[#bids].id,300)
-- Name discovery selects the exact key and never buys a browse summary.
input(Q.item,"mithril");click(Q.find);eq(searchName,"mithril")
browse={{itemKey=ah.MakeItemKey(7944),minPrice=3,totalQuantity=700}}
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");eq(#Q.choices,1)
click(Q.rows[1]);eq(queries[#queries].itemID,7944)
fire("AUCTION_HOUSE_CLOSED");local nb=#bids;current();wheel();eq(#bids,nb)
fire("AUCTION_HOUSE_SHOW");ready=false;run("7944 2g 50s");local n=#queries
advance(.2);eq(#queries,n);ready=true;advance(.2);eq(#queries,n+1)
advance(8);eq(Q.request,nil);wheel();eq(#bids,nb)
-- Commodities default to one unit. Only Shift requests a bulk quote.
gold=20000;bulk={{unitPrice=600,quantity=5000},{unitPrice=200,quantity=12,numOwnerItems=2},
    {unitPrice=100,quantity=200,containsAccountItem=true}}
run("4304");commodity();eq(Q:next().unit,200)
wheel();eq(#quotes,0);click(Q.pad);eq(quotes[1].n,1);eq(#buys,0)
fire("COMMODITY_PRICE_UPDATED",201,201);eq(Q.quote,nil);eq(#buys,0)
click(Q.pad);fire("COMMODITY_PRICE_UPDATED",200,200)
input(Q.limit,"1s");eq(Q.quote,nil);click(Q.pad);eq(#buys,0)
input(Q.limit,"2s");click(Q.pad);fire("COMMODITY_PRICE_UPDATED",200,200)
bulk[2].unitPrice=201;click(Q.pad);eq(#buys,0);eq(Q.quote,nil)
bulk[2].unitPrice=200;click(Q.find);commodity()
click(Q.pad);fire("COMMODITY_PRICE_UPDATED",200,200)
ah.StartCommoditiesPurchase(1,4);eq(Q.quote,nil)
click(Q.pad);fire("COMMODITY_PRICE_UPDATED",200,200);advance(9);eq(Q.quote,nil)
click(Q.pad);fire("COMMODITY_PRICE_UPDATED",200,200);wheel();eq(#buys,0)
click(Q.pad);eq(#buys,1);eq(buys[1].n,1)
run("4304");commodity();IsShiftKeyDown=function() return true end
click(Q.pad);eq(quotes[#quotes].n,10);eq(#buys,1)
fire("COMMODITY_PRICE_UPDATED",200,2000);click(Q.pad);eq(buys[2].n,10)
ah.HasFullItemSearchResults=function() return true end
items={lot(888,1200)}
run("7944 1g");advance(.3);assert(not Q.book)
items={lot(890,1500)};advance(.5);eq(Q:next().ref,890)
fire("AUCTION_HOUSE_CLOSED");advance(30);eq(#buys,2);eq(#bids,nb)
print("Blank and optional maximum, legacy order, 60 capped purchases, 55-rapier replay, changing prices and commodity confirmations passed")
