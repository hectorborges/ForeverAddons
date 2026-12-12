--[[--------------------------------------------------------------------------
EZBuy - drag a vendor's item into the slot, type how many you want, and scroll
to buy them.

Ported to World of Warcraft: Forever (interface 16001).  The original was
written against a 20.x client, so three things had to change for this one:

  * `GetItemIcon` no longer exists here; the icon comes from C_Item.
  * The saved variable was shadowed by a local table, so "Max Buy" was lost on
    every reload - it is now read from and written to EZBuyDB.
  * Merchant item data is asked for in the shapes this client has (the classic
    GetMerchantItemInfo, then C_MerchantFrame.GetItemInfo), and
    GetMerchantItemMaxStack is optional.

Behaviour is unchanged: with a ceiling typed in, one scroll buys the whole
ceiling in the vendor's own stack multiples (the client caps how much one call
can buy); with the ceiling at 0, one scroll buys one purchase unit.  When the
ceiling is reached the panel says Bought All! and waits for Buy More.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local EZBuy = CreateFrame("Frame", "EZBuyFrame", UIParent, "BackdropTemplate")
ns.EZBuy = EZBuy

EZBuy.VERSION = "1.1.0"

local DEFAULTS = {
	maxBuy = 0,     -- 0 = one purchase unit per scroll
	itemID = nil,   -- the vendor item in the slot, remembered between visits
}

local ONE_CALL = 200   -- fallback chunk size when the client cannot say

--------------------------------------------------------------------------------
-- Saved settings
--------------------------------------------------------------------------------

local db

local function DB()
	if not db then
		EZBuyDB = (type(EZBuyDB) == "table") and EZBuyDB or {}
		for key, value in pairs(DEFAULTS) do
			if EZBuyDB[key] == nil then EZBuyDB[key] = value end
		end
		db = EZBuyDB
	end
	return db
end

local function Save(key, value)
	local store = DB()
	store[key] = value
	return value
end

--------------------------------------------------------------------------------
-- Client helpers
--------------------------------------------------------------------------------

local function ItemName(itemID)
	if not itemID then return nil end
	if _G.C_Item and type(_G.C_Item.GetItemInfo) == "function" then
		local ok, name = pcall(_G.C_Item.GetItemInfo, itemID)
		if ok and type(name) == "string" and name ~= "" then return name end
	end
	if type(_G.GetItemInfo) == "function" then
		local ok, name = pcall(_G.GetItemInfo, itemID)
		if ok and type(name) == "string" and name ~= "" then return name end
	end
	return nil
end

local function ItemIcon(itemID)
	if not itemID then return nil end

	local api = _G.C_Item
	if api and type(api.GetItemIconByID) == "function" then
		local ok, icon = pcall(api.GetItemIconByID, itemID)
		if ok and icon then return icon end
	end

	-- The icon is the 10th return of GetItemInfo; read it through a table so the
	-- positional count cannot drift.
	local function From(call)
		if type(call) ~= "function" then return nil end
		local values = { pcall(call, itemID) }
		if not values[1] then return nil end
		local texture = values[11]
		if type(texture) == "string" and texture ~= "" then return texture end
		return nil
	end

	return From(api and api.GetItemInfo) or From(_G.GetItemInfo)
end

local function Num(value)
	if type(value) == "number" and value == value then return value end
	if type(value) == "string" then
		local number = tonumber(value)
		if number and number == number then return number end
	end
	return nil
end

local function MerchantCount()
	local count = _G.GetMerchantNumItems and _G.GetMerchantNumItems() or 0
	return Num(count) or 0
end

--- The index this item sits at in the open merchant's list, or nil.
local function MerchantIndex(itemID)
	itemID = Num(itemID)
	if not itemID then return nil end

	-- The link is the authority: it carries the exact item, count and all.
	for index = 1, MerchantCount() do
		local link = _G.GetMerchantItemLink and _G.GetMerchantItemLink(index)
		local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
		if id == itemID then return index end
	end
	if type(_G.GetMerchantItemID) == "function" then
		for index = 1, MerchantCount() do
			local ok, id = pcall(_G.GetMerchantItemID, index)
			if ok and Num(id) == itemID then return index end
		end
	end
	return nil
end

--- The merchant's own record for a slot, in whichever shape this client has.
local function MerchantInfo(index)
	if type(_G.GetMerchantItemInfo) == "function" then
		local ok, name, texture, price, stack, available, purchasable, usable, extended =
			pcall(_G.GetMerchantItemInfo, index)
		if ok then
			return {
				name = name,
				texture = texture,
				price = Num(price),
				stack = Num(stack),
				available = Num(available),
				purchasable = purchasable,
				extended = Num(extended),
			}
		end
	end
	local api = _G.C_MerchantFrame
	if api and type(api.GetItemInfo) == "function" then
		local ok, info = pcall(api.GetItemInfo, index)
		if ok and type(info) == "table" then return info end
	end
	return nil
end

local function StackSize(index)
	local info = MerchantInfo(index)
	local stack = info and (Num(info.stack) or Num(info.stackSize)) or 1
	stack = math.floor(stack)
	if stack < 1 then stack = 1 end
	return stack
end

local function MaxPerCall(index)
	if type(_G.GetMerchantItemMaxStack) == "function" then
		local ok, value = pcall(_G.GetMerchantItemMaxStack, index)
		value = ok and Num(value) or nil
		if value and value > 0 then return math.floor(value) end
	end
	return ONE_CALL
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local targetID      -- the item in the slot
local session = 0   -- how many have been bought towards the ceiling

--------------------------------------------------------------------------------
-- The panel
--------------------------------------------------------------------------------

EZBuy:SetSize(130, 82)
EZBuy:SetFrameStrata("DIALOG")
EZBuy:SetPoint("CENTER", _G.MerchantFrame or UIParent, "RIGHT", 75, 0)
EZBuy:SetBackdrop({
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 16,
	insets = { left = 5, right = 5, top = 5, bottom = 5 },
})
EZBuy:SetMovable(true)
EZBuy:EnableMouse(true)
EZBuy:SetClampedToScreen(true)
EZBuy:RegisterForDrag("LeftButton")
EZBuy:SetScript("OnDragStart", function(self) self:StartMoving() end)
EZBuy:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
EZBuy:Hide()

-- The slot.  Its textures are made here rather than borrowed from
-- ItemButtonTemplate, whose child names differ between client builds.
local slot = CreateFrame("Button", nil, EZBuy)
slot:SetSize(36, 36)
slot:SetPoint("TOPLEFT", 12, -12)

slot.border = slot:CreateTexture(nil, "BACKGROUND")
slot.border:SetAllPoints()
slot.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
slot.border:SetTexCoord(0.15, 0.85, 0.15, 0.85)

slot.icon = slot:CreateTexture(nil, "ARTWORK")
slot.icon:SetPoint("TOPLEFT", 2, -2)
slot.icon:SetSize(32, 32)
slot.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

slot.empty = slot:CreateTexture(nil, "ARTWORK")
slot.empty:SetAllPoints(slot.icon)
slot.empty:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
slot.empty:SetAlpha(0.25)

local title = EZBuy:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
title:SetPoint("TOPLEFT", slot, "TOPRIGHT", 8, -2)
title:SetText("Max Buy:")

local maxBox = CreateFrame("EditBox", nil, EZBuy, "InputBoxTemplate")
maxBox:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 2, -6)
maxBox:SetSize(46, 20)
maxBox:SetAutoFocus(false)
maxBox:SetNumeric(true)
maxBox:SetMaxLetters(6)
maxBox:SetText("0")

