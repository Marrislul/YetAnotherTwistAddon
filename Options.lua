local _, ns = ...
local YATA, state = ns.YATA, ns.state

local AceConfig = LibStub("AceConfig-3.0")
local AceConfigDialog = LibStub("AceConfigDialog-3.0")
local AceConfigRegistry = LibStub("AceConfigRegistry-3.0")

local APP, TITLE = "YetAnotherTwistAddon", "Yet Another Twist Addon"
local AUTOMATIC = "automatic"

local options

-- The window selected in the bar, per rotation. Until something is clicked it is the one in use.
local selected = {}

function ns.SelectedWindow(rotation)
    local index = selected[rotation.id] or (rotation == state.rotation and state.windowIndex) or 1
    return math.min(index, #rotation.windows)
end

function ns.SelectWindow(rotation, index)
    selected[rotation.id] = index
    YATA:RefreshOptions()
end

function YATA:RefreshOptions()
    if options then AceConfigRegistry:NotifyChange(APP) end
end

-------------------------------------------------------------------------------
-- Pages of the profiles
-------------------------------------------------------------------------------

local function SealLabel(key)
    return "|T" .. ns.SealTexture(key) .. ":16|t " .. ns.SealName(key)
end

local function SealChoices()
    local values = {}
    for _, key in ipairs(ns.TWIST_SEALS) do values[key] = SealLabel(key) end
    return values
end

-- The settings of the selected window
local function WindowArgs(rotation)
    local function Window()
        return rotation.windows[ns.SelectedWindow(rotation)]
    end
    local function Get(key)
        return function() return Window()[key] end
    end
    local function Set(key)
        return function(_, value)
            Window()[key] = value
            YATA:RotationEdited(rotation)
        end
    end
    -- choosing the seal that is already on the other side trades places
    local function SetSeal(key, otherKey)
        return function(_, value)
            local window = Window()
            if window[otherKey] == value then window[otherKey] = window[key] end
            window[key] = value
            YATA:RotationEdited(rotation)
        end
    end

    return {
        main = {
            type = "select", name = "Main seal", order = 1, values = SealChoices, sorting = ns.TWIST_SEALS,
            get = Get("main"), set = SetSeal("main", "twist"),
        },
        hits = {
            type = "range", name = "Hits, then swap", order = 2, min = 1, max = ns.MAX_COPIES, step = 1,
            desc = "Swings with the main seal before you swap. Each one that lands stores a copy, up to 3.",
            get = Get("hits"),
            set = function(_, value)
                local window = Window()
                window.hits = value
                -- there is no room for one more copy
                if value == ns.MAX_COPIES and window.judge == "hit" then window.judge = "wait" end
                YATA:RotationEdited(rotation)
            end,
        },
        row = { type = "description", name = "", order = 3 },
        twist = {
            type = "select", name = "Twist seal", order = 4, values = SealChoices, sorting = ns.TWIST_SEALS,
            get = Get("twist"), set = SetSeal("twist", "main"),
        },
        twistHits = {
            type = "range", name = "Hits, then swap back", order = 5, min = 1, max = ns.MAX_COPIES, step = 1,
            get = Get("twistHits"), set = Set("twistHits"),
        },
        row2 = { type = "description", name = "", order = 6 },
        judge = {
            type = "select", name = "If Judgement is nearly ready", order = 7, width = 1.5,
            desc = "What to do when it is time to swap, but Judgement will be ready before your next swing or right after it.",
            values = function()
                return {
                    wait = "Judge first, then swap",
                    hit = Window().hits < ns.MAX_COPIES and "One more hit, judge, then swap" or nil,
                    swap = "Swap anyway",
                }
            end,
            get = Get("judge"), set = Set("judge"),
        },
    }
end

local BuildProfiles

local function ProfilePage(rotation, order)
    local builtIn = YATA:IsBuiltIn(rotation)
    local args = {
        bar = {
            type = "input", name = "", order = 1, width = "full", dialogControl = ns.SPEED_BAR,
            get = function() return rotation.id end,
            set = function() end,
        },
        add = {
            type = "execute", name = "+ Add window", order = 2, width = 0.8,
            desc = "Cuts the selected window in half.",
            disabled = function() return #rotation.windows >= ns.MAX_WINDOWS end,
            func = function()
                selected[rotation.id] = ns.SplitWindow(rotation, ns.SelectedWindow(rotation))
                YATA:RotationEdited(rotation)
            end,
        },
        remove = {
            type = "execute", name = "- Remove window", order = 3, width = 0.8,
            desc = "Removes the selected window. Its neighbor takes over the speeds.",
            disabled = function() return #rotation.windows == 1 end,
            func = function()
                selected[rotation.id] = ns.RemoveWindow(rotation, ns.SelectedWindow(rotation))
                YATA:RotationEdited(rotation)
            end,
        },
        window = {
            type = "group", order = 4, inline = true, args = WindowArgs(rotation),
            name = function() return "Weapon speed " .. ns.FormatRange(rotation, ns.SelectedWindow(rotation)) end,
        },
        copy = {
            type = "execute", name = "Copy this profile", order = 10,
            func = function()
                local copy = YATA:CopyRotation(rotation)
                BuildProfiles()
                AceConfigDialog:SelectGroup(APP, "profiles", copy.id)
            end,
        },
    }
    if builtIn then
        args.reset = {
            type = "execute", name = "Reset to default", order = 11,
            confirm = true, confirmText = "Undo all your changes to this profile?",
            disabled = function() return not rotation.edited end,
            func = function()
                selected[rotation.id] = nil
                YATA:ResetRotation(rotation)
            end,
        }
    else
        args.name = {
            type = "input", name = "Name", order = 12,
            get = function() return rotation.name end,
            set = function(_, value)
                value = strtrim(value)
                if value ~= "" then rotation.name = value end
            end,
        }
        args.delete = {
            type = "execute", name = "Delete", order = 13,
            confirm = true, confirmText = "Delete this profile?",
            func = function()
                YATA:DeleteRotation(rotation)
                BuildProfiles()
                AceConfigDialog:SelectGroup(APP, "profiles", state.rotation.id)
            end,
        }
    end
    return {
        type = "group", order = order, args = args,
        name = function()
            return rotation.name .. (rotation == state.rotation and " |cff40d040(in use)|r" or "")
        end,
    }
end

local function ProfileChoices()
    local values = { [AUTOMATIC] = "Automatic" }
    for _, rotation in ipairs(YATA.db.global.rotations) do values[rotation.id] = rotation.name end
    return values
end

local function ProfileSorting()
    local order = { AUTOMATIC }
    for _, rotation in ipairs(YATA.db.global.rotations) do order[#order + 1] = rotation.id end
    return order
end

function BuildProfiles()
    local args = {
        use = {
            type = "select", name = "Profile for this character", order = 1,
            desc = "Automatic picks Spell Ret once your spell damage is about two thirds of your attack power, otherwise Physical Ret. Each talent group remembers its own choice.",
            values = ProfileChoices, sorting = ProfileSorting,
            get = function() return YATA:GetChoice() or AUTOMATIC end,
            set = function(_, value) YATA:SetChoice(value ~= AUTOMATIC and value or nil) end,
        },
        note = {
            type = "description", order = 2, fontSize = "medium",
            hidden = function() return state.talent and state.windowIndex ~= nil end,
            name = function()
                if not state.talent then
                    return "|cffff6060You need the talent Unsealed Wrath for twisting. The display stays hidden without it.|r"
                end
                return "|cffff6060You don't know the seals of this profile yet.|r"
            end,
        },
    }
    for i, rotation in ipairs(YATA.db.global.rotations) do
        args[rotation.id] = ProfilePage(rotation, 10 + i)
    end
    options.args.profiles.args = args
    YATA:RefreshOptions()
end

-------------------------------------------------------------------------------
-- The other tabs
-------------------------------------------------------------------------------

-- A setting of the saved profile, under group[key] (or at the top level without a group)
local function Setting(base, group, key)
    local function Table()
        local profile = YATA.db.profile
        return group and profile[group] or profile
    end
    base.get = function() return Table()[key] end
    base.set = function(_, value)
        Table()[key] = value
        ns.Display:ApplySettings()
    end
    return base
end

local function JudgementToggle(order, key, id)
    return Setting({
        type = "toggle", order = order,
        name = function() return C_Spell.GetSpellName(id) end,
    }, "judgements", key)
end

local function BuildOptions()
    options = {
        type = "group", name = TITLE, childGroups = "tab",
        args = {
            general = {
                type = "group", name = "General", order = 1,
                args = {
                    locked = {
                        type = "toggle", name = "Lock position", order = 1,
                        desc = "Unlock to drag the displays into place.",
                        get = function() return YATA.db.profile.locked end,
                        set = function(_, value) YATA:SetLocked(value) end,
                    },
                    show = Setting({
                        type = "select", name = "Show", order = 2,
                        values = {
                            target = "In combat or with an enemy target", combat = "In combat", always = "Always",
                        },
                        sorting = { "target", "combat", "always" }, width = 1.5,
                    }, nil, "show"),
                    twist = {
                        type = "group", name = "Seal twisting", order = 3, inline = true,
                        args = {
                            enabled = Setting({ type = "toggle", name = "Show", order = 1 }, "twist", "enabled"),
                            scale = Setting({
                                type = "range", name = "Size", order = 2, min = 0.5, max = 2.5, step = 0.05,
                                isPercent = true,
                            }, "twist", "scale"),
                        },
                    },
                    swing = {
                        type = "group", name = "Weapon swing", order = 4, inline = true,
                        args = {
                            enabled = Setting({
                                type = "toggle", name = "Show", order = 1,
                                desc = "A bar that fills up until your next hit, in the color of your seal. After the white line there is only time left to swap seals, not for another spell.",
                            }, "swing", "enabled"),
                            scale = Setting({
                                type = "range", name = "Size", order = 2, min = 0.5, max = 2.5, step = 0.05,
                                isPercent = true,
                            }, "swing", "scale"),
                            width = Setting({
                                type = "range", name = "Width", order = 3, min = 80, max = 400, step = 5,
                            }, "swing", "width"),
                        },
                    },
                    judgements = {
                        type = "group", name = "Judgements on your target", order = 5, inline = true,
                        args = {
                            enabled = Setting({ type = "toggle", name = "Show", order = 1 }, "judgements", "enabled"),
                            scale = Setting({
                                type = "range", name = "Size", order = 2, min = 0.5, max = 2.5, step = 0.05,
                                isPercent = true,
                            }, "judgements", "scale"),
                            mine = Setting({
                                type = "toggle", name = "Only mine", order = 3,
                                desc = "Ignore the judgements of other paladins.",
                            }, "judgements", "mine"),
                            header = { type = "description", name = "", order = 4 },
                        },
                    },
                },
            },
            profiles = { type = "group", name = "Profiles", order = 2, childGroups = "select", args = {} },
        },
    }
    local judgements = options.args.general.args.judgements.args
    for i, judgement in ipairs(ns.JUDGEMENTS) do
        judgements[judgement.key] = JudgementToggle(10 + i, judgement.key, judgement.spells[1])
    end
end

function YATA:SetupOptions()
    BuildOptions()
    BuildProfiles()
    AceConfig:RegisterOptionsTable(APP, options)
    AceConfigDialog:SetDefaultSize(APP, 720, 560)
    AceConfigDialog:AddToBlizOptions(APP, TITLE)
end

local openedBefore = false

function YATA:OpenOptions()
    if not openedBefore then
        openedBefore = true
        AceConfigDialog:SelectGroup(APP, "profiles", state.rotation.id)
    end
    AceConfigDialog:Open(APP)
end
