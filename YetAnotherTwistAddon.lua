local _, ns = ...

-- Forever hides buffs, debuffs, cooldown times and stats from addons in combat (secret values).
-- What stays readable: your own casts, your swings, whether a cooldown is running, and item
-- tooltips. Everything that needs buffs (active seal, stored copies, judgements) is drawn by
-- the game itself, see Display.lua.

local YATA = LibStub("AceAddon-3.0"):NewAddon("YetAnotherTwistAddon", "AceConsole-3.0")
ns.YATA = YATA

local IsSecret = issecretvalue

local HOLY = 2
local BARE_HANDS = 20

-- Spell damage compared to attack power: from the first number on you count as Spell Ret, below
-- the second one as Physical Ret again.
local SPELL_FROM, SPELL_BELOW = 0.65, 0.55

-- Judgement's cooldown until it has been measured (with Improved Judgement), and the range in
-- which a measurement is plausible.
local JUDGE_COOLDOWN = 8
local JUDGE_SHORTEST, JUDGE_LONGEST = 5, 11
-- How long the swap waits for a Judgement that is ready but isn't used.
local JUDGE_PATIENCE = 3
-- The game reports a parry 0.4 to 0.65 seconds after it happened.
local PARRY_DELAY, PARRY_DELAY_LONG = 0.5, 0.6

local UPDATE_INTERVAL = 0.05

local defaults = {
    -- global.rotations has no defaults on purpose: AceDB would bring back removed windows
    char = {
        choice = {}, -- rotation ID per talent group, nil = automatic
        build = {},  -- "physical" or "spell" per talent group, as last recognized
    },
    profile = {
        locked = true,
        show = "target",
        twist = { enabled = true, x = 0, y = -160, scale = 1 },
        swing = { enabled = true, x = 0, y = -220, scale = 1, width = 160 },
        judgements = {
            enabled = true, x = 0, y = -258, scale = 1.1, mine = false,
            crusader = true, wisdom = true, light = true, justice = false,
        },
    },
}

local state = {
    talent = false,    -- Unsealed Wrath is learned
    speed = nil,       -- the weapon's own speed, see Data.lua
    rotation = nil,    -- the rotation in use ...
    windowIndex = nil, -- ... and its window for this weapon, nil if the seals aren't known
    seal = nil,        -- the active seal, nil if there is none or it can't be known
    sealEnds = 0,
    judged = false,    -- Judgement was used since this seal went up
    nextSwing = 0,     -- when the next white hit is due ...
    swingTime = 2,     -- ... and how long a swing takes, with haste
    judgeReady = 0,    -- when Judgement is ready (again)
    judgeCast = nil,   -- when it was used, until the end of its cooldown was noticed
    judgeCooldown = JUDGE_COOLDOWN,
    judgeActive = false,
}
ns.state = state

local refreshPending, sealDirty = false, true
local weaponChanged = false -- another weapon in the main hand, maybe one with the same speed
local casting -- the last cast with a cast time

-------------------------------------------------------------------------------
-- Weapon swing
-------------------------------------------------------------------------------

-- The game reports every swing and how long the next one takes.
local function StartSwing(duration)
    state.swingTime = duration
    state.nextSwing = GetTime() + duration
end

-- If you parry, your next hit comes sooner, by 40% of a swing. At least 20% are left after that,
-- and with less than 20% left nothing changes.
local function OnParry()
    local now = GetTime()
    local began = state.nextSwing - state.swingTime
    -- reported right after a swing: it belonged to the one before
    if now - began < PARRY_DELAY_LONG then return end
    local earliest = now - PARRY_DELAY + 0.2 * state.swingTime
    local sooner = math.max(state.nextSwing - 0.4 * state.swingTime, earliest)
    state.nextSwing = math.max(now, math.min(state.nextSwing, sooner))
end

-- Your own spells with a cast time start the swing anew once they are done. Instant ones don't,
-- and neither do thrown explosives, which aren't spells you know (both measured in combat logs
-- by the wowsims project).
local function OnCastFinished(spellID)
    if UnitAffectingCombat("player") and C_SpellBook.IsSpellKnown(spellID) then
        StartSwing(state.swingTime)
    end
end

