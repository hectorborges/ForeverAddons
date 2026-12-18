--[[--------------------------------------------------------------------------
Salvage Deals - core.

Namespace, saved variables, the event bus, formatting helpers and the one item
cache everything else reads.  Nothing in here touches the Auction House or the
UI; it only has to be loaded first.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...
ns = ns or {}

ns.name = ADDON
ns.version = "1.9.2"
ns.prefix = "|cffd8b25cSalvage Deals|r"

-- Auction house cut on a sale.  Deposits are ignored everywhere: they are
-- refunded when the auction sells, so they do not change the profit of a sale
-- that happens.
ns.DEFAULT_CUT = 0.05

local DEFAULTS = {
    settings = {
        cut = ns.DEFAULT_CUT,
        profession = "",      -- "" = every profession
        quality = 0,          -- 0 = every quality
        sort = "profit",
        -- "discover" and "salvage" share DE payouts. Discovery ignores display filters.
        view = "salvage",
        desc = true,
        onlyProfitable = true,
        -- Only show crafts whose return on the material cost is at least this.
        minMargin = 0.10,
        profitRisk = "inherit",  -- CraftPlan's profit retention limit, or 10% standalone
        knownOnly = false,
        -- Only rank recipes that exist in this client build.  Season of
        -- Discovery leftovers and recipes a patch removed are still in the
        -- bundled catalogue, but they cannot be crafted, so they are not deals.
        inGameOnly = true,
        hideThin = false,
        search = "",
        -- Copper. 100 = one silver: copper-level "profits" are noise, not deals.
        minProfit = 100,
        maxCost = 0,          -- copper, 0 = no cap
        -- Rank "buy it and break it down" beside "make it and break it down".
        showBuys = true,
        -- Active time assumptions in seconds. Craft time includes gathering
        -- inputs, DE time applies separately to each item made or purchased.
        buySeconds = 2,
        craftSeconds = 3600 / 70,
        deSeconds = 3,
        autoScan = true,
        -- Price the book with one browse sweep of the auction house instead of
        -- one throttled search per material.  /sd scan full forces the exact
        -- search when a number has to be verified.
        fastScan = true,
        tooltips = true,
        -- Epic items on this server always disenchant into one Nexus Crystal.
        -- Set true to use the published Classic 1-2 split instead.
        epicClassic = false,
        -- The Arcane Salvager buff: on a green item, the material that drops has
        -- a chance to drop one more unit.  Community-derived, so the chance is a
        -- setting (see /sd salvager), and the tick box starts on.
        salvager = true,
        salvagerBonus = 0.5,
        learn = true,
        width = 1010,
        height = 660,
        point = { "CENTER", "CENTER", 0, 0 },
        minimap = true,
    },
    prices = {},              -- itemID -> price record (see Prices.lua)
    measured = {},            -- itemID -> { casts = n, mats = { [itemID] = total } }
    client = {},              -- recipeID -> client-verified recipe
    meta = {
        market = nil,         -- realm/faction key the price book belongs to
        scans = 0,
        lastScan = 0,
        learned = 0,
        catalog = nil,        -- professions that have been verified this session
    },
}

--------------------------------------------------------------------------------
-- Small utilities
--------------------------------------------------------------------------------

function ns.Clamp(value, low, high)
    if value < low then return low end
    if value > high then return high end
    return value
end

function ns.Round(value)
    if not value then return 0 end
    if value >= 0 then return math.floor(value + 0.5) end
    return math.ceil(value - 0.5)
end

--- pcall that never lets a client quirk reach the caller.
function ns.Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c, d
end

--- pcall that keeps every return value, for APIs with long signatures.
function ns.Pack(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13, v14, v15, v16 = pcall(fn, ...)
    if not ok then return nil end
    return { v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13, v14, v15, v16 }
end

--- True when the value is a usable (non-secret) string.
function ns.IsText(value)
    return type(value) == "string" and value ~= ""
end

function ns.CopyDefaults(source, target)
    for key, value in pairs(source) do
        if type(value) == "table" then
            if type(target[key]) ~= "table" then target[key] = {} end
            ns.CopyDefaults(value, target[key])
        elseif target[key] == nil then
            target[key] = value
        end
    end
end

function ns.CopyTable(source)
    local copy = {}
    for key, value in pairs(source or {}) do
        if type(value) == "table" then
            copy[key] = ns.CopyTable(value)
        else
            copy[key] = value
        end
    end
    return copy
end

--------------------------------------------------------------------------------
-- Money
--------------------------------------------------------------------------------

local COPPER_PER_GOLD = 10000
local COPPER_PER_SILVER = 100

--- "1g 24s", "24s 50c", "3c", "0c" - two units at most, no trailing zeros.
function ns.Money(copper)
    copper = ns.Round(tonumber(copper) or 0)
    local negative = copper < 0
    if negative then copper = -copper end

    local gold = math.floor(copper / COPPER_PER_GOLD)
    local silver = math.floor((copper % COPPER_PER_GOLD) / COPPER_PER_SILVER)
    local rest = copper % COPPER_PER_SILVER

    local text
    if gold > 0 then
        text = (silver > 0) and ("%dg %ds"):format(gold, silver) or ("%dg"):format(gold)
    elseif silver > 0 then
        text = (rest > 0) and ("%ds %dc"):format(silver, rest) or ("%ds"):format(silver)
    else
        text = ("%dc"):format(rest)
    end
    if negative then text = "-" .. text end
    return text
end

--- "+6g 10s" / "-2s 40c", for profit columns.
function ns.MoneySigned(copper)
    copper = ns.Round(tonumber(copper) or 0)
    if copper > 0 then return "+" .. ns.Money(copper) end
    if copper < 0 then return ns.Money(copper) end
    return "0c"
end

--- "1g 24s 03c" - exact, for tooltips.
function ns.MoneyExact(copper)
    copper = ns.Round(tonumber(copper) or 0)
    local negative = copper < 0
    if negative then copper = -copper end
    local gold = math.floor(copper / COPPER_PER_GOLD)
    local silver = math.floor((copper % COPPER_PER_GOLD) / COPPER_PER_SILVER)
    local rest = copper % COPPER_PER_SILVER
    local text = ("%dg %ds %dc"):format(gold, silver, rest)
    if negative then text = "-" .. text end
    return text
end

--- Money rounded to whole silver: "-1g 20s", "+3s", "40c" under a silver.
-- Copper noise on a profit column is meaningless; exact copper stays in tooltips.
function ns.MoneySilver(copper)
    copper = ns.Round(tonumber(copper) or 0)
    local sign = ""
    if copper < 0 then sign, copper = "-", -copper end
    if copper < 100 then return sign .. ("%dc"):format(copper) end

    local silver = math.floor((copper + 50) / 100)
    local gold = math.floor(silver / 100)
    silver = silver % 100
    if gold > 0 then
        return sign .. ((silver > 0) and ("%dg %ds"):format(gold, silver) or ("%dg"):format(gold))
    end
    return sign .. ("%ds"):format(silver)
end

function ns.MoneySilverSigned(copper)
    copper = ns.Round(tonumber(copper) or 0)
    if copper > 0 then return "+" .. ns.MoneySilver(copper) end
    return ns.MoneySilver(copper)
end

--- Compact percentage, e.g. "+197%".
function ns.Percent(value)
    if not value then return "-" end
    local percent = value * 100
    if percent >= 1000 then
        return ("+%d%%"):format(ns.Round(percent))
    elseif percent > -1000 then
        return ("%+d%%"):format(ns.Round(percent))
    end
    return ("%+d%%"):format(ns.Round(percent))
end

function ns.Age(seconds)
    seconds = tonumber(seconds) or 0
    if seconds < 60 then return "just now" end
    if seconds < 3600 then return ("%dm ago"):format(math.floor(seconds / 60)) end
    if seconds < 86400 then return ("%dh ago"):format(math.floor(seconds / 3600)) end
    return ("%dd ago"):format(math.floor(seconds / 86400))
end

--------------------------------------------------------------------------------
-- Print / status line
--------------------------------------------------------------------------------

function ns:Print(message)
    print(self.prefix .. " " .. tostring(message))
end

--- Print and, when the window is open, mirror it into the status line.
function ns:Notify(message, kind)
    self:Print(message)
    if self.UI and self.UI.SetStatus then
        self.UI:SetStatus(message, kind)
    end
end

--------------------------------------------------------------------------------
-- Event bus
--------------------------------------------------------------------------------

local Events = { handlers = {} }
ns.Events = Events

function Events:On(name, handler)
    if type(name) ~= "string" or type(handler) ~= "function" then return end
    local list = self.handlers[name]
    if not list then
        list = {}
        self.handlers[name] = list
    end
    list[#list + 1] = handler
end

function Events:Fire(name, ...)
    local list = self.handlers[name]
    if not list then return end
    for index = 1, #list do
        local ok, err = pcall(list[index], ...)
        if not ok and ns.debug then
            ns:Print("event " .. tostring(name) .. " failed: " .. tostring(err))
        end
    end
end

ns.EVENT = {
    PRICES_UPDATED = "PRICES_UPDATED",   -- (itemID)
    SCAN_STATE = "SCAN_STATE",           -- (state)
    MODEL_UPDATED = "MODEL_UPDATED",     -- (rows)
    SELECTION = "SELECTION",             -- (row)
    SETTINGS = "SETTINGS",
    CATALOG = "CATALOG",                 -- (recipes)
}

--------------------------------------------------------------------------------
-- Saved variables
--------------------------------------------------------------------------------

local db

-- Bumped whenever a stored price can be wrong in a way the numbers themselves
-- do not reveal.  2: item auctions are read as unit prices (a stack total was
-- being divided by the quantity, which made every stackable material several
-- times too cheap and invented profitable crafts).
local PRICE_SCHEMA = 2

function ns:DB()
    if db then return db end
    if type(SalvageDealsDB) ~= "table" then SalvageDealsDB = {} end
    db = SalvageDealsDB
    ns.CopyDefaults(DEFAULTS, db)

    if (db.meta.priceSchema or 1) < PRICE_SCHEMA then
        local had = 0
        for _ in pairs(db.prices) do had = had + 1 end
        db.meta.priceSchema = PRICE_SCHEMA
        if had > 0 then
            db.prices = {}
            ns:Print(("dropped %d old price%s - they were read from item auctions in a way that made stacks too cheap. Scan prices again."):format(
                had, had == 1 and "" or "s"))
        end
    end
    -- Old capped ladders merged every dearer listing into level 40. Only
    -- one unit is certain there. Keep the other levels and flag the tail.
    if not db.meta.depthChecked then
        for _, record in pairs(db.prices) do
            if type(record) == "table" then
                if record.source == "browse" then record.summary = true end
                if record.levels and #record.levels == 40 and record.truncated == nil then
                    record.levels[40].qty = 1
                    record.truncated = true
                end
            end
        end
        db.meta.depthChecked = true
    end
    -- One-time migration: the profit floor used to default to 0, so an existing
    -- profile would keep showing copper-level profits after the default moved to
    -- one silver.  Only touch it once, and only if it is still the old default.
    if not db.meta.profitFloorMigrated then
        db.meta.profitFloorMigrated = true
        if (db.settings.minProfit or 0) == 0 then
            db.settings.minProfit = 100
        end
    end

    -- A price book belongs to one realm/faction; never mix two markets.
    local market = self:MarketKey()
    if db.meta.market and db.meta.market ~= market then
        db.prices = {}
        db.meta.market = market
    end
    db.meta.market = db.meta.market or market
    return db
end

function ns:Settings()
    return self:DB().settings
end

function ns:PriceBook()
    return self:DB().prices
end

function ns:Measured()
    return self:DB().measured
end

function ns:ClientRecipes()
    return self:DB().client
end

function ns:MarketKey()
    local realm = (GetRealmName and GetRealmName()) or "?"
    local faction = (UnitFactionGroup and UnitFactionGroup("player")) or "?"
    return ("%s:%s"):format(tostring(realm), tostring(faction))
end

--- The running client's build number, e.g. "71346".
function ns:ClientBuild()
    local build
    if type(_G.GetBuildInfo) == "function" then
        local ok, _, value = pcall(_G.GetBuildInfo)
        if ok then build = value end
    end
    if build == nil then build = _G.TOC_VERSION end
    return build and tostring(build) or nil
end

--- What a saved recipe read is trusted against: the client build *and* the
--- bundled data stamp.  A patch changes the build; a data-only update changes
--- the stamp; either way yesterday's reagent counts must not win.
function ns:RecipeStamp()
    local build = self:ClientBuild()
    local data = self.Data and self.Data.stamp
    if not build and not data then return nil end
    return ("%s|%s"):format(tostring(build or "?"), tostring(data or "?"))
end

-- Is this client running the Season of Discovery ruleset?  The Forever client
-- ships Season of Discovery items in its data (the bundle carries 287 recipes
-- filed under "SEASON OF DISCOVERY") but they are not released on a Forever
-- realm, so they must not be ranked.  AtlasLoot and Disenchant Buddy use the
-- same check: an active season whose id is SeasonOfDiscovery.
local isSoD

function ns:IsSoDRealm()
    if isSoD ~= nil then return isSoD end
    local seasons = _G.C_Seasons
    local active = false
    if type(seasons) == "table" then
        local ok, value = pcall(function()
            if type(seasons.HasActiveSeason) == "function" and not seasons.HasActiveSeason() then
                return false
            end
            if type(seasons.GetActiveSeason) ~= "function" then return false end
            local id = (_G.Enum and _G.Enum.SeasonID
                and _G.Enum.SeasonID.SeasonOfDiscovery) or 2
            return seasons.GetActiveSeason() == id
        end)
        active = ok and value == true
    end
    isSoD = active
    return isSoD
end

--- Forget the cached season answer (the tests use this; in game it never moves).
function ns:ResetSeasonCache()
    isSoD = nil
end

--- Put every setting back to its default, keeping prices and learned data.
function ns:ResetSettings()
    local settings = self:Settings()
    local fresh = {}
    self.CopyDefaults(DEFAULTS.settings, fresh)
    for key in pairs(settings) do settings[key] = nil end
    for key, value in pairs(fresh) do settings[key] = value end
    -- The scan plan depends on the in-the-game filter, so rebuild it with the
    -- restored defaults.
    if self.Catalog then self.Catalog:Build() end
    self.Events:Fire(self.EVENT.SETTINGS, "reset")
    self:QueueRebuild(0)
end

--- Set one setting and tell everyone who cares.
function ns:SetSetting(key, value)
    local settings = self:Settings()
    if settings[key] == value then return end
    settings[key] = value
    -- The scan list is drawn from the catalogue, so changing which recipes count
    -- rebuilds it before the model reads the new rows.
    if key == "inGameOnly" and self.Catalog then self.Catalog:Build() end
    self.Events:Fire(self.EVENT.SETTINGS, key, value)
    self:QueueRebuild()
end

--------------------------------------------------------------------------------
-- Item cache
--------------------------------------------------------------------------------

local itemCache = {}
-- When the client did not have an item, asking it to load one costs a server
-- query whose answer arrives as GET_ITEM_INFO_RECEIVED - which asks for another
-- ranking pass, which asks about every uncached item again.  Keep the dates so
-- one pass over the catalogue cannot turn into a query/reply/pass loop.
local loadRequestedAt = {}
local LOAD_REQUEST_COOLDOWN = 60

local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

--- Client item record, falling back to the bundled catalogue.
--- @return table { id, name, quality, classID, subclassID, itemLevel, vendorSell, icon }
function ns:Item(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    local cached = itemCache[itemID]
    if cached then return cached end

    local record = { id = itemID, name = nil, quality = 1, classID = 0, subclassID = 0,
                     itemLevel = 0, vendorSell = 0, icon = FALLBACK_ICON, loaded = false }

    -- Bundled catalogue first: it is always complete and cheap.
    local bundled = self.Data and self.Data.items and self.Data.items[itemID]
    if bundled then
        record.name = bundled[1]
        record.quality = bundled[2]
        record.classID = bundled[3]
        record.subclassID = bundled[4]
        record.itemLevel = bundled[5]
        record.vendorSell = bundled[6]
        record.subclassName = self.Data.subclasses and self.Data.subclasses[bundled[4]] or nil
        record.bundled = true
    end

    -- The client wins wherever it answers.
    local C_ItemAPI = _G.C_Item

    -- Does this client build know the item at all?  GetItemInfoInstant answers
    -- straight from the client's item database without waiting for the item to
    -- be cached, which is what separates "not in this build" (Season of
    -- Discovery recipes the server never took, a recipe a patch removed) from an
    -- item that simply has not been requested yet.
    local instant = C_ItemAPI and C_ItemAPI.GetItemInfoInstant
    if type(instant) == "function" then
        local ok, known, _, subtype, _, _, classID, subclassID = pcall(instant, itemID)
        if ok then
            record.clientKnown = known ~= nil
            record.classID = tonumber(classID) or record.classID
            record.clientSubclassID = tonumber(subclassID)
            record.subclassID = record.clientSubclassID or record.subclassID
            if ns.IsText(subtype) then record.subclassName = subtype end
        end
    end

    local info
    if C_ItemAPI and type(C_ItemAPI.GetItemInfo) == "function" then
        info = ns.Pack(C_ItemAPI.GetItemInfo, itemID)
    end
    if not (info and ns.IsText(info[1])) and type(_G.GetItemInfo) == "function" then
        info = ns.Pack(_G.GetItemInfo, itemID)
    end

    local name = info and info[1]
    if ns.IsText(name) then
        record.name = name
        record.link = ns.IsText(info[2]) and info[2] or nil
        record.quality = tonumber(info[3]) or record.quality
        record.itemLevel = tonumber(info[4]) or record.itemLevel
        -- GetItemInfo has kept itemType/itemSubType as strings in slots 6/7 and
        -- put the numeric classIDs at 12/13; prefer the numbers when present.
        record.classID = tonumber(info[12]) or tonumber(info[6]) or record.classID
        record.subclassID = tonumber(info[13]) or record.subclassID
        record.clientSubclassID = tonumber(info[13]) or record.clientSubclassID
        -- Slot 7 is the subclass name; it is the only reliable way to tell a
        -- wand from a dagger on this client.
        if ns.IsText(info[7]) then record.subclassName = info[7] end
        record.vendorSell = tonumber(info[11]) or record.vendorSell
        record.loaded = true
        if not record.icon or record.icon == FALLBACK_ICON then
            if C_ItemAPI and type(C_ItemAPI.GetItemIconByID) == "function" then
                local icon = ns.Safe(C_ItemAPI.GetItemIconByID, itemID)
                if icon then record.icon = icon end
            end
        end
    end

    -- The item is not in the client yet: ask for it once and retry later.
    if not record.loaded then
        local now = (type(GetTime) == "function" and GetTime()) or 0
        local asked = loadRequestedAt[itemID]
        if not asked or (now - asked) > LOAD_REQUEST_COOLDOWN then
            loadRequestedAt[itemID] = now
            if C_ItemAPI and type(C_ItemAPI.RequestLoadItemDataByID) == "function" then
                ns.Safe(C_ItemAPI.RequestLoadItemDataByID, itemID)
            end
        end
        -- Cache the catalogue answer anyway; GET_ITEM_INFO_RECEIVED clears it.
        if record.bundled then
            itemCache[itemID] = record
        end
        return record
    end

    if not ns.IsText(record.name) then
        record.name = "item " .. tostring(itemID)
    end

    itemCache[itemID] = record
    return record
end

function ns:ItemName(itemID)
    local item = self:Item(itemID)
    return item and item.name or ("item:" .. tostring(itemID))
end

function ns:ItemIcon(itemID)
    local item = self:Item(itemID)
    return item and item.icon or FALLBACK_ICON
end

function ns:ItemLink(itemID)
    local item = self:Item(itemID)
    if item and ns.IsText(item.link) then return item.link end
    return ("item:%d"):format(tonumber(itemID) or 0)
end

function ns:InvalidateItem(itemID)
    if itemID then
        itemID = tonumber(itemID)
        itemCache[itemID] = nil
        -- The client has just answered about it, so a later miss may ask again.
        loadRequestedAt[itemID] = nil
    else
        itemCache = {}
    end
end

local QUALITY_COLORS = {
    [0] = { 0.62, 0.62, 0.62 },
    [1] = { 1.00, 1.00, 1.00 },
    [2] = { 0.12, 0.95, 0.25 },
    [3] = { 0.25, 0.62, 1.00 },
    [4] = { 0.72, 0.42, 1.00 },
    [5] = { 1.00, 0.50, 0.00 },
    [6] = { 0.90, 0.15, 0.15 },
    [7] = { 0.00, 0.80, 1.00 },
}

function ns.QualityColor(quality)
    local color = QUALITY_COLORS[tonumber(quality) or 1] or QUALITY_COLORS[1]
    return color[1], color[2], color[3]
end

function ns.QualityName(quality)
    return ({"Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary", "Artifact", "Heirloom"})[(tonumber(quality) or 1) + 1]
        or "Common"
end

--- Wands cannot be disenchanted on this client, whatever their quality.
function ns.IsWand(item)
    if item and item.classID == 2 and item.clientSubclassID == 19 then return true end
    local name = item and item.subclassName
    return ns.IsText(name) and name:lower():find("wand", 1, true) ~= nil
end

--- Can this item be disenchanted at all?
function ns.IsDisenchantable(item)
    if not item then return false end
    if not ns.ClassIsDisenchantable(item.classID, item.quality) then return false end
    if ns.IsWand(item) then return false end
    return true
end

function ns.ClassIsDisenchantable(classID, quality)
    classID, quality = tonumber(classID), tonumber(quality)
    if not classID or not quality then return false end
    if quality < 2 or quality > 4 then return false end
    return classID == 2 or classID == 4
end

--------------------------------------------------------------------------------
-- Rebuild scheduling
--------------------------------------------------------------------------------

local rebuildQueued = false
local lastRebuildAt = 0              -- GetTime() when the last pass started

-- A pass costs hundreds of milliseconds spread over many frames, and a dungeon
-- streams item data in (loot, gear, the item cache filling up), each event
-- asking for another pass.  Without a floor between them the addon would spend
-- whole fights rebuilding; with it, prices that arrive in a burst are ranked
-- once, a moment later.  An open window is the player waiting for the answer,
-- so it gets a shorter floor; combat gets a longer one.
local REBUILD_GAP = 0.5
local REBUILD_GAP_OPEN = 0.15
local REBUILD_GAP_COMBAT = 2.0

local function Now()
    local clock = _G.GetTime
    if type(clock) ~= "function" then return 0 end
    local ok, value = pcall(clock)
    return (ok and type(value) == "number") and value or 0
end

local function InCombat()
    local api = _G.InCombatLockdown
    if type(api) ~= "function" then return false end
    local ok, value = pcall(api)
    return ok and value == true
end

local function WindowShown()
    local ui = ns.UI
    local frame = ui and ui.frame
    if not frame or type(frame.IsShown) ~= "function" then return false end
    local ok, shown = pcall(frame.IsShown, frame)
    return ok and shown == true
end

local function RebuildGap()
    if InCombat() then return REBUILD_GAP_COMBAT end
    if WindowShown() then return REBUILD_GAP_OPEN end
    return REBUILD_GAP
end

function ns:QueueRebuild(delay)
    if rebuildQueued then return end
    rebuildQueued = true

    local now = Now()
    local wait = delay or 0.1
    local earliest = lastRebuildAt + RebuildGap() - now
    if earliest > wait then wait = earliest end

    local function run()
        rebuildQueued = false
        lastRebuildAt = Now()
        if not (self.Model and self.Model.Rebuild) then return end
        if self.Model.RebuildAsync then
            self.Model:RebuildAsync()
        else
            self.Model:Rebuild()
        end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(wait, run)
    else
        run()
    end
end

--------------------------------------------------------------------------------
-- Login / events
--------------------------------------------------------------------------------

local frame = CreateFrame("Frame")

local function OnLogin()
    local database = ns:DB()
    -- The realm/faction key is not reliable at ADDON_LOADED, so re-check it now
    -- that the player exists; a different market must not inherit this book.
    local market = ns:MarketKey()
    if database.meta.market and database.meta.market ~= market then
        database.prices = {}
        ns:Print("different realm or faction - the old price book was dropped.")
    end
    database.meta.market = market
    -- Lead with the unfiltered ranking once. Keep the player's normal
    -- filters and remember their tab choice on subsequent logins.
    if not database.meta.discoveryIntro then
        if database.settings.view == "salvage" then database.settings.view = "discover" end
        database.meta.discoveryIntro = true
    end
    if ns.Prices then ns.Prices:Prune() end
    if ns.Catalog then ns.Catalog:Load() end
    if ns.UI then ns.UI:OnLogin() end
    ns:QueueRebuild(0.2)

    if database.meta.scans == 0 then
        ns:Print("ready - type |cffd8b25c/sd|r for the window. Open the auction house and press Scan prices to rank every craft.")
    end
end

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
pcall(frame.RegisterEvent, frame, "GET_ITEM_INFO_RECEIVED")
pcall(frame.RegisterEvent, frame, "TRADE_SKILL_SHOW")
pcall(frame.RegisterEvent, frame, "CRAFTING_SHOW_RECIPE")
pcall(frame.RegisterEvent, frame, "PLAYER_LOGOUT")

frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON then
            ns:DB()
        end
        return
    end
    if event == "PLAYER_LOGIN" then
        OnLogin()
        return
    end
    if event == "GET_ITEM_INFO_RECEIVED" then
        local itemID = tonumber(arg1)
        if itemID then
            ns:InvalidateItem(itemID)
            -- The client caches items all the time in a dungeon (group gear,
            -- loot, quest rewards).  Only the ones a row reads can change the
            -- ranking, so only those are worth another pass.
            if ns.Model and (not ns.Catalog or ns.Catalog:UsesItem(itemID)) then
                ns.Model:Dirty()
            end
        end
        return
    end
    if event == "TRADE_SKILL_SHOW" or event == "CRAFTING_SHOW_RECIPE" then
        if ns.Catalog and ns.Catalog.OnProfessionWindow then
            ns.Catalog:OnProfessionWindow()
        end
        return
    end
    if event == "PLAYER_LOGOUT" then
        if ns.Prices then ns.Prices:Prune(true) end
        return
    end
end)