local hint = EZBuy:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
hint:SetPoint("TOPLEFT", maxBox, "BOTTOMLEFT", -2, -6)
hint:SetPoint("RIGHT", EZBuy, "RIGHT", -8, 0)
hint:SetJustifyH("LEFT")
hint:SetText("Drop a vendor item here")

-- "Bought all" notice, under the panel.
local donePanel = CreateFrame("Frame", nil, EZBuy, "BackdropTemplate")
donePanel:SetSize(130, 60)
donePanel:SetPoint("TOP", EZBuy, "BOTTOM", 0, -2)
donePanel:SetBackdrop({
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 16,
	insets = { left = 5, right = 5, top = 5, bottom = 5 },
})
donePanel:Hide()

local doneText = donePanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
doneText:SetPoint("TOP", 0, -8)
doneText:SetText("Bought All!")

local moreButton = CreateFrame("Button", nil, donePanel, "UIPanelButtonTemplate")
moreButton:SetSize(90, 20)
moreButton:SetPoint("BOTTOM", 0, 8)
moreButton:SetText("Buy More")
moreButton:SetScript("OnClick", function()
	session = 0
	donePanel:Hide()
	hint:SetText("Scroll to buy")
end)

local function ShowTarget()
	if targetID then
		slot.icon:SetTexture(ItemIcon(targetID))
		slot.icon:SetShown(true)
		slot.empty:Hide()
		hint:SetText("Scroll to buy")
	else
		slot.icon:SetTexture(nil)
		slot.icon:Hide()
		slot.empty:Show()
		hint:SetText("Drop a vendor item here")
	end
