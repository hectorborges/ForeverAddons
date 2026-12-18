local addon,Q=...
_G.BINDING_HEADER_QUICKBUY="QuickBuy"
_G["BINDING_NAME_CLICK QuickBuyAction:LeftButton"]="Buy next auction or request / confirm bulk quote"
local coins=Q.coins
local F=CreateFrame("Frame","QuickBuyPanel",UIParent)
Q.panel=F
F:SetSize(384,393);F:SetFrameStrata("DIALOG");F:SetClampedToScreen(true)
F:SetMovable(true);F:EnableMouse(true);F:RegisterForDrag("LeftButton")
F:SetScript("OnDragStart",function(self) self:StartMoving() end)
F:SetScript("OnDragStop",function(self) self:StopMovingOrSizing();Q.moved=true;if Q.refreshInfo then Q:refreshInfo() end end)
F:Hide()
local ink={.055,.064,.071}
local line={.22,.245,.255}
local gold={1,.8,.39}
local white={.94,.94,.90}
local grey={.70,.75,.75}
local mint={.39,.96,.74}
local function rect(parent,x,y,w,h,c)
    local t=parent:CreateTexture(nil,"BACKGROUND")
    t:SetPoint("TOPLEFT",x,-y);t:SetSize(w,h);t:SetColorTexture(c[1],c[2],c[3],1)
    return t
end
local function label(parent,x,y,w,h,txt,color,font,align)
    local l=parent:CreateFontString(nil,"OVERLAY",font or "GameFontHighlight")
    l:SetPoint("TOPLEFT",x,-y);l:SetSize(w,h);l:SetJustifyH(align or "LEFT")
    l:SetTextColor(unpack(color or white));l:SetText(txt or "")
    return l
