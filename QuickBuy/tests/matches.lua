-- Diamond-Tip browse prices and synthetic auction IDs. Every suffix shares
-- an itemID unless explicitly set, so itemID-only event handling fails here.
local function eq(a,b)
    assert(a==b,tostring(a).." vs "..tostring(b).." / "..tostring(Q.note))
end
local function key(suffix,id,level)
    return {itemID=id or 900001,itemSuffix=suffix,itemLevel=level or 44,battlePetSpeciesID=0}
end
local function token(k) return k.itemID..":"..k.itemSuffix..":"..k.itemLevel end
local names,rows={},{}
local function add(k,suffix,minimum,lots)
    names[token(k)]="Diamond-Tip Bludgeon of "..suffix
    rows[token(k)]=lots
    return {itemKey=k,minPrice=minimum,totalQuantity=math.max(1,#lots)}
end
local function lot(id,price,k)
    return {auctionID=id,buyoutAmount=price,itemKey=k,quantity=1}
end
local function reply(k) fire("ITEM_SEARCH_RESULTS_UPDATED",k) end
local function flush()
    local count=0
    while Q.request do
        count=count+1
        assert(count<60 and Q.request.sent and Q.request.choice)
        reply(Q.request.key)
    end
end
local function start(term,limit)
    input(Q.item,term or "Diamond-Tip")
    input(Q.limit,limit or "2g 50s 00c")
    click(Q.findAll)
    fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
end
local oldInfo=ah.GetItemKeyInfo
ah.GetItemKeyInfo=function(k)
    if k.itemID==4304 then return {itemName="Diamond-Tip Dust",isCommodity=true} end
    if names[token(k)] then return {itemName=names[token(k)],isCommodity=false} end
    return oldInfo(k)
end
ah.GetNumItemSearchResults=function(k) return #(rows[token(k)] or {}) end
ah.GetItemSearchResultInfo=function(k,i)
    reads=reads+1
    return (rows[token(k)] or {})[i]
end
fire("PLAYER_LOGIN");fire("AUCTION_HOUSE_SHOW")
local owl,chan,falcon,monkey,agility,defense=key(-11),key(13),key(23),key(28),key(44),key(57)
local first=add(owl,"the Owl",24795,{lot(102,27100,owl),lot(101,24795,owl)})
local second=add(chan,"the Channeled",24799,{lot(103,24799,chan),lot(104,24799,chan)})
local third=add(falcon,"the Falcon",24799,{lot(105,24799,falcon)})
local fourth=add(monkey,"the Monkey",24799,{lot(106,24799,monkey)})
local fifth=add(agility,"Agility",27499,{lot(107,27499,agility)})
local sixth=add(defense,"Defense",29999,{lot(108,29999,defense)})
local unknown={itemKey=key(0,123456),minPrice=100,totalQuantity=1}
local pet=key(7);pet.battlePetSpeciesID=2
local full,more=false,0
ah.HasFullBrowseResults=function() return full end
ah.RequestMoreBrowseResults=function() more=more+1 end
browse={fifth,sixth,second,{itemKey=key(0,4304),minPrice=2},{itemKey=pet,minPrice=3}}
start("dIaMoNd-TiP")
eq(searchName,"dIaMoNd-TiP");eq(more,1);eq(#queries,0);wheel();eq(#bids,0)
full=true
fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED",{first,second,third,fourth,{itemKey=key(0,8193),minPrice=1}})
eq(#Q.group.list,6);eq(#queries,1);eq(queries[1].itemSuffix,-11)
reply(chan);eq(Q.book,nil);wheel();eq(#bids,0)
reply(owl);eq(Q:next().ref,101);eq(#queries,2)
-- The cheapest single is ready while the next suffix is loading.
wheel();eq(#bids,1);eq(bids[1].id,101);eq(Q.limit:GetText(),"2g 50s 00c")
wheel();eq(#bids,1)
flush();eq(#queries,4)
for i=1,10 do wheel() end
eq(#bids,5);eq(bids[5].total,24799);eq(Q.pad.label:GetText(),"Max reached")
eq(Q.item:GetText(),"dIaMoNd-TiP")
local sent={}
for _,bid in ipairs(bids) do
    assert(not sent[bid.id] and bid.total<=25000)
    sent[bid.id]=true
end
for _,id in ipairs({101,103,104,105,106}) do assert(sent[id]) end
-- Max changes resume the existing list. Blank includes all remaining singles.
input(Q.limit,"2g 71s");wheel();eq(bids[6].id,102)
input(Q.limit,"oops");wheel();eq(#bids,6)
click(Q.clearMax);flush();eq(#bids,6)
click(Q.pad);wheel();wheel();eq(#bids,8);eq(bids[7].id,107);eq(bids[8].id,108)
eq(Q.group.sent,8);eq(Q.cap,nil);eq(Q.pad.label:GetText(),"List finished")

-- Use a distinct ID and a different item level. One tempting browse price
-- has risen. Own, bid-only, stacked and mismatched rows are never submitted.
local alt,high=key(1,900002),key(13,900001,45)
local offers={lot(200,1,alt),lot(201,1,alt),lot(202,1,alt),lot(203,1,chan),
    lot(204,0,alt),lot(205,1,alt),lot(206,25001,alt)}
offers[1].containsOwnerItem=true;offers[2].containsAccountItem=true
offers[3].quantity=2;offers[6].isHighBidder=true
browse={add(alt,"Power",10,offers),add(high,"Healing",25000,{lot(207,25000,high)})}
start();flush();eq(Q:next().ref,207)
ready=false;wheel();eq(#bids,8);ready=true
gold=24999;wheel();eq(#bids,8);gold=100000
wheel();wheel();eq(#bids,9);eq(bids[9].id,207);eq(Q.pad.label:GetText(),"Max reached")
-- The first auction changed. Re-evaluate all suffixes, including another
-- variant's cheaper next price. No automatic jump on an uncapped click.
browse={add(owl,"the Owl",21000,{lot(301,21000,owl),lot(302,24000,owl)}),
    add(chan,"the Channeled",22000,{lot(303,22000,chan)})}
start("bludgeon","");flush()
table.remove(rows[token(owl)],1)
wheel();eq(#bids,9);eq(Q:next().ref,303)
wheel();eq(bids[10].id,303)
input(Q.limit,"2g 40s")
rows[token(owl)][1].buyoutAmount=24001
wheel();eq(#bids,10)

-- More than five keys, interrupted searches, changing caps, and repeated IDs.
browse={}
for i=1,21 do
    local k=key(70+i)
    browse[i]=add(k,"Suffix "..i,20000+i,{lot(400+i,20000+i,k)})
end
input(Q.item,"Diamond-Tip");click(Q.find)
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");eq(#Q.choices,21)
click(Q.findAll);flush();eq(#Q.group.list,21)
for i=1,21 do
    wheel();flush();eq(bids[10+i].id,400+i)
end
eq(#bids,31);start();flush();wheel();eq(#bids,31)
browse={add(owl,"the Owl",20000,{lot(600,20000,owl)})}
start();input(Q.item,"Thick Leather");reply(owl);wheel();eq(#bids,31)
start();flush();advance(26);wheel();eq(#bids,31);assert(Q.request)
reply(owl);eq(#bids,31);wheel();eq(bids[32].id,600)
browse={unknown}
start();for i=1,6 do advance(.2) end
assert(not Q.group and not Q.request);wheel();eq(#bids,32)
browse={first,second}
start();fire("AUCTION_HOUSE_CLOSED");reply(owl);advance(20);wheel();eq(#bids,32)
assert(not Q.group and not Q.book and not Q.request)
eq(#quotes,0);eq(#buys,0)

-- A second results page has a cheaper auction. Do not buy partial results.
fire("AUCTION_HOUSE_SHOW")
local pages,complete=0,false
ah.HasFullItemSearchResults=function() return complete end
ah.RequestMoreItemSearchResults=function(k) eq(k.itemSuffix,owl.itemSuffix);pages=pages+1 end
browse={add(owl,"the Owl",21100,{lot(701,23000,owl)})}
start()
reply(owl);eq(pages,1);wheel();eq(#bids,32)
complete=true
rows[token(owl)][2]=lot(702,21100,owl)
fire("ITEM_SEARCH_RESULTS_ADDED",owl);wheel()
eq(bids[33].id,702)

-- If the client evicts earlier keys, requery the earliest without
-- submitting the more expensive variant or buying on a timer.
local get=ah.GetItemSearchResultInfo
ah.HasSearchResults=function(k) return token(queries[#queries])==token(k) end
ah.GetItemSearchResultInfo=function(k,i)
    if ah.HasSearchResults(k) then return get(k,i) end
end
browse={add(owl,"the Owl",20000,{lot(711,20000,owl)}),
    add(chan,"the Channeled",20100,{lot(712,20100,chan)})}
start();flush();wheel();eq(#bids,33);assert(Q.group.singleCache)
flush();eq(#bids,33);wheel();eq(bids[34].id,711)
wheel();eq(#bids,34);flush();wheel();eq(bids[35].id,712)
ah.HasSearchResults=nil;ah.GetItemSearchResultInfo=get

-- A timed-out name is flagged and never masquerades as a real buyout.
browse={add(owl,"the Owl",20500,{lot(741,20500,owl)}),
    add(chan,"the Channeled",20600,{lot(742,20600,chan)})}
start();advance(8);advance(.1);eq(Q.group.missed,1)
flush();eq(#bids,35);eq(Q:next().ref,742)
input(Q.limit,"bad");click(Q.pad);eq(#bids,35)
click(Q.clearMax);refuse="busy";wheel();eq(#bids,35)
refuse=false;wheel();eq(bids[36].id,742)
fire("PLAYER_REGEN_DISABLED");wheel();assert(not Q.group);eq(#bids,36)

-- Seven server pages, with the cheapest key on the last one. Compare the
-- whole submitted sequence against an independent sort of all 140 buyouts.
local pagesByKey,expected={},{}
for p=1,7 do
    pagesByKey[p]={}
    for j=1,5 do
        local k=key(300+p*10+j)
        local offers={}
        for i=1,4 do
            local amount=24000-p*100+j*10+(i-1)*350
            local id=10000+p*100+j*10+i
            offers[5-i]=lot(id,amount,k)
            expected[#expected+1]=amount
        end
        pagesByKey[p][j]=add(k,"Page "..p.." name "..j,offers[4].buyoutAmount,offers)
    end
end
table.sort(expected)
full=false;more=0;browse=pagesByKey[1]
start("Diamond-Tip","")
for p=2,7 do
    assert(not Q.group)
    full=p==7
    fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED",pagesByKey[p])
end
eq(more,6);eq(#Q.group.list,35)
flush()
for i,amount in ipairs(expected) do
    wheel();flush()
    eq(bids[36+i].total,amount)
end
eq(#bids,176);eq(Q.group.sent,140);eq(#Q.group.list,0)
print("Diamond-Tip group buying, pages, rolling lookups, caps, changing auctions and cancellation passed")
