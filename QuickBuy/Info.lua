local addon,Q=...
local F=Q.panel
local W=224
local ink={.055,.064,.071}
local line={.22,.245,.255}
local gold={1,.8,.39}
local white={.94,.94,.90}
local grey={.70,.75,.75}
local mint={.39,.96,.74}
local red={.90,.45,.40}
local I=CreateFrame("Frame","QuickBuyInfo",UIParent)
Q.infoFrame=I
I:SetFrameStrata("DIALOG")
I:SetClampedToScreen(true)
I:SetWidth(W)
I:SetPoint("TOPLEFT",F,"TOPRIGHT",4,0)
I:SetPoint("BOTTOMLEFT",F,"BOTTOMRIGHT",4,0)
I:Hide()
local function rect(parent,x,y,w,h,c)
    local t=parent:CreateTexture(nil,"BACKGROUND")
    t:SetPoint("TOPLEFT",x,-y);t:SetSize(w,h);t:SetColorTexture(c[1],c[2],c[3],1)
    return t
end
local function label(parent,x,y,w,h,txt,color,font,align)
    local l=parent:CreateFontString(nil,"OVERLAY",font or "GameFontHighlightSmall")
    l:SetPoint("TOPLEFT",x,-y);l:SetSize(w,h);l:SetJustifyH(align or "LEFT")
    l:SetTextColor(unpack(color or white));l:SetText(txt or "")
    return l
end
local back=I:CreateTexture(nil,"BACKGROUND")
back:SetPoint("TOPLEFT",0,0);back:SetPoint("BOTTOMRIGHT",0,0)
back:SetColorTexture(ink[1],ink[2],ink[3],1)
rect(I,0,0,W,2,gold)
rect(I,0,36,W,1,line)
label(I,12,4,170,29,"More Info",gold,"GameFontNormalLarge")
local itemName=label(I,12,38,200,28,"",white,"GameFontHighlightSmall")
local function section(text,y)
    return label(I,12,y,200,16,text,gold,"GameFontNormalSmall")
end
section("Buying",68)
local rows={}
local function row(key,text,y)
    rows[key.."Label"]=label(I,12,y,108,16,text,grey,"GameFontHighlightSmall")
    rows[key]=label(I,112,y,100,16,"-",white,"GameFontHighlightSmall","RIGHT")
end
row("gold","Gold on hand",86)
row("max","Max each",104)
row("canBuy","Can buy now",122)
row("cost","Max buy cost",140)
row("totalProfit","Max buy profit",158)
section("Salvage Deals value",182)
row("price","Current price",200)
row("value","DE value (5% cut)",218)
row("profit","Profit / buy",236)
row("margin","Profit margin",254)
row("gph","Profit / hour",272)
local note=label(I,12,293,200,55,"",grey,"GameFontHighlightSmall")
rect(I,0,350,W,1,line)
label(I,12,353,140,17,"Estimated Profits",gold,"GameFontNormal")
rows.estimatedCount=label(I,112,354,100,15,"0 bought",grey,"GameFontHighlightSmall","RIGHT")
rows.estimated=label(I,12,369,200,21,"0g 00s 00c",mint,"GameFontNormalLarge")
Q.infoRows=rows
Q.infoName=itemName
Q.infoNote=note
Q.infoSession={id=nil,count=0,cost=0,items={}}
local valueKeys={"gold","max","canBuy","cost","totalProfit","price","value","profit","margin","gph","estimated"}

local function api()
    local a=_G.SalvageDealsAPI
    if type(a)=="table" and type(a.DisenchantValue)=="function" then return a end
end
local function settings(a)
    if a and type(a.Settings)=="function" then
        local ok,s=pcall(a.Settings)
        if ok and type(s)=="table" then return s end
    end
    return {}
end
local function deValue(a,id,cut)
    local ok,value,estimate,why=pcall(a.DisenchantValue,id,cut)
    if not ok then return nil,nil,tostring(value) end
    return value,estimate,why
end
local function rounded(n)
    return math.floor((tonumber(n) or 0)+.5)
end
local function money(n)
    return Q.coins(rounded(n))
end
local function signed(n)
    local v=rounded(n)
    if v>0 then return "+"..Q.coins(v) end
    if v<0 then return "-"..Q.coins(-v) end
    return Q.coins(0)
end
local function percent(v)
    local p=rounded(v*100)
    if p>0 then return "+"..p.."%" end
    return p.."%"
end
local function target()
    if Q.group then
        local c=Q.group.list and Q.group.list[1]
        if not c or not c.key then return end
        local b=c.book
        local price
        if b then
            local t=b.tiers[b.first or 1]
            price=t and t.unit
        end
        price=price or c.price
        return {key=c.key,itemID=c.key.itemID,book=b,price=price,
            approximate=(not b) and price~=nil,
            name=c.name or Q.name(c.key)}
    end
    local b=Q.book
    if not b or not b.key then return end
    local t=b.tiers[b.first or 1]
    local name=Q.o and Q.o.name
    if not name then name=Q.name(b.key) end
    return {key=b.key,itemID=b.key.itemID,book=b,price=t and t.unit,
        approximate=false,name=name}
