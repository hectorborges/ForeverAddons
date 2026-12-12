--[[--------------------------------------------------------------------------
Salvage Deals - look and feel.

A dark lacquered panel with a hairline gold border, built out of plain textures
so it renders the same on the Forever client regardless of which frame template
templates shipped this build.  Every widget the window uses lives here, so the
whole addon has one visual language.
---------------------------------------------------------------------------]]--

local ADDON, ns = ...

local Theme = {}
ns.Theme = Theme

local WHITE = "Interface\\Buttons\\WHITE8x8"
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"

Theme.WHITE = WHITE
Theme.QUESTION = QUESTION

local C = {
    bg          = { 0.031, 0.028, 0.024, 0.985 },
    bgTop       = { 0.058, 0.048, 0.036, 0.985 },
    header      = { 0.070, 0.058, 0.042, 0.99 },
    bar         = { 0.039, 0.035, 0.028, 0.99 },
    border      = { 0.376, 0.286, 0.118, 1.00 },
    borderSoft  = { 0.235, 0.180, 0.078, 0.85 },
    gold        = { 0.839, 0.678, 0.325, 1.00 },
    goldBright  = { 1.000, 0.855, 0.478, 1.00 },
    goldDim     = { 0.600, 0.478, 0.239, 1.00 },
    text        = { 0.870, 0.845, 0.780, 1.00 },
    textDim     = { 0.596, 0.565, 0.490, 1.00 },
    textFaint   = { 0.435, 0.412, 0.357, 1.00 },
    green       = { 0.361, 0.827, 0.435, 1.00 },
    greenDim    = { 0.235, 0.545, 0.290, 1.00 },
    red         = { 0.902, 0.365, 0.325, 1.00 },
    amber       = { 0.941, 0.714, 0.302, 1.00 },
    row         = { 1.000, 1.000, 1.000, 0.018 },
    rowAlt      = { 1.000, 1.000, 1.000, 0.037 },
    rowHover    = { 1.000, 0.855, 0.478, 0.070 },
    rowSelect   = { 1.000, 0.820, 0.400, 0.115 },
}
Theme.color = C

local FONT_BODY = "GameFontHighlightSmall"
local FONT_BODY_NORMAL = "GameFontNormalSmall"
local FONT_LABEL = "GameFontNormal"
local FONT_BIG = "GameFontNormalLarge"

Theme.font = {
    body = FONT_BODY,
    bodyNormal = FONT_BODY_NORMAL,
    label = FONT_LABEL,
    big = FONT_BIG,
}

function Theme.RGBA(color, alpha)
    if not color then return 1, 1, 1, 1 end
    return color[1], color[2], color[3], alpha or color[4] or 1
end

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

