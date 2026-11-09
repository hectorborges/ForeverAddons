--------------------------------------------------------------------------------
-- DisenchantWindow 1.0.0
--
-- Standalone home of the disenchanting window that used to live inside OneBag
-- (v1.0.28). It lists every disenchantable item in your bags - uncommon or
-- better weapons and armour - lets you pick one, and casts Disenchant on the
-- selection from a secure action button.
--
-- Deliberately self-contained: no OneBag frames or functions are used. The only
-- OneBag reference left is a single read of OneBagDB, so an existing
-- "Allow Scroll Wheel" choice is migrated instead of lost.
--
-- Entry points
--   * DisenchantWindowToggle - small icon, right-drag to move it anywhere
--   * /dw, /disenchantwindow - open or close the window
--   * /dw button             - cycle the icon: automatic, always shown, hidden
--   * /dw reset              - icon back near the minimap, window recentred
--   * /dw help               - print these commands
--------------------------------------------------------------------------------

local ADDON_NAME = "DisenchantWindow"

local function Msg(text)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99" .. ADDON_NAME .. ":|r " .. tostring(text))
    end
end

local function SafeCall(obj, method, ...)
    if obj and obj[method] then obj[method](obj, ...) end
end

-- Enable/Disable and SetAttribute are protected on a secure button: outside
-- combat they work, inside combat they are refused. Refusing is fine, erroring
-- is not, so those calls go through pcall.
local function SafeProtectedCall(obj, method, ...)
    if obj and obj[method] then pcall(obj[method], obj, ...) end
end

--------------------------------------------------------------------------------
-- Saved variables
--------------------------------------------------------------------------------
local DEFAULTS = { allowScrollWheel = false }

local function GetDB()
    if type(DisenchantWindowDB) ~= "table" then DisenchantWindowDB = {} end
    return DisenchantWindowDB
end

local function GetCharacterKey()
    if UnitGUID then
        local guid = UnitGUID("player")
        if guid then return guid end
    end
    return "default" -- clients without UnitGUID still get a working setting
end

local function GetCharacterDB()
    local db = GetDB()
    if type(db.characters) ~= "table" then db.characters = {} end
    local key = GetCharacterKey()
    if type(db.characters[key]) ~= "table" then db.characters[key] = {} end
    return db.characters[key]
end

-- OneBag stored this next to the rest of its per-character settings; read it
-- once so the checkbox does not silently reset to off after the move.
local function GetLegacyScrollWheel()
    if type(OneBagDB) ~= "table" or type(OneBagDB.characters) ~= "table" then return nil end
    local charDB = OneBagDB.characters[GetCharacterKey()]
    if type(charDB) ~= "table" or type(charDB.settings) ~= "table" then return nil end
    return charDB.settings.allowDEScrollWheel
end

local function GetScrollWheelAllowed()
    local charDB = GetCharacterDB()
    if charDB.allowScrollWheel ~= nil then return charDB.allowScrollWheel and true or false end

    local legacy = GetLegacyScrollWheel()
    if legacy ~= nil then
        charDB.allowScrollWheel = legacy and true or false
        return charDB.allowScrollWheel
    end
    return DEFAULTS.allowScrollWheel
end

local function SetScrollWheelAllowed(value)
    GetCharacterDB().allowScrollWheel = value and true or false
end

--------------------------------------------------------------------------------
-- Saved positions (both frames are parented to UIParent)
--------------------------------------------------------------------------------
local function IsInCombat()
    return InCombatLockdown and InCombatLockdown()
end

local function SavePosition(frame, key)
    if not frame or not frame.GetPoint then return end
    local point, _, relativePoint, x, y = frame:GetPoint(1)
    if not point then return end
    GetDB()[key] = { point = point, relativePoint = relativePoint or point, x = x or 0, y = y or 0 }
end