end
local function affordable(book,cap,gold)
    local units,cost=0,0
    if not book or not book.tiers then return units,cost end
    for i=book.first or 1,#book.tiers do
        local t=book.tiers[i]
        local price,qty=t.unit,t.qty or 0
        if price and price>0 and qty>0 then
            if cap and price>cap then break end
            if cost+price<=gold then
                local take=math.min(qty,math.floor((gold-cost)/price))
                units=units+take;cost=cost+take*price
            end
        end
    end
    return units,cost
end
local function update()
    local a=api()
    local s=settings(a)
    local cut=tonumber(s.cut) or .05
    local seconds=(tonumber(s.buySeconds) or 2)+(tonumber(s.deSeconds) or 3)
    local gold=GetMoney and GetMoney() or 0
    local t=target()
    local cache={}
    local function getValue(id)
        if not a or not id then return end
        local c=cache[id]
        if c then return c[1],c[2],c[3] end
        local v,e,why=deValue(a,id,cut)
        cache[id]={v,e,why}
        return v,e,why
    end
    for _,k in ipairs(valueKeys) do
        rows[k]:SetText("-");rows[k]:SetTextColor(unpack(white))
    end
    rows.valueLabel:SetText(("DE value (%g%% cut)"):format(cut*100))
    rows.gold:SetText(Q.coins(gold))
    if Q.invalidMax then rows.max:SetText("Invalid")
    elseif Q.cap then rows.max:SetText(Q.coins(Q.cap))
    else rows.max:SetText("No limit") end
    local session=Q.infoSession
    if not session then
        session={id=nil,count=0,cost=0,items={}};Q.infoSession=session
    end
    local bought=session.count or 0
    rows.estimatedCount:SetText(("%d bought"):format(bought))
    rows.estimatedCount:SetTextColor(unpack(grey))
    local runningMissing=false
    if bought==0 then
        rows.estimated:SetText(Q.coins(0))
        rows.estimated:SetTextColor(unpack(mint))
    elseif a then
        local total,missing,partial=0,false,false
        for id,item in pairs(session.items or {}) do
            local v=getValue(id)
            if v then
                total=total+item.count*v.net-item.cost
                if not v.complete then partial=true end
            else
                missing=true
            end
        end
        if missing then
            runningMissing=true
        else
            rows.estimated:SetText((partial and "~" or "")..signed(total))
            rows.estimated:SetTextColor(unpack(total>=0 and mint or red))
        end
    else
        runningMissing=true
    end
    local value,estimate,why
    if t then value,estimate,why=getValue(t.itemID) end
    local partial=value and not value.complete
    if not t then
        itemName:SetText("No item selected")
    else
        itemName:SetText(t.name or ("Item #"..tostring(t.itemID)))
        local units,cost
        if t.book and not Q.invalidMax then
            units,cost=affordable(t.book,Q.cap,gold)
            rows.canBuy:SetText(tostring(units))
            rows.cost:SetText(Q.coins(cost))
        end
        if t.price then
            rows.price:SetText((t.approximate and "~" or "")..money(t.price))
        end
        if value then
            rows.value:SetText((partial and "~" or "")..money(value.net))
        end
        if value and t.price and t.price>0 then
            local profit=value.net-t.price
            local flag=partial or t.approximate
            rows.profit:SetText((flag and "~" or "")..signed(profit))
            rows.profit:SetTextColor(unpack(profit>=0 and mint or red))
            local margin=profit/t.price
            rows.margin:SetText((flag and "~" or "")..percent(margin))
            rows.margin:SetTextColor(unpack(margin>=0 and mint or red))
            if seconds>0 then
                local rate=profit*3600/seconds/10000
                rows.gph:SetText((flag and "~" or "")..("%.2fg/h"):format(rate))
                rows.gph:SetTextColor(unpack(rate>=0 and mint or red))
            end
            if t.book and not Q.invalidMax then
                local total=units*value.net-cost
                rows.totalProfit:SetText((partial and "~" or "")..signed(total))
                rows.totalProfit:SetTextColor(unpack(total>=0 and mint or red))
            end
        end
    end
    local notes={}
    if not t then
        notes[#notes+1]="Search an item or use Find all to see buying and Salvage Deals info."
    else
        if not a then
            notes[#notes+1]="Salvage Deals needed for DE value, profit and gold/hour."
        elseif value then
            if not value.complete then notes[#notes+1]="Partial DE value: missing material prices." end
        elseif why then
            notes[#notes+1]="No DE value: "..why.."."
        else
            notes[#notes+1]="No DE value for this item."
        end
        if not t.book then
            if t.price then notes[#notes+1]="Counts need a verified listing; price is an estimate."
            elseif Q.group then notes[#notes+1]="Checking listing details..."
            else notes[#notes+1]="No listings yet; click Find." end
        elseif not t.price then
            notes[#notes+1]="No buyouts left; click Find to refresh."
        elseif Q.invalidMax then
            notes[#notes+1]="Max each is invalid; fix or clear it."
        elseif Q.cap and t.price>Q.cap then
            notes[#notes+1]="Next price is above your max."
        end
        if t.book and t.book.at and GetTime()-(t.book.at or 0)>25 then
            notes[#notes+1]="Listings are over 25s old; click Find to refresh."
        end
    end
    if runningMissing then
        notes[#notes+1]="Running total needs a DE value for every bought item."
    end
    Q.infoNote:SetText(table.concat(notes," "))
end

local function place()
    local screen=UIParent and UIParent.GetWidth and UIParent:GetWidth() or 0
    local right=F.GetRight and F:GetRight()
    local left=F.GetLeft and F:GetLeft()
    if screen>0 and right and left and screen-right<W+4 and left>=W+4 then
        I:ClearAllPoints()
        I:SetPoint("TOPRIGHT",F,"TOPLEFT",-4,0)
        I:SetPoint("BOTTOMRIGHT",F,"BOTTOMLEFT",-4,0)
        return
    end
    I:ClearAllPoints()
    I:SetPoint("TOPLEFT",F,"TOPRIGHT",4,0)
    I:SetPoint("BOTTOMLEFT",F,"BOTTOMRIGHT",4,0)
end
function Q:refreshInfo()
    local view=self.db and self.db.infoVisible and self.open and F:IsShown()
    if not view then
        I:Hide()
        if self.moreInfo and self.moreInfo.label then self.moreInfo.label:SetText("More Info") end
        return
    end
    place()
    I:Show()
    if self.moreInfo and self.moreInfo.label then self.moreInfo.label:SetText("Hide Info") end
    update()
end
function Q:toggleInfo()
    if not self.db then return end
    self.db.infoVisible=not self.db.infoVisible
    self:refreshInfo()
end
function Q:hideInfo()
    I:Hide()
    if self.moreInfo and self.moreInfo.label then self.moreInfo.label:SetText("More Info") end
end
-- The running total belongs to the current search text/item. Searching the
-- same thing again (for example to refresh or rescan) keeps the tally.
function Q:infoSearch(id)
    local session=self.infoSession
    if session and session.id==id then return end
    self.infoSession={id=id,count=0,cost=0,items={}}
end
function Q:recordPurchase(itemID,count,cost)
    itemID=tonumber(itemID)
    count=tonumber(count) or 0
    cost=tonumber(cost) or 0
    if not itemID or count<=0 then return end
    local session=self.infoSession
    if not session then
        session={id=nil,count=0,cost=0,items={}}
        self.infoSession=session
    end
    session.count=(session.count or 0)+count
    session.cost=(session.cost or 0)+cost
    local item=session.items[itemID]
    if not item then
        item={count=0,cost=0}
        session.items[itemID]=item
    end
    item.count=item.count+count
    item.cost=item.cost+cost
    if self.panel and self.panel:IsShown() then self:refreshInfo() end
end
-- Set Max each from the Salvage Deals disenchant value, leaving `profit`
-- copper per item. Never guess from a partial or unavailable value.
function Q:quickMax(profit)
    local t=target()
    if not t or not t.itemID then return self:message("Search an item first.") end
    local a=api()
    if not a then return self:message("Salvage Deals is not active or needs an update; cannot set max from its value.") end
    local cut=tonumber(settings(a).cut) or .05
    local value,estimate,why=deValue(a,t.itemID,cut)
    if not value then return self:message("No Salvage Deals value: "..(why or "unavailable")..".") end
    if not value.complete then return self:message("Salvage Deals value is missing material prices.") end
    local cap=math.floor(value.net-profit+.000001)
    if cap<1 then return self:message("Salvage Deals value is not high enough for that profit.") end
    self:put(self.limit,Q.coins(cap))
    self:applyMax()
    self:message("Max set to "..Q.coins(cap).." from Salvage Deals value.")
end
local hooked,pending=false,false
local function schedule()
    if pending then return end
    pending=true
    C_Timer.After(.2,function() pending=false;Q:refreshInfo() end)
end
local function hook()
    if hooked then return end
    local a=api()
    if not (a and type(a.Events)=="table" and type(a.Events.On)=="function") then return end
    hooked=true
    local names={}
    local e=a.Event or {}
    if e.PRICES_UPDATED then names[#names+1]=e.PRICES_UPDATED end
    if e.MODEL_UPDATED then names[#names+1]=e.MODEL_UPDATED end
    if e.SETTINGS then names[#names+1]=e.SETTINGS end
    for _,name in ipairs(names) do pcall(a.Events.On,a.Events,name,schedule) end
end
local events=CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent",function() hook() end)
hook()
