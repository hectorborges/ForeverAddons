--[[----------------------------------------------------------------------------
CraftPlan - selling what the plan produced.

Two kinds of stock can be sold:

  crafted      the item the recipe makes
  disenchanted what that item actually broke down into

The disenchant results are *learned*, not guessed: Salvage records what appeared
in the bags right after a disenchant, so the sell window only ever offers items
that really came out of this recipe.

Posting goes through C_AuctionHouse.PostCommodity / PostItem, which are protected
on this client - like buying, they are only honoured from a real click, so the
Post button calls them directly.
----------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Sell = {}
ns.Sell = Sell

local DEFAULT_DURATION = 86400

--------------------------------------------------------------------------------
-- Learned disenchant results
--------------------------------------------------------------------------------

function Sell:Learned(sourceItemID)
    local db = ns:DB()
    db.deResults = db.deResults or {}
    return db.deResults[sourceItemID] or {}
end

function Sell:RecordLearned(sourceItemID, resultItemID, amount)
    if not sourceItemID or not resultItemID or not amount or amount <= 0 then return end
    local db = ns:DB()
    db.deResults = db.deResults or {}
    local list = db.deResults[sourceItemID]
    if not list then
        list = {}
        db.deResults[sourceItemID] = list
    end
    list[resultItemID] = (list[resultItemID] or 0) + amount
end

--------------------------------------------------------------------------------
-- What can be sold
--------------------------------------------------------------------------------

function Sell:BagCount(itemID)
    if not itemID or not ns.Salvage then return 0 end
    return ns.Salvage:ScanBags(itemID)
end

function Sell:FindSlot(itemID)
    if not itemID or not ns.Salvage then return nil, nil end
    local _, bag, slot = ns.Salvage:ScanBags(itemID)
    return bag, slot
end

--- Rows for the window: the crafted item first, then what it disenchants into.
function Sell:Targets()
    local targets = {}
    if not ns.Salvage then return targets end

    local crafted = ns.Salvage:OutputItemID()
    if crafted then
        local count = self:BagCount(crafted)
        if count > 0 then
            targets[#targets + 1] = { itemID = crafted, count = count, kind = "crafted" }
        end

        local seen = {}
        for resultItemID in pairs(self:Learned(crafted)) do
            if not seen[resultItemID] then
                seen[resultItemID] = true
                local resultCount = self:BagCount(resultItemID)
                if resultCount > 0 then
                    targets[#targets + 1] = {
                        itemID = resultItemID,
                        count = resultCount,
                        kind = "disenchant",
                    }
                end
            end
        end
    end

    table.sort(targets, function(a, b)
        if a.kind ~= b.kind then return a.kind == "crafted" end
        return (a.count or 0) > (b.count or 0)
    end)

    return targets
end

function Sell:BasePrice(itemID)
    if ns.Price then return ns.Price:UnitPrice(itemID) end
end

function Sell:Duration()
    if C_AuctionHouse and C_AuctionHouse.GetAvailablePostDurations then
        local ok, list = pcall(C_AuctionHouse.GetAvailablePostDurations)
        if ok and type(list) == "table" then
            local longest = 0
            for _, value in ipairs(list) do
                if type(value) == "number" and value > longest then longest = value end
            end
            if longest > 0 then return longest end
        end
    end
    return DEFAULT_DURATION
end

--------------------------------------------------------------------------------
-- Posting
--------------------------------------------------------------------------------

local function IsProtected(errorText)
    local text = tostring(errorText or ""):lower()
    return text:find("protected function", 1, true) ~= nil
        or text:find("action blocked", 1, true) ~= nil
        or text:find("secure", 1, true) ~= nil
        or text:find("only be called", 1, true) ~= nil
end

local function ProtectedCall(fn, ...)
    local ok, answer = pcall(fn, ...)
    if not ok then return false, tostring(answer) end
    if type(answer) == "string" and answer ~= "" and IsProtected(answer) then
        return false, answer
    end
    return true, nil, answer == true
end

--- Posts `quantity` of `itemID` at `unitPrice` copper each. Call from a click.
function Sell:Post(itemID, quantity, unitPrice, totalPrice)
    if not (ns.Auction and ns.Auction:IsOpen()) then
        return false, "Open the auction house first."
    end
    if not (C_AuctionHouse and C_AuctionHouse.PostCommodity) then
        return false, "This client cannot post auctions."
    end

    quantity = math.max(1, math.floor(tonumber(quantity) or 1))
    unitPrice = math.max(1, math.floor(tonumber(unitPrice) or 0))
    totalPrice = math.max(unitPrice, math.floor(tonumber(totalPrice) or (unitPrice * quantity)))

    local bag, slot = self:FindSlot(itemID)
    if not bag then
        return false, "That item is no longer in your bags."
    end

    local location
    if type(_G.ItemLocation) == "table" and ItemLocation.CreateFromBagAndSlot then
        local ok, value = pcall(ItemLocation.CreateFromBagAndSlot, ItemLocation, bag, slot)
        if ok then location = value end
    end
    if not location then
        return false, "Could not address that bag slot."
    end

    local duration = self:Duration()
    local commodity = ns.Auction:Describe(itemID)
    local ok, errorText, needsConfirmation

    if commodity then
        ok, errorText, needsConfirmation = ProtectedCall(C_AuctionHouse.PostCommodity,
            location, duration, quantity, unitPrice)
    elseif C_AuctionHouse.PostItem then
        -- Whole stack, buyout for the lot, no bid-only auction.
        ok, errorText, needsConfirmation = ProtectedCall(C_AuctionHouse.PostItem, location, duration, quantity,
            totalPrice, totalPrice)
    else
        return false, "This client cannot post item auctions."
    end

    if not ok then
        if IsProtected(errorText) then
            return false, "The client blocked that - click Post again."
        end
        return false, tostring(errorText)
    end

    if needsConfirmation then
        local ah = _G.AuctionHouseFrame
        local frame = ah and ah[commodity and "CommoditiesSellFrame" or "ItemSellFrame"]
        if not (frame and frame.CachePendingPost) then
            return false, "Confirmation required. Finish posting in the auction house."
        end
        if commodity then
            frame:CachePendingPost(location, duration, quantity, unitPrice)
        else
            frame:CachePendingPost(location, duration, quantity, totalPrice, totalPrice)
        end
        return true, "Confirm the posting in the auction house."
    end
    return true
end