local function RestorePosition(frame, key)
    if not frame or not frame.SetPoint then return end
    local pos = GetDB()[key]
    if type(pos) ~= "table" or not pos.point then return false end
    frame:ClearAllPoints()
    frame:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, pos.x or 0, pos.y or 0)
    return true
end

--------------------------------------------------------------------------------
-- Client compatibility shims (carried over from OneBag, unchanged in spirit)
--------------------------------------------------------------------------------
local unpackArgs = table.unpack or unpack

local _C_GetItemInfo = C_Item and C_Item.GetItemInfo
local _C_GetItemInfoInstant = C_Item and C_Item.GetItemInfoInstant

-- Legacy GetItemInfo when the client still ships it, C_Item otherwise.
local function GetItemInfo(item)
    if item == nil then return nil end
    local native = rawget(_G, "GetItemInfo")
    if native then
        local results = { pcall(native, item) }
        if results[1] and results[2] ~= nil then return unpackArgs(results, 2) end
    end
    if _C_GetItemInfo then
        local attempt = { pcall(_C_GetItemInfo, item) }
        if attempt[1] and attempt[2] ~= nil then return unpackArgs(attempt, 2) end
        -- Item links/names may need resolving to an ID first
        if type(item) == "string" and _C_GetItemInfoInstant then
            local okID, id = pcall(_C_GetItemInfoInstant, item)
            if okID and id then
                local attempt2 = { pcall(_C_GetItemInfo, id) }
                if attempt2[1] and attempt2[2] ~= nil then return unpackArgs(attempt2, 2) end
            end
        end
    end
    return nil
end

local function GetNumSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then return C_Container.GetContainerNumSlots(bag) end
    if GetContainerNumSlots then return GetContainerNumSlots(bag) end
    return 0
end