end
local function button(parent,x,y,w,h,txt,fn,tip,color,font,name)
    local b=CreateFrame("Button",name,parent)
    b:SetSize(w,h);b:SetPoint("TOPLEFT",x,-y)
    b.bg=rect(b,0,0,w,h,color or {.14,.17,.18})
    b.label=label(b,2,0,w-4,h,txt,white,font or "GameFontNormalSmall","CENTER")
    b:SetScript("OnClick",fn)
    b:SetScript("OnEnter",function(self)
        self.bg:SetAlpha(.72)
        if GameTooltip and tip then
            GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
            GameTooltip:SetText(tip,1,.89,.62,true);GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave",function(self) self.bg:SetAlpha(1);if GameTooltip then GameTooltip:Hide() end end)
    return b
end
local function input(x,y,w,n)
    local e=CreateFrame("EditBox",nil,F,"InputBoxTemplate")
    e:SetSize(w,26);e:SetPoint("TOPLEFT",x,-y);e:SetAutoFocus(false);e:SetMaxLetters(n)
    e:SetScript("OnEscapePressed",function(self) self:ClearFocus() end)
    e:SetScript("OnEnterPressed",function(self)
        self:ClearFocus()
        if self==Q.item or not (Q.book or Q.group or Q.request or Q.choices) then Q:search() end
    end)
    e:SetScript("OnTextChanged",function(self,user)
        if Q.setting or not user then return end
        if self==Q.limit then return Q:applyMax() end
        Q.selection=nil;Q:clear();Q.dirty=true
        Q:message("Press Enter or click Find.")
    end)
    return e
end
function Q:put(field,v)
    self.setting=true;field:SetText(tostring(v or ""));self.setting=nil
end
function Q:select(k)
    self:clear();self.selection=Q.key(k);self.dirty=true
    local name=Q.name(k)
    self:put(self.item,name)
    self:message("Item #"..k.itemID.." selected. Click Find.")
end
function Q:fields(o)
    self.selection=Q.key(o.key)
    self:put(self.item,o.name)
end
local function drop()
    if not GetCursorInfo then return end
    local kind,id=GetCursorInfo()
    if kind=="item" and Q.positive(id) then
        Q:select(Q.key(Q.safe(C_AuctionHouse.MakeItemKey,id) or id))
        ClearCursor();if Q.open then Q:search() end
    end
end
rect(F,0,0,384,393,ink)
rect(F,0,0,384,2,gold)
rect(F,0,36,384,1,line)
label(F,14,4,130,29,"QuickBuy",gold,"GameFontNormalLarge")
local badge=label(F,130,5,205,26,"",grey,"GameFontHighlightSmall","RIGHT")
button(F,347,6,24,24,"X",function() Q.db.visible=false;F:Hide() end,"Close QuickBuy. Use /qb to reopen.")
Q.item=input(21,46,174,240)
Q.item:SetScript("OnReceiveDrag",drop);F:SetScript("OnReceiveDrag",drop)
Q.find=button(F,202,46,66,25,"Find",function()
    Q.item:ClearFocus();Q.limit:ClearFocus();Q:search()
end,"Search by name, item ID or link.",{.32,.245,.105},"GameFontHighlight")
Q.findAll=button(F,278,46,92,25,"Find all",function()
    Q.item:ClearFocus();Q.limit:ClearFocus();Q:search(true)
end,"Queue every single-item buyout whose name contains your text, across all suffixes. Use a specific name such as Diamond-Tip Bludgeon. Each click or wheel step buys one. A blank max has no limit.",{.10,.28,.24},"GameFontHighlight")
label(F,15,80,112,25,"Max each (optional)",grey,"GameFontHighlightSmall")
Q.limit=input(134,80,107,24)
Q.clearMax=button(F,247,81,21,23,"X",function()
    Q:put(Q.limit,"");Q:applyMax()
end,"Clear your max. A blank field means no price limit.")
Q.import=button(F,278,80,92,25,"Use AH item",function() Q:useAH() end,
    "Use the latest auction house item search.")
label(F,15,108,112,23,"Value minus",grey,"GameFontHighlightSmall")
Q.max10=button(F,134,108,44,23,"10s",function()
    Q:quickMax(1000)
end,"Set Max each to the Salvage Deals disenchant value minus 10 silver.",{.08,.24,.20})
Q.max5=button(F,182,108,44,23,"5s",function()
    Q:quickMax(500)
end,"Set Max each to the Salvage Deals disenchant value minus 5 silver.",{.08,.24,.20})
Q.moreInfo=button(F,278,108,92,23,"More Info",function()
    Q:toggleInfo()
end,"Open or close the More Info side panel.",{.16,.19,.26})
local heading=label(F,15,138,257,20,"",gold,"GameFontNormalSmall")
local pager=label(F,274,138,46,20,"",grey,"GameFontHighlightSmall","RIGHT")
local function page(n)
    if Q.choices then Q.page=math.max(1,math.min(math.ceil(#Q.choices/5),Q.page+n));Q:draw() end
end
local prev=button(F,324,138,21,19,"<",function() page(-1) end)
local more=button(F,349,138,21,19,">",function() page(1) end)
Q.rows={}
for i=1,5 do
    local b=button(F,14,161+(i-1)*23,356,22,"",function() Q:pick(i) end,
        "Pick an exact item in Find mode. In Find all, click a row to set your max to its price. No purchase.",i%2==1 and {.103,.12,.13} or {.08,.094,.105})
    b.left=label(b,7,0,190,22,"",white,"GameFontHighlightSmall")
    b.mid=label(b,198,0,57,22,"",grey,"GameFontHighlightSmall","RIGHT")
    b.right=label(b,257,0,92,22,"",gold,"GameFontHighlightSmall","RIGHT")
    Q.rows[i]=b
end
local empty1=label(F,20,177,344,26,"",white,"GameFontHighlight","CENTER")
local empty2=label(F,25,204,334,47,"",grey,"GameFontHighlightSmall","CENTER")
local info=label(F,14,279,356,31,"",grey,"GameFontHighlightSmall","CENTER")
Q.pad=button(F,14,312,356,45,"",function() Q:press(false) end,
    "One click or wheel step buys one equipment auction. A blank max has no price limit. Commodities require a server quote and confirmation.",nil,"GameFontNormalLarge","QuickBuyAction")
Q.pad:EnableMouseWheel(true)
Q.pad:SetScript("OnMouseWheel",function(_,delta) if delta~=0 then Q:press(true) end end)
local hint=label(F,15,360,354,27,"",grey,"GameFontHighlightSmall","CENTER")
local function drawMatches(g,row,why)
    local lead=g.list[1]
    local capped=lead and lead.price and Q.cap and lead.price>Q.cap
    local expired=lead and lead.book and GetTime()-lead.book.at>25
    badge:SetText(("All matches   /   %d submitted"):format(g.sent))
    heading:SetText(("%d matching names   /   ~ estimate"):format(#g.list))
    prev:Hide();more:Hide();pager:SetText("")
    for i,w in ipairs(Q.rows) do
        local c=g.list[i]
        w:SetShown(c~=nil)
        if c then
            w.left:SetText(c.name)
            w.mid:SetText(c.book and ("x"..c.qty) or "")
            w.right:SetText((c.book and "" or "~")..coins(c.price))
            local over=c.price and Q.cap and c.price>Q.cap
            w.right:SetTextColor(unpack(over and grey or c.book and mint or gold))
        end
    end
    empty1:SetShown(not lead);empty2:SetShown(not lead)
    empty1:SetText("No more matching buyouts")
    empty2:SetText("Use Find all to refresh the list.")
    info:SetText(Q.invalidMax and "Invalid max. Use 2g 50s or 2.50, or leave it blank." or
        Q.note or why or (lead and lead.name) or "")
    local title
    if Q.invalidMax then title="Fix max price"
    elseif not lead then title="List finished"
    elseif capped then title="Max reached"
    elseif lead.price and lead.price>GetMoney() then title="Not enough gold"
    elseif expired then title="Refresh next auction"
    elseif row then title="Buy next   "..coins(row.unit)
    else title="Checking buyouts..." end
    Q.pad.label:SetText(title)
    if row then Q.pad.bg:SetColorTexture(.06,.34,.246,1) else Q.pad.bg:SetColorTexture(.14,.17,.18,1) end
    local limit=Q.invalidMax and "Invalid max" or Q.cap and ("Max "..coins(Q.cap)) or "No price limit"
    local action=g.missed>0 and ("%d unchecked. Retry Find all."):format(g.missed) or "Click or scroll to buy one at a time."
    hint:SetText(limit.."   /   "..action)
    if Q.refreshInfo then Q:refreshInfo() end
end
function Q:draw()
    if not F:IsShown() then return end
    local b,choices=self.book,self.choices
    local row,why=self:next()
    if self.group then return drawMatches(self.group,row,why) end
    local q=self.quote
    local ready=row and (not q or q.total)
    local cap=self.cap
    badge:SetText(not self.open and "Open the auction house" or self.request and "Searching" or
        b and ((b.commodity and "Bulk" or "Single").."   /   #"..b.key.itemID) or "Auction house")
    heading:SetText(choices and "Select one or click Find all" or b and "Unit price     /     Click a price to set your max" or "Find an item")
    prev:SetShown(choices and #choices>5 or false);more:SetShown(choices and #choices>5 or false)
    pager:SetText(choices and #choices>5 and (self.page.."/"..math.ceil(#choices/5)) or "")
    local any=false
    for i,w in ipairs(self.rows) do
        local v=choices and choices[(self.page-1)*5+i] or b and b.tiers[(b.first or 1)+i-1]
        w:SetShown(v~=nil)
        if v then
            any=true
            w.left:SetText(v.name or coins(v.unit))
            w.mid:SetText("x"..(v.qty or "?"))
            local ok=cap and v.unit and v.unit<=cap
            w.right:SetText(choices and coins(v.unit) or not cap and "" or ok and "In range" or "Over max")
            w.right:SetTextColor(unpack(choices and gold or ok and mint or grey))
        end
    end
    empty1:SetShown(not any);empty2:SetShown(not any)
    empty1:SetText(b and "No eligible buyouts" or "Enter an item name or ID")
    empty2:SetText(b and "Own listings, bids and multi-item equipment stacks are skipped." or
        "Find all groups names like Diamond-Tip.\nSet a max like 2g 50s or leave it blank.")
    info:SetText(self.invalidMax and "Invalid max. Use 2g 50s or 2.50, or leave it blank." or
        self.note or why or (not self.open and "Open the auction house first.") or
        (cap and "Max per item   "..coins(cap) or "No price limit"))
    local title="Find an item first"
    if self.request then title="Searching..."
    elseif b and GetTime()-b.at>25 then title="Refresh with Find"
    elseif q then title=q.total and ("Buy "..q.qty.." for "..coins(q.total)) or "Getting price..."
    elseif row then title=(b.commodity and "Quote 1   " or "Buy   ")..coins(row.unit)
    elseif b then title="No buy available" end
    self.pad.label:SetText(title)
    if ready then self.pad.bg:SetColorTexture(.06,.34,.246,1) else self.pad.bg:SetColorTexture(.14,.17,.18,1) end
    hint:SetText(b and b.commodity and "Shift-click to quote all affordable units at the lowest price." or
        "Click or scroll on Buy for one auction at a time.")
    if self.refreshInfo then self:refreshInfo() end
end
local launcher=CreateFrame("Button","QuickBuyLauncher",UIParent,"UIPanelButtonTemplate")
launcher:SetSize(104,24);launcher:SetText("QuickBuy");launcher:Hide()
local function show()
    if not Q.moved then
        F:ClearAllPoints()
        if AuctionHouseFrame and Q.open then F:SetPoint("TOPLEFT",AuctionHouseFrame,"TOPRIGHT",4,0)
        else F:SetPoint("CENTER",UIParent,"CENTER",0,0) end
    end
    F:Show();Q:draw()
end
local function toggle()
    if F:IsShown() then Q.db.visible=false;F:Hide() else Q.db.visible=true;show() end
end
launcher:SetScript("OnClick",toggle)
F:SetScript("OnHide",function() Q:clear();if Q.hideInfo then Q:hideInfo() end end)
table.insert(UISpecialFrames,"QuickBuyPanel")
local function init()
    if Q.db then return end
    QuickBuyDB=QuickBuyDB or {visible=true}
    Q.db=QuickBuyDB
    Q.db.used=Q.db.used or {}
    for id,at in pairs(Q.db.used) do if time()-at>86400 then Q.db.used[id]=nil end end
    Q.o=Q.db.lastItem
    if not Q.o and Q.db.order then
        Q.o={key=Q.db.order.key,name=Q.db.order.name}
        Q.db.lastItem=Q.o
    end
    if Q.o then Q:fields(Q.o) end
    Q.cap=Q.db.maxPrice
    Q:put(Q.limit,Q.cap and coins(Q.cap) or "")
    if hooksecurefunc and C_AuctionHouse then
        for _,fn in ipairs({"StartCommoditiesPurchase","ConfirmCommoditiesPurchase","CancelCommoditiesPurchase"}) do
            if type(C_AuctionHouse[fn])=="function" then
                pcall(hooksecurefunc,C_AuctionHouse,fn,function()
                    if Q.quote and not Q.internal then
                        Q.quote=nil;Q:message("Another commodity action replaced your quote.")
                    end
                end)
            end
        end
    end
end
local function opened()
    init()
    Q.open=true
    if AuctionHouseFrame then
        launcher:ClearAllPoints();launcher:SetPoint("BOTTOMRIGHT",AuctionHouseFrame,"TOPRIGHT",-10,3);launcher:Show()
    end
    if Q.db.visible then show() end
end
local driver=CreateFrame("Frame")
Q.driver=driver
for _,event in ipairs({"PLAYER_LOGIN","AUCTION_HOUSE_SHOW","AUCTION_HOUSE_CLOSED","PLAYER_REGEN_DISABLED",
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED","AUCTION_HOUSE_BROWSE_RESULTS_ADDED","AUCTION_HOUSE_BROWSE_FAILURE",
    "ITEM_SEARCH_RESULTS_UPDATED","ITEM_SEARCH_RESULTS_ADDED","COMMODITY_SEARCH_RESULTS_UPDATED","COMMODITY_SEARCH_RESULTS_ADDED",
    "COMMODITY_PRICE_UPDATED","COMMODITY_PRICE_UNAVAILABLE","COMMODITY_PURCHASE_FAILED","PLAYER_MONEY",
    "PLAYER_INTERACTION_MANAGER_FRAME_SHOW","PLAYER_INTERACTION_MANAGER_FRAME_HIDE"}) do
    pcall(driver.RegisterEvent,driver,event)
end
driver:SetScript("OnEvent",function(_,e,a,b)
    if e=="PLAYER_LOGIN" then init();if AuctionHouseFrame and AuctionHouseFrame:IsShown() then opened() end;return end
    if not Q.db then return end
    if e:find("^PLAYER_INTERACTION_MANAGER") then
        if not Enum or not Enum.PlayerInteractionType or a~=Enum.PlayerInteractionType.Auctioneer then return end
        e=e:find("_SHOW$") and "AUCTION_HOUSE_SHOW" or "AUCTION_HOUSE_CLOSED"
    end
    if e=="AUCTION_HOUSE_SHOW" then opened()
    elseif e=="AUCTION_HOUSE_CLOSED" then
        Q.open=false;Q.last=nil;Q:clear();F:Hide();launcher:Hide()
    elseif e=="PLAYER_REGEN_DISABLED" then Q:clear();Q:message("Click Find after combat.")
    elseif not Q.open then return
    elseif e=="AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then Q:browse()
    elseif e=="AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then Q:browse(a)
    elseif e=="AUCTION_HOUSE_BROWSE_FAILURE" and Q.request and not Q.request.key then
        Q.request=nil;Q:message("Name lookup failed. Try an item ID.")
    elseif e=="ITEM_SEARCH_RESULTS_UPDATED" or e=="ITEM_SEARCH_RESULTS_ADDED" then Q:results(a,false)
    elseif e=="COMMODITY_SEARCH_RESULTS_UPDATED" or e=="COMMODITY_SEARCH_RESULTS_ADDED" then Q:results(a,true)
    elseif e=="COMMODITY_PRICE_UPDATED" then Q:quoteReady(a,b)
    elseif e=="COMMODITY_PRICE_UNAVAILABLE" and Q.quote then Q.quote=nil;Q:message("Bulk price unavailable. Refresh with Find.")
    elseif e=="COMMODITY_PURCHASE_FAILED" and Q.quote then Q.quote=nil;Q:message("Bulk purchase failed. Check mail before retrying.")
    elseif e=="PLAYER_MONEY" and F:IsShown() then
        if Q.group then Q:orderMatches() else Q:draw() end
    end
end)
SLASH_QUICKBUY1="/qb";SLASH_QUICKBUY2="/quickbuy"
SlashCmdList.QUICKBUY=function(text)
    init()
    text=text:match("^%s*(.-)%s*$")
    if text=="" then return toggle() end
    Q.db.visible=true;show()
    local id,cap=text:match("^(%d+)%s+(.+)$")
    Q:clear();Q.selection=nil;Q.dirty=true
    Q:put(Q.item,id or text);Q:put(Q.limit,cap or "");Q:applyMax()
    if Q.open then Q:search() else Q:message("Open the auction house and click Find.") end
end
