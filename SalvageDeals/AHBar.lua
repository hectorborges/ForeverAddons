--[[--------------------------------------------------------------------------
Salvage Deals - auction house tools strip.

Two buttons that open Salvage Deals and Undercut Lab, parked next to
Auctionator's Disenchant button on the Shopping tab (the place this client's
shopping workflow already lives in).  When Auctionator is not installed the same
strip anchors to the auction house frame itself, so the tools are always one
click from the auction house.

Nothing here hooks or wraps Auctionator: the button is found by walking its
frame tree for the localised "Disenchant" label, and if it is not there yet the
strip simply places itself at the bottom-left of the auction house.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Theme = ns.Theme
local Bar = {}
ns.AHBar = Bar

local MAX_NODES = 600
local MAX_DEPTH = 8
local RETRY_DELAY = 1.0
local RETRY_GAP = 2.0

local hookedShopping

local strip

--------------------------------------------------------------------------------
-- Finding the Disenchant button
--------------------------------------------------------------------------------

local function DisenchantLabels()
    local labels = { "Disenchant" }
    local auctionator = _G.Auctionator
    local locales = auctionator and auctionator.Locales
    if type(locales) == "table" and type(locales["DISENCHANT"]) == "string" then
        labels[#labels + 1] = locales["DISENCHANT"]
    end
    return labels
end

--- 2 = exact label, 1 = label with something appended ("Disenchant (3)"), 0 = no.
local function MatchRank(frame, labels)
    if not (frame and frame.GetObjectType and frame.GetText) then return 0 end
    if frame:GetObjectType() ~= "Button" then return 0 end
    local text = frame:GetText()
    if type(text) ~= "string" then return 0 end

    for _, label in ipairs(labels) do
        if text == label then return 2 end
    end
    for _, label in ipairs(labels) do
        if #text > #label and text:sub(1, #label) == label then return 1 end
    end
    return 0
end

local function FindButton(root, labels)
    if not root or not root.GetChildren then return nil end

    local visited, nodes = {}, 0
    local best, bestRank = nil, 0

    local function walk(frame, depth)
        if not frame or depth > MAX_DEPTH or visited[frame] or nodes >= MAX_NODES then return end
        visited[frame] = true
        nodes = nodes + 1

        local rank = MatchRank(frame, labels)
        if rank > bestRank then
            best, bestRank = frame, rank
            if rank == 2 then return end
        end

        local children = frame:GetChildren()
        if type(children) ~= "table" then return end
        for _, child in ipairs(children) do
            if bestRank == 2 then return end
            walk(child, depth + 1)
        end
    end

    walk(root, 0)
    return best
end

--------------------------------------------------------------------------------
-- The strip
--------------------------------------------------------------------------------

local function CreateStrip()
    local theme = Theme
    local bar = CreateFrame("Frame", "SalvageDealsAHTools", UIParent)
    bar:SetSize(224, 22)
    bar:SetFrameStrata("MEDIUM")

    local label = theme.Label(bar, "TOOLS", theme.font.body, theme.color.goldDim)
    label:SetPoint("LEFT", 0, 0)
    label:SetWidth(34)

    local salvage = theme.Button(bar, "Salvage Deals", 96, 20)
    salvage:SetPoint("LEFT", 36, 0)
    salvage:SetScript("OnClick", function()
        if ns.UI then ns.UI:Toggle() end
    end)
    salvage:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Salvage Deals", 1, 0.82, 0.4)
        GameTooltip:AddLine("Rank every craft by what its disenchant materials sell for.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    salvage:SetScript("OnLeave", function() GameTooltip:Hide() end)
    bar.salvage = salvage

    local undercut = theme.Button(bar, "Undercut Lab", 84, 20)
    undercut:SetPoint("LEFT", salvage, "RIGHT", 6, 0)
    undercut:SetScript("OnClick", function()
        local api = _G.UndercutLabAPI
        if api and api.Toggle then
            api.Toggle()
        else
            ns:Print("Undercut Lab is not installed.")
        end
    end)
    undercut:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Undercut Lab", 1, 0.82, 0.4)
        GameTooltip:AddLine("Plan an undercut campaign: what to post, at what price, what it costs.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    undercut:SetScript("OnLeave", function() GameTooltip:Hide() end)
    bar.undercut = undercut

    if not _G.UndercutLabAPI then
        undercut:SetEnabled2(false)
    end

    bar:SetScript("OnUpdate", function(self)
        -- The gold underline shows which window is open; only touch the widgets
        -- when that state actually changes.
        local salvageOpen = not not (ns.UI and ns.UI.frame and ns.UI.frame:IsShown())
        if salvageOpen ~= self.salvageOpen then
            self.salvageOpen = salvageOpen
            self.salvage:SetActive(salvageOpen)
        end

        -- Until the Disenchant button exists, keep looking (throttled).
        if Bar.attachedTo ~= "auctionator" and _G.AuctionatorShoppingFrame then
            self.retryAt = self.retryAt or 0
            if GetTime() > self.retryAt then
                self.retryAt = GetTime() + RETRY_GAP
                Bar:Attach()
            end
        end

        local api = _G.UndercutLabAPI
        local undercutOpen = not not (api and api.IsShown and api.IsShown())
        if undercutOpen ~= self.undercutOpen then
            self.undercutOpen = undercutOpen
            self.undercut:SetActive(undercutOpen)
        end
    end)

    bar:Hide()
    return bar
end

local function GetStrip()
    if not strip then
        strip = CreateStrip()
    end
    return strip
end

--------------------------------------------------------------------------------
-- Attaching
--------------------------------------------------------------------------------

function Bar:Attach()
    local auctionHouse = _G.AuctionHouseFrame
    if not auctionHouse then return false end

    local bar = GetStrip()
    local shopping = _G.AuctionatorShoppingFrame

    -- The shopping tab is built lazily; when it appears, look for the button
    -- again instead of leaving the strip parked in the fallback corner.
    if shopping and shopping.HookScript and hookedShopping ~= shopping then
        hookedShopping = shopping
        pcall(shopping.HookScript, shopping, "OnShow", function()
            if _G.AuctionHouseFrame and _G.AuctionHouseFrame:IsShown() then
                Bar:Attach()
            end
        end)
    end

    -- A hidden shopping frame still answers GetChildren, so this works even if
    -- the player has never opened that tab this session.
    local disenchant = shopping and FindButton(shopping, DisenchantLabels()) or nil

    bar:ClearAllPoints()
    if disenchant and shopping then
        -- Parent to the shopping frame (not the button's own panel) so the
        -- strip is not clipped by a list container, but position it from the
        -- button itself, which is what the player sees.
        bar:SetParent(shopping)
        -- Sit above whatever panel the button lives in, not just the tab frame.
        local baseLevel = (shopping.GetFrameLevel and shopping:GetFrameLevel()) or 1
        local buttonParent = disenchant.GetParent and disenchant:GetParent()
        if buttonParent and buttonParent.GetFrameLevel then
            baseLevel = math.max(baseLevel, buttonParent:GetFrameLevel() or 1)
        end
        bar:SetFrameLevel(baseLevel + 5)
        local strata = shopping.GetFrameStrata and shopping:GetFrameStrata()
        if type(strata) == "string" then bar:SetFrameStrata(strata) end
        bar:SetPoint("LEFT", disenchant, "RIGHT", 10, 0)
    elseif shopping then
        bar:SetParent(shopping)
        bar:SetFrameLevel((shopping.GetFrameLevel and shopping:GetFrameLevel() or 1) + 5)
        local strata = shopping.GetFrameStrata and shopping:GetFrameStrata()
        if type(strata) == "string" then bar:SetFrameStrata(strata) end
        bar:SetPoint("BOTTOMLEFT", shopping, "BOTTOMLEFT", 10, 10)
    else
        bar:SetParent(auctionHouse)
        bar:SetFrameLevel((auctionHouse.GetFrameLevel and auctionHouse:GetFrameLevel() or 1) + 5)
        -- A child frame keeps its own strata, so match the auction house or the
        -- strip renders underneath it.
        local strata = auctionHouse.GetFrameStrata and auctionHouse:GetFrameStrata()
        if type(strata) == "string" then bar:SetFrameStrata(strata) end
        bar:SetPoint("BOTTOMLEFT", auctionHouse, "BOTTOMLEFT", 10, 8)
    end

    bar:Show()
    if _G.UndercutLabAPI and bar.undercut then
        bar.undercut:SetEnabled2(true)
    end
    Bar.attachedTo = disenchant and "auctionator" or (shopping and "shopping" or "auctionhouse")
    return true
end

function Bar:Hide()
    if strip then strip:Hide() end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local frame = CreateFrame("Frame")
pcall(frame.RegisterEvent, frame, "AUCTION_HOUSE_SHOW")
pcall(frame.RegisterEvent, frame, "AUCTION_HOUSE_CLOSED")

frame:SetScript("OnEvent", function(_, event)
    if event == "AUCTION_HOUSE_SHOW" then
        -- The auction house is a full-screen frame; bring our own windows back
        -- above it if they were left open.
        if ns.UI and ns.UI.frame and ns.UI.frame:IsShown() then
            ns.UI.frame:SetFrameStrata("FULLSCREEN_DIALOG")
            ns.UI.frame:Raise()
        end
        local api = _G.UndercutLabAPI
        if api and api.Raise then pcall(api.Raise) end
        Bar:Attach()
        -- Auctionator builds its shopping tab lazily; try again once it exists.
        if C_Timer and C_Timer.After and Bar.attachedTo ~= "auctionator" then
            C_Timer.After(RETRY_DELAY, function()
                if _G.AuctionHouseFrame and _G.AuctionHouseFrame:IsShown() then
                    Bar:Attach()
                end
            end)
        end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        Bar:Hide()
    end
end)

-- If the addon loads while the auction house is already open, attach now.
if _G.AuctionHouseFrame and _G.AuctionHouseFrame:IsShown() then
    Bar:Attach()
end
