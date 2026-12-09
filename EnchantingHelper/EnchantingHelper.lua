-- EnchantingHelper
-- Automatically accepts the confirmation shown when a new enchant replaces an
-- existing enchant.  It listens for the replacement events and calls the
-- corresponding confirmation API directly, then closes the default dialog.
-- No unrelated static popup is touched.

local ADDON_NAME, ns = ...
ns = ns or {}

local DEFAULTS = {
    enabled    = true,   -- master switch
    replace    = true,   -- normal item enchant replacement
    trade      = true,   -- enchant replacement in a trade
    tradeskill = true,   -- profession/tradeskill enchant replacement
    notify     = false,  -- print a chat line when accepting
}

local db

local REPLACEMENTS = {
    REPLACE_ENCHANT = {
        setting = "replace",
        api = function() return _G.C_Item and _G.C_Item.ReplaceEnchant end,
    },
    TRADE_REPLACE_ENCHANT = {
        setting = "trade",
        api = function() return _G.C_Item and _G.C_Item.ReplaceTradeEnchant end,
    },
    REPLACE_TRADESKILL_ENCHANT = {
        setting = "tradeskill",
        api = function() return _G.C_Item and _G.C_Item.ReplaceTradeskillEnchant end,
    },
}

local function Print(msg)
    print("|cffb36bffEnchantingHelper:|r " .. tostring(msg))
end

local function CopyDefaults()
    for k, v in pairs(DEFAULTS) do
        if db[k] == nil then db[k] = v end
    end
end

local function IsEnabledFor(event)
    if not db or not db.enabled then return false end
    local info = REPLACEMENTS[event]
    if not info then return false end
    return db[info.setting] and true or false
end

local function HidePopup(event)
    if _G.StaticPopup_Hide then
        pcall(_G.StaticPopup_Hide, event)
    end
end

local function AcceptReplacement(event)
    if not IsEnabledFor(event) then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then
        -- Keep protected enchant confirmation calls out of combat.
        return
    end
    local info = REPLACEMENTS[event]
    local api = info and info.api()
    if type(api) ~= "function" then return end

    -- Calling the confirmation API directly is what the dialog's own Yes
    -- button does.  It is intentionally not a synthetic click on the popup:
    -- clicking a protected confirmation dialog from addon code can taint the
    -- action and produce "Interface action failed because of an AddOn".
    local ok, err = pcall(api)
    if ok then
        if db.notify then
            Print("Accepted replacement: " .. event)
        end
        ns.lastAccepted = event
        ns.lastAcceptedAt = _G.GetTime and _G.GetTime() or 0
        if _G.C_Timer and _G.C_Timer.After then
            -- If the default UI still gets a chance to create the dialog,
            -- close it after the current event frame.
            _G.C_Timer.After(0, function()
                HidePopup(event)
            end)
        else
            HidePopup(event)
        end
    elseif db.notify then
        Print("Replacement API failed for " .. event .. ": " .. tostring(err))
    end
end

local function EnsureDB()
    if db then return end
    EnchantingHelperDB = EnchantingHelperDB or {}
    db = EnchantingHelperDB
    CopyDefaults()
end

local function Status()
    Print("enabled=" .. tostring(db.enabled)
        .. ", replace=" .. tostring(db.replace)
        .. ", trade=" .. tostring(db.trade)
        .. ", tradeskill=" .. tostring(db.tradeskill)
        .. ", notify=" .. tostring(db.notify))
end

local function SetOption(key, value)
    if not db or db[key] == nil then return end
    db[key] = value and true or false
    Print(key .. " = " .. tostring(db[key]))
end

local function HandleSlash(msg)
    EnsureDB()
    msg = string.lower((msg or ""):match("^%s*(.-)%s*$"))
    local cmd, rest = msg:match("^(%S*)%s*(.*)$")
    rest = (rest or ""):match("^%s*(.-)%s*$")

    if cmd == "" then
        db.enabled = not db.enabled
        Print("auto-accept " .. (db.enabled and "enabled" or "disabled"))
    elseif cmd == "on" then
        db.enabled = true
        Print("auto-accept enabled")
    elseif cmd == "off" then
        db.enabled = false
        Print("auto-accept disabled")
    elseif cmd == "flips" then
        if SlashCmdList.QUICKFLIPS then SlashCmdList.QUICKFLIPS()
        else Print("Enable Quick Flips in the AddOns menu.") end
    elseif cmd == "status" then
        Status()
    elseif cmd == "replace" then
        if rest == "on" then SetOption("replace", true)
        elseif rest == "off" then SetOption("replace", false)
        else Print("Usage: /enchantinghelper replace on|off") end
    elseif cmd == "trade" then
        if rest == "on" then SetOption("trade", true)
        elseif rest == "off" then SetOption("trade", false)
        else Print("Usage: /enchantinghelper trade on|off") end
    elseif cmd == "tradeskill" or cmd == "profession" then
        if rest == "on" then SetOption("tradeskill", true)
        elseif rest == "off" then SetOption("tradeskill", false)
        else Print("Usage: /enchantinghelper tradeskill on|off") end
    elseif cmd == "notify" then
        if rest == "on" then SetOption("notify", true)
        elseif rest == "off" then SetOption("notify", false)
        else Print("Usage: /enchantinghelper notify on|off") end
    elseif cmd == "help" then
        Print("/enchantinghelper - toggle auto-accept")
        Print("/enchantinghelper on | off")
        Print("/enchantinghelper status")
        Print("/enh flips - open Quick Flips")
        Print("/enchantinghelper replace on|off")
        Print("/enchantinghelper trade on|off")
        Print("/enchantinghelper tradeskill on|off")
        Print("/enchantinghelper notify on|off")
    else
        Print("Unknown command. Use /enchantinghelper help")
    end
end

SLASH_ENCHANTINGHELPER1 = "/enchantinghelper"
SLASH_ENCHANTINGHELPER2 = "/enh"
SlashCmdList["ENCHANTINGHELPER"] = HandleSlash

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
pcall(frame.RegisterEvent, frame, "REPLACE_ENCHANT")
pcall(frame.RegisterEvent, frame, "TRADE_REPLACE_ENCHANT")
pcall(frame.RegisterEvent, frame, "REPLACE_TRADESKILL_ENCHANT")

frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME then
            EnsureDB()
        end
        return
    end
    if event == "PLAYER_LOGIN" then
        EnsureDB()
        return
    end
    if REPLACEMENTS[event] then
        AcceptReplacement(event)
    end
end)