-- Another weapon does that too, also one with the same speed. The haste stays the same.
local function SetWeaponSpeed(speed)
    if speed == state.speed and not weaponChanged then return end
    weaponChanged = false
    local duration = state.speed and state.swingTime * speed / state.speed or speed / 10
    if state.speed and UnitAffectingCombat("player") then
        StartSwing(duration)
    else
        state.swingTime = duration
    end
    state.speed = speed
end

-------------------------------------------------------------------------------
-- Character
-------------------------------------------------------------------------------

local function TalentGroup()
    return C_SpecializationInfo.GetActiveSpecGroup() or 1
end

local function KnowsTwisting()
    if C_SpellBook.IsSpellKnown(ns.TWIST_TALENT) then return true end
    -- passive talents may not count as known spells, so look at the talent tree itself
    local configID = C_ClassTalents.GetActiveConfigID()
    local config = configID and C_Traits.GetConfigInfo(configID)
    for _, treeID in ipairs(config and config.treeIDs or {}) do
        for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID)) do
            local node = C_Traits.GetNodeInfo(configID, nodeID)
            if node and node.activeEntry and node.activeRank > 0 then
                local entry = C_Traits.GetEntryInfo(configID, node.activeEntry.entryID)
                local definition = entry and entry.definitionID
                    and C_Traits.GetDefinitionInfo(entry.definitionID)
                if definition and definition.spellID == ns.TWIST_TALENT then return true end
            end
        end
    end
    return false
end

function ns.KnowsSeal(key)
    for _, id in ipairs(ns.SEALS[key].spells) do
        if C_SpellBook.IsSpellKnown(id) then return true end
    end
    return false
end

local function RecognizeBuild()
    if C_Secrets.ShouldUnitStatsBeSecret() then return end
    local base, plus, minus = UnitAttackPower("player")
    local attack, spell = base + plus + minus, GetSpellBonusDamage(HOLY)
    if attack <= 0 then return end -- not loaded yet
    local builds, group = YATA.db.char.build, TalentGroup()
    if spell >= attack * SPELL_FROM then
        builds[group] = "spell"
    elseif spell < attack * SPELL_BELOW or not builds[group] then
        builds[group] = "physical"
    end
end

-- The speed printed on the weapon. UnitAttackSpeed contains haste and is hidden in combat.
local function ReadWeaponSpeed()
    if not GetInventoryItemID("player", INVSLOT_MAINHAND) then return BARE_HANDS end
    local data = C_TooltipInfo.GetInventoryItem("player", INVSLOT_MAINHAND)
    for _, line in ipairs(data and data.lines or {}) do
        local text = line.rightText
        if text and not IsSecret(text) then
            -- "Speed 3.80", in German "Tempo 3,80"
            local whole, hundredths = string.match(text, "(%d+)[.,](%d%d)")
            if whole then
                return tonumber(whole) * 10 + math.floor(tonumber(hundredths) / 10 + 0.5)
            end
        end
    end
end

-------------------------------------------------------------------------------
-- Rotations
-------------------------------------------------------------------------------

function ns.FindRotation(id)
    for _, rotation in ipairs(YATA.db.global.rotations) do
        if rotation.id == id then return rotation end
    end
end

-- The built-in rotations follow the addon's defaults until the player changes them.
local function LoadRotations()
    local global = YATA.db.global
    global.rotations = global.rotations or {}
    for i, default in ipairs(ns.DefaultRotations()) do
        local saved = ns.FindRotation(default.id)
        if not saved then
            table.insert(global.rotations, i, default)
        elseif not saved.edited then
            saved.name, saved.windows = default.name, default.windows
        end
    end
end

function YATA:IsBuiltIn(rotation)
    return rotation.id == "physical" or rotation.id == "spell"
end

function YATA:CopyRotation(rotation)
    local global = self.db.global
    global.lastID = (global.lastID or 0) + 1
    local copy = CopyTable(rotation)
    copy.id = "custom" .. global.lastID
    copy.name = rotation.name .. " copy"
    table.insert(global.rotations, copy)
    return copy
end

function YATA:DeleteRotation(rotation)
    for i, other in ipairs(self.db.global.rotations) do
        if other == rotation then
            table.remove(self.db.global.rotations, i)
            break
        end
    end
    self:PickWindow()
end

function YATA:ResetRotation(rotation)
    for _, default in ipairs(ns.DefaultRotations()) do
        if default.id == rotation.id then
            rotation.name, rotation.windows, rotation.edited = default.name, default.windows, nil
        end
    end
    self:PickWindow()
