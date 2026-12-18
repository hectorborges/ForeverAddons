local _,Q=...
local safe,call,coins=Q.safe,Q.call,Q.coins
local function ah() return C_AuctionHouse or {} end
local function shown()
    return Q.panel and Q.panel:IsShown() and Q.open and
        (not AuctionHouseFrame or AuctionHouseFrame:IsShown()) and not InCombatLockdown()
end
local function ready()
    return safe(ah().IsThrottledMessageSystemReady)~=false
end
function Q:message(s)
    self.note=s
    self:draw()
end
function Q:cancelQuote()
    local was=self.quote
    self.quote=nil
    if was and self.open then safe(ah().CancelCommoditiesPurchase) end
end
function Q:clear()
    self:cancelQuote()
    self.request=nil;self.book=nil;self.choices=nil;self.note=nil
    self.group=nil;self.choiceQuery=nil
    self.page=1
end
function Q:bind(k)
    self.o={key=Q.key(k),name=Q.name(k)}
    self.db.lastItem=self.o
    self:fields(self.o)
    self.dirty=false
end
-- Some client builds update complete result rows without firing an event.
-- Only a change following this search is evidence of a new response.
local function marker(k,bulk)
    local api=ah()
    local id=k.itemID
    local full,n,first,last
    if bulk then
        full=safe(api.HasFullCommoditySearchResults,id)
        if full then
            n=safe(api.GetNumCommoditySearchResults,id)
            if n and n>0 then
                first=safe(api.GetCommoditySearchResultInfo,id,1)
                last=safe(api.GetCommoditySearchResultInfo,id,n)
            end
        end
    else
        full=safe(api.HasFullItemSearchResults,k)
        if full then
            n=safe(api.GetNumItemSearchResults,k)
            if n and n>0 then
                first=safe(api.GetItemSearchResultInfo,k,1)
                last=safe(api.GetItemSearchResultInfo,k,n)
            end
        end
    end
    if full==false or n==0 then return "waiting" end
    if first and last then
        return table.concat({n,first.auctionID or 0,first.unitPrice or first.buyoutAmount or 0,
            first.quantity or 0,last.auctionID or last.unitPrice or 0},"/")
    end
end
-- Empty means uncapped. A typo must never turn a limit off.
function Q:applyMax()
    local raw=self.limit:GetText()
    self:cancelQuote()
    self.cap=Q.price(raw)
    self.invalidMax=not self.cap and not raw:match("^%s*$")
    if not self.invalidMax then self.db.maxPrice=self.cap end
    if self.group then return self:orderMatches() end
    self:message(nil)
end
function Q:search(all)
    if not shown() then return self:message("Open the auction house and leave combat first.") end
    local raw=self.item:GetText():match("^%s*(.-)%s*$")
    local id=tonumber(raw:match("item:(%d+)") or raw:match("^#?(%d+)$"))
    if all then
        local query,choices=self.choiceQuery,self.choices
        self:clear()
        if id or #raw<2 then return self:message("Find all needs a name, such as Diamond-Tip.") end
        if self.infoSearch then self:infoSearch("all:"..raw:lower()) end
        if query and query.name==raw and GetTime()-query.at<10 and query.unknown==0 then
            return self:startMatches(raw,choices)
        end
        return self:send({all=true,name=raw,started=GetTime()})
    end
    local k=self.selection and Q.key(self.selection)
    if k and id and k.itemID~=id then k=nil end
    if not k and id and id>0 then k=Q.key(safe(ah().MakeItemKey,id) or id) end
    if not k and #raw<2 then return self:message("Enter an item name, ID or item link.") end
    self:clear()
    if self.infoSearch then self:infoSearch("one:"..raw:lower()) end
    self:send({key=k,name=raw,started=GetTime()})