--- Attach the lacquered background to a frame.
function Theme.Skin(frame, options)
    options = options or {}

    local background = frame:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(Theme.RGBA(C.bg))
    frame.bg = background

    -- A soft vertical sheen: lighter at the top, almost black at the bottom.
    local sheen = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    sheen:SetPoint("TOPLEFT", 1, -1)
    sheen:SetPoint("TOPRIGHT", -1, -1)
    sheen:SetHeight(options.sheenHeight or 120)
    sheen:SetTexture(WHITE)
    local ok = pcall(sheen.SetGradientAlpha, sheen, "VERTICAL", 0.14, 0.115, 0.075, 0.55, 0, 0, 0, 0)
    if not ok then
        sheen:SetColorTexture(0.06, 0.05, 0.038, 0.45)
    end
    frame.sheen = sheen

    -- Hairline border: four textures, so it is exactly one pixel on every edge.
    local border = {}
    local function edge(point, anchor, width, height)
        local texture = frame:CreateTexture(nil, "BORDER")
        texture:SetPoint(point, frame, anchor)
        if width then texture:SetWidth(width) end
        if height then texture:SetHeight(height) end
        texture:SetColorTexture(Theme.RGBA(C.border))
        border[#border + 1] = texture
        return texture
    end

    edge("TOPLEFT", "TOPLEFT"); border[1]:SetPoint("TOPRIGHT", frame, "TOPRIGHT"); border[1]:SetHeight(1)
    edge("BOTTOMLEFT", "BOTTOMLEFT"); border[2]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT"); border[2]:SetHeight(1)
    edge("TOPLEFT", "TOPLEFT"); border[3]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT"); border[3]:SetWidth(1)
    edge("TOPRIGHT", "TOPRIGHT"); border[4]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT"); border[4]:SetWidth(1)
    frame.borderEdges = border

    if options.corners ~= false then
        local size = 7
        for _, corner in ipairs({ { "TOPLEFT", 1, -1 }, { "TOPRIGHT", -1, -1 },
                                  { "BOTTOMLEFT", 1, 1 }, { "BOTTOMRIGHT", -1, 1 } }) do
            local mark = frame:CreateTexture(nil, "OVERLAY")
            mark:SetSize(size, 1)
            mark:SetPoint(corner[1], frame, corner[1], corner[2] * 2, corner[3] * 2)
            mark:SetColorTexture(Theme.RGBA(C.goldBright, 0.55))
        end
    end

    return frame
end

function Theme.Divider(parent, alpha)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetColorTexture(Theme.RGBA(C.borderSoft, alpha or 0.75))
    return line
end

function Theme.Glow(parent)
    local glow = parent:CreateTexture(nil, "BACKGROUND", nil, 2)
    glow:SetAllPoints()
    glow:SetColorTexture(Theme.RGBA(C.gold, 0.05))
    glow:Hide()
    return glow
end

function Theme.Label(parent, text, font, color)
    local label = parent:CreateFontString(nil, "OVERLAY", font or FONT_BODY)
    label:SetText(text or "")
    label:SetJustifyH("LEFT")
    if color then label:SetTextColor(Theme.RGBA(color)) end
    return label
end

--------------------------------------------------------------------------------
-- Buttons
--------------------------------------------------------------------------------

--- A flat, quiet button.  Hover fills it, `active` paints the gold underline.
function Theme.Button(parent, text, width, height)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width or 96, height or 22)

    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.075, 0.065, 0.048, 0.95)
    button.bg = bg

    local border = button:CreateTexture(nil, "BORDER")
    border:SetAllPoints()
    border:SetColorTexture(Theme.RGBA(C.borderSoft, 0.9))
    button.border = border

    local inner = button:CreateTexture(nil, "BORDER", nil, 1)
    inner:SetPoint("TOPLEFT", 1, -1)
    inner:SetPoint("BOTTOMRIGHT", -1, 1)
    inner:SetColorTexture(0.043, 0.038, 0.030, 0.98)
    button.inner = inner

    local underline = button:CreateTexture(nil, "ARTWORK")
    underline:SetPoint("BOTTOMLEFT", 1, 1)
    underline:SetPoint("BOTTOMRIGHT", -1, 1)
    underline:SetHeight(1)
    underline:SetColorTexture(Theme.RGBA(C.goldBright, 1))
    underline:Hide()
    button.underline = underline

    local label = button:CreateFontString(nil, "OVERLAY", FONT_BODY)
    label:SetPoint("CENTER", 0, 0)
    label:SetText(text or "")
    label:SetTextColor(Theme.RGBA(C.text))
    button.label = label

    function button:SetActive(active)
        self.active = not not active
        if self.active then self.underline:Show() else self.underline:Hide() end
        self.label:SetTextColor(Theme.RGBA(self.active and C.goldBright or C.text))
    end

    function button:SetEnabled2(enabled)
        self.disabled = not enabled
        self.label:SetTextColor(Theme.RGBA(enabled and C.text or C.textFaint))
        self.bg:SetColorTexture(0.075, 0.065, 0.048, enabled and 0.95 or 0.5)
    end

    button:SetScript("OnEnter", function(self)
        if self.disabled then return end
        self.bg:SetColorTexture(0.135, 0.110, 0.062, 0.98)
        self.label:SetTextColor(Theme.RGBA(C.goldBright))
    end)
    button:SetScript("OnLeave", function(self)
        if self.disabled then return end
        self.bg:SetColorTexture(0.075, 0.065, 0.048, 0.95)
        self.label:SetTextColor(Theme.RGBA(self.active and C.goldBright or C.text))
    end)
    button:SetScript("OnMouseDown", function(self)
        if self.disabled then return end
        self.bg:SetColorTexture(0.18, 0.145, 0.08, 1)
    end)
    button:SetScript("OnMouseUp", function(self)
        if self.disabled then return end
        self.bg:SetColorTexture(0.135, 0.110, 0.062, 0.98)
    end)

    button:SetActive(false)
    return button