end

-- To be called after every change to a rotation's windows or name.
function YATA:RotationEdited(rotation)
    rotation.edited = true
    self:PickWindow()
end

-- nil = automatic
function YATA:GetChoice()
    return self.db.char.choice[TalentGroup()]
end

function YATA:SetChoice(id)
    self.db.char.choice[TalentGroup()] = id
    self:PickWindow()
end

-- The window for the weapon, or the nearest one whose seals the character knows.
local function UsableWindow(rotation, speed)
    local index = ns.WindowFor(rotation, speed)
    for distance = 0, #rotation.windows - 1 do
        for _, i in ipairs({ index - distance, index + distance }) do
            local window = rotation.windows[i]
            if window and ns.KnowsSeal(window.main) and ns.KnowsSeal(window.twist) then return i end
        end
    end
end

function YATA:PickWindow()
    local id = self:GetChoice() or self.db.char.build[TalentGroup()]
    state.rotation = ns.FindRotation(id) or ns.FindRotation("physical")
    state.windowIndex = state.speed and UsableWindow(state.rotation, state.speed)
    ns.Display:WindowChanged()
    self:RefreshOptions()
end

function YATA:Refresh()
    refreshPending = false
    if not InCombatLockdown() then
        state.talent = KnowsTwisting()
        RecognizeBuild()
    end
    local speed = ReadWeaponSpeed()
    if speed then
        SetWeaponSpeed(speed)
    else
        -- the item isn't loaded yet
        C_Timer.After(1, function() refreshPending = true end)
    end
    self:PickWindow()
end

-------------------------------------------------------------------------------
-- Seal, swing and Judgement
-------------------------------------------------------------------------------

-- Out of combat the game tells which seal is up. In combat only your own casts do, see OnCast.
local function ScanSeal()
    if C_Secrets.ShouldAurasBeSecret() then return end
    sealDirty = false
    for key, seal in pairs(ns.SEALS) do
        for _, id in ipairs(seal.spells) do
            local aura = C_UnitAuras.GetPlayerAuraBySpellID(id)
            if aura then
                if state.seal ~= key then state.judged = false end
                state.seal, state.sealEnds = key, aura.expirationTime
                return
            end
        end
    end
    state.seal = nil
end

local function OnCast(castID, spellID)
    if IsSecret(spellID) then return end
    if castID == casting then OnCastFinished(spellID) end
    local now = GetTime()
    local seal = ns.SEAL_BY_SPELL[spellID]
    if seal then
        state.seal, state.sealEnds = seal, now + ns.SEAL_DURATION
        state.judged = false
    elseif spellID == ns.JUDGEMENT then
        state.judged = true
        state.judgeCast = now
        state.judgeReady = now + state.judgeCooldown
    end
end

-- In combat the game hides how long a cooldown takes, but not whether it is running. So the
-- addon measures Judgement's cooldown itself; talents and set bonuses shorten it.
local function WatchJudgement(now)
    local info = C_Spell.GetSpellCooldown(ns.JUDGEMENT)
    state.judgeActive = info ~= nil and info.isActive
    local cast = state.judgeCast
    -- the cooldown starts a moment after the cast
    if not cast or now - cast < 1 then return end
    if state.judgeActive then
        state.judgeReady = math.max(state.judgeReady, now)
        return
    end
    local took = now - cast
    if took >= JUDGE_SHORTEST and took <= JUDGE_LONGEST then state.judgeCooldown = took end
    state.judgeReady = now
    state.judgeCast = nil
end

function ns.HasEnemyTarget()
    return UnitExists("target") and UnitCanAttack("player", "target") and not UnitIsDeadOrGhost("target")
end

-- Whether a swap that is due should let Judgement go first: it will be ready before the next
-- swing, or so shortly after it that the wait is still worth it.
function ns.JudgementSoon(now)
    if now - state.judgeReady > JUDGE_PATIENCE then return false end
    return state.judgeReady < math.max(state.nextSwing, now) + ns.GCD
end

local function Tick()
    local now = GetTime()
    if refreshPending then YATA:Refresh() end
    if sealDirty then ScanSeal() end
    if state.seal and now >= state.sealEnds then state.seal = nil end
    WatchJudgement(now)
    ns.Display:Update(now)
end

-------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------

