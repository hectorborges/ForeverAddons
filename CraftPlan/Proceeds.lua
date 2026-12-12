-- Current character's owned listings and seller invoices for the plan's items.
local _, ns = ...
local Proceeds = {}
ns.Proceeds = Proceeds

local HOUR = 3600
local DAY = 24 * HOUR
local bandMaximum = { [0] = 1800, 2 * HOUR, 12 * HOUR, 2 * DAY }
local open, needsQuery = false, false
local removed = {}
local requestedNames = {}

local function positive(n)
    n = tonumber(n)
    if n and n > 0 then return n end
end

local function normalize(info, previous, now)
    local key = type(info.itemKey) == "table" and info.itemKey
    local itemID = tonumber((key and key.itemID) or info.itemID)
    if not itemID and type(info.itemLink) == "string" then itemID = tonumber(info.itemLink:match("item:(%d+)")) end
    local quantity = positive(info.quantity or info.count)
    if not (itemID and quantity) then return nil end
    local status = info.status or info.saleStatus or 0
    local sold = status == 1 or status == "sold"
    if not sold and status ~= 0 and status ~= "active" then return nil end

    -- Forever's owned listing buyoutAmount is already the stack total. Only
    -- an explicitly unit-priced row needs a multiplication by the quantity.
    local unit = positive(info.unitPrice)
    local buyout = positive(info.buyoutAmount or info.buyout) or (unit and unit * quantity)
    local bid = positive(info.bidAmount)
    local gross = sold and (bid or buyout) or (buyout or bid)
    if not gross and not sold then
        gross = positive(info.minBid or info.startBid)
        if not gross and C_AuctionHouse.GetAuctionInfoByID then
            local ok, detail = pcall(C_AuctionHouse.GetAuctionInfoByID, info.auctionID or info.id)
            if ok and type(detail) == "table" then gross = positive(detail.minBid) end
        end
    end
    local deposit = tonumber(info.deposit or info.depositAmount)
    local commodity = unit ~= nil or info.isCommodity == true
    if not commodity and quantity > 1 and key and C_AuctionHouse.GetItemKeyInfo then
        local ok, details = pcall(C_AuctionHouse.GetItemKeyInfo, key)
        commodity = ok and type(details) == "table" and details.isCommodity == true
    end

    local seconds = tonumber(info.timeLeftSeconds) or bandMaximum[info.timeLeft] or 2 * DAY
    local row = { auctionID = info.auctionID or info.id, itemID = itemID, quantity = quantity,
        gross = gross, buyout = buyout, bidFloor = bid or positive(info.minBid),
        deposit = deposit, commodity = commodity, sold = sold, at = now }
    if sold then
        row.soldAt = previous and previous.soldAt or now
        row.lastActive = previous and previous.lastActive
        row.coveredAt = previous and previous.coveredAt
        row.estimatedBid = not bid
    else
        row.lastActive = now
        row.expires = now + seconds
    end
    return row
end

-- A commodity auction keeps its ID when buyers take part of the lot. The
-- price and remaining quantity establish the fill even before mail arrives.
local function partialFill(old, row, now)
    if not old or old.sold or row.sold or not (old.commodity or row.commodity)
        or row.quantity >= old.quantity or not old.gross or not row.gross
        or old.gross / old.quantity ~= row.gross / row.quantity then return nil end
    local deposit
    if old.deposit and row.deposit then deposit = math.max(0, old.deposit - row.deposit) end
    return { auctionID = row.auctionID, itemID = row.itemID, sold = true, commodity = true,
        quantity = old.quantity - row.quantity, gross = old.gross - row.gross, deposit = deposit,
        soldAt = now, at = now, lastActive = old.lastActive, remaining = row.quantity }
end