end

--- Small square icon button (close, etc).
function Theme.IconButton(parent, size)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(size or 20, size or 20)

    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.075, 0.065, 0.048, 0.95)

    local cross = button:CreateFontString(nil, "OVERLAY", FONT_LABEL)
    cross:SetPoint("CENTER", 0, -1)
    cross:SetText("x")
    cross:SetTextColor(Theme.RGBA(C.textDim))
    button.label = cross

    button:SetScript("OnEnter", function(self)
        bg:SetColorTexture(0.320, 0.090, 0.075, 0.98)
        cross:SetTextColor(1, 0.88, 0.82)
    end)
    button:SetScript("OnLeave", function(self)
        bg:SetColorTexture(0.075, 0.065, 0.048, 0.95)
        cross:SetTextColor(Theme.RGBA(C.textDim))
    end)
    return button
end

--- Filter chip: rounded-ish toggle with a count on the right.
function Theme.Chip(parent, text, width)
    local chip = CreateFrame("Button", nil, parent)
    chip:SetSize(width or 84, 20)

    local bg = chip:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.055, 0.048, 0.037, 0.9)

    local border = chip:CreateTexture(nil, "BORDER")
    border:SetAllPoints()
    border:SetColorTexture(Theme.RGBA(C.borderSoft, 0.55))

    local label = chip:CreateFontString(nil, "OVERLAY", FONT_BODY)
    label:SetPoint("LEFT", 8, 0)
    label:SetText(text or "")
    label:SetTextColor(Theme.RGBA(C.textDim))
    chip.label = label

    local count = chip:CreateFontString(nil, "OVERLAY", FONT_BODY)
    count:SetPoint("RIGHT", -7, 0)
    count:SetJustifyH("RIGHT")
    count:SetTextColor(Theme.RGBA(C.textFaint))
    chip.count = count

    function chip:SetActive(active)
        self.active = not not active
        local r, g, b = Theme.RGBA(self.active and C.goldBright or C.textDim)
        self.label:SetTextColor(r, g, b)
        if self.active then
            bg:SetColorTexture(0.180, 0.140, 0.062, 0.95)
            border:SetColorTexture(Theme.RGBA(C.gold, 0.95))
        else
            bg:SetColorTexture(0.055, 0.048, 0.037, 0.9)
            border:SetColorTexture(Theme.RGBA(C.borderSoft, 0.55))
        end
    end

    chip:SetScript("OnEnter", function(self)
        if self.active then return end
        bg:SetColorTexture(0.100, 0.086, 0.060, 0.95)
        label:SetTextColor(Theme.RGBA(C.text))
    end)
    chip:SetScript("OnLeave", function(self)
        if self.active then return end
        bg:SetColorTexture(0.055, 0.048, 0.037, 0.9)
        label:SetTextColor(Theme.RGBA(C.textDim))
    end)

    chip:SetActive(false)
    return chip
end

--------------------------------------------------------------------------------
-- Edit box
--------------------------------------------------------------------------------

