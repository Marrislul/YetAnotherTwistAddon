local _, ns = ...
local YATA, state = ns.YATA, ns.state

-- The game hides from addons in combat which seal is active, how many copies are stored and
-- which debuffs the target has. So the game draws all of that itself: an AuraContainer shows
-- what the addon has put into its buttons while the aura is there, and an "application bar"
-- shows what is inside it from a given number of stacks on. The addon prepares these displays
-- out of combat and then only decides which of them may be visible (SetAlpha on own frames).

local Display = {}
ns.Display = Display

local BIG, CUE, SMALL, JUDGE, GAP = 48, 56, 20, 26, 2 -- icon sizes and the gap between small ones
local TRACKED = 30 -- judgements on the target
local SWING_HEIGHT = 14
local TAUNT_SEAL = "fury" -- Judgement taunts while this seal is up

local GOLD = { 1, 0.82, 0 }
local BLACK = { 0, 0, 0 }
local GRAY = { 0.35, 0.35, 0.35 }

-- what the player drags around
local twistAnchor, swingAnchor, judgementAnchor
local bigSpot, cueSpot                 -- places of the big icon and of the pulsing one above it
local judgeIcon, judgeCooldown         -- own Judgement button
local openerCue, openerIcon            -- pulsing icon for a seal outside the rotation
local swingMark, swingText
local judgementContainer
local judgementSpots = {}
local secondsFormatter

local layouts, layout = {}, nil        -- one per different window, and the one in use

-------------------------------------------------------------------------------
-- Building blocks
-------------------------------------------------------------------------------

-- Frames can't be shown, hidden or moved in combat if the game protects them. It doesn't
-- protect aura displays, but changing the alpha would work even then.
local function Blocked(frame)
    return InCombatLockdown() and frame:IsProtected()
end

local function SetVisible(frame, visible)
    visible = visible and true or false
    frame:SetAlpha(visible and 1 or 0)
    if frame:IsShown() ~= visible and not Blocked(frame) then frame:SetShown(visible) end
end

local function DrawIcon(parent, texture, color)
    local border = parent:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints()
    border:SetColorTexture(color[1], color[2], color[3])
    local icon = parent:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", 2, -2)
    icon:SetPoint("BOTTOMRIGHT", -2, 2)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:SetTexture(texture)
    return icon
end

-- The icon of what to press next, in gold with a glow around it.
local function DrawCue(parent, texture)
    local icon = DrawIcon(parent, texture, GOLD)
    local glow = parent:CreateTexture(nil, "OVERLAY")
    glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    glow:SetBlendMode("ADD")
    glow:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
    glow:SetPoint("TOPLEFT", -0.4 * CUE, 0.4 * CUE)
    glow:SetPoint("BOTTOMRIGHT", 0.4 * CUE, -0.4 * CUE)
    return icon
end

local function CreateTimerText(parent, size)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(STANDARD_TEXT_FONT, size, "OUTLINE")
    return text
end

local function CreateContainer(parent, unit, level)
    local container = CreateFrame("AuraContainer", nil, parent, "CustomAuraContainerTemplate")
    container:SetAllPoints(parent)
    container:SetFrameLevel(parent:GetFrameLevel() + level)
    container:SetEditModePreviewEnabled(false)
    container:SetUnit(unit)
    return container
end

local function SpellFilter(...)
    local ids = {}
    for _, spells in ipairs({ ... }) do
        for _, id in ipairs(spells) do ids[id] = true end
    end
    return { includeSpellIDs = ids }
end

-- Shows what draw() puts into its frame while at least this many copies of a seal are stored.
-- The buttons may only be touched in initializeFrame, the game locks them afterwards.
local function ShowFromCopies(container, seal, copies, spot, draw)
    container:AddAuraSlot(seal .. copies, "HELPFUL", {
        candidateFilters = SpellFilter({ ns.SEALS[seal].echo }),
        initializeFrame = function(button)
            button:EnableMouse(false)
            button:SetAllPoints(spot)
            if copies == 1 then
                draw(button) -- the buff itself is enough
                return
            end
            local bar = CreateFrame("StatusBar", nil, button)
            bar:SetAllPoints()
            draw(bar)
            button:SetApplicationBar(bar, { minApplications = copies, maxApplications = copies + 1 })
        end,
    })
