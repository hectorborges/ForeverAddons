--[[--------------------------------------------------------------------------
A small stand-in for the Forever client, used only by the offline tests.
Frames are permissive; anything the addon calls that is not implemented here
returns the widget itself, which is enough to exercise the addon without a
renderer.
---------------------------------------------------------------------------]]--

local M = {}

M.calls = {}
M.merchant = {}          -- [index] = { itemID =, stack =, maxStack =, available = }
M.cursor = nil           -- { kind, id, link }
M.chat = {}
M.timers = {}
M.visible = true

local function ResetWorld()
	M.calls = {}
	M.merchant = {}
	M.cursor = nil
	M.chat = {}
	M.timers = {}
	M.visible = true
end
M.ResetWorld = ResetWorld

local function Record(what, ...)
	M.calls[#M.calls + 1] = { what = what, args = { ... } }
end
M.Record = Record

function M.CallCount(what)
	local count = 0
	for _, call in ipairs(M.calls) do
		if call.what == what then count = count + 1 end
	end
	return count
end

function M.LastCall(what)
	for index = #M.calls, 1, -1 do
		if M.calls[index].what == what then return M.calls[index] end
	end
end

function M.SayContains(needle)
	for _, line in ipairs(M.chat) do
		if tostring(line):find(needle, 1, true) then return true, line end
	end
	return false
end

--------------------------------------------------------------------------------
-- Widgets
--------------------------------------------------------------------------------

local Widget = {}
Widget.__index = Widget

local function NewWidget(kind, name, parent)
	local widget = setmetatable({
		kind = kind,
		name = name,
		parent = parent,
		shown = true,
		width = 100,
		height = 20,
		text = "",
		scripts = {},
		textures = {},
		children = {},
	}, Widget)
	if name then M[name] = widget end
	return widget
end

function Widget:SetSize(w, h) self.width, self.height = w, h end
function Widget:SetWidth(w) self.width = w end
function Widget:SetHeight(h) self.height = h end
function Widget:GetWidth() return self.width end
function Widget:GetHeight() return self.height end
function Widget:SetPoint() end
function Widget:ClearAllPoints() end
function Widget:SetAllPoints() end
function Widget:SetParent(parent) self.parent = parent end
function Widget:GetParent() return self.parent end
function Widget:SetFrameStrata() end
function Widget:SetFrameLevel() end
function Widget:SetBackdrop() end
function Widget:SetBackdropColor() end
function Widget:SetBackdropBorderColor() end
function Widget:SetMovable() end
function Widget:SetClampedToScreen() end
function Widget:EnableMouse() end
function Widget:EnableMouseWheel(enabled) self.wheel = enabled end
function Widget:RegisterForDrag() end
function Widget:RegisterForClicks() end
function Widget:StartMoving() end
function Widget:StopMovingOrSizing() end
function Widget:RegisterEvent(event)
	local events = rawget(self, "events")
	if not events then events = {}; rawset(self, "events", events) end
	events[event] = true
end
function Widget:UnregisterEvent() end
function Widget:SetScript(kind, fn) self.scripts[kind] = fn end
function Widget:GetScript(kind) return self.scripts[kind] end
function Widget:Show() self.shown = true end
function Widget:Hide() self.shown = false end
function Widget:IsShown() return self.shown end
function Widget:IsVisible() return self.shown end
function Widget:GetName() return self.name end
function Widget:SetText(text)
	self.text = tostring(text or "")
	-- The client tells the addon about a text change; the tests rely on it.
	local handler = self.scripts and self.scripts["OnTextChanged"]
	if handler then handler(self, false) end
end
function Widget:GetText() return self.text end
function Widget:SetNumeric() end
function Widget:SetAutoFocus() end
function Widget:SetMaxLetters() end
function Widget:SetJustifyH() end
function Widget:SetJustifyV() end
function Widget:SetFocus() self.focused = true end
function Widget:ClearFocus() self.focused = false end
function Widget:SetAlpha(alpha) self.alpha = alpha end
function Widget:SetTexCoord() end
function Widget:SetShown(shown) self.shown = shown and true or false end
function Widget:SetTextColor(...) self.textColor = { ... } end
function Widget:SetTexture(texture) self.texture = texture end
function Widget:GetTexture() return self.texture end
function Widget:CreateTexture() return NewWidget("Texture", nil, self) end
function Widget:CreateFontString() return NewWidget("FontString", nil, self) end
function Widget:GetChildren() return self.children end

--------------------------------------------------------------------------------
-- Environment
--------------------------------------------------------------------------------

local function MakeEnv()
	local env = {}
	env._G = env
	setmetatable(env, { __index = _G })

	env.print = function(...) end
	env.UIParent = NewWidget("Frame", "UIParent")
	env.GameTooltip = NewWidget("GameTooltip", "GameTooltip")
	env.GameTooltip.SetOwner = function(self, owner) self.owner = owner end
	env.GameTooltip.SetText = function(self, text) self.text = text end
	env.GameTooltip.Show = function(self) self.shown = true end
	env.GameTooltip.Hide = function(self) self.shown = false end
	env.SlashCmdList = {}
	env.DEFAULT_CHAT_FRAME = {
		AddMessage = function(_, text) M.chat[#M.chat + 1] = tostring(text) end,
	}
	env.C_Timer = {
		After = function(_, fn) M.timers[#M.timers + 1] = fn end,
	}
	env.CreateFrame = function(kind, name, parent)
		local widget = NewWidget(kind or "Frame", name, parent)
		if name then env[name] = widget end
		return widget
	end

	-- The merchant the tests buy from.
	local merchant = NewWidget("Frame", "MerchantFrame")
	merchant.IsVisible = function(self) return M.visible end
	env.MerchantFrame = merchant

	env.GetMerchantNumItems = function()
		local count = 0
		for index in pairs(M.merchant) do if index > count then count = index end end
		return count
	end
	env.GetMerchantItemLink = function(index)
		local row = M.merchant[index]
		if not row then return nil end
		return ("|cffffffff|Hitem:%d:0:0:0:0:0:0:0|h[Item %d]|h|r"):format(row.itemID, row.itemID)
	end
	env.GetMerchantItemID = function(index)
		local row = M.merchant[index]
		return row and row.itemID or nil
	end
	env.GetMerchantItemInfo = function(index)
		local row = M.merchant[index]
		if not row then return nil end
		return "Item " .. row.itemID, 134400, row.price or 100, row.stack or 1,
			row.available or 200, true, true, nil
	end
	env.GetMerchantItemMaxStack = function(index)
		local row = M.merchant[index]
		return row and row.maxStack or nil
	end
	env.BuyMerchantItem = function(index, count)
		Record("BuyMerchantItem", index, count)
		return true
	end
	env.GetCursorInfo = function()
		local cursor = M.cursor
		if not cursor then return nil end
		return cursor.kind, cursor.id, cursor.link
	end
	env.ClearCursor = function() M.cursor = nil; Record("ClearCursor") end

	env.C_Item = {
		GetItemInfo = function(itemID)
			return "Item " .. tostring(itemID), nil, 1, 1, 1, "Trade Goods", nil, 20, nil,
				"Interface\\Icons\\INV_Misc_Thread_01"
		end,
		GetItemIconByID = function(itemID) return "Interface\\Icons\\INV_Misc_Thread_01" end,
	}
	env.GetItemInfo = env.C_Item.GetItemInfo

	return env
end

local addonSource
do
	local path = rawget(_G, "EZBUY_ADDON_PATH")
	assert(type(path) == "string", "the test runner must set EZBUY_ADDON_PATH")
	local handle = assert(io.open(path, "rb"))
	addonSource = handle:read("*a")
	handle:close()
end

--- A fresh instance of the addon.  `saved` reuses a SavedVariables table, the
--- way a reload would.
function M.LoadAddon(saved)
	local env = MakeEnv()
	local chunk = assert(load(addonSource, "@EZBuy.lua", "t", env))
	env.__ns = {}
	if saved then env.EZBuyDB = saved end
	chunk("EZBuy", env.__ns)
	env.__addonName = "EZBuy"
	M.env = env
	return env
end

function M.Fire(env, event, arg1)
	local addon = env.__ns and env.__ns.EZBuy
	local frame = addon and addon.events
	local handler = frame and frame:GetScript("OnEvent")
	if handler then handler(frame, event, arg1) end
end

function M.FlushTimers(limit)
	local guard = 0
	while #M.timers > 0 do
		local fn = table.remove(M.timers, 1)
		fn()
		guard = guard + 1
		if guard > (limit or 100) then break end
	end
end

_G.Mock = M
return M