function Theme.EditBox(parent, width, height, placeholder)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(width or 160, height or 22)
    holder:EnableMouse(true)

    local bg = holder:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.020, 0.018, 0.015, 0.95)

    local border = holder:CreateTexture(nil, "BORDER")
    border:SetAllPoints()
    border:SetColorTexture(Theme.RGBA(C.borderSoft, 0.7))
    holder.border = border

    local box = CreateFrame("EditBox", nil, holder)
    box:SetPoint("TOPLEFT", 7, -3)
    box:SetPoint("BOTTOMRIGHT", -7, 3)
    box:SetAutoFocus(false)
    box:SetMaxLetters(120)
    box:SetFontObject(FONT_BODY)
    box:SetTextColor(Theme.RGBA(C.text))
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    holder.box = box

    local hint = holder:CreateFontString(nil, "OVERLAY", FONT_BODY)
    hint:SetPoint("LEFT", 7, 0)
    hint:SetText(placeholder or "")
    hint:SetTextColor(Theme.RGBA(C.textFaint))
    holder.hint = hint

    box:SetScript("OnEditFocusGained", function()
        border:SetColorTexture(Theme.RGBA(C.gold, 0.9))
        hint:Hide()
    end)
    box:SetScript("OnEditFocusLost", function()
        border:SetColorTexture(Theme.RGBA(C.borderSoft, 0.7))
        if (box:GetText() or "") == "" then hint:Show() end
    end)
    box:SetScript("OnTextChanged", function(self)
        if (self:GetText() or "") ~= "" then hint:Hide() else hint:Show() end
    end)

    holder:SetScript("OnMouseDown", function() box:SetFocus() end)
    return holder
end

--------------------------------------------------------------------------------
-- Scrollable list with a slim scrollbar
--------------------------------------------------------------------------------

function Theme.List(parent)
    local list = { rows = {}, used = 0, scrollValue = 0 }

    local scroll = CreateFrame("ScrollFrame", nil, parent)
    scroll:SetPoint("TOPLEFT")
    scroll:SetPoint("BOTTOMRIGHT", -10, 0)
    scroll:EnableMouseWheel(true)
    list.scroll = scroll

    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(1, 1)
    scroll:SetScrollChild(content)
    list.content = content

    local track = CreateFrame("Frame", nil, parent)
    track:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 8, -2)
    track:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 8, 2)
    track:SetWidth(4)
    local trackBg = track:CreateTexture(nil, "BACKGROUND")
    trackBg:SetAllPoints()
    trackBg:SetColorTexture(1, 1, 1, 0.03)
    list.track = track

    local thumb = CreateFrame("Frame", nil, track)
    thumb:SetWidth(4)
    thumb:SetHeight(40)
    local thumbTexture = thumb:CreateTexture(nil, "ARTWORK")
    thumbTexture:SetAllPoints()
    thumbTexture:SetColorTexture(Theme.RGBA(C.goldDim, 0.55))
    list.thumb = thumb

    local function UpdateThumb()
        local range = scroll.GetVerticalScrollRange and scroll:GetVerticalScrollRange() or 0
        local height = scroll:GetHeight() or 1
        if range <= 0 then
            thumb:Hide()
            return
        end
        thumb:Show()
        local fraction = math.min(1, height / (height + range))
        local thumbHeight = math.max(24, height * fraction)
        thumb:SetHeight(thumbHeight)
        local progress = (scroll:GetVerticalScroll() or 0) / range
        thumb:ClearAllPoints()
        thumb:SetPoint("TOP", track, "TOP", 0, -(progress * (height - thumbHeight)))
    end
    list.UpdateThumb = UpdateThumb

    scroll:SetScript("OnVerticalScroll", function(self, offset)
        self:SetVerticalScroll(offset)
        UpdateThumb()
        if list.onScroll then list.onScroll() end
    end)
    scroll:SetScript("OnScrollRangeChanged", function() UpdateThumb() end)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local range = self:GetVerticalScrollRange() or 0
        local value = (self:GetVerticalScroll() or 0) - (delta or 0) * 48
        self:SetVerticalScroll(ns.Clamp(value, 0, range))
        UpdateThumb()
        if list.onScroll then list.onScroll() end
    end)

    function list:SetWidth2(width)
        content:SetWidth(math.max(1, width))
    end

    function list:SetHeight2(height)
        content:SetHeight(math.max(1, height))
        UpdateThumb()
    end

    function list:ScrollTo(value)
        local range = scroll:GetVerticalScrollRange() or 0
        scroll:SetVerticalScroll(ns.Clamp(value or 0, 0, range))
        UpdateThumb()
    end

    function list:ClampScroll()
        local range = scroll:GetVerticalScrollRange() or 0
        if (scroll:GetVerticalScroll() or 0) > range then
            scroll:SetVerticalScroll(range)
        end
        UpdateThumb()
    end

    return list