local REFRESH_EVENTS = {
    "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "WEAPON_SLOT_CHANGED",
    "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "ACTIVE_TALENT_GROUP_CHANGED",
    "PLAYER_REGEN_ENABLED",
}

local function OnEvent(_, event, ...)
    if event == "UNIT_AURA" then
        sealDirty = true
    elseif event == "UNIT_SPELLCAST_START" then
        casting = select(2, ...)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local _, castID, spellID = ...
        OnCast(castID, spellID)
    elseif event == "PLAYER_SWING" then
        local duration, swingType = ...
        if swingType == Enum.PlayerSwingType.MainHand and duration > 0 then StartSwing(duration) end
    elseif event == "UNIT_COMBAT" then
        local _, action = ...
        if not IsSecret(action) and action == "PARRY" then OnParry() end
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        ns.Display:UpdateCooldown()
    elseif event == "PLAYER_TARGET_CHANGED" then
        ns.Display:TargetChanged()
    elseif event == "PLAYER_DEAD" then
        state.seal = nil
        sealDirty = true
    elseif event == "PLAYER_REGEN_DISABLED" then
        Tick() -- last chance to read the seal
    else
        if event == "PLAYER_EQUIPMENT_CHANGED" and ... == INVSLOT_MAINHAND then weaponChanged = true end
        refreshPending = true
        sealDirty = true
    end
end

-------------------------------------------------------------------------------
-- Slash command and startup
-------------------------------------------------------------------------------

function YATA:SetLocked(locked)
    self.db.profile.locked = locked
    ns.Display:ApplySettings()
    self:RefreshOptions()
end

function YATA:PrintStatus()
    local rotation = state.rotation
    self:Print("Unsealed Wrath: " .. (state.talent and "learned" or "not learned"))
    self:Print(string.format("Weapon speed: %s, a swing takes %.2f s",
        state.speed and ns.FormatSpeed(state.speed) or "unknown", state.swingTime))
    self:Print(string.format("Profile: %s (%s), recognized as %s", rotation.name,
        self:GetChoice() and "your choice" or "automatic",
        self.db.char.build[TalentGroup()] or "nothing yet"))
    if state.windowIndex then
        self:Print(string.format("Window %s: %s", ns.FormatRange(rotation, state.windowIndex),
            ns.DescribeWindow(rotation.windows[state.windowIndex])))
    else
        self:Print("No window: you don't know the seals of this profile.")
    end
    self:Print(string.format("Seal: %s, Judgement cooldown: %.1f s",
        state.seal and ns.SealName(state.seal) or "none or unknown", state.judgeCooldown))
end

function YATA:SlashCommand(input)
    if not self.active then
        self:Print("This addon is for paladins.")
        return
    end
    local command = strlower(strtrim(input or ""))
    if command == "lock" then
        self:SetLocked(true)
    elseif command == "unlock" then
        self:SetLocked(false)
    elseif command == "status" then
        self:PrintStatus()
    elseif command == "" then
        self:OpenOptions()
    else
        self:Print("/yata - options, /yata unlock, /yata lock, /yata status")
    end
end

function YATA:OnInitialize()
    self.db = LibStub("AceDB-3.0"):New("YetAnotherTwistAddonDB", defaults, true)
    self:RegisterChatCommand("yata", "SlashCommand")
end

function YATA:OnEnable()
    if select(2, UnitClass("player")) ~= "PALADIN" then return end
    self.active = true
    LoadRotations()
    ns.Display:Create()
    self:SetupOptions()

    local frame = CreateFrame("Frame")
    frame:SetScript("OnEvent", OnEvent)
    for _, event in ipairs(REFRESH_EVENTS) do frame:RegisterEvent(event) end
    for _, event in ipairs({
        "PLAYER_SWING", "SPELL_UPDATE_COOLDOWN", "PLAYER_TARGET_CHANGED", "PLAYER_DEAD",
        "PLAYER_REGEN_DISABLED",
    }) do
        frame:RegisterEvent(event)
    end
    for _, event in ipairs({
        "UNIT_AURA", "UNIT_COMBAT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED",
    }) do
        frame:RegisterUnitEvent(event, "player")
    end

    local sinceUpdate = 0
    frame:SetScript("OnUpdate", function(_, elapsed)
        sinceUpdate = sinceUpdate + elapsed
        if sinceUpdate < UPDATE_INTERVAL then return end
        sinceUpdate = 0
        Tick()
    end)
    self:Refresh()
end