end
function Q:send(r)
    self.request=r
    if not shown() then self.request=nil;return self:message("Open the auction house first.") end
    if not ready() then
        if GetTime()-r.started>=6 then
            self.request=nil
            return self:message("Auction house busy. Repeat when ready.")
        end
        if not r.group then self:message("Waiting for the auction house...") end
        C_Timer.After(.15,function() if self.request==r then self:send(r) end end)
        return
    end
    local ok,err
    if r.key then
        local sorts={}
        local order=Enum and Enum.AuctionHouseSortOrder
        local info=safe(ah().GetItemKeyInfo,r.key)
        if not info and ah().GetItemKeyInfo and GetTime()-r.started<.5 then
            safe(C_Item and C_Item.RequestLoadItemDataByID,r.key.itemID)
            if not r.group then self:message("Loading item details...") end
            C_Timer.After(.1,function() if self.request==r then self:send(r) end end)
            return
        end
        if r.group then
            if info and info.isCommodity then return self:requestFailed(r,"Commodity") end
        else
            self:bind(r.key)
        end
        local field=order and (info and info.isCommodity and order.Price or order.Buyout)
        if field then sorts[1]={sortOrder=field,reverseSort=false} end
        if not r.group then self:message("Finding "..self.o.name.."...") end
        local bulk=info and info.isCommodity or false
        local before=marker(r.key,bulk)
        r.sent=true
        ok,err=call(ah().SendSearchQuery,r.key,sorts,false)
        if ok and before and self.request==r then
            for _,wait in ipairs({.2,.6,1.5,4}) do
                C_Timer.After(wait,function()
                    if self.request~=r then return end
                    local after=marker(r.key,bulk)
                    if after and after~="waiting" and before~=after then self:results(r.key,bulk) end
                end)
            end
        end
    else
        self:message("Looking up item names...")
        r.sent=true
        ok,err=call(ah().SendBrowseQuery,{searchString=r.name,sorts={},filters={},itemClassFilters={}})
    end
    if self.request~=r then return end
    if not ok then return self:requestFailed(r,err) end
    self:watchRequest(r)
end
-- Matching names and random suffixes ------------------------------------

-- Item IDs alone are ambiguous for random enchantments. Keep the exact
-- browse key all the way through lookup, display and final buyout.
local function token(k)
    return table.concat({k.itemID,k.itemLevel,k.itemSuffix,k.battlePetSpeciesID},"/")
end

local function cheaper(a,b)
    local x,y=a.price or 0,b.price or 0
    if x~=y then return x<y end
    if (a.book==nil)~=(b.book==nil) then return a.book~=nil end
    if a.name~=b.name then return a.name<b.name end
    return a.token<b.token
end

function Q:requestFailed(r,why)
    if self.request~=r then return end
    self.request=nil
    if r.choice and self.group==r.group then
        r.choice.failed=true
        r.group.missed=r.group.missed+1
        -- A rejected query can fail synchronously. Never recurse through
        -- an entire list of unavailable names on one call stack.
        C_Timer.After(0,function() if self.group==r.group then self:orderMatches() end end)
    else
        self:message(why)
    end
end

function Q:watchRequest(r)
    r.watch=(r.watch or 0)+1
    local watch=r.watch
    C_Timer.After(7,function()
        if self.request==r and r.watch==watch then
            self:requestFailed(r,"No reply. Try the search again.")
        end
    end)
end

-- Ask for the next page without losing previously delivered keys. Late
-- callbacks have no authority once the user edits the search or closes it.
function Q:moreResults(r)
    if r.paging then return end
    local pageToken={}
    r.paging=pageToken
    self:watchRequest(r)
    local function page()
        if self.request~=r or r.paging~=pageToken then return end
        if safe(C_AuctionHouse.IsThrottledMessageSystemReady)==false then
            C_Timer.After(.15,page)
            return
        end
        local ok,err
        if r.key then ok,err=call(C_AuctionHouse.RequestMoreItemSearchResults,r.key)
        else ok,err=call(C_AuctionHouse.RequestMoreBrowseResults) end
        if not ok then self:requestFailed(r,err) end
    end
    page()
end