end

-------------------------------------------------------------------------------
-- Anchors
-------------------------------------------------------------------------------

-- Positions are saved as the distance from the center of the screen.
local function Place(anchor)
    if Blocked(anchor) then return end
    local settings = YATA.db.profile[anchor.key]
    anchor:SetScale(settings.scale)
    anchor:ClearAllPoints()
    anchor:SetPoint("CENTER", UIParent, "CENTER", settings.x / settings.scale, settings.y / settings.scale)
end

local function StopDragging(mover)
    local anchor = mover:GetParent()
    anchor:StopMovingOrSizing()
    local settings = YATA.db.profile[anchor.key]
    local x, y = anchor:GetCenter()
    local centerX, centerY = UIParent:GetCenter()
    settings.x = math.floor(x * settings.scale - centerX + 0.5)
    settings.y = math.floor(y * settings.scale - centerY + 0.5)
    Place(anchor)
end

-- The displays have their labels on different sides, so that they don't cover each other while
-- unlocked. For each side: the point of the label that goes there, and the gap.
local LABEL_POINTS = { TOP = { "BOTTOM", 0, 2 }, BOTTOM = { "TOP", 0, -2 }, RIGHT = { "LEFT", 4, 0 } }

-- key: where its settings are in the profile.
local function CreateAnchor(key, label, labelSide, width, height)
    local anchor = CreateFrame("Frame", nil, UIParent)
    anchor.key = key
    anchor:SetSize(width, height)
    anchor:SetFrameStrata("MEDIUM")
    anchor:SetMovable(true)
    anchor:SetClampedToScreen(true)
    anchor:SetDontSavePosition(true)
    anchor:Hide()

    local mover = CreateFrame("Frame", nil, anchor, "BackdropTemplate")
    mover:SetPoint("TOPLEFT", -6, 6)
    mover:SetPoint("BOTTOMRIGHT", 6, -6)
    mover:SetFrameLevel(anchor:GetFrameLevel())
    mover:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1,
    })
    mover:SetBackdropColor(0.1, 0.1, 0.8, 0.5)
    mover:SetBackdropBorderColor(0.4, 0.4, 0.9, 1)
    mover:EnableMouse(true)
    mover:RegisterForDrag("LeftButton")
    mover:SetScript("OnDragStart", function() anchor:StartMoving() end)
    mover:SetScript("OnDragStop", StopDragging)
    local text = mover:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    local point, x, y = unpack(LABEL_POINTS[labelSide])
    text:SetPoint(point, mover, labelSide, x, y)
    text:SetText(label .. " - drag to move")
    anchor.mover = mover
    return anchor
end

-------------------------------------------------------------------------------
-- The rotation: one layout per different window
-------------------------------------------------------------------------------

-- Pulsing icon of the next spell. The game shows it from a number of copies on, the addon only
-- opens and closes the gate around it.
local function CreateCue(parent, seal, copies, texture)
    local gate = CreateFrame("Frame", nil, parent)
    gate:SetAllPoints(cueSpot)
    gate:SetFrameLevel(parent:GetFrameLevel() + 10)
    gate:SetAlpha(0)
    local container = CreateContainer(gate, "player", 1)
    ShowFromCopies(container, seal, copies, gate, function(frame) DrawCue(frame, texture) end)
    return gate
end

local function LayoutKey(window)
    return table.concat({ window.main, window.hits, window.twist, window.twistHits, window.judge }, ":")
end

