local _, Q = ...
local floor, max = math.floor, math.max
local function positive(n)
    return type(n)=="number" and n>0 and n<2^53 and n%1==0
end
Q.positive=positive
function Q.safe(fn,...)
    if type(fn)~="function" then return end
    local ok,x=pcall(fn,...)
    if ok then return x end
end
function Q.call(fn,...)
    if type(fn)~="function" then return false,"Unavailable on this client" end
    local ok,x=pcall(fn,...)
    if not ok or x==false or type(x)=="string" and x~="" then
        return false,type(x)=="string" and x or "Auction house refused the request"
    end
    return true
end
function Q.coins(n)
    if not n then return "-" end
    return ("%dg %02ds %02dc"):format(floor(n/10000),floor(n/100)%100,n%100)
end
function Q.price(s)
    s=s:lower():match("^%s*(.-)%s*$")
    local g,d=s:match("^(%d+)%.(%d+)%s*g?$")
    local n=0
    if g and #d<=4 then n=tonumber(g)*10000+tonumber((d.."0000"):sub(1,4))
    elseif s:match("^%d+$") then n=tonumber(s)*10000
    else
        for _,u in ipairs({{"g",10000},{"s",100},{"c",1}}) do
            local v,rest=s:match("^(%d+)%s*"..u[1].."%s*(.*)$")
            if v then n=n+tonumber(v)*u[2];s=rest end
        end
        if s~="" then return end
    end
    if positive(n) and n<10^12 then return n end
end
function Q.key(k)
    if type(k)=="number" then k={itemID=k} end
    if not k or not positive(k.itemID) then return end
    return {itemID=k.itemID,itemLevel=k.itemLevel or 0,itemSuffix=k.itemSuffix or 0,
        battlePetSpeciesID=k.battlePetSpeciesID or 0}
end
function Q.matches(want,k)
    return k and want and k.itemID==want.itemID and
        ((want.itemLevel or 0)==0 or k.itemLevel==want.itemLevel) and
        (k.itemSuffix or 0)==(want.itemSuffix or 0) and
        (k.battlePetSpeciesID or 0)==(want.battlePetSpeciesID or 0)
end
function Q.name(k)
    local info=Q.safe(C_AuctionHouse.GetItemKeyInfo,k)
    return info and info.itemName or Q.safe(C_Item and C_Item.GetItemNameByID,k.itemID)
        or Q.safe(GetItemInfo,k.itemID) or (k.itemID==7944 and "Dazzling Mithril Rapier") or ("Item #"..k.itemID)
end
-- Equipment buyouts are one auction per input. Never interpret a bid as
-- a buyout or assume a multi-unit noncommodity price is a stack total.
function Q.equipment(r,k)
    if not r or r.quantity~=1 or not positive(r.auctionID) or r.containsAccountItem
        or r.containsOwnerItem or (r.numOwnerItems or 0)>0 or r.isHighBidder then return end
    if r.itemKey and not Q.matches(k,r.itemKey) then return end
    local id=type(r.itemLink)=="string" and r.itemLink:match("item:(%d+)")
    if id and tonumber(id)~=k.itemID then return end
    if not positive(r.buyoutAmount) then return end
    if positive(r.unitPrice) and r.unitPrice~=r.buyoutAmount then return end
    return r.buyoutAmount
end
-- Parse once per results change. During repeated clicks the head index
-- advances without sorting again. Revalidate only the selected row.
function Q.read(k,commodity,used)
    local ah=C_AuctionHouse
    local id=k.itemID
    local count=commodity and Q.safe(ah.GetNumCommoditySearchResults,id)
        or not commodity and Q.safe(ah.GetNumItemSearchResults,k)
    local book={key=k,commodity=commodity,rows={},tiers={},head=1,count=count or 0}
    local seen,prices={},{}
    for i=1,book.count do
        local r,unit,qty,ref
        if commodity then
            r=Q.safe(ah.GetCommoditySearchResultInfo,id,i)
            if r and not r.containsAccountItem and positive(r.unitPrice) and positive(r.quantity) then
                local own=r.numOwnerItems or 0
                if r.containsOwnerItem and own==0 then own=r.quantity end
                unit=r.unitPrice;qty=r.quantity-max(0,own)
            end
        else
            r=Q.safe(ah.GetItemSearchResultInfo,k,i)
            unit=Q.equipment(r,k)
            if unit and not used[r.auctionID] and not seen[r.auctionID] then
                ref=r.auctionID;seen[ref]=true;qty=1
            end
        end
        if unit and positive(qty) then
            local tier=prices[unit]
            if not tier then
                tier={unit=unit,qty=0}
                prices[unit]=tier;book.tiers[#book.tiers+1]=tier
            end
            tier.qty=tier.qty+qty
            if ref then book.rows[#book.rows+1]={index=i,ref=ref,unit=unit,tier=tier} end
        end
    end
    table.sort(book.tiers,function(a,b) return a.unit<b.unit end)
    table.sort(book.rows,function(a,b) return a.unit<b.unit or a.unit==b.unit and a.ref<b.ref end)
    return book
end
function Q.consume(b,row)
    row.tier.qty=row.tier.qty-1
    b.head=b.head+1
    if row.tier.qty==0 then b.first=(b.first or 1)+1 end
end