end

local function SetTarget(itemID)
	targetID = Num(itemID)
	Save("itemID", targetID)
	session = 0
	donePanel:Hide()
	ShowTarget()
end

local function Flash(text)
	hint:SetText(text)
	if C_Timer and C_Timer.After then
		C_Timer.After(2, function()
			if targetID then hint:SetText("Scroll to buy") else hint:SetText("Drop a vendor item here") end
		end)
	end
end

--------------------------------------------------------------------------------
-- Buying
--------------------------------------------------------------------------------

--- Buy towards the ceiling with one scroll.
-- @return true when something was bought, plus a reason when nothing was
local function BuyTarget()
	if not targetID then return false, "no_item" end
	local frame = _G.MerchantFrame
	if not (frame and frame:IsVisible()) then return false, "no_merchant" end

	local index = MerchantIndex(targetID)
	if not index then return false, "not_sold" end

	local stack = StackSize(index)
	local ceiling = Num(DB().maxBuy) or 0

	if ceiling <= 0 then
		-- No ceiling: one purchase unit per wheel notch, which is what the
		-- original addon did.
		local ok = pcall(_G.BuyMerchantItem, index, stack)
		if not ok then return false, "refused" end
		session = session + stack
		return true, stack
	end

	local left = ceiling - session
	if left < stack then
		donePanel:Show()
		return false, "done"
	end

	local perCall = MaxPerCall(index)
	local bought = 0
	while left >= stack do
		local chunk = math.min(left, perCall)
		chunk = chunk - (chunk % stack)
		if chunk <= 0 then break end
		if not pcall(_G.BuyMerchantItem, index, chunk) then break end
		left = left - chunk
		session = session + chunk
		bought = bought + chunk
	end

	if bought == 0 then return false, "refused" end
	if (ceiling - session) < stack then donePanel:Show() end
	return true, bought
end
ns.BuyTarget = BuyTarget

--------------------------------------------------------------------------------
-- Input
--------------------------------------------------------------------------------

local function CursorTarget()
	local kind, id, link

	if type(_G.GetCursorInfo) == "function" then
		local ok, a, b, c = pcall(_G.GetCursorInfo)
		if ok then kind, id, link = a, b, c end
	end
	if kind == "merchant" then
		local itemLink = _G.GetMerchantItemLink and _G.GetMerchantItemLink(id)
		local itemID = type(itemLink) == "string" and tonumber(itemLink:match("item:(%d+)")) or nil
		if not itemID and type(_G.GetMerchantItemID) == "function" then
			local ok, value = pcall(_G.GetMerchantItemID, id)
			itemID = ok and Num(value) or nil
		end
		return itemID
	end
	if kind == "item" then
		local itemID = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
		return itemID
	end
	return nil
