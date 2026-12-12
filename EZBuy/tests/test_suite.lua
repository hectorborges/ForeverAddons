--[[--------------------------------------------------------------------------
EZBuy offline tests.

    python tests/run_tests.py
---------------------------------------------------------------------------]]--

local Mock = assert(_G.Mock, "mock_wow.lua must be loaded first")

local passed, failed = 0, 0
local failures = {}

local function Group(name)
	print("")
	print("== " .. name)
end

local function ok(condition, message, detail)
	if condition then
		passed = passed + 1
		print("  ok  : " .. message)
	else
		failed = failed + 1
		local text = message .. (detail ~= nil and (" (got " .. tostring(detail) .. ")") or "")
		failures[#failures + 1] = text
		print("  FAIL: " .. text)
	end
end

local function eq(got, want, message)
	ok(got == want, message, tostring(got) .. ", wanted " .. tostring(want))
end

--------------------------------------------------------------------------------
-- Fixtures
--------------------------------------------------------------------------------

local THREAD = 4291

local function Setup(opts)
	opts = opts or {}
	Mock.ResetWorld()
	local env = Mock.LoadAddon(opts.saved)
	Mock.Fire(env, "ADDON_LOADED", "EZBuy")

	Mock.merchant = {
		{ itemID = 3371, stack = 1, maxStack = 200 },                   -- empty vial
		{ itemID = THREAD, stack = opts.stack or 5, maxStack = opts.maxStack or 20 },
		{ itemID = 2321, stack = 1, maxStack = 200 },                   -- fine thread
	}
	Mock.visible = opts.visible ~= false
	return env, env.__ns.EZBuy
end

local function DropThread()
	Mock.cursor = { kind = "merchant", id = 2 }
	local env = Mock.env
	env.__ns.EZBuy.slot:GetScript("OnReceiveDrag")()
end

local function Scroll(times)
	local env = Mock.env
	local frame = env.EZBuyFrame
	local handler = frame:GetScript("OnMouseWheel")
	for _ = 1, (times or 1) do handler(frame, -1) end
end

--------------------------------------------------------------------------------
-- 1. The slot
--------------------------------------------------------------------------------

Group("the panel appears with the merchant and waits for an item")

do
	local env, addon = Setup()
	ok(not env.EZBuyFrame:IsShown(), "hidden before a merchant is opened")
	Mock.Fire(env, "MERCHANT_SHOW")
	ok(env.EZBuyFrame:IsShown(), "shown when the merchant opens")
	eq(addon.hint:GetText(), "Drop a vendor item here", "and asks for an item")
	Mock.Fire(env, "MERCHANT_CLOSED")
	ok(not env.EZBuyFrame:IsShown(), "hidden when the merchant closes")
end

Group("dragging a vendor item into the slot takes it")

do
	local env, addon = Setup()
	Mock.Fire(env, "MERCHANT_SHOW")
	DropThread()
	eq(addon.hint:GetText(), "Scroll to buy", "the hint changes")
	ok(addon.slot.icon:GetTexture() ~= nil, "the slot shows the item's icon")
	ok(Mock.LastCall("ClearCursor") ~= nil, "the cursor is cleared after the drop")
end

Group("clicking the slot empties it")

do
	local env, addon = Setup()
	Mock.Fire(env, "MERCHANT_SHOW")
	DropThread()
	addon.slot:GetScript("OnClick")()
	eq(addon.hint:GetText(), "Drop a vendor item here", "the hint goes back")
	Scroll()
	eq(Mock.CallCount("BuyMerchantItem"), 0, "scrolling buys nothing with an empty slot")
end

--------------------------------------------------------------------------------
-- 2. Buying with the wheel
--------------------------------------------------------------------------------

Group("no ceiling: one purchase unit per scroll")

do
	local env, addon = Setup({ stack = 5 })
	Mock.Fire(env, "MERCHANT_SHOW")
	DropThread()
	Scroll()
	local call = Mock.LastCall("BuyMerchantItem")
	ok(call ~= nil, "a purchase happened")
	eq(call and call.args[1], 2, "from the merchant slot holding the item")
	eq(call and call.args[2], 5, "one purchase unit of five")
end

Group("a ceiling is bought in the vendor's own stack multiples")

do
	local env, addon = Setup({ stack = 5, maxStack = 20 })
	Mock.Fire(env, "MERCHANT_SHOW")
	DropThread()
	addon.maxBox:SetText("25")

	Scroll()
	local buys = {}
	for _, call in ipairs(Mock.calls) do
		if call.what == "BuyMerchantItem" then buys[#buys + 1] = call end
	end
	eq(#buys, 2, "25 is two purchases: the 20 cap, then 5")
	eq(buys[1] and buys[1].args[2], 20, "the first call is capped at the client's maximum")
	eq(buys[2] and buys[2].args[2], 5, "the rest is the remainder")
	ok(addon.donePanel:IsShown(), "Bought All! is announced")

	Scroll()
	eq(Mock.CallCount("BuyMerchantItem"), 2, "scrolling again buys nothing")
end

Group("Buy More resets the ceiling")

do
	local env, addon = Setup({ stack = 5, maxStack = 20 })
	Mock.Fire(env, "MERCHANT_SHOW")
	DropThread()
	addon.maxBox:SetText("25")
	Scroll()
	addon.moreButton:GetScript("OnClick")()
	ok(not addon.donePanel:IsShown(), "the notice goes away")
	Scroll()
	eq(Mock.CallCount("BuyMerchantItem"), 4, "another 25 is bought")
end

Group("an item this vendor does not sell is refused")

do
	local env, addon = Setup()
	Mock.Fire(env, "MERCHANT_SHOW")
	-- item 5000 is not on this merchant's list
	Mock.cursor = { kind = "item", id = 5000, link = "|cffffffff|Hitem:5000|h[Other]|h|r" }
	addon.slot:GetScript("OnReceiveDrag")()
	Scroll()
	eq(Mock.CallCount("BuyMerchantItem"), 0, "nothing is bought")
	ok(addon.hint:GetText():find("does not sell", 1, true) ~= nil,
		"and the panel says why", addon.hint:GetText())
end

Group("nothing is bought with the merchant closed")

do
	local env, addon = Setup({ visible = false })
	Mock.Fire(env, "MERCHANT_SHOW")
	DropThread()
	Scroll()
	eq(Mock.CallCount("BuyMerchantItem"), 0, "no purchase without an open merchant")
end

--------------------------------------------------------------------------------
-- 3. Settings survive a reload
--------------------------------------------------------------------------------

Group("the ceiling is saved")

do
	local saved = {}
	local env, addon = Setup({ saved = saved })
	Mock.Fire(env, "MERCHANT_SHOW")
	DropThread()
	addon.maxBox:SetText("40")
	eq(saved.maxBuy, 40, "the ceiling is written to EZBuyDB")
	eq(saved.itemID, THREAD, "so is the item in the slot")

	-- A reload: a fresh addon, same SavedVariables.
	local env2 = Mock.LoadAddon(saved)
	Mock.Fire(env2, "ADDON_LOADED", "EZBuy")
	eq(env2.__ns.EZBuy.maxBox:GetText(), "40", "the ceiling comes back")
end

Group("slash command")

do
	local env, addon = Setup()
	Mock.Fire(env, "ADDON_LOADED", "EZBuy")
	env.SlashCmdList["EZBUY"]("15")
	ok(Mock.SayContains("max buy set to 15"), "the ceiling can be set from chat")
	env.SlashCmdList["EZBUY"]("")
	ok(Mock.SayContains("max buy 15"), "and is reported back")
end

--------------------------------------------------------------------------------
-- Report
--------------------------------------------------------------------------------

print("")
print(("%d passed, %d failed"):format(passed, failed))
if failed > 0 then
	print("")
	for _, message in ipairs(failures) do print("  - " .. message) end
	error(("%d test(s) failed"):format(failed), 0)
end
print("ALL TESTS PASSED")
