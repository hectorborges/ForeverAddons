--[[----------------------------------------------------------------------------
CraftPlan - core: saved variables, item helpers, recipe selection tracking.

The addon answers one question: "if I craft this N times, what do I need, and
how do I buy the shortfall fastest?"  Everything here is deliberately defensive:
this client is a custom build, so every API touch is probed with pcall and the
addon keeps working (with less information) when a probe fails.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

ns.NAME = "CraftPlan"

--------------------------------------------------------------------------------
-- Saved variables
--------------------------------------------------------------------------------

local defaults = {
    qty = 5,           -- crafts in the plan
    includeBank = false,
    autoShow = true,   -- show the panel when the profession window opens
    checkMail = true,  -- count the mailbox (and what is on its way) in "have"
    trace = true,      -- print every change to what is on its way (for now)
    pinned = nil,      -- recipeID forced by /cp pin
    point = nil,       -- saved panel position { point, x, y }
    ahCut = 5,         -- auction house cut percent used by the profit estimate
    minROI = 0,        -- minimum return on each additional craft, percent
    profitRisk = 10,   -- maximum percent of scanned profit a quote may consume
    marketTimingOpen = true,  -- show the "when to buy" block in the Market window
    marketTimingTab = nil,    -- last timing chart viewed (hours, days or trend)
    ceilingOn = false,        -- cap the spend per craft
    ceilingCopper = 0,        -- the per-craft ceiling itself, in copper
    ceilingTotalCopper = 0,   -- optional cap on the whole batch, in copper
    ownedFree = false,        -- cash comparison in Profit
    salvager = true,          -- count the Arcane Salvager buff on greens
    salvagerBonus = 0.5,      -- its chance of one more dust/essence, 0..1
}

local function CopyDefaults(source, target)
    for key, value in pairs(source) do
        if target[key] == nil then
            target[key] = value
        end
    end
    return target
end

function ns:DB()
    if type(CraftPlanDB) ~= "table" then
        CraftPlanDB = {}
    end
    return CopyDefaults(defaults, CraftPlanDB)
end

--- Per-character state: the plan belongs to the character, not the account.
function ns:CharDB()
    if type(CraftPlanDBChar) ~= "table" then
        CraftPlanDBChar = {}
    end
    return CraftPlanDBChar
end

--- Character key, so per-character state can live in the account-wide saved
--- variables instead. Those are known to persist on this client; the
--- per-character file is not.
function ns:CharKey()
    local name = (UnitName and UnitName("player")) or "player"
    local realm = (GetRealmName and GetRealmName()) or "realm"
    return tostring(name) .. "-" .. tostring(realm)
end

function ns:CharState()
    local db = self:DB()
    if type(db.charState) ~= "table" then
        db.charState = {}
    end
    local key = self:CharKey()
    local state = db.charState[key]
    if type(state) ~= "table" then
        state = {}
        db.charState[key] = state
    end
    return state
end

--- The running client's build number, e.g. "71346".
--- Recipe schematics saved by another build are not trusted: a patch can
--- change a recipe's reagents (the December 8 2026 hotfix changed 191), and a
--- schematic read before it would quietly bill the old materials.
function ns:ClientBuild()
    local build
    if type(_G.GetBuildInfo) == "function" then
        local ok, _, value = pcall(_G.GetBuildInfo)
        if ok then build = value end
    end
    if build == nil then build = _G.TOC_VERSION end
    return build and tostring(build) or nil
end

--- Remember the last plan so the windows still know it after a reload, when
--- the profession window has not been opened yet.
function ns:RememberPlan(info)
    if not info or type(info.recipeID) ~= "number" then return end
    local state = self:CharState()
    local current = state.plan
    if current and current.recipeID == info.recipeID
        and current.outputItemID == info.outputItemID
        and current.name == info.name then
        return
    end
    state.plan = {
        recipeID = info.recipeID,
        name = info.name,
        outputItemID = info.outputItemID,
    }
end

function ns:KnownPlan()
    return self:CharState().plan
end

--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

local PREFIX = "|cff56d9a3" .. ns.NAME .. "|r "

function ns:Print(...)
    local parts = {}
    for index = 1, select("#", ...) do
        parts[#parts + 1] = tostring((select(index, ...)))
    end
    local message = table.concat(parts, " ")
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. message)
    end
end

local function SafeItemName(itemID)
    if C_Item and C_Item.GetItemNameByID then
        local ok, name = pcall(C_Item.GetItemNameByID, itemID)
        if ok and name then return name end
    end
    if C_Item and C_Item.GetItemInfo then
        local ok, name = pcall(C_Item.GetItemInfo, itemID)
        if ok and name then return name end
    end
    if type(GetItemInfo) == "function" then
        local ok, name = pcall(GetItemInfo, itemID)
        if ok and name then return name end
    end
    return nil
end

local function SafeItemIcon(itemID)
    if C_Item and C_Item.GetItemIconByID then
        local ok, icon = pcall(C_Item.GetItemIconByID, itemID)
        if ok and icon then return icon end
    end
    if C_Item and C_Item.GetItemInfoInstant then
        local ok, _, _, _, _, icon = pcall(C_Item.GetItemInfoInstant, itemID)
        if ok and icon then return icon end
    end
    if C_Item and C_Item.GetItemInfo then
        local ok, _, _, _, _, _, _, _, _, _, icon = pcall(C_Item.GetItemInfo, itemID)
        if ok and icon then return icon end
    end
    if type(GetItemInfo) == "function" then
        local ok, _, _, _, _, _, _, _, _, _, icon = pcall(GetItemInfo, itemID)
        if ok and icon then return icon end
    end
    return nil
end

function ns:ItemName(itemID)
    if not itemID then return "?" end
    local name = SafeItemName(itemID)
    return name or ("item:" .. itemID)
end

function ns:ItemIcon(itemID)
    local fallback = 134400 -- INV_Misc_QuestionMark
    if not itemID then return fallback end
    local icon = SafeItemIcon(itemID)
    return icon or fallback
end

-- Asks the client for an item's description; the answer arrives later and we
-- simply refresh on ITEM_DATA_LOAD_RESULT / GET_ITEM_INFO_RECEIVED.
function ns:RequestItem(itemID)
    if C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
end

--[[----------------------------------------------------------------------------
Counts of a reagent.

C_Item.GetItemCount takes (itemID, includeBank, includeUses, includeReagentBank).
The carried reagent bag is inventory. The fourth argument includes the reagent
bank, and ItemUtil's profession-wide count can include stored materials too.
----------------------------------------------------------------------------]]--
function ns:CountItem(itemID, includeBank)
    if not itemID then return 0 end
    local count = 0
    local getter = C_Item and C_Item.GetItemCount or GetItemCount
    if getter then
        local bank = includeBank and true or false
        local ok, value = pcall(getter, itemID, bank, false, bank)
        if ok and type(value) == "number" then count = value end
    end
    if includeBank and ItemUtil and ItemUtil.GetCraftingReagentCount then
        local ok, value = pcall(ItemUtil.GetCraftingReagentCount, itemID)
        if ok and type(value) == "number" then
            count = math.max(count, value)
        end
    end
    return count
end

function ns:Quantity()
    return math.max(1, math.floor(tonumber(self:DB().qty) or 1))
end

--- Copper amount as the client's own gold/silver/copper string.
function ns:Money(value)
    value = math.max(0, math.floor((tonumber(value) or 0) + 1e-7))
    if GetCoinTextureString then
        return GetCoinTextureString(value)
    end
    return ("%dg %ds %dc"):format(math.floor(value / 10000), math.floor(value % 10000 / 100), value % 100)
end

--- "12m" / "3h 5m" / "2d" for a number of seconds.
function ns:AgeText(seconds)
    seconds = math.max(0, math.floor(tonumber(seconds) or 0))
    if seconds < 60 then return ("%ds"):format(seconds) end
    if seconds < 3600 then return ("%dm"):format(math.floor(seconds / 60)) end
    if seconds < 86400 then
        local hours = math.floor(seconds / 3600)
        local minutes = math.floor(seconds % 3600 / 60)
        if minutes > 0 then return ("%dh %dm"):format(hours, minutes) end
        return ("%dh"):format(hours)
    end
    return ("%dd"):format(math.floor(seconds / 86400))
end

function ns:SetQuantity(value)
    value = math.floor(tonumber(value) or 0)
    if value < 1 then value = 1 end
    if value > 999 then value = 999 end
    self:DB().qty = value

    -- Redraw immediately rather than on the next event tick: the reagent rows
    -- carry the quantities a click will buy, so they must never lag behind the
    -- number on screen.
    if self.UI and self.UI.Refresh then
        self.UI:Refresh()
    end
    return value
end

function ns:IncludeBank()
    return self:DB().includeBank and true or false
end

--- Whether the mailbox counts towards "have".
--
-- Off means the panel answers only with what is physically in the bags: no
-- mailbox read, no materials on their way from a purchase.
function ns:CheckMail()
    return self:DB().checkMail ~= false
end

function ns:SetCheckMail(enabled)
    self:DB().checkMail = enabled and true or false
    self:RequestRefresh()
end

--------------------------------------------------------------------------------
-- The Arcane Salvager
--
-- On a green item the buff gives the material that dropped a second roll: one
-- more dust or essence at a chance.  It is a setting because that chance is a
-- community estimate, and because a player who disenchants without the
-- salvager should see the plain table.
--------------------------------------------------------------------------------

function ns:Salvager()
    return self:DB().salvager ~= false
end

function ns:SetSalvager(enabled)
    self:DB().salvager = enabled and true or false
    if self.Disenchant and self.Disenchant.Invalidate then self.Disenchant:Invalidate() end
    self:RequestRefresh()
end

function ns:SalvagerBonus()
    local bonus = tonumber(self:DB().salvagerBonus)
    if not bonus or bonus < 0 then bonus = 0.5 end
    if bonus > 1 then bonus = bonus / 100 end
    return math.min(1, bonus)
end

--------------------------------------------------------------------------------
-- Which recipe is on screen?
--------------------------------------------------------------------------------

function ns:ProfessionsFrameShown()
    local frame = _G.ProfessionsFrame
    return frame ~= nil and frame:IsShown()
end

local function RecipeID(value)
    if type(value) == "table" then value = value.recipeID or value.recipeId end
    if type(value) == "number" and value > 0 then return value end
end

local function CraftingForm()
    local frame = _G.ProfessionsFrame
    local page = frame and frame.CraftingPage
    return page and (page.SchematicForm or page.CraftingForm or page.RecipeDetails)
end

local function ReadFormRecipeID()
    local form = CraftingForm()
    if not form or not ns:ProfessionsFrameShown() then return nil end
    if form.IsVisible and not form:IsVisible() then return nil end

    if type(form.GetRecipeInfo) == "function" then
        local ok, info = pcall(form.GetRecipeInfo, form)
        if ok and RecipeID(info) then return RecipeID(info) end
    end
    if type(form.GetRecipeID) == "function" then
        local ok, id = pcall(form.GetRecipeID, form)
        if ok and RecipeID(id) then return RecipeID(id) end
    end
    return RecipeID(form.currentRecipeInfo) or RecipeID(form.recipeInfo)
        or RecipeID(form.recipeSchematic) or RecipeID(form)
end

function ns:SelectedRecipeID()
    return RecipeID(self:DB().pinned) or ReadFormRecipeID() or self.lastRecipeID
end

function ns:ObserveRecipe(recipeID)
    recipeID = RecipeID(recipeID)
    if not recipeID or self.lastRecipeID == recipeID then return end
    self.lastRecipeID = recipeID
    self:CharState().recipe = recipeID
    if self.Bill and self.Bill.Fetch then self.Bill:Fetch(recipeID) end
    self:RequestRefresh()
    if self.MailUI and self.MailUI.OnRecipeChanged then self.MailUI:OnRecipeChanged() end
end

-- Hook only methods that display or explicitly open a recipe. The shared
-- GetRecipeSchematic API also serves tooltips, trackers and background scans.
local installed = setmetatable({}, { __mode = "k" })
local function HookMethod(object, name, callback)
    if not object or type(object[name]) ~= "function" then return end
    local hooks = installed[object]
    if not hooks then hooks = {}; installed[object] = hooks end
    if not hooks[name] then hooks[name] = pcall(hooksecurefunc, object, name, callback) end
end

local function FormChanged(form, recipe)
    if form ~= CraftingForm() or not ns:ProfessionsFrameShown() then return end
    if form.IsVisible and not form:IsVisible() then return end
    ns:ObserveRecipe(ReadFormRecipeID() or RecipeID(recipe))
end

local function InstallRecipeHooks()
    local frame = _G.ProfessionsFrame
    HookMethod(frame and frame.CraftingPage, "SelectRecipe", function(page, recipe)
        if ns:ProfessionsFrameShown() and page == _G.ProfessionsFrame.CraftingPage then
            ns:ObserveRecipe(ReadFormRecipeID() or recipe)
        end
    end)
    local form = CraftingForm()
    HookMethod(form, "Init", FormChanged)
    HookMethod(form, "SetRecipeSchematic", FormChanged)
    HookMethod(C_TradeSkillUI, "OpenRecipe", function(recipeID)
        ns:ObserveRecipe(ReadFormRecipeID() or recipeID)
    end)
end

--------------------------------------------------------------------------------
-- Shared window furniture
--------------------------------------------------------------------------------

--- A close button that is always visible and easy to hit.
--
-- The frame templates put their own close button just outside the corner art
-- with a clickable rect that does not match it, so this draws one inside, on a
-- higher strata than any of the window's own art.
function ns:AddCloseButton(frame)
    -- ButtonFrameTemplate already draws Blizzard's red X. Adding another on top
    -- of it is what made the corner look doubled, so reuse the template's own.
    local existing = frame.CloseButton
    if existing then
        existing:SetScript("OnClick", function() frame:Hide() end)
        frame.CloseButton = existing
        return existing
    end

    -- No template close button: make the standard one.
    local close
    local ok = pcall(function()
        close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    end)

    if ok and close then
        close:SetSize(32, 32)
        close:SetPoint("TOPRIGHT", 2, 2)
        close:SetFrameLevel((frame:GetFrameLevel() or 1) + 30)
        close:SetScript("OnClick", function() frame:Hide() end)
        frame.CloseButton = close
        return close
    end

    -- Fallback for a client without that template.
    close = CreateFrame("Button", nil, frame)
    close:SetSize(22, 22)
    close:SetPoint("TOPRIGHT", -5, -5)
    close:SetFrameStrata("TOOLTIP")
    close:SetFrameLevel(500)
    close:SetHitRectInsets(-7, -7, -7, -7)

    local plate = close:CreateTexture(nil, "BACKGROUND")
    plate:SetAllPoints()
    plate:SetColorTexture(0.04, 0.04, 0.05, 0.55)

    close:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    local hover = close:GetHighlightTexture()
    if hover then
        hover:SetAllPoints()
        hover:SetVertexColor(1, 0.32, 0.28, 0.45)
    end

    local glyph = close:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    glyph:SetPoint("CENTER", 0, -1)
    glyph:SetText("X")
    glyph:SetTextColor(0.92, 0.3, 0.26)

    close:SetScript("OnClick", function() frame:Hide() end)
    frame.CloseButton = close
    return close
end

--[[----------------------------------------------------------------------------
Goods on the way

Commodities bought at the auction house are posted, not dropped in the bags, so
a purchase never changes the bag count on its own.  A booking remembers the bag
count at the moment it was placed, so "still on the way" is
bought - (bags - baseline); when the post is collected the difference closes by
itself.

Bookings are kept per order rather than as one running total, because the
mailbox read has to be able to take over from them.  Only the part of an order
placed *after* the last mailbox read is something that read cannot know about;
everything older is already inside the scanned post count.  Splitting on that
boundary is what makes a fresh purchase show up immediately - and what stops it
from being hidden behind a mailbox figure that simply had not caught up yet,
which is exactly what a stale read used to do when its count was larger than the
new order.
----------------------------------------------------------------------------]]--

local Incoming = {}
ns.Incoming = Incoming

-- Last figure reported per item, only for the trace: a number that moves on its
-- own is otherwise impossible to explain from outside.
Incoming.lastTotal = {}

local INCOMING_EXPIRY = 7200 -- forget bookings older than two hours
local INCOMING_GRACE = 3    -- a fresh order ignores bag gains this long

function Incoming:Store()
    local state = ns:CharState()
    if type(state.incoming) ~= "table" then state.incoming = {} end
    return state.incoming
end

--- Purchases outlive a reload, and so does what the older bookkeeping knew.
function Incoming:Restore()
    local state = ns:CharState()
    if type(state.incoming) ~= "table" then state.incoming = {} end

    -- One-time import of the two tables this replaced, so an update does not
    -- forget an order that was placed a moment before it.
    local legacy = state.purchases
    if type(legacy) == "table" then
        for itemID, entry in pairs(legacy) do
            local quantity = type(entry) == "table" and (tonumber(entry.qty) or 0) or 0
            if quantity > 0 and state.incoming[itemID] == nil then
                state.incoming[itemID] = {
                    base = tonumber(entry.baseline) or 0,
                    orders = { { qty = quantity, at = tonumber(entry.at) or 0 } },
                }
            end
        end
    end
    state.purchases = nil
    state.ledger = nil
end

--- Books an order.  `at` is when it was placed: the mailbox read uses it to tell
--- what it has already seen from what is still on its way.  `born` keeps the
--- original booking time when an order is carried over past a read, so a
--- purchase the inbox never shows still expires instead of being kept for ever.
function Incoming:Record(itemID, quantity, at, born)
    itemID, quantity = tonumber(itemID), tonumber(quantity)
    if not itemID or not quantity or quantity <= 0 then return end

    local stamp = tonumber(at) or time()
    local store = self:Store()
    local entry = store[itemID]
    if type(entry) ~= "table" or type(entry.orders) ~= "table" then
        entry = {
            base = ns:CountItem(itemID, ns:IncludeBank()),
            -- What the post is known to hold right now.  A later read compares
            -- against this, so older stock of the same item cannot be mistaken
            -- for the delivery.
            mail = self:PostCount(itemID),
            orders = {},
        }
        store[itemID] = entry
    end
    entry.orders[#entry.orders + 1] = {
        qty = quantity,
        at = stamp,
        born = tonumber(born) or stamp,
    }

    if self.Trace then
        self:Trace(("booked %d x %s (bags %d, post %s)"):format(
            quantity, ns:ItemName(itemID), ns:CountItem(itemID, ns:IncludeBank()),
            tostring(entry.mail)))
    end

    -- Bag counts are not trusted for a moment after a purchase, so repaint once
    -- that moment has passed: otherwise a delivery into the bags would leave the
    -- order counted on top of them until something else happened to refresh.
    if C_Timer and C_Timer.After then
        C_Timer.After(INCOMING_GRACE + 0.5, function() ns:RequestRefresh() end)
    end
end

--- What the post is known to hold right now, or nil when it has never been read.
function Incoming:PostCount(itemID)
    if not (ns.Mail and ns.Mail.Available and ns.Mail.HasFreshRead) then return nil end
    if not ns.Mail:HasFreshRead() then return nil end
    local ok, value = pcall(ns.Mail.Available, ns.Mail, itemID)
    if ok and type(value) == "number" then return value end
    return nil
end

function Incoming:Trace(text)
    if not ns:DB().trace then return end
    ns:Print("|cff888888trace|r " .. text)
end

--- Units of this item bought and still not in the bags.
--
-- Bags that gained the item collected it out of the post, so the gain comes off
-- the oldest order first - the batch the player is most likely collecting - and
-- the baseline moves with it.  Whatever the gains do not account for is still
-- incoming.
function Incoming:Outstanding(itemID)
    itemID = tonumber(itemID)
    if not itemID then return 0 end

    local store = self:Store()
    local entry = store[itemID]
    if type(entry) ~= "table" then return 0 end

    local now = time()
    local orders = {}
    for _, order in ipairs(entry.orders or {}) do
        local quantity = tonumber(order.qty) or 0
        local bookedAt = tonumber(order.born) or tonumber(order.at) or 0
        if quantity > 0 and (now - bookedAt) <= INCOMING_EXPIRY then
            orders[#orders + 1] = order
        end
    end
    entry.orders = orders

    local base = tonumber(entry.base) or 0
    local gained = ns:CountItem(itemID, ns:IncludeBank()) - base

    if gained > 0 then
        local taken = 0
        for _, order in ipairs(orders) do
            if gained <= 0 then break end
            -- A count that moves in the same breath as the purchase is not the
            -- post being collected; ignoring it for a moment keeps a booking
            -- from being erased right after it was made.
            local bookedAt = tonumber(order.born) or tonumber(order.at) or 0
            if (now - bookedAt) >= INCOMING_GRACE then
                local quantity = tonumber(order.qty) or 0
                local take = math.min(gained, quantity)
                order.qty = quantity - take
                base = base + take
                gained = gained - take
                taken = taken + take
            end
        end
        if taken > 0 then
            self:Trace(("bags gained %d x %s - taken off what is on the way"):format(
                taken, ns:ItemName(itemID)))
        end
    elseif gained < 0 then
        -- Spent, not collected: the order itself is unchanged, but the next gain
        -- has to be measured from where the bags are now.
        base = base + gained
    end
    entry.base = base

    local total, alive = 0, 0
    for _, order in ipairs(orders) do
        local quantity = tonumber(order.qty) or 0
        if quantity > 0 then
            total = total + quantity
            alive = alive + 1
        end
    end
    if alive == 0 then store[itemID] = nil end

    local previous = self.lastTotal[itemID]
    if previous ~= nil and previous ~= total then
        self:Trace(("on the way for %s: %d -> %d"):format(
            ns:ItemName(itemID), previous, total))
    end
    self.lastTotal[itemID] = total

    return total
end

--- The post has been read: hand over the units that read accounts for.
--
-- `shown` is what the box holds now.  What explains the order is the amount
-- *above what the box held when the order was placed* - not simply everything in
-- the box, which may be older stock of the same item.  Without that comparison a
-- single read showing plenty of the item handed the order over even though the
-- delivery had not arrived, and the count fell straight back to what it was
-- before the purchase.
-- @return delivered (units handed over), booked (units that were outstanding).
function Incoming:SeenInMail(itemID, shown)
    itemID = tonumber(itemID)
    shown = tonumber(shown) or 0
    if not itemID then return 0, 0 end

    local store = self:Store()
    local entry = store[itemID]
    if type(entry) ~= "table" then return 0, 0 end

    local orders = entry.orders or {}
    local total = 0
    for _, order in ipairs(orders) do
        total = total + (tonumber(order.qty) or 0)
    end
    if total <= 0 then
        store[itemID] = nil
        return 0, 0
    end

    local base = tonumber(entry.mail) or 0
    local delivered = math.min(total, math.max(0, shown - base))

    -- The box is where it is now: the next read compares against this.
    entry.mail = shown

    if Incoming.Trace then
        self:Trace(("post shows %d x %s (was %s), hands over %d of %d"):format(
            shown, ns:ItemName(itemID), tostring(base), delivered, total))
    end

    if delivered <= 0 then return 0, total end

    local left = delivered
    for _, order in ipairs(orders) do
        if left <= 0 then break end
        local quantity = tonumber(order.qty) or 0
        local take = math.min(left, quantity)
        order.qty = quantity - take
        left = left - take
    end

    local alive = false
    for _, order in ipairs(orders) do
        if (tonumber(order.qty) or 0) > 0 then alive = true break end
    end
    if not alive then store[itemID] = nil end

    return delivered, total
end

function Incoming:All()
    return self:Store()
end

function Incoming:Prune()
    for itemID in pairs(self:Store()) do
        self:Outstanding(itemID)
    end
end

--------------------------------------------------------------------------------
-- Refresh plumbing
--------------------------------------------------------------------------------
function ns:RequestRefresh()
    if self.refreshQueued then return end
    self.refreshQueued = true
    local function run()
        ns.refreshQueued = false
        if ns.UI and ns.UI.Refresh then ns.UI:Refresh() end
        -- The mailbox window counts bag space, so it follows bag and item
        -- changes too, not only mail events.
        if ns.MailUI and ns.MailUI.Refresh then ns.MailUI:Refresh() end
        if ns.Salvage and ns.Salvage.Refresh then ns.Salvage:Refresh() end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(0.05, run)
    else
        run()
    end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")

-- Registered defensively: a custom client may not know every event name, and an
-- unknown one must not abort the rest of the list.  What actually registered is
-- remembered, because "the event never arrived" and "the event does not exist on
-- this client" look identical from the outside.
ns.registeredEvents = {}
for _, event in ipairs({
    "ADDON_LOADED",
    "PLAYER_LOGIN",
    "PLAYER_ENTERING_WORLD",
    "PLAYER_MONEY",
    "BAG_UPDATE_DELAYED",
    "ITEM_DATA_LOAD_RESULT",
    "GET_ITEM_INFO_RECEIVED",
    "SKILL_LINES_CHANGED",
    "SPELLS_CHANGED",
    "AUCTION_HOUSE_SHOW",
    "AUCTION_HOUSE_CLOSED",
    "COMMODITY_PURCHASE_SUCCEEDED",
    "COMMODITY_PURCHASE_FAILED",
    "COMMODITY_PRICE_UPDATED",
    "COMMODITY_PRICE_UNAVAILABLE",
    "COMMODITY_SEARCH_RESULTS_UPDATED",
    "COMMODITY_SEARCH_RESULTS_ADDED",
    "ITEM_SEARCH_RESULTS_UPDATED",
    "ITEM_SEARCH_RESULTS_ADDED",
    "ITEM_PURCHASED",
    "ITEM_COUNT_CHANGED",
    "TRADE_SKILL_LIST_UPDATE",
    "TRADE_SKILL_SHOW",
}) do
    local ok = pcall(events.RegisterEvent, events, event)
    if ok then ns.registeredEvents[event] = true end
end

-- Character and faction can still be unavailable when the addon files load.
local function RestorePlayerState()
    local state = ns:CharState()
    -- Kept in the account-wide file: the per-character file is not
    -- reliable on this client.
    local legacy = ns:CharDB()
    if state.recipe == nil and type(legacy.recipe) == "number" then
        state.recipe = legacy.recipe
    end
    if ns.lastRecipeID == nil and RecipeID(state.recipe) then
        ns.lastRecipeID = state.recipe
    end
    -- Orders on the way and the last mail read must survive the reload.
    if ns.Incoming and ns.Incoming.Restore then ns.Incoming:Restore() end
    if ns.Mail and ns.Mail.Restore then ns.Mail:Restore() end
    if ns.Incoming and ns.Incoming.Prune then ns.Incoming:Prune() end
    -- The last auction-house prices too: the disenchant window is used
    -- away from the auction house, and books that vanish on every login
    -- would leave its estimate with nothing to multiply.
    if ns.Price and ns.Price.Restore then ns.Price:Restore() end
    -- Drop history that is older than the comparison window.
    if ns.Market and ns.Market.Prune then ns.Market:Prune() end
    -- Remove old unrelated self-loot that early versions treated as
    -- disenchant output (armour, gems, leather, etc.).
    if ns.Salvage and ns.Salvage.PruneLearned then
        pcall(ns.Salvage.PruneLearned, ns.Salvage)
    end
end

events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON then
            ns:DB()
        elseif arg1 == "Blizzard_Professions" then
            ns:AttachProfessionFrame()
        end
        return
    end

    if event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
        ns:AttachProfessionFrame()
        ns:ObserveRecipe(ReadFormRecipeID())
        ns:RequestRefresh()
        return
    end

    if event == "BAG_UPDATE_DELAYED" and ns.Session then
        ns.Session:ReconcileStock()
    end

    if event == "PLAYER_MONEY" then
        ns:RequestRefresh()
        return
    end

    if event == "PLAYER_LOGIN" then
        RestorePlayerState()
        ns:AttachProfessionFrame()
        -- Notice purchases through the API call itself: this client does not
        -- deliver the COMMODITY_* events.
        if ns.Auction and ns.Auction.InstallHooks then ns.Auction:InstallHooks() end
        return
    end

    if event == "AUCTION_HOUSE_SHOW" then
        if ns.Auction then
            ns.Auction.open = true
            -- In case the auction house API only became reachable now.
            if ns.Auction.InstallHooks then ns.Auction:InstallHooks() end
        end
        ns:RequestRefresh()
        -- The disenchant window prices its materials from these scans too, and
        -- it may already be on screen with nothing priced.
        if ns.Salvage and ns.Salvage.Refresh then ns.Salvage:Refresh() end
        -- Offer the sell window once the auction house is actually up, and
        -- again a moment later in case item data was still loading.
        if C_Timer and C_Timer.After then
            C_Timer.After(0.25, function()
                if ns.SellUI then ns.SellUI:OnAuctionShow() end
            end)
            C_Timer.After(1.5, function()
                if ns.SellUI then ns.SellUI:OnAuctionShow() end
            end)
        end
        return
    end

    if event == "AUCTION_HOUSE_CLOSED" then
        if ns.Auction then
            ns.Auction.open = false
            ns.Auction:Clear()
        end
        if ns.Price then ns.Price:Stop() end
        if ns.SellUI then ns.SellUI:OnAuctionClose() end
        ns:RequestRefresh()
        return
    end

    -- The client's answer to StartCommoditiesPurchase: the price it would
    -- charge. The purchase itself needs a click, so it is only remembered here.
    if event == "COMMODITY_PRICE_UPDATED" then
        if ns.Auction then ns.Auction:OnPriceUpdated(arg1, arg2) end
        return
    end

    if event == "COMMODITY_PRICE_UNAVAILABLE" then
        if ns.Auction then ns.Auction:OnPriceUnavailable() end
        return
    end

    if event == "COMMODITY_PURCHASE_FAILED" then
        if ns.Auction then ns.Auction:OnPurchaseFailed() end
        return
    end

    if event == "COMMODITY_PURCHASE_SUCCEEDED" then
        local itemID, quantity = tonumber(arg1), tonumber(arg2)

        -- Some builds fire this without arguments; fall back to the purchase
        -- this addon was last preparing, which is what a follow-up click buys.
        if (not itemID or not quantity) and ns.Auction and ns.Auction.lastRequested then
            local requested = ns.Auction.lastRequested
            itemID = itemID or tonumber(requested.itemID)
            quantity = quantity or tonumber(requested.quantity)
            ns.Auction.lastRequested = nil
        end

        -- One purchase, one count. The API hook is the primary notice; this
        -- event is a second chance for clients that do send it.
        if itemID and quantity and quantity > 0 and ns.Auction then
            ns.Auction:OnPurchaseSucceeded(itemID, quantity)
        end

        if itemID and ns.UI and ns.UI.FlashRow then ns.UI:FlashRow(itemID) end
        if ns.Auction then ns.Auction:Clear() end
        ns:RequestRefresh()
        return
    end

    if event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED"
        or event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
        if ns.Auction then ns.Auction:OnSearchResults(arg1) end
        if ns.Price then ns.Price:OnSearchResults(arg1, event) end
        return
    end

    if event == "ITEM_DATA_LOAD_RESULT" or event == "GET_ITEM_INFO_RECEIVED" then
        if ns.Bill then ns.Bill:Clear() end
        ns:RequestRefresh()
        if ns.UI and ns.UI.RefreshTooltip then ns.UI:RefreshTooltip() end
        -- The disenchant window may have been waiting for the item's class and
        -- quality to arrive.
        if ns.Salvage then ns.Salvage:MaybeShow() end
        return
    end

    ns:RequestRefresh()
end)

--------------------------------------------------------------------------------
-- Profession window attachment
--------------------------------------------------------------------------------

function ns:AttachProfessionFrame()
    InstallRecipeHooks()
    local frame = _G.ProfessionsFrame
    if not frame or frame.craftPlanHooked then return end
    frame.craftPlanHooked = true
    local function onShow()
        InstallRecipeHooks()
        ns:ObserveRecipe(ReadFormRecipeID())
        if ns.UI and ns.UI.OnProfessionsShown then ns.UI:OnProfessionsShown() end
    end
    frame:HookScript("OnShow", onShow)
    frame:HookScript("OnHide", function()
        if ns.UI and ns.UI.OnProfessionsHidden then ns.UI:OnProfessionsHidden() end
    end)
    if frame:IsShown() then onShow() end
end

--------------------------------------------------------------------------------
-- Debug / capability report
--------------------------------------------------------------------------------

local function Presence(name, value)
    return ("%s: %s"):format(name, value and "yes" or "no")
end

local function FunctionList(api, names)
    local found = {}
    for _, name in ipairs(names) do
        if api and type(api[name]) == "function" then found[#found + 1] = name end
    end
    return table.concat(found, ", ")
end

function ns:Debug()
    local db = self:DB()
    self:Print("---- report ----")
    self:Print(Presence("ProfessionsFrame", _G.ProfessionsFrame),
        Presence("CraftingPage", _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage),
        Presence("AuctionHouseFrame", _G.AuctionHouseFrame))
    self:Print("C_TradeSkillUI: " .. FunctionList(C_TradeSkillUI,
        { "GetRecipeSchematic", "GetAllRecipeIDs", "GetRecipeInfo", "OpenRecipe",
          "GetRecipeNumItemsProduced", "GetRecipesTracked", "SetRecipeTracked",
          "GetAllProfessionTradeSkillLines", "IsRecipeProfessionLearned" }))
    self:Print("C_AuctionHouse: " .. FunctionList(C_AuctionHouse,
        { "MakeItemKey", "GetItemKeyInfo", "SendSearchQuery",
          "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase",
          "IsThrottledMessageSystemReady", "PlaceBid" }))
    self:Print("ItemUtil: " .. FunctionList(ItemUtil, { "GetCraftingReagentCount" }))
    if self.Auction then
        local function present(name)
            return type(C_AuctionHouse and C_AuctionHouse[name]) == "function" and "yes" or "no"
        end
        self:Print(("AH: open=%s  quote=%s  waiting=%s  start=%s  confirm=%s  keyinfo=%s"):format(
            tostring(self.Auction:IsOpen()),
            tostring(self.Auction.quote ~= nil),
            tostring(self.Auction.pending ~= nil),
            present("StartCommoditiesPurchase"),
            present("ConfirmCommoditiesPurchase"),
            present("GetItemKeyInfo")))
    end
    self:Print("selection: last seen=" .. tostring(self.lastRecipeID)
        .. "  form=" .. tostring(ReadFormRecipeID())
        .. "  pinned=" .. tostring(db.pinned))

    -- How purchases get noticed. The event is the intended route; the hook is
    -- what works on clients that never send it.
    local missing = {}
    for _, event in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED",
        "COMMODITY_PURCHASE_FAILED" }) do
        if not (self.registeredEvents and self.registeredEvents[event]) then
            missing[#missing + 1] = event
        end
    end
    self:Print("purchase notice: hook=" ..
        tostring(self.Auction and self.Auction.purchaseHookActive or false) ..
        "  events=" .. (#missing == 0 and "all registered"
            or ("missing " .. table.concat(missing, ", "))))
    if self.Auction and self.Auction.lastBooked then
        local last = self.Auction.lastBooked
        self:Print(("last purchase noticed: %d x %s, %ds ago"):format(
            last.quantity or 0, self:ItemName(last.itemID), math.max(0, time() - (last.at or 0))))
    else
        self:Print("last purchase noticed: none since login")
    end
    self:Print("check mail: " .. tostring(self:CheckMail()))
    if self.Salvage then
        local itemID = self.Salvage:OutputItemID()
        local info = itemID and self.Salvage:ItemInfo(itemID) or nil
        local count = itemID and self.Salvage:ScanBags(itemID) or 0
        self:Print(("salvage: item=%s  in bags=%d  disenchantable=%s  enchanting=%s"):format(
            tostring(itemID), count,
            tostring(self.Salvage:IsDisenchantable(info)),
            tostring(self.Salvage:HasEnchanting())))

        local crafts, bagCrafts = self.Salvage:CraftsAvailable()
        local average, samples = self.Salvage:AverageYield(itemID)
        self:Print(("  crafts=%d (bags %d)  disenchants watched=%d"):format(
            crafts, bagCrafts, samples))
        for resultID, per in pairs(average or {}) do
            local unit = ns.Price and ns.Price:UnitPrice(resultID)
            self:Print(("  %s x%.2f per disenchant  %s"):format(
                self:ItemName(resultID), per, unit and self:Money(unit) or "no price"))
        end
    end
    if self.Sell then
        local known = self.KnownPlan and self:KnownPlan() or nil
        self:Print(("sell: targets=%d  remembered plan=%s/%s"):format(
            #self.Sell:Targets(), tostring(known and known.recipeID), tostring(known and known.outputItemID)))
    end
    if self.Mail then
        self.Mail:Scan()
        local kinds, sample = 0, {}
        for itemID, entry in pairs(self.Mail.items or {}) do
            kinds = kinds + 1
            if #sample < 4 then
                sample[#sample + 1] = ("%s x%d"):format(tostring(itemID), entry.count or 0)
            end
        end
        self:Print(("mail: open=%s  messages=%d  attachments=%d  item kinds=%d  via %s  age=%ds  e.g. %s"):format(
            tostring(self.Mail:IsOpen()),
            self.Mail.messages or 0, self.Mail.attachments or 0, kinds,
            tostring(self.Mail.strategy), math.max(0, time() - (self.Mail.itemsAt or 0)),
            table.concat(sample, ", ")))
    end
    if self.Incoming then
        local parts = {}
        for itemID in pairs(self.Incoming:All()) do
            local outstanding = self.Incoming:Outstanding(itemID)
            if outstanding > 0 then
                parts[#parts + 1] = ("%s x%d"):format(self:ItemName(itemID), outstanding)
            end
        end
        self:Print("on the way: " .. (#parts > 0 and table.concat(parts, ", ") or "nothing"))
    end
    if self.Session then
        local current = self.Session:Current()
        if current then
            self:Print(("session: open, spent=%s, %d purchase(s), batch=%s of %s crafts, returns=%s"):format(
                self:Money(current.spent), current.count,
                tostring(current.projection and current.projection.crafts or "-"),
                tostring(current.bill and current.bill.crafts or "-"),
                current.receive and self:Money(current.receive) or "unknown"))
        else
            self:Print(("session: none open, %d filed visit(s)"):format(
                #self.Session:History()))
        end
    end
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    if page then
        local children = {}
        for index = 1, page:GetNumChildren() do
            local child = select(index, page:GetChildren())
            if child and child.GetName then
                children[#children + 1] = child:GetName() or "?"
            end
        end
        self:Print("CraftingPage children: " .. table.concat(children, ", "))
    end
    if self.Bill and self:SelectedRecipeID() then
        local bill = self.Bill:Build(self:SelectedRecipeID(), self:Quantity())
        if bill then
            for _, entry in ipairs(bill.entries) do
                self:Print(("  %s need=%d have=%d mail=%d ontheway=%d counted=%d short=%d"):format(
                    entry.name or self:ItemName(entry.itemID), entry.quantity, entry.have or 0,
                    entry.mail or 0, entry.incoming or 0,
                    entry.effective or 0, entry.missing or 0))
            end
        else
            self:Print("  bill: no schematic for recipe " .. tostring(self:SelectedRecipeID()))
        end
    end
    if self.Market and self.Market.Debug then self.Market:Debug() end
    if self.Profit and self.Profit.Analyze then
        local db = self:DB()
        local owned = db.ownedFree and not self.Profit:GuardEnabled()
        local bill = self.Bill and self.Bill:Build(self:SelectedRecipeID(), self:Quantity(), owned)
        local quote = self.Profit:PendingOrder(bill)
        local profit = bill and self.Profit:Analyze(bill, owned, quote)
        if profit then
            self:Print(("profit: route=%s value=%s cut=%g%% full=%s sell=%s de=%s"):format(
                tostring(profit.bestRoute), tostring(profit.bestProfit),
                profit.cut * 100,
                profit.fullCostComplete and self:Money(profit.fullCost) or "?",
                profit.sellProfit and self.Profit:RouteText("sell", profit.sellProfit) or "?",
                profit.deProfit and self.Profit:RouteText("disenchant", profit.deProfit) or "?"))
            if profit.disenchant then
                self:Print(("  de: source=%s samples=%d rows=%d"):format(
                    tostring(profit.disenchant.source),
                    profit.disenchant.samples or 0,
                    #(profit.disenchant.rows or {})))
            else
                self:Print("  de: " .. tostring(profit.deReason or "unavailable"))
            end
            local best, reason = self.Profit:BestCrafts(bill, quote and bill.crafts, db.ceilingOn and db.ceilingCopper,
                owned, db.ceilingOn and db.ceilingTotalCopper, quote and quote.adjustment)
            if best then
                self:Print(("  best batch: %d crafts, %s, profit=%s, material cap=%s, affordable cap=%s"):format(
                    best.crafts, tostring(best.route), self:Money(best.profit),
                    tostring(best.materialCap), tostring(best.affordableCap)))
            else
                self:Print("  best batch: " .. tostring(reason or "unavailable"))
            end
        end
    end
end

function ns:ListRecipes(text)
    if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs) then
        self:Print("This client has no C_TradeSkillUI.GetAllRecipeIDs.")
        return
    end
    local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if not ok or type(ids) ~= "table" then
        self:Print("Could not list recipes.")
        return
    end
    text = tostring(text or ""):lower()
    local shown = 0
    for _, recipeID in ipairs(ids) do
        local info
        pcall(function() info = C_TradeSkillUI.GetRecipeInfo(recipeID) end)
        local name = info and info.name
        if name and (text == "" or name:lower():find(text, 1, true)) then
            self:Print(("%s  (recipe %d)"):format(name, recipeID))
            shown = shown + 1
            if shown >= 25 then
                self:Print("... stopping at 25 matches.")
                break
            end
        end
    end
    if shown == 0 then self:Print("No matching recipes.") end
end

--------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------

local function PrintHelp()
    ns:Print("|cffffd100/cp|r - show or hide the panel")
    ns:Print("|cffffd100/cp qty 20|r - crafts in the plan")
    ns:Print("|cffffd100/cp bank|r - include bank contents in 'have'")
    ns:Print("|cffffd100/cp checkmail|r - count the mailbox (and what is on its way)")
    ns:Print("|cffffd100/cp trace|r - print every change to what is on its way")
    ns:Print("|cffffd100/cp auto|r - open with the profession window")
    ns:Print("|cffffd100/cp prices|r - refresh reagent prices at the AH (and search them in Auctionator)")
    ns:Print("|cffffd100/cp market|r - open the market breakdown window")
    ns:Print("|cffffd100/cp timing|r - when this plan is usually cheapest (hours, weekdays, trend)")
    ns:Print("|cffffd100/cp markethelp|r - what MARKET, short, thin, 0% and the other labels mean")
    ns:Print("|cffffd100/cp marketclear|r - forget the learned normal prices")
    ns:Print("|cffffd100/cp profit|r - open the sell/disenchant profit breakdown")
    ns:Print("|cffffd100/cp roi <percent>|r - minimum ROI per additional craft")
    ns:Print("|cffffd100/cp risk <0-100>|r - maximum share of scanned profit a higher quote can use")
    ns:Print("|cffffd100/cp session|r - this auction house visit: spent, returning, and previous visits")
    ns:Print("|cffffd100/cp ceiling [per|total] <gold> [silver]|r - cap one craft or the whole batch")
    ns:Print("|cffffd100/cp cut <percent>|r - auction house cut used by the profit estimate (default 5)")
    ns:Print("|cffffd100/cp mail|r - open the mailbox batch window")
    ns:Print("|cffffd100/cp de|r - disenchant window for the crafted item")
    ns:Print("|cffffd100/cp sell|r - sell the crafted item or its disenchant mats")
    ns:Print("|cffffd100/cp probe|r - dump what the mailbox API returns")
    ns:Print("|cffffd100/cp pin <recipeID>|r - lock one recipe (see /cp list)")
    ns:Print("|cffffd100/cp unpin|r - follow the profession window again")
    ns:Print("|cffffd100/cp list <text>|r - find a recipe's ID")
    ns:Print("|cffffd100/cp debug|r - capability report")
    ns:Print("|cffffd100/cp reset|r - restore defaults")
end

local function HandleCommand(input)
    local command, rest = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    command = (command or ""):lower()

    if command == "" then
        if ns.UI then ns.UI:Toggle() end
    elseif command == "qty" then
        local value = tonumber(rest)
        if value then
            ns:Print("Crafting " .. ns:SetQuantity(value) .. "x.")
        else
            ns:Print("Current plan: " .. ns:Quantity() .. "x. Use /cp qty <number>.")
        end
    elseif command == "bank" then
        local db = ns:DB()
        db.includeBank = not db.includeBank
        ns:Print("Bank contents counted: " .. (db.includeBank and "yes" or "no"))
        if ns.Bill then ns.Bill:Clear() end
        ns:RequestRefresh()
    elseif command == "checkmail" then
        ns:SetCheckMail(not ns:CheckMail())
        ns:Print("Counting the mailbox: " .. (ns:CheckMail() and "yes" or "no, bags only"))
    elseif command == "salvager" then
        local mode, value = (rest or ""):match("^(%S*)%s*(.*)$")
        mode, value = (mode or ""):lower(), tonumber(value)
        if mode == "on" or mode == "off" then
            ns:SetSalvager(mode == "on")
        elseif mode == "bonus" and value then
            ns:DB().salvagerBonus = math.max(0, math.min(100, value)) / 100
            if ns.Disenchant and ns.Disenchant.Invalidate then ns.Disenchant:Invalidate() end
            ns:RequestRefresh()
        end
        ns:Print(("Arcane Salvager buff: %s, %g%% chance of one extra dust or essence on greens - /cp salvager on|off, /cp salvager bonus <pct>"):format(
            ns:Salvager() and "counted" or "ignored",
            ns:SalvagerBonus() * 100))
    elseif command == "trace" then
        local db = ns:DB()
        db.trace = not db.trace
        ns:Print("Trace of what is on its way: " .. (db.trace and "on" or "off"))
        if db.trace then
            ns:Print("Every purchase, bag gain and mailbox hand-over will be printed.")
        end
    elseif command == "auto" then
        local db = ns:DB()
        db.autoShow = not db.autoShow
        ns:Print("Open with the profession window: " .. (db.autoShow and "yes" or "no"))
    elseif command == "pin" then
        local value = tonumber(rest)
        if value then
            ns:DB().pinned = math.floor(value)
            ns:Print("Pinned recipe " .. math.floor(value) .. ".")
            ns:RequestRefresh()
        else
            ns:Print("Usage: /cp pin <recipeID>  (find it with /cp list <name>)")
        end
    elseif command == "unpin" then
        ns:DB().pinned = nil
        ns:Print("Following the profession window again.")
        ns:RequestRefresh()
    elseif command == "prices" then
        if ns.UI and ns.UI.ScanPrices then
            ns.UI:ScanPrices()
        end
    elseif command == "market" then
        if ns.MarketUI then ns.MarketUI:Toggle() end
    elseif command == "timing" then
        local bill = ns.Bill and ns.Bill:Build(ns:SelectedRecipeID(), ns:Quantity())
        local analysis = bill and ns.Market and ns.Market:Analyze(bill)
        if analysis then
            ns.Market:PrintTiming(analysis, bill, bill and bill.name)
        else
            ns:Print("Pick a recipe first.")
        end
    elseif command == "markethelp" then
        if ns.Market then ns.Market:Legend() end
    elseif command == "marketclear" then
        if ns.Market then ns.Market:Clear() end
    elseif command == "profit" then
        if ns.ProfitUI then ns.ProfitUI:Toggle() end
    elseif command == "session" then
        local which = tostring(rest or ""):lower()
        if which == "clear" then
            if ns.Session then ns.Session:ClearHistory() end
            if ns.SessionUI then ns.SessionUI:Refresh() end
        elseif ns.SessionUI then
            ns.SessionUI:Toggle(which == "history" and "history" or nil)
        end
    elseif command == "ceiling" then
        local value = (rest or ""):lower()
        local db = ns:DB()
        local function Parse(text)
            local gold, silver = (text or ""):match("^(%d+)%s*(%d*)")
            if not gold then return nil end
            return tonumber(gold) * 10000 + math.min(99, tonumber(silver) or 0) * 100
        end
        if value == "off" or value == "0" or value == "none" then
            db.ceilingOn = false
            db.ceilingCopper = 0
            db.ceilingTotalCopper = 0
            ns:Print("Spend ceilings off.")
            ns:RequestRefresh()
        else
            local target, body = "craft", value
            local word, tail = value:match("^(%a+)%s*(.*)$")
            if word == "total" then
                target, body = "total", tail
            elseif word == "craft" or word == "per" or word == "each" then
                target, body = "craft", tail
            end
            local copper = Parse(body)
            if copper then
                if target == "total" then
                    db.ceilingTotalCopper = copper
                else
                    db.ceilingCopper = copper
                end
                db.ceilingOn = (tonumber(db.ceilingCopper) or 0) > 0
                    or (tonumber(db.ceilingTotalCopper) or 0) > 0
                ns:Print(("Spend ceiling %s: %s%s."):format(
                    target == "total" and "for the batch" or "per craft",
                    ns.Market:Money(copper), db.ceilingOn and "" or " (off)"))
                ns:RequestRefresh()
            else
                local per = tonumber(db.ceilingCopper) or 0
                local total = tonumber(db.ceilingTotalCopper) or 0
                if db.ceilingOn and (per > 0 or total > 0) then
                    ns:Print(("Spend ceiling: %s per craft, %s total."):format(
                        ns.Market:Money(per), ns.Market:Money(total)))
                else
                    ns:Print("Spend ceilings off. Use /cp ceiling [per|total] <gold> [silver] or /cp ceiling off.")
                end
            end
        end
    elseif command == "roi" or command == "risk" then
        local key = command == "roi" and "minROI" or "profitRisk"
        local value = tonumber(rest)
        if rest:lower() == "off" then
            ns:DB()[key] = false
        elseif value and value >= 0 and value <= (key == "minROI" and 9999 or 100) then
            ns:DB()[key] = value
        elseif rest ~= "" then
            ns:Print("Use /cp " .. command .. (key == "minROI" and " 0-9999" or " 0-100") .. " or off.")
            return
        end
        local setting = ns:DB()[key]
        ns:Print((key == "minROI" and "Minimum ROI " or "Maximum profit drop ")
            .. (setting and (setting .. "%") or "off"))
        ns:RequestRefresh()
    elseif command == "cut" then
        local value = tonumber(rest)
        if value and value >= 0 and value <= 50 then
            ns:DB().ahCut = value
            ns:Print(("Auction house cut for profit: %g%%"):format(value))
            ns:RequestRefresh()
        else
            ns:Print(("Auction house cut is %g%%; use /cp cut <0-50>."):format(ns.Profit:CutPercent()))
        end
    elseif command == "mail" then
        if ns.MailUI then ns.MailUI:Toggle() end
    elseif command == "probe" then
        if ns.Mail then ns.Mail:Probe() end
    elseif command == "de" or command == "disenchant" then
        if ns.Salvage then ns.Salvage:Toggle() end
    elseif command == "sell" then
        if ns.SellUI then ns.SellUI:Toggle() end
    elseif command == "list" then
        ns:ListRecipes(rest)
    elseif command == "debug" then
        ns:Debug()
    elseif command == "reset" then
        local db = ns:DB()
        db.qty, db.includeBank, db.autoShow, db.pinned, db.point = 5, false, true, nil, nil
        db.checkMail = true
        db.ahCut = 5
        db.minROI, db.profitRisk = 0, 10
        db.trace = false
        db.marketTimingOpen = true
        db.marketTimingTab = nil
        db.ceilingOn = false
        db.ceilingCopper = 0
        db.ceilingTotalCopper = 0
        db.ownedFree = false
        if ns.Bill then ns.Bill:Clear() end
        ns:Print("Settings reset.")
        ns:RequestRefresh()
    else
        PrintHelp()
    end
end

SLASH_CRAFTPLAN1 = "/cp"
SLASH_CRAFTPLAN2 = "/craftplan"
SlashCmdList.CRAFTPLAN = HandleCommand

