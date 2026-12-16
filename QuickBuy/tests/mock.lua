Q={}
local w={}
local mt={__index=function(_,k) return w[k] or function() end end}
function CreateFrame(_,name,parent)
    local f=setmetatable({visible=true,scripts={},text="",children={},parent=parent},mt)
    if parent then table.insert(parent.children,f) end
    if name then _G[name]=f end
    return f
end
function w:CreateTexture() return CreateFrame("Texture",nil,self) end
function w:CreateFontString() return CreateFrame("FontString",nil,self) end
function w:SetScript(e,fn) self.scripts[e]=fn end
function w:GetScript(e) return self.scripts[e] end
function w:SetSize(x,y) self.size={x,y} end
function w:SetPoint(...) self.point={...} end
function w:SetText(text) self.text=tostring(text) end
function w:GetText() return self.text end
function w:SetShown(s) self.visible=not not s end
function w:IsShown() return self.visible end
function w:Show() self.visible=true end
function w:Hide() self.visible=false;if self.scripts.OnHide then self.scripts.OnHide(self) end end
UIParent=CreateFrame("Frame")
AuctionHouseFrame=CreateFrame("Frame",nil,UIParent)
UISpecialFrames={};SlashCmdList={}
Enum={AuctionHouseSortOrder={Buyout=4,Price=5},PlayerInteractionType={Auctioneer=5}}
gold=1381863;now=100;ready=true;combat=false
function GetMoney() return gold end
function GetTime() return now end
function time() return math.floor(now) end
function InCombatLockdown() return combat end
local timers={}
C_Timer={After=function(delay,cb) timers[#timers+1]={at=now+delay,cb=cb} end}
function advance(t)
    now=now+t
    for i=#timers,1,-1 do
        if now>=timers[i].at then local x=table.remove(timers,i);x.cb() end
    end
end
function hooksecurefunc(t,k,fn)
    local old=t[k]
    t[k]=function(...) local r=old(...);fn(...);return r end
end
function fire(event,...) Q.driver.scripts.OnEvent(Q.driver,event,...) end
function click(btn) btn.scripts.OnClick(btn,"LeftButton") end
function wheel() Q.pad.scripts.OnMouseWheel(Q.pad,-1) end
function input(field,v) field:SetText(v);field.scripts.OnTextChanged(field,true) end
items={};bulk={};queries={};bids={};quotes={};buys={};browse={};reads=0
local names={[7944]="Dazzling Mithril Rapier",[4304]="Thick Leather",[8193]="Nightscape Pants"}
ah={};C_AuctionHouse=ah
ah.MakeItemKey=function(id) return {itemID=id,itemLevel=id==7944 and 48 or 0} end
ah.GetItemKeyInfo=function(k) return {itemName=names[k.itemID],isCommodity=k.itemID==4304} end
ah.IsThrottledMessageSystemReady=function() return ready end
ah.SendSearchQuery=function(k,sorts,owned)
    assert(sorts[1].sortOrder==(k.itemID==4304 and 5 or 4) and owned==false)
    queries[#queries+1]=k
end
ah.SendBrowseQuery=function(q) searchName=q.searchString end
ah.GetBrowseResults=function() return browse end
ah.GetNumItemSearchResults=function(k) return #items end
ah.GetItemSearchResultInfo=function(k,i) reads=reads+1;return items[i] end
ah.GetNumCommoditySearchResults=function(id) return #bulk end
ah.GetCommoditySearchResultInfo=function(id,i) return bulk[i] end
ah.PlaceBid=function(id,total)
    if refuse then return refuse end
    bids[#bids+1]={id=id,total=total}
end
ah.StartCommoditiesPurchase=function(id,n) quotes[#quotes+1]={id=id,n=n} end
ah.ConfirmCommoditiesPurchase=function(id,n) buys[#buys+1]={id=id,n=n} end
ah.CancelCommoditiesPurchase=function() end