local function CreateLayout(window)
    local frame = CreateFrame("Frame", nil, twistAnchor)
    frame:SetAllPoints()
    frame:Hide()
    local new = { frame = frame, window = CopyTable(window), cues = {} }
    local mainTexture, twistTexture = ns.SealTexture(window.main), ns.SealTexture(window.twist)

    -- the main seal; the active seal covers it, so it is only visible while no seal is up
    local start = CreateFrame("Frame", nil, frame)
    start:SetAllPoints(bigSpot)
    DrawIcon(start, mainTexture, GOLD)

    -- one small icon per hit of the rotation, lit by the game once its copy is stored
    local steps = CreateContainer(frame, "player", 2)
    local extra = window.judge == "hit" and 1 or 0
    local count = window.hits + extra + window.twistHits
    local function AddStep(position, seal, copies, texture)
        local spot = CreateFrame("Frame", nil, frame)
        spot:SetSize(SMALL, SMALL)
        spot:SetPoint("BOTTOM", (position - (count + 1) / 2) * (SMALL + GAP), 0)
        local icon = DrawIcon(spot, texture, GRAY)
        icon:SetDesaturated(true)
        icon:SetAlpha(0.5)
        ShowFromCopies(steps, seal, copies, spot, function(lit) DrawIcon(lit, texture, GOLD) end)
        return spot
    end
    for i = 1, window.hits + extra do
        local spot = AddStep(i, window.main, i, mainTexture)
        -- the hit that is only added while Judgement is nearly ready
        if i > window.hits then new.extraStep = spot end
    end
    for i = 1, window.twistHits do
        AddStep(window.hits + extra + i, window.twist, i, twistTexture)
    end

    new.cues.twist = CreateCue(frame, window.main, window.hits, twistTexture)
    new.cues.back = CreateCue(frame, window.twist, window.twistHits, mainTexture)
    if window.judge ~= "swap" then
        new.cues.judge = CreateCue(frame, window.main, window.hits + extra,
            C_Spell.GetSpellTexture(ns.JUDGEMENT))
    end
    return new
end

-- The window for the weapon or its settings changed. The layouts for all windows of the profile
-- are made before a fight, so a weapon swap in combat only switches between them.
function Display:WindowChanged()
    if not state.talent then return end
    local rotation = state.rotation
    if not InCombatLockdown() then
        for _, window in ipairs(rotation.windows) do
            local key = LayoutKey(window)
            layouts[key] = layouts[key] or CreateLayout(window)
        end
    end
    local window = state.windowIndex and rotation.windows[state.windowIndex]
    local next = window and layouts[LayoutKey(window)]
    -- edited in combat: keep the old one until the fight is over
    if window and not next then return end
    if layout and layout ~= next then SetVisible(layout.frame, false) end
    layout = next
    if layout then SetVisible(layout.frame, true) end
end

local function OpenGate(gate, open)
    if gate then gate:SetAlpha(open and 1 or 0) end
end

local function UpdateCues(now)
    local window, cues, seal = layout.window, layout.cues, state.seal
    -- no seal up, or not known after a /reload in combat: the copies alone decide
    local onMain = not seal or seal == window.main
    local onTwist = not seal or seal == window.twist
    local soon = seal == window.main and window.judge ~= "swap" and ns.HasEnemyTarget()
        and ns.JudgementSoon(now)

    OpenGate(cues.twist, onMain and not soon)
    OpenGate(cues.judge, onMain and soon)
    OpenGate(cues.back, onTwist)
    if layout.extraStep then layout.extraStep:SetAlpha(soon and 1 or 0.4) end

    -- another seal, e.g. Crusader for the opener: judge it, then start the rotation
    local texture
    if not onMain and not onTwist then
        if state.judged then
            texture = ns.SealTexture(window.main)
        elseif now >= state.judgeReady and ns.HasEnemyTarget() then
            texture = C_Spell.GetSpellTexture(ns.JUDGEMENT)
        end
    end
    if texture then openerIcon:SetTexture(texture) end
    OpenGate(openerCue, texture)

    judgeIcon:SetDesaturated(state.judgeActive)
    if seal == TAUNT_SEAL then
        judgeIcon:SetVertexColor(1, 0.25, 0.25)
    else
        judgeIcon:SetVertexColor(1, 1, 1)
    end
end

-------------------------------------------------------------------------------
-- Weapon swing
-------------------------------------------------------------------------------

-- Fills up until the next hit, in the color of the seal that will be on it.
local function UpdateSwing(bar)
    local now, duration = GetTime(), state.swingTime
    local left = state.nextSwing - now
    -- while the displays are being placed, it runs for show
    if left <= 0 and not YATA.db.profile.locked then left = duration - now % duration end

    local color = state.seal and ns.SEALS[state.seal].color or GRAY
    bar:SetStatusBarColor(color[1], color[2], color[3])
    if left > 0 then
        bar:SetValue(1 - left / duration)
        swingText:SetFormattedText("%.1f", left)
    else
        -- overdue in a fight: the hit comes as soon as the target is in reach
        bar:SetValue(UnitAffectingCombat("player") and 1 or 0)
        swingText:SetText("")
    end

    -- after this line the global cooldown of a spell lasts past the hit: no more swapping then
    swingMark:SetShown(state.talent and duration > ns.GCD)
    swingMark:SetPoint("LEFT", bar:GetWidth() * (1 - ns.GCD / duration), 0)