local function GetItemInfoWrapper(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then
            return info.iconFileID, info.stackCount, info.isLocked, info.quality,
                   info.isReadable, info.hasLoot, info.hyperlink
        end
    elseif GetContainerItemInfo then
        return GetContainerItemInfo(bag, slot)
    end
    return nil
end

-- Spellbook lookup: modern namespace first, legacy global as fallback.
local function GetSpellBookItemNameCompat(index)
    if C_SpellBook and C_SpellBook.GetSpellBookItemName and Enum and Enum.SpellBookSpellBank then
        local ok, name = pcall(C_SpellBook.GetSpellBookItemName, index, Enum.SpellBookSpellBank.Player)
        if ok and name then return name end
    end
    if GetSpellBookItemName then
        local ok, name = pcall(GetSpellBookItemName, index, "spell")
        if ok then return name end
    end
    return nil
end

-- If you have the spell you can use the button - the most reliable check.
local function HasDisenchant()
    local i = 1
    while true do
        local spellName = GetSpellBookItemNameCompat(i)
        if not spellName then return false end
        if spellName == "Disenchant" then return true end
        i = i + 1
    end
end

-- classID 2 = Weapon, 4 = Armor. Ask the instant API when the full item info
-- has not been cached yet, otherwise freshly looted items are skipped.
local function GetItemClassID(link)
    if not link then return nil end
    local _, _, _, _, _, _, _, _, _, _, _, classID = GetItemInfo(link)
    if classID then return classID end
    if _C_GetItemInfoInstant then
        local ok, _, _, _, _, _, instantClassID = pcall(_C_GetItemInfoInstant, link)
        if ok and instantClassID then return instantClassID end
    end
    return nil
end

local function CreateModernBackdrop(f)
    if not f.bg then
        f.bg = f:CreateTexture(nil, "BACKGROUND")
        f.bg:SetAllPoints()
        f.bg:SetColorTexture(0.08, 0.08, 0.08, 0.95)
    end

    if not f.borders then
        f.borders = {}
        for i = 1, 4 do f.borders[i] = f:CreateTexture(nil, "BORDER") end
    end

    local t = 1
    local r, g, b, a = 0, 0, 0, 1

    f.borders[1]:SetColorTexture(r, g, b, a)
    f.borders[1]:SetPoint("TOPLEFT", 0, 0)
    f.borders[1]:SetPoint("TOPRIGHT", 0, 0)
    f.borders[1]:SetHeight(t)

    f.borders[2]:SetColorTexture(r, g, b, a)
    f.borders[2]:SetPoint("BOTTOMLEFT", 0, 0)
    f.borders[2]:SetPoint("BOTTOMRIGHT", 0, 0)
    f.borders[2]:SetHeight(t)

    f.borders[3]:SetColorTexture(r, g, b, a)
    f.borders[3]:SetPoint("TOPLEFT", 0, 0)
    f.borders[3]:SetPoint("BOTTOMLEFT", 0, 0)
    f.borders[3]:SetWidth(t)

    f.borders[4]:SetColorTexture(r, g, b, a)
    f.borders[4]:SetPoint("TOPRIGHT", 0, 0)
    f.borders[4]:SetPoint("BOTTOMRIGHT", 0, 0)
    f.borders[4]:SetWidth(t)
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------
local frame = CreateFrame("Frame", "DisenchantWindowFrame", UIParent)
frame:SetSize(220, 300)
frame:SetPoint("CENTER")
frame:SetFrameStrata("DIALOG")
SafeCall(frame, "SetMovable", true)
SafeCall(frame, "EnableMouse", true)
SafeCall(frame, "SetClampedToScreen", true)
SafeCall(frame, "RegisterForDrag", "LeftButton")
frame:SetScript("OnDragStart", function(self) if self.StartMoving then self:StartMoving() end end)
frame:SetScript("OnDragStop", function(self)
    if self.StopMovingOrSizing then self:StopMovingOrSizing() end
    SavePosition(self, "framePos")
end)

frame.bg = frame:CreateTexture(nil, "BACKGROUND")
frame.bg:SetAllPoints()
frame.bg:SetColorTexture(0.1, 0.1, 0.1, 0.95)
CreateModernBackdrop(frame)

frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
frame.title:SetPoint("TOP", 0, -10)
frame.title:SetText("Disenchanting")

frame.estTime = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
frame.estTime:SetPoint("TOP", 0, -25)
frame.estTime:SetText("Est. Time: 0s (0 items left)")

local closeBtn = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
closeBtn:SetPoint("TOPRIGHT", -2, -2)
closeBtn:SetScript("OnClick", function()
    if IsInCombat() then
        Msg("the window cannot be closed during combat.")
        return
    end
    frame:Hide()
end)

-- Process button: the actual Disenchant cast, owned by the secure template.
local processBtn = CreateFrame("Button", "DisenchantWindowProcessButton", frame,
    "SecureActionButtonTemplate, UIPanelButtonTemplate")
processBtn:SetSize(180, 30)
processBtn:SetPoint("BOTTOM", 0, 10)
processBtn:SetText("Disenchant")
processBtn:SetAttribute("type", "macro")
processBtn:RegisterForClicks("AnyUp", "AnyDown") -- required for SecureActionButton

local scroll = CreateFrame("ScrollFrame", "DisenchantWindowScroll", frame, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", 10, -45)
scroll:SetPoint("BOTTOMRIGHT", -30, 70)

local content = CreateFrame("Frame", nil, scroll)
content:SetSize(180, 500) -- height is driven by the item count
scroll:SetScrollChild(content)

-- Mouse wheel over the window casts Disenchant on the selected item. The
-- binding is only active while the cursor is over the frame but not over the
-- list, so the list itself still scrolls normally.
local function UpdateWheelBindings()
    if IsInCombat() then return end
    local allowed = GetScrollWheelAllowed()
    local overFrame = frame:IsVisible() and frame:IsMouseOver()
    local overScroll = scroll:IsMouseOver()

    if allowed and overFrame and not overScroll then
        if SetOverrideBindingClick then
            SetOverrideBindingClick(frame, true, "MOUSEWHEELUP", "DisenchantWindowProcessButton")
            SetOverrideBindingClick(frame, true, "MOUSEWHEELDOWN", "DisenchantWindowProcessButton")
        end
    elseif ClearOverrideBindings then
        ClearOverrideBindings(frame)
    end
end

local wheelCheck = CreateFrame("CheckButton", "DisenchantWindowWheelCheck", frame, "UICheckButtonTemplate")
wheelCheck:SetSize(24, 24)
wheelCheck:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10, 42)
wheelCheck.text = wheelCheck:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
wheelCheck.text:SetPoint("LEFT", wheelCheck, "RIGHT", 4, 0)
wheelCheck.text:SetText("Allow Scroll Wheel")
wheelCheck:SetScript("OnClick", function(self)
    local isChecked = self:GetChecked()
    SetScrollWheelAllowed(isChecked == 1 or isChecked == true)
    UpdateWheelBindings()
end)
wheelCheck:SetScript("OnShow", function(self)
    self:SetChecked(GetScrollWheelAllowed())
    UpdateWheelBindings()
end)

-- Hovering the frame is a hardware event, which is what SetOverrideBinding*
-- requires, so the bindings are refreshed from these scripts as well.
frame:SetScript("OnEnter", UpdateWheelBindings)
frame:SetScript("OnLeave", UpdateWheelBindings)
frame:HookScript("OnShow", UpdateWheelBindings)
frame:HookScript("OnHide", UpdateWheelBindings)
scroll:HookScript("OnEnter", UpdateWheelBindings)
scroll:HookScript("OnLeave", UpdateWheelBindings)

--------------------------------------------------------------------------------
-- Item list
--------------------------------------------------------------------------------
local ROW_HEIGHT = 24
local items = {}
local rowFrames = {}
local selectedIndex = 1

local function ScanDisenchantables()
    local list = {}
    for bag = 0, 4 do
        local slots = GetNumSlots(bag)
        for slot = 1, slots do
            local texture, _, _, quality, _, _, link = GetItemInfoWrapper(bag, slot)
            if link then
                -- Quality can be missing from the container info; item info has it.
                if not quality then
                    local _, _, rarity = GetItemInfo(link)
                    quality = rarity
                end

                if quality and quality >= 2 then -- green or better
                    local classID = GetItemClassID(link)
                    if classID == 2 or classID == 4 then -- weapon or armour
                        table.insert(list, {
                            bag = bag,
                            slot = slot,
                            link = link,
                            texture = texture,
                            name = GetItemInfo(link),
                            quality = quality,
                        })
                    end
                end
            end
        end
    end
    return list
end

local function SetProcessButtonEnabled(enabled)
    if enabled then
        SafeProtectedCall(processBtn, "Enable")
    else
        SafeProtectedCall(processBtn, "Disable")
    end
end

local function UpdateWindow()
    if not frame:IsVisible() then return end

    items = ScanDisenchantables()

    -- Estimated time (3s per cast, as in OneBag)
    local totalSeconds = #items * 3
    if totalSeconds >= 60 then
        frame.estTime:SetText(string.format("Est. Time: %dm %ds (%d items left)",
            math.floor(totalSeconds / 60), totalSeconds % 60, #items))
    else
        frame.estTime:SetText(string.format("Est. Time: %ds (%d items left)", totalSeconds, #items))
    end

    -- Clamp the selection to the current list
    if #items > 0 then
        if selectedIndex > #items then selectedIndex = #items end
        if selectedIndex < 1 then selectedIndex = 1 end
    else
        selectedIndex = 1
    end

    content:SetHeight(math.max(#items * ROW_HEIGHT, 1))

    for _, row in ipairs(rowFrames) do row:Hide() end

    for i, item in ipairs(items) do
        local row = rowFrames[i]
        if not row then
            row = CreateFrame("Button", nil, content)
            row:SetSize(180, ROW_HEIGHT)

            -- Selection highlight
            row.highlight = row:CreateTexture(nil, "BACKGROUND")
            row.highlight:SetAllPoints()
            row.highlight:SetTexture("Interface\\Buttons\\UI-Listbox-Highlight2")
            row.highlight:SetVertexColor(1, 0.8, 0, 0.5) -- gold tint
            row.highlight:Hide()

            row.icon = row:CreateTexture(nil, "ARTWORK")
            row.icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
            row.icon:SetPoint("LEFT", 0, 0)

            row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            row.text:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
            row.text:SetPoint("RIGHT", -5, 0)
            row.text:SetJustifyH("LEFT")

            row:SetScript("OnClick", function(self)
                selectedIndex = self.id
                UpdateWindow()
            end)

            table.insert(rowFrames, row)
        end

        row.id = i
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
        row.icon:SetTexture(item.texture)
        row.text:SetText(item.link)

        if i == selectedIndex then
            row.highlight:Show()
        else
            row.highlight:Hide()
        end

        row:Show()
    end

    -- Secure button: macros and Enable/Disable are protected in combat.
    -- Do not attempt a protected call here; a failed call can taint the UI.
    if IsInCombat() then
        -- Do not touch the secure process button at all during combat.
        return
    elseif #items > 0 then
        local target = items[selectedIndex]
        if target then
            SafeProtectedCall(processBtn, "SetAttribute", "macrotext",
                string.format("/cast Disenchant\n/use %d %d", target.bag, target.slot))
            SafeProtectedCall(processBtn, "SetText", "Disenchant")
            SetProcessButtonEnabled(true)
        else
            SafeProtectedCall(processBtn, "SetAttribute", "macrotext", "")
            SafeProtectedCall(processBtn, "SetText", "Error")
            SetProcessButtonEnabled(false)
        end
    else
        SafeProtectedCall(processBtn, "SetAttribute", "macrotext", "")
        SafeProtectedCall(processBtn, "SetText", "No Items")
        SetProcessButtonEnabled(false)
    end
end

local function ToggleWindow()
    -- Hiding or showing a frame that holds a secure button is protected in
    -- combat, so check before touching the frame either way.
    if IsInCombat() then
        Msg("the window cannot be opened or closed during combat.")
        return
    end
    if frame:IsShown() then
        frame:Hide()
        return
    end
    RestorePosition(frame, "framePos")
    frame:Show()
    UpdateWindow()
end

--------------------------------------------------------------------------------
-- Toggle button (standalone: right-drag it wherever you want it)
--------------------------------------------------------------------------------
local toggleBtn = CreateFrame("Button", "DisenchantWindowToggle", UIParent)
toggleBtn:SetSize(16, 16)
SafeCall(toggleBtn, "SetMovable", true)
toggleBtn:SetNormalTexture("Interface\\Icons\\INV_Enchant_Disenchant")
toggleBtn:GetNormalTexture():SetTexCoord(0.1, 0.9, 0.1, 0.9)
toggleBtn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
toggleBtn:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
SafeCall(toggleBtn, "SetClampedToScreen", true)
-- Left click opens the window, so moving is a right-drag: no click/drag race.
SafeCall(toggleBtn, "RegisterForDrag", "RightButton")
toggleBtn:SetScript("OnDragStart", function(self) if self.StartMoving then self:StartMoving() end end)
toggleBtn:SetScript("OnDragStop", function(self)
    if self.StopMovingOrSizing then self:StopMovingOrSizing() end
    SavePosition(self, "buttonPos")
end)

toggleBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Disenchanting")
    GameTooltip:AddLine("Left-click: open or close the window", 1, 1, 1)
    GameTooltip:AddLine("Right-drag: move this button", 1, 1, 1)
    GameTooltip:AddLine("/dw help: all commands", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end)
toggleBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

toggleBtn:SetScript("OnClick", function() ToggleWindow() end)

-- Default home: just left of the minimap. Dragging replaces this anchor.
local function DefaultButtonPosition()
    toggleBtn:ClearAllPoints()
    local anchor = MinimapCluster or Minimap
    if anchor then
        toggleBtn:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -6, -2)
    else
        toggleBtn:SetPoint("TOP", UIParent, "TOP", -260, -180)
    end
end

-- Visibility of the toggle button, saved between sessions:
--   "auto"   - shown when the character knows Disenchant (the old OneBag rule)
--   "always" - always shown, for clients whose spellbook scan misses the spell
--   "never"  - never shown; the window is then reached with /dw
local BUTTON_MODES = { "auto", "always", "never" }
local BUTTON_MODE_TEXT = {
    auto = "automatic (shown to characters that know Disenchant)",
    always = "always shown",
    never = "hidden - /dw still opens the window",
}

local function GetButtonMode()
    local mode = GetDB().buttonMode
    if mode ~= "always" and mode ~= "never" then return "auto" end
    return mode
end

local function UpdateToggleVisibility()
    local mode = GetButtonMode()
    local canDisenchant = HasDisenchant()

    if mode == "always" or (mode == "auto" and canDisenchant) then
        toggleBtn:Show()
        return
    end

    toggleBtn:Hide()
    -- Losing the spell closes the window, as OneBag always did. Hiding the icon
    -- on purpose does not, so /dw keeps working.
    if mode == "auto" and not IsInCombat() and frame:IsShown() then frame:Hide() end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------
-- Registered one at a time: an event name this client build does not know would
-- otherwise throw and take the rest of the file (including the slash commands)
-- down with it.
local function RegisterEventSafe(event)
    local ok = pcall(frame.RegisterEvent, frame, event)
    if not ok then Msg("this client has no " .. event .. " event; skipping it.") end
end

RegisterEventSafe("BAG_UPDATE")
RegisterEventSafe("PLAYER_ENTERING_WORLD")
RegisterEventSafe("SPELLS_CHANGED")
frame:SetScript("OnEvent", function(_, event)
    if event == "BAG_UPDATE" then
        if frame:IsVisible() then UpdateWindow() end
        return
    end
    -- Login, trainer, or spellbook change: is Disenchant still known?
    UpdateToggleVisibility()
end)

--------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------
local function PrintHelp()
    Msg("/dw - open or close the disenchanting window")
    Msg("/dw button - cycle the icon: automatic (default), always shown, hidden")
    Msg("/dw reset - put the icon back near the minimap and recentre the window")
    Msg("/dw help - this list")
end

-- auto -> always -> never -> auto
local function CycleButtonMode()
    local mode = GetButtonMode()
    local nextMode = "auto"
    if mode == "auto" then
        nextMode = "always"
    elseif mode == "always" then
        nextMode = "never"
    end
    GetDB().buttonMode = nextMode
    UpdateToggleVisibility()
    Msg("icon: " .. (BUTTON_MODE_TEXT[nextMode] or nextMode) .. ".")
end

SLASH_DISENCHANTWINDOW1 = "/dw"
SLASH_DISENCHANTWINDOW2 = "/disenchantwindow"
SlashCmdList["DISENCHANTWINDOW"] = function(msg)
    msg = string.lower(msg or "")
    msg = string.gsub(msg, "^%s*(.-)%s*$", "%1")

    if msg == "help" then
        PrintHelp()
    elseif msg == "button" then
        CycleButtonMode()
    elseif msg == "reset" then
        GetDB().buttonPos = nil
        GetDB().framePos = nil
        DefaultButtonPosition()
        frame:ClearAllPoints()
        frame:SetPoint("CENTER")
        Msg("button and window positions reset.")
    elseif msg == "" then
        ToggleWindow()
    else
        PrintHelp()
    end
end

--------------------------------------------------------------------------------
-- Startup
--------------------------------------------------------------------------------
if not RestorePosition(toggleBtn, "buttonPos") then DefaultButtonPosition() end
frame:Hide()
UpdateToggleVisibility()

Msg("loaded. Type /dw to open the window.")
