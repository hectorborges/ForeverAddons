-- WritCrate: the minimap button.
--
-- A small, dependency-free coin beside the minimap.  Left click opens the
-- window, dragging moves it around the ring and the angle is remembered.
local ADDON, W = ...

local Min = {}
W.Minimap = Min

local RADIUS = 80
local button

local function position(self)
  local map = _G.Minimap
  if not map then return end
  local angle = math.rad(W.db and W.db.minimapAngle or 220)
  local x = math.cos(angle) * RADIUS
  local y = math.sin(angle) * RADIUS
  self:ClearAllPoints()
  self:SetPoint("CENTER", map, "CENTER", x, y)
end

function Min:Create()
  if button then return button end
  local map = _G.Minimap
  if not map then return end

  local created = CreateFrame("Button", "WritCrateMinimapButton", map)
  created:SetSize(32, 32)
  created:SetFrameStrata("MEDIUM")
  created:SetFrameLevel(map:GetFrameLevel() + 8)
  created:RegisterForClicks("LeftButtonUp")
  created:RegisterForDrag("LeftButton")

  created.border = created:CreateTexture(nil, "BACKGROUND")
  created.border:SetSize(54, 54)
  created.border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  created.border:SetPoint("TOPLEFT", 0, 0)

  created.icon = created:CreateTexture(nil, "ARTWORK")
  created.icon:SetSize(20, 20)
  created.icon:SetPoint("CENTER", 0, 1)
  created.icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  created.icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)

  created:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  created:SetScript("OnClick", function()
    if W.Open then W.Open("toggle") end
  end)

  created:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("WritCrate", 1, 0.82, 0.25)
    GameTooltip:AddLine("Cheapest Craftsman's Writs and Waylaid Crates.", 0.85, 0.88, 0.94, true)
    GameTooltip:AddLine("Left click to open · drag to move", 0.55, 0.6, 0.68)
    GameTooltip:Show()
  end)
  created:SetScript("OnLeave", function() GameTooltip:Hide() end)

  created:SetScript("OnDragStart", function(self)
    self.dragging = true
    GameTooltip:Hide()
  end)
  created:SetScript("OnDragStop", function(self)
    self.dragging = false
  end)
  created:SetScript("OnUpdate", function(self)
    if not self.dragging then return end
    local mx, my = map:GetCenter()
    local scale = map:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    if not (mx and my and scale and cx and cy and scale > 0) then return end
    cx, cy = cx / scale, cy / scale
    W.db.minimapAngle = math.deg(math.atan(cy - my, cx - mx))
    position(self)
  end)

  button = created
  Min:UpdateVisibility()
  return created
end

function Min:Exists()
  return button ~= nil
end

function Min:UpdateVisibility()
  if not button then return end
  if not W.db then return end
  if W.db.showMinimap == false then
    button:Hide()
  else
    button:Show()
    position(button)
  end
end

function Min:Toggle()
  if not W.db then return end
  W.db.showMinimap = not (W.db.showMinimap ~= false)
  self:UpdateVisibility()
  W.Print(W.db.showMinimap and "minimap button shown" or "minimap button hidden")
end
