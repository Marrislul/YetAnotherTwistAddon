local _, ns = ...
local YATA, state = ns.YATA, ns.state

-- The bar in the options, like the DPI stages of a gaming mouse: one segment per weapon speed
-- window. Click a segment to select it, drag the edge between two segments to move it.
-- AceConfig creates it for an "input" option and passes the ID of the rotation as its text.

local AceGUI = LibStub("AceGUI-3.0")
local TYPE, VERSION = "YetAnotherTwistAddon-SpeedBar", 1
ns.SPEED_BAR = TYPE

local SPEEDS = ns.MAX_SPEED - ns.MIN_SPEED + 1
local MARGIN, TOP, HEIGHT, BOTTOM = 10, 20, 42, 18

-- Every speed is a cell of its own width; this is the left edge of a speed's cell.
local function CellStart(self, speed)
    return (speed - ns.MIN_SPEED) * self.barWidth / SPEEDS
end

local function IconText(seal)
    return "|T" .. ns.SealTexture(seal) .. ":18:18:0:0:64:64:5:59:5:59|t"
end

local function Fits(text, width)
    return text:GetStringWidth() + 6 <= width
end

local function ShowSegmentTooltip(segment)
    local rotation = segment.widget.rotation
    local window = rotation.windows[segment.index]
    GameTooltip:SetOwner(segment, "ANCHOR_TOP")
    GameTooltip:SetText("Weapon speed " .. ns.FormatRange(rotation, segment.index))
    GameTooltip:AddLine(ns.DescribeWindow(window), 1, 1, 1)
    GameTooltip:Show()
end

local function CreateSegment(self, index)
    local segment = CreateFrame("Button", nil, self.track)
    segment.widget, segment.index = self, index
    segment:SetHeight(HEIGHT)
    segment.fill = segment:CreateTexture(nil, "BORDER")
    segment.fill:SetPoint("TOPLEFT", 1, -1)
    segment.fill:SetPoint("BOTTOMRIGHT", -1, 1)
    segment.selection = segment:CreateTexture(nil, "BACKGROUND")
    segment.selection:SetAllPoints()
    segment.selection:SetColorTexture(1, 1, 1)
    segment.seals = segment:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    segment.seals:SetPoint("TOP", 0, -5)
    segment.range = segment:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    segment:SetScript("OnClick", function() ns.SelectWindow(self.rotation, index) end)
    segment:SetScript("OnEnter", ShowSegmentTooltip)
    segment:SetScript("OnLeave", GameTooltip_Hide)
    self.segments[index] = segment
    return segment
end

local function FollowCursor(handle)
    local self = handle.widget
    local cursor = GetCursorPosition() / self.track:GetEffectiveScale() - self.track:GetLeft()
    local cells = math.floor(cursor / (self.barWidth / SPEEDS) + 0.5)
    ns.MoveEdge(self.rotation, handle.index, ns.MIN_SPEED + cells - 1)
    self:Redraw()
end

local function StopDragging(handle)
    if not handle:GetScript("OnUpdate") then return end
    handle:SetScript("OnUpdate", nil)
    YATA:RotationEdited(handle.widget.rotation)
end

-- The grip on the edge between a window and the next one
local function CreateHandle(self, index)
    local handle = CreateFrame("Frame", nil, self.track)
    handle.widget, handle.index = self, index
    handle:SetSize(12, HEIGHT + 8)
    handle:SetFrameLevel(self.track:GetFrameLevel() + 10)
    handle:EnableMouse(true)
    local grip = handle:CreateTexture(nil, "ARTWORK")
    grip:SetSize(4, HEIGHT + 8)
    grip:SetPoint("CENTER")
    grip:SetColorTexture(0.85, 0.85, 0.85)
    handle:SetScript("OnEnter", function() grip:SetColorTexture(1, 0.82, 0) end)
    handle:SetScript("OnLeave", function() grip:SetColorTexture(0.85, 0.85, 0.85) end)
    handle:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then handle:SetScript("OnUpdate", FollowCursor) end
    end)
    handle:SetScript("OnMouseUp", StopDragging)
    self.handles[index] = handle
    return handle
end

local methods = {}

function methods:OnAcquire()
    self:SetHeight(TOP + HEIGHT + BOTTOM)
end