end

local function CreateSwingBar()
    local back = swingAnchor:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(0, 0, 0, 0.7)
    local bar = CreateFrame("StatusBar", nil, swingAnchor)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("BOTTOMRIGHT", -1, 1)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetMinMaxValues(0, 1)
    swingMark = bar:CreateTexture(nil, "OVERLAY")
    swingMark:SetColorTexture(1, 1, 1)
    swingMark:SetSize(2, SWING_HEIGHT - 2)
    swingText = CreateTimerText(bar, 11)
    swingText:SetPoint("RIGHT", -3, 0)
    bar:SetScript("OnUpdate", UpdateSwing)
end

-------------------------------------------------------------------------------
-- Judgements on the target
-------------------------------------------------------------------------------

local function CreateJudgementSlot(judgement)
    local texture = C_Spell.GetSpellTexture(judgement.spells[1])
    local spot = CreateFrame("Frame", nil, judgementAnchor)
    spot:SetSize(TRACKED, TRACKED)
    local missing = DrawIcon(spot, texture, BLACK)
    missing:SetDesaturated(true)
    spot:SetAlpha(0.5)
    judgementSpots[judgement.key] = spot

    judgementContainer:AddAuraSlot(judgement.key, "HARMFUL", {
        candidateFilters = SpellFilter(judgement.spells),
        -- several paladins can have the same judgement up: show the one that lasts longest
        sortMethod = AuraContainerSortMethod.ExpirationOnly,
        sortDirection = AuraContainerSortDirection.Reverse,
        initializeFrame = function(button)
            button:EnableMouse(false)
            button:SetAllPoints(spot)
            DrawIcon(button, texture, BLACK)
            local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
            cooldown:SetPoint("TOPLEFT", 2, -2)
            cooldown:SetPoint("BOTTOMRIGHT", -2, 2)
            cooldown:SetDrawEdge(true)
            cooldown:SetDrawBling(false)
            cooldown:SetHideCountdownNumbers(true)
            button:SetDurationCooldown(cooldown)
            local front = CreateFrame("Frame", nil, button)
            front:SetAllPoints()
            front:SetFrameLevel(cooldown:GetFrameLevel() + 1)
            local text = CreateTimerText(front, 22)
            text:SetPoint("CENTER")
            button:SetDurationText(text, { textFormatter = secondsFormatter })
        end,
    })
end