local function readOwned()
    local ah = C_AuctionHouse
    if not (open and ah and ah.GetOwnedAuctionInfo) then return end
    local state, now = ns:CharState(), time()
    local previous = state.ownedProceeds or {}
    local previousRows = previous.rows or {}
    local hint, partial = nil, false
    if ah.GetNumOwnedAuctions then
        local ok, n = pcall(ah.GetNumOwnedAuctions)
        if ok then hint = tonumber(n) end
    end
    local full
    if ah.HasFullOwnedAuctionResults then
        local ok, value = pcall(ah.HasFullOwnedAuctionResults)
        if ok then full = value end
        partial = not ok or full == false
    end

    local rows = {}
    -- Some builds report a count of zero while the indexed rows are valid.
    local limit = math.max(hint or 0, 500)
    for i = 1, limit + 1 do
        local ok, info = pcall(ah.GetOwnedAuctionInfo, i)
        if not ok or type(info) ~= "table" then
            if i <= (hint or 0) or (i == 1 and not hint and full ~= true) then partial = true end
            break
        end
        if i > limit then partial = true; break end
        local id = info.auctionID or info.id
        if id and not removed[id] then
            local row = normalize(info, previousRows[id], now)
            if row then
                rows[id] = row
                local fill = partialFill(previousRows[id], row, now)
                if fill then rows["fill:" .. id .. ":" .. row.quantity] = fill end
            else partial = true end
        elseif not id then
            partial = true
        end
    end
    for id, row in pairs(previousRows) do
        -- Sold rows may leave the Auctions tab before the player checks the mailbox.
        if not rows[id] and not removed[id] and (partial or row.sold) then
            if not row.sold or now < row.soldAt + 30 * DAY then rows[id] = row end
        end
    end
    state.ownedProceeds = { at = now, partial = partial, rows = rows }
    ns:RequestRefresh()
end

local function query()
    local ah = C_AuctionHouse
    if not (open and needsQuery and ah and ah.QueryOwnedAuctions) then return end
    if ah.IsThrottledMessageSystemReady then
        local ok, ready = pcall(ah.IsThrottledMessageSystemReady)
        if ok and ready == false then return end
    end
    -- Clear before calling, since some clients fire readiness during the call.
    needsQuery = false
    local ok, result = pcall(ah.QueryOwnedAuctions, {})
    if not ok then ok, result = pcall(ah.QueryOwnedAuctions) end
    if not ok or type(result) == "string" or result == false then needsQuery = true end
end

local function requestOwned()
    if open then needsQuery = true; query() end
end

local function relevantItem(receipt, ids, names)
    if receipt.itemID then return ids[receipt.itemID] and receipt.itemID end
    return names[receipt.itemName]
end

-- A seller invoice has no auction ID on Forever. Match each paid unit once,
-- preferring sold rows to older active snapshots, and respecting a later
-- observation that the same auction was still active. Commodities can fill
-- in parts or combine several equal-price listings into one invoice.
local function replaceOwned(receipt, candidates)
    local quantity = positive(receipt.quantity)
    local left, gross = quantity, positive(receipt.gross)
    local saleAt = receipt.saleAt or receipt.firstSeen
    -- First spend exact matches (including partial commodity fills). Only
    -- then try a credible winning bid for a listing with an estimated price.
    for pass = 1, 2 do
        for _, entry in ipairs(candidates or {}) do
            local row = entry.row
            local possible = (not row.lastActive or (saleAt and saleAt >= row.lastActive))
                and (not row.coveredAt or (saleAt and saleAt <= row.coveredAt))
            if receipt.auctionID then possible = receipt.auctionID == row.auctionID end
            local match = false
            if possible and entry.left > 0 then
                if pass == 1 then
                    match = receipt.auctionID == row.auctionID
                        or (gross and row.gross == gross and (not quantity or quantity == row.quantity))
                        or (row.commodity and quantity and gross and row.gross
                            and gross / quantity == row.gross / row.quantity)
                elseif quantity == row.quantity then
                    match = (row.sold and not gross) or (gross and (row.estimatedBid or (not row.sold and row.bidFloor))
                        and (not row.buyout or gross <= row.buyout) and (not row.bidFloor or gross >= row.bidFloor))
                end
            end
            if match then
                local used = math.min(entry.left, left or row.quantity)
                entry.left = entry.left - used
                if row.sold and entry.left == 0 then row.coveredAt = row.coveredAt or receipt.firstSeen or saleAt end
                if not left or left == used then return pass == 2 end
                left = left - used
            end
        end
    end
end