function methods:OnRelease()
    -- the options were rebuilt or closed in the middle of dragging: keep what was dragged so far
    for _, handle in ipairs(self.handles) do StopDragging(handle) end
    self.rotation = nil
end

function methods:OnWidthSet(width)
    self.barWidth = width - 2 * MARGIN
    self:Redraw()
end

-- called by AceConfig, the bar needs neither
function methods:SetLabel() end
function methods:SetDisabled() end

function methods:SetText(id)
    self.rotation = ns.FindRotation(id)
    self:Redraw()
end

function methods:Redraw()
    local rotation = self.rotation
    if not rotation or not self.barWidth then return end
    local selected = ns.SelectedWindow(rotation)
    for i, window in ipairs(rotation.windows) do
        local segment = self.segments[i] or CreateSegment(self, i)
        local left = CellStart(self, ns.WindowStart(rotation, i))
        local width = CellStart(self, window.upTo + 1) - left
        segment:SetPoint("TOPLEFT", left, 0)
        segment:SetWidth(width)
        local color = ns.SEALS[window.main].color
        local shade = i == selected and 0.8 or 0.4
        segment.fill:SetColorTexture(color[1] * shade, color[2] * shade, color[3] * shade)
        segment.selection:SetShown(i == selected)
        segment.seals:SetText(string.format("%d %s  %d %s", window.hits, IconText(window.main),
            window.twistHits, IconText(window.twist)))
        local icons = Fits(segment.seals, width)
        segment.seals:SetShown(icons)
        segment.range:SetText(ns.FormatRange(rotation, i))
        segment.range:SetShown(Fits(segment.range, width))
        segment.range:ClearAllPoints()
        segment.range:SetPoint("BOTTOM", 0, icons and 5 or HEIGHT / 2 - 5)
        segment:Show()

        local handle = self.handles[i] or CreateHandle(self, i)
        handle:SetPoint("CENTER", self.track, "LEFT", left + width, 0)
        handle:SetShown(i < #rotation.windows)
    end
    for i = #rotation.windows + 1, #self.segments do
        self.segments[i]:Hide()
        self.handles[i]:Hide()
    end

    for _, label in ipairs(self.scale) do
        label:SetPoint("TOP", self.track, "BOTTOMLEFT", CellStart(self, label.speed + 0.5), -4)
    end
    self.marker:SetShown(state.speed ~= nil)
    if state.speed then
        local speed = math.min(math.max(state.speed, ns.MIN_SPEED), ns.MAX_SPEED)
        self.marker:SetPoint("BOTTOM", self.track, "TOPLEFT", CellStart(self, speed + 0.5), -4)
        self.marker.text:SetText("Your weapon: " .. ns.FormatSpeed(state.speed))
        -- keep the text inside the bar at both ends
        self.marker.text:ClearAllPoints()
        local point = speed < ns.MIN_SPEED + 4 and "LEFT" or speed > ns.MAX_SPEED - 4 and "RIGHT" or ""
        self.marker.text:SetPoint("BOTTOM" .. point, self.marker, "TOP", 0, 1)
    end
end

local function Constructor()
    local frame = CreateFrame("Frame", nil, UIParent)
    frame:Hide()
    local track = CreateFrame("Frame", nil, frame)
    track:SetPoint("TOPLEFT", MARGIN, -TOP)
    track:SetPoint("TOPRIGHT", -MARGIN, -TOP)
    track:SetHeight(HEIGHT)

    -- short pointer at the speed of the weapon, down to the top of the bar
    local marker = CreateFrame("Frame", nil, track)
    marker:SetSize(3, 9)
    marker:SetFrameLevel(track:GetFrameLevel() + 5)
    local line = marker:CreateTexture(nil, "OVERLAY")
    line:SetAllPoints()
    line:SetColorTexture(1, 1, 1)
    marker.text = marker:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")

    local scale = {}
    for speed = ns.MIN_SPEED, ns.MAX_SPEED, 5 do
        local label = track:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        label:SetText(ns.FormatSpeed(speed))
        label.speed = speed
        scale[#scale + 1] = label
    end

    local widget = {
        type = TYPE, frame = frame, track = track, marker = marker, scale = scale,
        segments = {}, handles = {},
    }
    for name, method in pairs(methods) do widget[name] = method end
    return AceGUI:RegisterAsWidget(widget)
end

AceGUI:RegisterWidgetType(TYPE, Constructor, VERSION)