local function LayoutJudgements()
    local settings = YATA.db.profile.judgements
    local shown = {}
    for _, judgement in ipairs(ns.JUDGEMENTS) do
        local key, enabled = judgement.key, settings[judgement.key]
        judgementSpots[key]:SetShown(enabled)
        judgementContainer:SetAuraSlotEnabled(key, enabled)
        judgementContainer:SetAuraSlotFilterString(key, settings.mine and "HARMFUL|PLAYER" or "HARMFUL")
        if enabled then shown[#shown + 1] = judgementSpots[key] end
    end
    for i, spot in ipairs(shown) do
        spot:ClearAllPoints()
        spot:SetPoint("CENTER", (i - (#shown + 1) / 2) * (TRACKED + GAP), 0)
    end
end

function Display:TargetChanged()
    judgementContainer:UpdateAllAuras()
end

-------------------------------------------------------------------------------
-- Everything together
-------------------------------------------------------------------------------

local function CreateActiveSeal()
    local spells = {}
    for _, seal in pairs(ns.SEALS) do spells[#spells + 1] = seal.spells end
    local container = CreateContainer(twistAnchor, "player", 5)
    container:AddAuraSlot("seal", "HELPFUL", {
        candidateFilters = SpellFilter(unpack(spells)),
        initializeFrame = function(button)
            button:EnableMouse(false)
            button:SetAllPoints(bigSpot)
            button:SetIcon(DrawIcon(button, nil, BLACK))
            local text = CreateTimerText(button, 14)
            text:SetPoint("BOTTOM", 0, 3)
            button:SetDurationText(text, { textFormatter = secondsFormatter })
        end,
    })
end

local function CreateJudgeButton()
    local button = CreateFrame("Frame", nil, twistAnchor)
    button:SetSize(JUDGE, JUDGE)
    button:SetPoint("BOTTOMLEFT", bigSpot, "BOTTOMRIGHT", 8, 0)
    judgeIcon = DrawIcon(button, C_Spell.GetSpellTexture(ns.JUDGEMENT), BLACK)
    judgeCooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    judgeCooldown:SetPoint("TOPLEFT", 2, -2)
    judgeCooldown:SetPoint("BOTTOMRIGHT", -2, 2)
    judgeCooldown:SetDrawBling(false)
end

function Display:Create()
    C_AddOns.LoadAddOn("Blizzard_AuraContainer")
    -- plain seconds; without it the game would write "38 s"
    secondsFormatter = C_StringUtil.CreateNumericRuleFormatter()
    secondsFormatter:SetBreakpoints({
        { threshold = 0, step = 1, rounding = Enum.NumericRuleFormatRounding.Up, format = "%.0f" },
    })

    twistAnchor = CreateAnchor("twist", "Seal twisting", "TOP", 112, 80)
    bigSpot = CreateFrame("Frame", nil, twistAnchor)
    bigSpot:SetSize(BIG, BIG)
    bigSpot:SetPoint("TOP", 0, -4)
    cueSpot = CreateFrame("Frame", nil, twistAnchor)
    cueSpot:SetSize(CUE, CUE)
    cueSpot:SetPoint("CENTER", bigSpot)
    cueSpot:SetScript("OnUpdate", function(spot)
        local size = CUE + 3 * math.sin(GetTime() * 9)
        spot:SetSize(size, size)
    end)
    CreateActiveSeal()
    CreateJudgeButton()
    openerCue = CreateFrame("Frame", nil, twistAnchor)
    openerCue:SetAllPoints(cueSpot)
    openerCue:SetFrameLevel(twistAnchor:GetFrameLevel() + 11)
    openerCue:SetAlpha(0)
    openerIcon = DrawCue(openerCue)

    swingAnchor = CreateAnchor("swing", "Weapon swing", "RIGHT", YATA.db.profile.swing.width, SWING_HEIGHT)
    CreateSwingBar()

    judgementAnchor = CreateAnchor("judgements", "Judgements", "BOTTOM", 4 * (TRACKED + GAP), TRACKED)
    judgementContainer = CreateContainer(judgementAnchor, "target", 2)
    for _, judgement in ipairs(ns.JUDGEMENTS) do CreateJudgementSlot(judgement) end

    self:ApplySettings()
    self:UpdateCooldown()
end

function Display:ApplySettings()
    swingAnchor:SetWidth(YATA.db.profile.swing.width)
    for _, anchor in ipairs({ twistAnchor, swingAnchor, judgementAnchor }) do
        Place(anchor)
        anchor.mover:SetShown(not YATA.db.profile.locked)
        -- unlocked: above the options window, so it can be dragged while that is open
        if not Blocked(anchor) then
            anchor:SetFrameStrata(YATA.db.profile.locked and "MEDIUM" or "TOOLTIP")
        end
    end
    LayoutJudgements()
end

function Display:UpdateCooldown()
    local duration = C_Spell.GetSpellCooldownDuration(ns.JUDGEMENT, true)
    if duration then judgeCooldown:SetCooldownFromDurationObject(duration) end
end

function Display:Update(now)
    local settings = YATA.db.profile
    local unlocked = not settings.locked
    local wanted = unlocked or settings.show == "always" or UnitAffectingCombat("player")
        or (settings.show == "target" and ns.HasEnemyTarget())
    local twisting = settings.twist.enabled and state.talent and layout and wanted
    SetVisible(twistAnchor, twisting)
    SetVisible(swingAnchor, settings.swing.enabled and wanted)
    SetVisible(judgementAnchor, settings.judgements.enabled and (unlocked or (wanted and ns.HasEnemyTarget())))
    if twisting then UpdateCues(now) end
end