end

slot:SetScript("OnReceiveDrag", function()
	local itemID = CursorTarget()
	if type(_G.ClearCursor) == "function" then pcall(_G.ClearCursor) end
	if itemID then
		SetTarget(itemID)
	else
		Flash("That was not an item")
	end
end)

slot:SetScript("OnClick", function()
	-- Clicking the slot empties it, as in the original.
	SetTarget(nil)
end)

slot:SetScript("OnEnter", function(self)
	if not targetID then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(ItemName(targetID) or ("item " .. targetID))
	GameTooltip:Show()
end)
slot:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- Exposed for the offline tests (and /ezbuy debug): the widgets the tests drive.
EZBuy.slot = slot
EZBuy.maxBox = maxBox
EZBuy.hint = hint
EZBuy.donePanel = donePanel
EZBuy.moreButton = moreButton

EZBuy:EnableMouseWheel(true)
EZBuy:SetScript("OnMouseWheel", function()
	if not targetID then
		Flash("Drop a vendor item here")
		return
	end
	local ok, why = BuyTarget()
	if ok then return end
	if why == "not_sold" then
		Flash("This vendor does not sell it")
	elseif why == "no_merchant" then
		Flash("Open a vendor first")
	elseif why == "refused" then
		Flash("The vendor refused that")
	end
end)

maxBox:SetScript("OnTextChanged", function(self, userInput)
	local value = tonumber(self:GetText()) or 0
	value = math.max(0, math.min(999999, math.floor(value)))
	Save("maxBuy", value)
end)

maxBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local Events = CreateFrame("Frame")
EZBuy.events = Events

local function Register(event) pcall(Events.RegisterEvent, Events, event) end
Register("ADDON_LOADED")
Register("MERCHANT_SHOW")
Register("MERCHANT_CLOSED")

Events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 ~= ADDON then return end
		DB()
		maxBox:SetText(tostring(DB().maxBuy or 0))
		if DB().itemID then
			targetID = DB().itemID
			ShowTarget()
		end

	elseif event == "MERCHANT_SHOW" then
		session = 0
		donePanel:Hide()
		EZBuy:Show()
		if targetID then
			ShowTarget()
			if not MerchantIndex(targetID) then
				hint:SetText("This vendor does not sell it")
			end
		else
			ShowTarget()
		end

	elseif event == "MERCHANT_CLOSED" then
		session = 0
		donePanel:Hide()
		EZBuy:Hide()
	end
end)

--------------------------------------------------------------------------------
-- Slash command
--------------------------------------------------------------------------------

local function Say(text)
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99EZBuy|r " .. tostring(text))
	elseif print then
		print("|cff33ff99EZBuy|r " .. tostring(text))
	end
end
ns.Say = Say

local function HandleSlash(input)
	input = tostring(input or ""):gsub("%s+", "")
	if input ~= "" then
		local value = tonumber(input)
		if value then
			value = math.max(0, math.min(999999, math.floor(value)))
			Save("maxBuy", value)
			maxBox:SetText(tostring(value))
			Say("max buy set to " .. value .. (value == 0 and " (one unit per scroll)" or "") .. ".")
			return
		end
	end
	Say(("v%s - max buy %d, item %s. Drop a vendor item on the slot, then scroll. /ezbuy <n> sets the ceiling (0 = one unit per scroll)."):format(
		EZBuy.VERSION, Num(DB().maxBuy) or 0,
		targetID and (ItemName(targetID) or ("item " .. targetID)) or "none"))
end

SLASH_EZBUY1 = "/ezbuy"
SLASH_EZBUY2 = "/ezb"
SlashCmdList["EZBUY"] = HandleSlash