end

--------------------------------------------------------------------------------
-- Money text
--------------------------------------------------------------------------------

function Theme.MoneyColor(value)
    if not value then return C.textDim end
    if value > 0 then return C.green end
    if value < 0 then return C.red end
    return C.textDim
end

function Theme.Icon(parent, size, itemID)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(size or 18, size or 18)

    local shadow = holder:CreateTexture(nil, "BACKGROUND")
    shadow:SetPoint("TOPLEFT", -1, 1)
    shadow:SetPoint("BOTTOMRIGHT", 1, -1)
    shadow:SetColorTexture(0, 0, 0, 0.65)

    local texture = holder:CreateTexture(nil, "ARTWORK")
    texture:SetAllPoints()
    texture:SetTexture(itemID and ns:ItemIcon(itemID) or QUESTION)
    texture:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    holder.texture = texture

    function holder:SetItem(id)
        self.texture:SetTexture(id and ns:ItemIcon(id) or QUESTION)
    end
    return holder
end

--- A tick box with a label, for settings that are a plain yes/no.
--
-- Drawn out of textures rather than borrowed from a template, for the same
-- reason as the rest of the window: the tick texture is the only client asset
-- involved, and it has shipped in every build this addon runs on.
function Theme.Check(parent, text, width)
    local check = CreateFrame("Button", nil, parent)
    check:SetSize(width or 160, 18)

    local box = check:CreateTexture(nil, "BACKGROUND")
    box:SetSize(12, 12)
    box:SetPoint("LEFT", 0, 0)
    box:SetColorTexture(0.055, 0.048, 0.037, 0.95)

    -- A hairline border, four thin textures: no template, no edgeSize guess.
    local edges = {}
    for index = 1, 4 do
        local edge = check:CreateTexture(nil, "BORDER")
        if index == 1 or index == 2 then
            edge:SetHeight(1)
            edge:SetPoint(index == 1 and "TOPLEFT" or "TOPRIGHT", box, index == 1 and "TOPLEFT" or "TOPRIGHT", 0, 1)
        else
            edge:SetWidth(1)
            edge:SetPoint(index == 3 and "TOPLEFT" or "TOPRIGHT", box, index == 3 and "TOPLEFT" or "TOPRIGHT", index == 3 and -1 or 1, 0)
        end
        edge:SetColorTexture(Theme.RGBA(C.borderSoft, 0.9))
        edges[index] = edge
    end
    local bottom = check:CreateTexture(nil, "BORDER")
    bottom:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, -1)
    bottom:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, -1)
    bottom:SetHeight(1)
    bottom:SetColorTexture(Theme.RGBA(C.borderSoft, 0.9))

    local tick = check:CreateTexture(nil, "OVERLAY")
    tick:SetSize(12, 12)
    tick:SetPoint("CENTER", box, "CENTER", 0, 0)
    tick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    tick:SetVertexColor(Theme.RGBA(C.goldBright))
    tick:Hide()

    local label = check:CreateFontString(nil, "OVERLAY", FONT_BODY)
    label:SetPoint("LEFT", box, "RIGHT", 7, 0)
    label:SetText(text or "")
    label:SetTextColor(Theme.RGBA(C.textDim))
    check.label = label
    check.tick = tick
    check.box = box

    function check:SetLabel(value)
        self.label:SetText(value or "")
    end

    function check:SetChecked(checked)
        self.checked = not not checked
        self.tick:SetShown(self.checked)
        self.label:SetTextColor(Theme.RGBA(self.checked and C.text or C.textDim))
    end

    function check:GetChecked()
        return self.checked and true or false
    end

    check:SetScript("OnClick", function(self)
        self:SetChecked(not self.checked)
        if self.onToggle then self.onToggle(self.checked) end
    end)
    check:SetScript("OnEnter", function(self)
        if self.onTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            self.onTooltip(GameTooltip)
            GameTooltip:Show()
        end
    end)
    check:SetScript("OnLeave", function() GameTooltip:Hide() end)

    return check
end