-- A returned attachment identifies the item and quantity, but carries no
-- auction ID or price. With several plausible prices, keep a lower estimate.
local function replaceReturned(receipt, candidates, cut)
    local left, observed = positive(receipt.quantity), receipt.saleAt or receipt.firstSeen
    if not left or not observed then return false end
    local matches, quantity = {}, 0
    for _, entry in ipairs(candidates or {}) do
        local row = entry.row
        if not row.sold and entry.left > 0 and (row.lastActive or 0) <= observed
            and (row.commodity or row.quantity == left) then
            matches[#matches + 1] = entry
            quantity = quantity + entry.left
        end
    end
    local function unit(entry)
        local row = entry.row
        return ((row.gross or 0) * (1 - cut) + (row.deposit or 0)) / row.quantity
    end
    table.sort(matches, function(a, b) return unit(a) > unit(b) end)
    local ambiguous = quantity > left and unit(matches[1]) ~= unit(matches[#matches])
    for _, entry in ipairs(matches) do
        local used = math.min(entry.left, left)
        entry.left, left = entry.left - used, left - used
        if left == 0 then break end
    end
    return ambiguous
end

--- Units of `itemID` the player still has up for auction.
-- A listing that sold (or expired) is no longer stock the player can use: the
-- gold, or the returned item, is what comes back instead.  This is a snapshot
-- from the last visit to the auction house's Auctions tab.
function Proceeds:ListedQuantity(itemID)
    itemID = tonumber(itemID)
    if not itemID then return 0 end
    local snapshot = ns:CharState().ownedProceeds
    local now = time()
    for _, row in pairs((snapshot and snapshot.rows) or {}) do
        if row.itemID == itemID and not row.sold and not removed[row.auctionID]
            and not (row.expires and now >= row.expires) then
            -- The inbox may be newer than the Auctions tab. Use the same
            -- reconciled units as projected gold, including partial fills.
            local cut = ns.Profit and ns.Profit:GetCut() or 0.05
            return self:Estimate({ [itemID] = true }, cut).activeQuantity
        end
    end
    return 0
end

function Proceeds:Estimate(itemIDs, cut)
    local now = time()
    local snapshot = ns:CharState().ownedProceeds or {}
    local receipts, mailAt, mailPartial, cleared, returned, lastCompleteAt
    if ns.Mail and ns.Mail.GetSaleProceeds then
        receipts, mailAt, mailPartial, cleared, returned, lastCompleteAt = ns.Mail:GetSaleProceeds()
    end
    if not mailPartial then lastCompleteAt = lastCompleteAt or mailAt end
    local result = { active = 0, pending = 0, ready = 0, activeQuantity = 0, pendingQuantity = 0,
        readyQuantity = 0, auctionAt = snapshot.at, mailAt = mailAt,
        auctionPartial = not snapshot.at or snapshot.partial or false,
        mailPartial = not mailAt or mailPartial or false, unknownDeposit = false }
    local byItem, names, missingNames = {}, {}, {}
    for id in pairs(itemIDs) do
        local name = ns:ItemName(id)
        if name and name ~= "item:" .. id then names[name] = id else missingNames[id] = true end
    end
    for _, row in pairs(snapshot.rows or {}) do
        if itemIDs[row.itemID] and (row.sold or not removed[row.auctionID]) then
            -- After the delivery interval, a complete inbox supersedes an older
            -- sold-row estimate. Outstanding receipts are always valued below.
            if row.sold and row.soldAt and lastCompleteAt and lastCompleteAt >= row.soldAt + HOUR then
                row.coveredAt = row.coveredAt or lastCompleteAt
            end
            local settled = row.sold and (row.coveredAt or (row.soldAt and now >= row.soldAt + 30 * DAY))
            if not row.sold and row.expires and now >= row.expires then result.auctionPartial = true
            else
                local entries = byItem[row.itemID] or {}
                entries[#entries + 1] = { row = row, left = row.quantity, settled = settled }
                byItem[row.itemID] = entries
            end
        end
    end
    for _, candidates in pairs(byItem) do
        table.sort(candidates, function(a, b)
            if a.row.sold ~= b.row.sold then return a.row.sold end
            if a.row.auctionID == b.row.auctionID then
                return (a.row.remaining or 0) > (b.row.remaining or 0)
            end
            return a.row.auctionID < b.row.auctionID
        end)
    end
    local function receiptItem(receipt)
        local id = relevantItem(receipt, itemIDs, names)
        if not id and not receipt.itemID and next(missingNames) then
            result.mailPartial = true
            for missing in pairs(missingNames) do
                if ns.RequestItem and now >= (requestedNames[missing] or 0) + 5 then
                    requestedNames[missing] = now
                    ns:RequestItem(missing)
                end
            end
        end
        return id
    end
    local evidence = {}
    for _, receipt in ipairs(receipts or {}) do
        local id = receiptItem(receipt)
        if id then
            if byItem[id] then evidence[#evidence + 1] = { receipt = receipt, id = id } end
            local kind = receipt.pending and "pending" or "ready"
            result[kind] = result[kind] + (receipt.money or 0)
            result[kind .. "Quantity"] = result[kind .. "Quantity"] + (receipt.quantity or 0)
            if not receipt.money or not receipt.quantity then result.mailPartial = true end
        end
    end
    for _, receipt in ipairs(cleared or {}) do
        local id = receiptItem(receipt)
        if byItem[id] then evidence[#evidence + 1] = { receipt = receipt, id = id } end
    end
    table.sort(evidence, function(a, b)
        return (a.receipt.saleAt or a.receipt.firstSeen or 0) < (b.receipt.saleAt or b.receipt.firstSeen or 0)
    end)
    for _, seen in ipairs(evidence) do
        if replaceOwned(seen.receipt, byItem[seen.id]) then result.auctionPartial = true end
    end
    for _, item in ipairs(returned or {}) do
        if replaceReturned(item, byItem[item.itemID], cut) then result.auctionPartial = true end
    end
    for _, entries in pairs(byItem) do
        for _, entry in ipairs(entries) do
            local row, left = entry.row, entry.left
            if left > 0 and not entry.settled then
                local kind = row.sold and "pending" or "active"
                result[kind .. "Quantity"] = result[kind .. "Quantity"] + left
                if row.deposit == nil then result.unknownDeposit = true end
                if row.gross then
                    local gross = row.gross * left / row.quantity
                    local refund = (row.deposit or 0) * left / row.quantity
                    -- A percentage such as 29% of 100c can land just below
                    -- an exact copper in binary floating point.
                    result[kind] = result[kind] + math.floor(gross + refund + 1e-7)
                        - math.floor(gross * cut + 1e-7)
                else result.auctionPartial = true end
            end
        end
    end
    result.partial = result.auctionPartial or result.mailPartial or result.unknownDeposit
    return result
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "OWNED_AUCTIONS_UPDATED",
    "AUCTION_OWNED_LIST_UPDATE", "AUCTION_CANCELED", "AUCTION_HOUSE_AUCTIONS_EXPIRED",
    "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_NEW_BID_RECEIVED",
    "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION" }) do
    pcall(frame.RegisterEvent, frame, event)
end
frame:SetScript("OnEvent", function(_, event, arg1, text, auctionID)
    if event == "AUCTION_HOUSE_SHOW" then open = true; requestOwned()
    elseif event == "AUCTION_HOUSE_CLOSED" then open, needsQuery = false, false
    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then query()
    elseif event == "OWNED_AUCTIONS_UPDATED" or event == "AUCTION_OWNED_LIST_UPDATE" then readOwned()
    elseif event == "AUCTION_CANCELED" or event == "AUCTION_HOUSE_AUCTIONS_EXPIRED" then
        local snapshot = ns:CharState().ownedProceeds
        if arg1 then
            removed[arg1] = true
            if snapshot and snapshot.rows then snapshot.rows[arg1] = nil end
        end
        ns:RequestRefresh()
        requestOwned()
    elseif event == "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION" then
        local sold = Enum and Enum.AuctionHouseNotification and Enum.AuctionHouseNotification.AuctionSold or 4
        if arg1 == sold then
            local snapshot = ns:CharState().ownedProceeds
            local row = snapshot and snapshot.rows[auctionID]
            -- A single unit can sell only once. A commodity notification does
            -- not specify the number sold from a larger listing.
            if row and not row.sold then
                if row.quantity == 1 then row.sold, row.soldAt, row.estimatedBid = true, time(), true
                else snapshot.partial = true end
                ns:RequestRefresh()
            end
            requestOwned()
        end
    else requestOwned() end
end)
