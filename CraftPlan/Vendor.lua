--[[----------------------------------------------------------------------------
CraftPlan - buying a reagent from a vendor.

Some recipes take a material a vendor sells - a thread, a flux, a vial, a dye.
With that vendor open, clicking the reagent row buys it there instead of sending
the player to the auction house, the same way the auction house path works:

    click the row  ->  the button offers "Buy N x <item> ... <price>"
    click it       ->  BuyMerchantItem runs, inside the click

The vendor price is fixed and the client already knows the stock, so there is no
quote to wait for.  The confirmation stays because a reagent row is easy to hit
by accident, and because buying a whole vendor stack can be more than the row
asked for - the button says the amount that will actually be bought.

A purchase is rounded up to whole vendor stacks: a vendor that sells in fives
will not sell three.  Stock is respected; when the shelf is empty the click falls
through to the auction house as usual.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Vendor = {}
ns.Vendor = Vendor

local PENDING_LIFETIME = 60      -- a prepared purchase older than this is stale
local FALLBACK_PER_CALL = 200    -- when the client cannot say how much per call

Vendor.pending = nil             -- { itemID, index, units, unitPrice, totalPrice, at }

local function now()
    return GetTime and GetTime() or 0
end

--- The vendor window is open and this client has the APIs to buy from it.
function Vendor:IsOpen()
    local frame = _G.MerchantFrame
    if frame and frame.IsVisible then
        local ok, shown = pcall(frame.IsVisible, frame)
        if ok then return not not shown end
    end
    return false
end

function Vendor:Available()
    return self:IsOpen()
        and type(_G.GetMerchantNumItems) == "function"
        and (type(_G.GetMerchantItemLink) == "function" or type(_G.GetMerchantItemID) == "function")
        and type(_G.BuyMerchantItem) == "function"
end

local function MerchantCount()
    if type(_G.GetMerchantNumItems) ~= "function" then return 0 end
    local ok, count = pcall(_G.GetMerchantNumItems)
    count = ok and tonumber(count) or 0
    return math.max(0, math.floor(count))
end

--- The slot this item sits in on the open vendor, or nil.
function Vendor:Index(itemID)
    itemID = tonumber(itemID)
    if not itemID or not self:IsOpen() then return nil end

    for index = 1, MerchantCount() do
        local link = _G.GetMerchantItemLink and _G.GetMerchantItemLink(index)
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
        if id == itemID then return index end
    end
    if type(_G.GetMerchantItemID) == "function" then
        for index = 1, MerchantCount() do
            local ok, id = pcall(_G.GetMerchantItemID, index)
            if ok and tonumber(id) == itemID then return index end
        end
    end
    return nil
end

--- What the vendor charges and how it sells it.
-- @return table { name, price, stack, available, purchasable } or nil
function Vendor:Info(index)
    if not index then return nil end
    local info = {}

    if type(_G.GetMerchantItemInfo) == "function" then
        -- pcall prepends its own result, so the returns are read from a table.
        local values = { pcall(_G.GetMerchantItemInfo, index) }
        if values[1] then
            info.name = values[2]
            info.price = tonumber(values[4])
            info.stack = tonumber(values[5])
            info.available = tonumber(values[6])
            info.purchasable = values[7]
            info.extended = values[9] == true and 1 or tonumber(values[9])
        end
    end

    local api = _G.C_MerchantFrame
    if not info.price and api and type(api.GetItemInfo) == "function" then
        local ok, record = pcall(api.GetItemInfo, index)
        if ok and type(record) == "table" then
            info.name = info.name or record.name
            info.price = tonumber(record.price)
            info.stack = tonumber(record.stackCount) or tonumber(record.stackSize) or info.stack
            info.available = tonumber(record.numAvailable) or info.available
            info.purchasable = info.purchasable ~= nil and info.purchasable or record.isPurchasable
            info.extended = (record.hasExtendedCost or record.extendedCost == true) and 1
                or tonumber(record.extendedCost) or info.extended
        end
    end

    -- A purchase paid for with tokens or another currency is not a gold
    -- purchase.  GetMerchantItemCostInfo is the reliable signal here; the
    -- extended-cost flag may be missing on older builds.
    if type(_G.GetMerchantItemCostInfo) == "function" then
        local ok, costs = pcall(_G.GetMerchantItemCostInfo, index)
        if ok and tonumber(costs) and tonumber(costs) > 0 then info.extended = 1 end
    end

    if not info.price or info.price <= 0 then return nil end
    if info.purchasable == false then return nil end
    if info.extended and info.extended > 0 then return nil end   -- bought with tokens

    info.stack = math.max(1, math.floor(info.stack or 1))
    info.unitPrice = info.price / info.stack
    return info
end

local function PerCall(index)
    if type(_G.GetMerchantItemMaxStack) == "function" then
        local ok, value = pcall(_G.GetMerchantItemMaxStack, index)
        value = ok and tonumber(value) or nil
        if value and value > 0 then return math.floor(value) end
    end
    return FALLBACK_PER_CALL
end

function Vendor:Pending()
    local pending = self.pending
    if not pending then return nil end
    if (now() - (pending.at or 0)) > PENDING_LIFETIME then
        self.pending = nil
        return nil
    end
    return pending
end

function Vendor:Cancel()
    if not self.pending then return false end
    self.pending = nil
    if ns.RequestRefresh then ns:RequestRefresh() end
    return true
end

-- The row tooltip and the confirmation must show the same whole bundles.
function Vendor:OrderSize(info, units)
    local stack = info.stack
    units = math.max(1, math.floor(tonumber(units) or 1))
    local count = math.ceil(units / stack) * stack
    if info.available and info.available >= 0 then
        count = math.min(count, math.floor(info.available / stack) * stack)
    end
    return count
end

--- Prepare a vendor purchase for `units` of `itemID`.
--
-- Returns false when this vendor does not sell the item, so the caller can fall
-- through to the auction house.  `searchOnly` (shift-click) never buys.
function Vendor:Click(itemID, units, searchOnly, manual)
    if searchOnly then return false end
    if not self:Available() then return false end

    local index = self:Index(itemID)
    if not index then return false end
    local info = self:Info(index)
    if not info then return false end

    local stack = info.stack
    local count = self:OrderSize(info, units)
    if count < stack then return false end

    self.pending = {
        manual = manual,
        itemID = tonumber(itemID),
        index = index,
        units = count,
        stack = stack,
        unitPrice = info.unitPrice,
        totalPrice = (count / stack) * info.price,
        name = info.name,
        at = now(),
    }
    if ns.Profit then
        local allowed, reference, _, shortfall = ns.Profit:AllowOrder(itemID, count, self.pending)
        if not allowed then
            self.pending = nil
            return true -- handled here, do not fall through to the AH
        end
        self.pending.reference = reference
        self.pending.shortfall = shortfall
    end
    if ns.RequestRefresh then ns:RequestRefresh() end
    return true
end

--- Buy what Click prepared.  Must run inside the player's click.
function Vendor:Confirm()
    local pending = self:Pending()
    self.pending = nil
    if not pending then return false end

    if not self:IsOpen() then
        ns:Print("The vendor is closed - nothing was bought.")
        if ns.RequestRefresh then ns:RequestRefresh() end
        return false
    end

    -- The stock sheet can be reordered when the vendor's list refreshes, so the
    -- slot is looked up again rather than trusted from the click.
    local index = self:Index(pending.itemID)
    local info = self:Info(index)
    if not info or info.stack ~= pending.stack or info.unitPrice ~= pending.unitPrice
        or (info.available and info.available >= 0 and info.available < pending.units) then
        ns:Print("The vendor offer changed. Check the price and quantity again.")
        if ns.RequestRefresh then ns:RequestRefresh() end
        return false
    end
    if ns.Profit and not ns.Profit:AllowOrder(pending.itemID, pending.units, pending) then return false end
    local perCall = math.floor(PerCall(index) / info.stack) * info.stack
    local left, bought = pending.units, 0

    while left > 0 do
        local chunk = math.min(left, perCall)
        if chunk <= 0 then break end
        local ok, result = pcall(_G.BuyMerchantItem, index, chunk)
        if not ok or result == false then break end
        left = left - chunk
        bought = bought + chunk
    end

    if bought <= 0 then
        ns:Print(("The vendor refused that purchase of %s."):format(
            pending.name or ns:ItemName(pending.itemID)))
        if ns.RequestRefresh then ns:RequestRefresh() end
        return false
    end

    if ns.Session and ns.Session.VendorPurchase then
        ns.Session:VendorPurchase(pending.itemID, bought, bought * info.unitPrice)
    end
    ns:Print(("|cff6be88cBought %d x %s from the vendor for %s.|r"):format(
        bought, pending.name or ns:ItemName(pending.itemID),
        ns:Money((bought / info.stack) * info.price)))
    if ns.RequestRefresh then ns:RequestRefresh() end
    return true
end

--------------------------------------------------------------------------------
-- What a vendor always sells, and what it costs
--
-- A thread, a flux, a vial, a dye: the vendor's price is the price, and the
-- auction house is the wrong shop for them, so CraftPlan prices these materials
-- from the vendor rather than from the auction book.  Prices are learned from
-- any merchant the player opens (so a custom server's prices are picked up); an
-- item whose vendor price has not been seen yet is estimated from its vendor
-- value at the classic four-to-one ratio.
--------------------------------------------------------------------------------

local SUPPLIES = {
    [2320] = true,   -- Coarse Thread
    [2321] = true,   -- Fine Thread
    [4291] = true,   -- Silken Thread
    [8343] = true,   -- Heavy Silken Thread
    [14341] = true,  -- Rune Thread
    [2880] = true,   -- Weak Flux
    [3466] = true,   -- Strong Flux
    [3857] = true,   -- Coal
    [4289] = true,   -- Salt
    [2678] = true,   -- Mild Spices
    [2692] = true,   -- Hot Spices
    [3713] = true,   -- Soothing Spices
    [3371] = true,   -- Empty Vial
    [3372] = true,   -- Leaded Vial
    [8925] = true,   -- Crystal Vial
    [4470] = true,   -- Simple Wood
    [2604] = true,   -- Red Dye
    [2605] = true,   -- Green Dye
    [6260] = true,   -- Blue Dye
    [2324] = true,   -- Bleach
}
Vendor.Supplies = SUPPLIES

Vendor.prices = nil   -- itemID -> merchant offer (older saves stored a number)

local function PriceStore()
    if not Vendor.prices then
        local db = ns:DB()
        if type(db.vendor) ~= "table" then db.vendor = {} end
        Vendor.prices = db.vendor
    end
    return Vendor.prices
end

--- GetItemInfo as a table, the way the rest of the addon reads it.
local function ItemInfo(itemID)
    if C_Item and type(C_Item.GetItemInfo) == "function" then
        local ok, info = pcall(function() return { C_Item.GetItemInfo(itemID) } end)
        if ok and info and info[1] then return info end
    end
    if type(GetItemInfo) == "function" then
        local ok, info = pcall(function() return { GetItemInfo(itemID) } end)
        if ok and info and info[1] then return info end
    end
    return nil
end

--- Is this one of the materials a vendor always sells?
function Vendor:IsMaterial(itemID)
    itemID = tonumber(itemID)
    if not itemID then return false end
    if SUPPLIES[itemID] then return true end
    return PriceStore()[itemID] ~= nil
end

--- What one of this material costs from a vendor, or nil when it is not one.
-- @return unit copper, exact, bundle size, known stock (nil for unlimited)
function Vendor:UnitPrice(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end

    local offer = PriceStore()[itemID]
    if type(offer) == "table" then
        local stack = math.max(1, tonumber(offer.stack) or 1)
        if (offer.price or 0) > 0 then
            return offer.price / stack, true, stack, offer.stock
        end
    end
    local learned = tonumber(offer)
    -- Older saves omitted the bundle size. Flag that price until the shop
    -- has been visited again.
    if learned and learned > 0 then return learned, false, 1 end
    if not SUPPLIES[itemID] then return nil end

    -- Classic rule: a vendor charges four times what they pay for the item.
    local info = ItemInfo(itemID)
    local sell = info and tonumber(info[11]) or nil
    if sell and sell > 0 then return sell * 4, false, 1 end
    return nil
end

--- Remember every price the open merchant shows.
-- @return how many prices were new or changed
function Vendor:Learn()
    if not self:Available() then return 0 end
    local store = PriceStore()
    local learned = 0

    for index = 1, MerchantCount() do
        local itemID
        if type(_G.GetMerchantItemID) == "function" then
            local ok, id = pcall(_G.GetMerchantItemID, index)
            itemID = ok and tonumber(id) or nil
        end
        if not itemID then
            local link = _G.GetMerchantItemLink and _G.GetMerchantItemLink(index)
            itemID = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
        end

        local info = itemID and self:Info(index)
        if info and info.price then
            local stock = info.available
            if stock and stock >= 0 then
                stock = math.floor(stock / info.stack) * info.stack
            else
                stock = nil
            end
            local old = store[itemID]
            if type(old) ~= "table" or old.price ~= info.price
                or old.stack ~= info.stack or old.stock ~= stock then
                store[itemID] = { price = info.price, stack = info.stack, stock = stock }
                learned = learned + 1
            end
        end
    end

    if learned > 0 then
        if ns.Price and ns.Price.Touch then ns.Price:Touch() end
        if ns.RequestRefresh then ns:RequestRefresh() end
    end
    return learned
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local Events = CreateFrame("Frame")
Vendor.events = Events
local function Register(event) pcall(Events.RegisterEvent, Events, event) end
Register("MERCHANT_SHOW")
Register("MERCHANT_UPDATE")
Register("MERCHANT_CLOSED")

Events:SetScript("OnEvent", function(_, event)
    if event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then
        Vendor:Learn()
    else
        Vendor.pending = nil
    end
    if ns.RequestRefresh then ns:RequestRefresh() end
end)