function Q:browse(added)
    local r=self.request
    if not r or not r.sent or r.key then return end
    local ah=C_AuctionHouse
    r.found=r.found or {}
    local function collect(rows)
        for _,row in ipairs(rows or {}) do
            local k=Q.key(row.itemKey)
            if k and k.battlePetSpeciesID==0 then
                local id=token(k)
                local c=r.found[id]
                if not c then
                    c={key=k,token=id}
                    r.found[id]=c
                end
                if Q.positive(row.minPrice) then c.price=row.minPrice end
                c.qty=row.totalQuantity or c.qty
            end
        end
    end
    if type(added)=="table" and added[1] then collect(added)
    else collect(safe(ah.GetBrowseResults)) end
    if safe(ah.HasFullBrowseResults)==false then
        r.paging=nil
        return self:moreResults(r)
    end
    -- Some clients send just the last page as the event payload.
    if added then collect(safe(ah.GetBrowseResults)) end
    local matches,unknown={},0
    local needle=r.name:lower()
    for _,c in pairs(r.found) do
        c.name=Q.name(c.key)
        c.unit=c.price
        if c.name:find("^Item #") then
            unknown=unknown+1
            safe(C_Item and C_Item.RequestLoadItemDataByID,c.key.itemID)
            if not r.all then matches[#matches+1]=c end
        elseif c.name:lower():find(needle,1,true) then
            matches[#matches+1]=c
        end
    end
    if unknown>0 and r.all and (r.retries or 0)<5 then
        r.retries=(r.retries or 0)+1
        C_Timer.After(.15,function() if self.request==r then self:browse() end end)
        return
    end
    table.sort(matches,cheaper)
    self.request=nil
    if r.all then return self:startMatches(r.name,matches,unknown) end
    if #matches==1 and matches[1].name:lower()==needle then
        return self:send({key=matches[1].key,started=GetTime()})
    end
    self.choices=matches
    self.choiceQuery={name=r.name,at=GetTime(),unknown=unknown}
    self:message(#matches==0 and "No match. Try the item ID or a shorter name." or
        "Pick one item or click Find all to buy across matching names.")
end

function Q:startMatches(name,matches,unknown)
    local g={name=name,list={},byKey={},sent=0,missed=unknown or 0}
    for _,c in ipairs(matches) do
        local info=safe(C_AuctionHouse.GetItemKeyInfo,c.key)
        if not c.name:find("^Item #") and c.name:lower():find(name:lower(),1,true)
            and not (info and info.isCommodity) then
            g.byKey[c.token]=c
        end
    end
    if not next(g.byKey) then
        return self:message("No matching single items. Use Find for commodities.")
    end
    self.group=g
    self.selection=nil
    self.o={name=name}
    self.db.lastItem=self.o
    self.dirty=false
    self:orderMatches()
end

-- Merge the cheapest unsubmitted auction for each suffix. Browse minima
-- only prioritize searches. An unchecked row can never be sent to PlaceBid.
-- Prefetch the next few names while the player buys the current auction.
function Q:orderMatches()
    local g=self.group
    if not g then return end
    local list={}
    for _,c in pairs(g.byKey) do
        local b=c.book
        if b then
            while b.rows[b.head] and self.db.used[b.rows[b.head].ref] do
                Q.consume(b,b.rows[b.head])
            end
            local head=b.rows[b.head]
            c.price=head and head.unit
            c.qty=head and head.tier.qty
        end
        if not c.failed and (not b or c.price) then list[#list+1]=c end
    end
    table.sort(list,cheaper)
    g.list=list
    self.book=list[1] and list[1].book
    self.note=nil
    self:draw()
    if self.request or self.invalidMax or self.sending then return end
    for i=1,math.min(g.singleCache and 1 or 5,#list) do
        local c=list[i]
        if c.price and (self.cap and c.price>self.cap or c.price>GetMoney()) then break end
        if not c.book then
            return self:send({choice=c,group=g,key=c.key,started=GetTime()})
        end
    end
end

-- Some clients discard the previous item key as soon as a new search
-- starts. Switch to one key at a time if the head was evicted. A missing
-- cache is never a reason to jump to a more expensive suffix.
function Q:reloadMatch(evicted)
    local g=self.group
    if evicted then g.singleCache=true end
    g.list[1].book=nil
    self:orderMatches()
end

function Q:matchResults(k,commodity)
    local g,r=self.group,self.request
    if not g or commodity then return end
    local c=g.byKey[token(k)]
    if not c then return end
    local pending=r and r.group==g and r.choice==c and r.sent
    if not pending and not c.book then return end
    local ah=C_AuctionHouse
    if pending and safe(ah.HasFullItemSearchResults,c.key)==false and ah.RequestMoreItemSearchResults then
        r.paging=nil
        return self:moreResults(r)
    end
    if pending then self.request=nil end
    local b=Q.read(c.key,false,self.db.used)
    b.at=GetTime()
    c.book=b
    self:orderMatches()
    C_Timer.After(25.1,function() if self.group==g and self.book==b then self:draw() end end)
end

function Q:nextMatch()
    local c=self.group.list[1]
    if not c then return nil,"No more matching singles. Click Find all to refresh." end
    if self.cap and c.price and c.price>self.cap then
        return nil,"Next price "..Q.coins(c.price).." exceeds your max."
    end
    if c.price and c.price>GetMoney() then return nil,"Not enough gold for the next item." end
    if not c.book then return nil,"Checking "..c.name.."..." end
    if GetTime()-c.book.at>25 then return nil,"Click or scroll to refresh this match." end
    return c.book.rows[c.book.head]
end

-- Exact selections and purchase validation ------------------------------

function Q:pick(i)
    if self.group then
        local c=self.group.list[i]
        if c and c.price then self:put(self.limit,coins(c.price));self:applyMax() end
    elseif self.choices then
        local choice=self.choices[(self.page-1)*5+i]
        if choice then self:select(choice.key);self:search() end
    elseif self.book and not self.request and not self.quote and not self.dirty then
        local tier=self.book.tiers[(self.book.first or 1)+i-1]
        if tier then
            self:put(self.limit,coins(tier.unit))
            self:applyMax()
        end
    end
end
function Q:load(k,commodity)
    local b=Q.read(k,commodity,self.db.used)
    b.at=GetTime()
    self.book=b;self.request=nil;self.choices=nil
    self:message(nil)
    C_Timer.After(25.1,function() if self.book==b then self:draw() end end)
end
function Q:results(payload,commodity)
    local r=self.request
    local k=Q.key(payload)
    if not k or k.battlePetSpeciesID~=0 then return end
    local want=r and r.key or self.book and self.book.key
    if type(payload)=="number" then
        k=want and want.itemID==payload and want or Q.key(safe(ah().MakeItemKey,payload) or payload)
    end
    self.last={key=k,commodity=commodity,at=GetTime()}
    if self.group and shown() then return self:matchResults(k,commodity) end
    if not shown() or not want or not Q.matches(want,k) or r and not r.sent then return end
    if not r and (not self.book or self.book.commodity~=commodity) then return end
    if self.o and self.o.key and self.o.key.itemID==k.itemID then self.o.key=k;self.selection=k end
    self:load(k,commodity)
end
function Q:useAH()
    local last=self.last
    if not last then return self:message("Open an item in the auction house first.") end
    self:select(last.key)
    if GetTime()-last.at>20 then return self:search() end
    self:clear();self:bind(last.key);self:load(last.key,last.commodity)
    self.book.at=last.at
end
function Q:next()
    local b,o=self.book,self.o
    if self.dirty then return end
    if self.invalidMax then return nil,"Invalid max. Enter 2g 50s or 2.50, or leave it blank." end
    if self.group then return self:nextMatch() end
    if self.request or not b or not o then return end
    if GetTime()-b.at>25 then return nil,"Results expired. Click Find to refresh." end
    local low=b.tiers[b.first or 1]
    if not low then return nil,b.commodity and "No stock. Click Find to refresh." or "No more single buyouts. Click Find to refresh." end
    if self.cap and low.unit>self.cap then return nil,"Lowest price exceeds your max." end
    if low.unit>GetMoney() then return nil,"Not enough gold for one item." end
    if not b.commodity then return b.rows[b.head] end
    return low
end
function Q:buyItem(row)
    local b=self.book
    local g=self.group
    local displayed=row.unit
    local live=safe(ah().GetItemSearchResultInfo,b.key,row.index)
    if g and not live and safe(ah().HasSearchResults,b.key)==false then
        return self:reloadMatch(true)
    end
    if not live or live.auctionID~=row.ref or Q.equipment(live,b.key)~=row.unit or self.db.used[row.ref] then
        local fresh=Q.read(b.key,false,self.db.used)
        fresh.at=b.at
        if g then
            g.list[1].book=fresh
            self:orderMatches()
        else self.book=fresh end
        b=self.book
        row=self:next()
        if not row then return self:draw() end
        if not self.cap and row.unit>displayed then
            return self:message("Price rose to "..coins(row.unit)..". Click again to buy at this price.")
        end
        live=safe(ah().GetItemSearchResultInfo,b.key,row.index)
        if not live or live.auctionID~=row.ref or Q.equipment(live,b.key)~=row.unit then
            return self:message("Listings changed. Refresh with Find.")
        end
    end
    if self.cap and row.unit>self.cap or row.unit>GetMoney() or self.db.used[row.ref] then return end
    self.sending=true
    local ok,why=call(ah().PlaceBid,row.ref,row.unit)
    self.sending=nil
    if not ok then return self:message(why) end
    self.db.used[row.ref]=time()
    if self.recordPurchase then self:recordPurchase(b.key.itemID,1,row.unit) end
    if g and self.group==g then
        g.sent=g.sent+1
        return self:orderMatches()
    end
    if self.book==b then Q.consume(b,row) else self.book=nil end
    self:message(nil)
end
function Q:quoteReady(unit,total)
    local q=self.quote
    if not q then return end
    if not Q.positive(unit) or not Q.positive(total) or unit>q.unit or
        total>q.expected or total>GetMoney() or q.total and q.total~=total then
        self:cancelQuote();return self:message("Price changed or too high. Click Find to refresh.")
    end
    q.total=total
    self:message("Server quote. Click Buy to submit this quantity.")
end
function Q:commodity(row)
    local o,q=self.o,self.quote
    if not q then
        local book=Q.read(self.book.key,true,self.db.used)
        local low=book.tiers[1]
        if not low or low.unit~=row.unit then
            book.at=self.book.at;self.book=book
            return self:message("Price changed. Request a fresh quote.")
        end
        -- Ordinary clicks are always for one. Shift explicitly asks for
        -- a bulk quote at the current lowest price, never higher tiers.
        local n=safe(IsShiftKeyDown) and math.min(row.qty,low.qty,math.floor(GetMoney()/row.unit)) or 1
        if n<1 then return self:message("Not enough gold.") end
        q={id=o.key.itemID,qty=n,expected=row.unit*n,unit=row.unit,cap=self.cap,expires=GetTime()+8}
        self.quote=q
        self:message("Waiting for the auction house quote...")
        self.internal=true
        local ok,err=call(ah().StartCommoditiesPurchase,q.id,n)
        self.internal=nil
        if not ok then self.quote=nil;return self:message(err) end
        C_Timer.After(8,function()
            if self.quote==q then self:cancelQuote();self:message("Quote expired. Request a new one.") end
        end)
        return
    end
    if not q.total then return end
    local book=Q.read(self.book.key,true,self.db.used)
    local low=book.tiers[1]
    if GetTime()>q.expires or q.id~=o.key.itemID or self.cap~=q.cap or
        not low or low.qty<q.qty or low.unit~=q.unit or q.total>GetMoney() or q.total>q.expected then
        self:cancelQuote();self.book=nil;return self:message("Quote changed. Click Find to refresh.")
    end
    self.internal=true
    local ok,why=call(ah().ConfirmCommoditiesPurchase,q.id,q.qty)
    self.internal=nil
    self.quote=nil;self.book=nil
    if not ok then return self:message(why) end
    if self.recordPurchase then self:recordPurchase(q.id,q.qty,q.total or q.unit*q.qty) end
    self:message("Purchase submitted. Verify delivery in the mail.")
end
function Q:press(wheel)
    if not shown() or self.sending or self.internal then return end
    if wheel and not self.group and (not self.book or self.book.commodity) then return end
    if not ready() then return self:message("Auction house busy. Repeat when ready.") end
    local row,why=self:next()
    if self.group and not row then
        if not self.invalidMax and self.book and GetTime()-self.book.at>25 then
            return self:reloadMatch(false)
        end
        return self:orderMatches()
    end
    if not row then return self:message(why or "Click Find first.") end
    if self.book.commodity then self:commodity(row) else self:buyItem(row) end
end
