local _, ns = ...

-- The talent that makes twisting work: every white swing that lands stores a copy ("Echo") of
-- the active seal, and the next swing that lands with another seal sets off all copies at once.
ns.TWIST_TALENT = 1310735 -- Unsealed Wrath
ns.MAX_COPIES = 3

ns.JUDGEMENT = 20271
ns.GCD = 1.5
ns.SEAL_DURATION = 30

-- All ranks of every seal, and the buff that counts its copies. The Crusader seal has none, so
-- it can't be part of a rotation.
ns.SEALS = {
    command = {
        spells = { 20375, 20915, 20918, 20919, 20920 },
        echo = 1311703,
        color = { 0.80, 0.27, 0.16 },
    },
    righteousness = {
        spells = { 21084, 20154, 20287, 20288, 20289, 20290, 20291, 20292, 20293 },
        echo = 1311704,
        color = { 0.83, 0.64, 0.16 },
    },
    fury = {
        spells = { 1311649, 1311656, 20163, 20419, 20421, 20422, 20423 },
        echo = 1311701,
        color = { 0.60, 0.28, 0.72 },
    },
    justice = {
        spells = { 20164 },
        echo = 1311705,
        color = { 0.52, 0.56, 0.62 },
    },
    light = {
        spells = { 20165, 20347, 20348, 20349 },
        echo = 1328198,
        color = { 0.36, 0.64, 0.30 },
    },
    wisdom = {
        spells = { 20166, 20356, 20357 },
        echo = 1328206,
        color = { 0.22, 0.48, 0.82 },
    },
    crusader = {
        spells = { 21082, 20162, 20305, 20306, 20307, 20308 },
        color = { 0.30, 0.68, 0.68 },
    },
}
ns.TWIST_SEALS = { "command", "righteousness", "fury", "justice", "light", "wisdom" }

ns.SEAL_BY_SPELL = {}
for key, seal in pairs(ns.SEALS) do
    for _, id in ipairs(seal.spells) do ns.SEAL_BY_SPELL[id] = key end
end

-- The debuffs Judgement leaves on the target, in the order they are shown.
ns.JUDGEMENTS = {
    { key = "crusader", spells = { 21183, 20188, 20300, 20301, 20302, 20303 } },
    { key = "wisdom", spells = { 20186, 20354, 20355 } },
    { key = "light", spells = { 20185, 20344, 20345, 20346 } },
    { key = "justice", spells = { 20184 } },
}

-- Weapon speeds are whole tenths of a second (26 = 2.6), so comparing them is always exact.
ns.MIN_SPEED = 10
ns.MAX_SPEED = 40
ns.MAX_WINDOWS = 8

-- The rotations every character starts with. The speed is the weapon's own, without haste,
-- because that is what seal damage depends on.
--   hits       swings with the main seal before the swap
--   twistHits  swings with the other seal before the swap back
--   judge      what to do at the swap if Judgement is nearly ready: "wait" = judge first,
--              "hit" = the same, but with one more hit before it, "swap" = swap anyway
-- Sources: the Retribution guides and simulations of December 2026 use 3 Command, 1 Righteousness
-- for slow weapons. They disagree below 3.3, so those windows follow my own comparison.
function ns.DefaultRotations()
    return {
        {
            id = "physical",
            name = "Physical Ret",
            windows = {
                { upTo = 26, main = "righteousness", hits = 3, twist = "command", twistHits = 1, judge = "swap" },
                { upTo = 32, main = "command", hits = 3, twist = "righteousness", twistHits = 1, judge = "wait" },
                { upTo = 40, main = "command", hits = 3, twist = "righteousness", twistHits = 1, judge = "wait" },
            },
        },
        {
            id = "spell",
            name = "Spell Ret",
            windows = {
                -- "wait": Judgement taunts while Seal of Fury is up
                { upTo = 26, main = "righteousness", hits = 3, twist = "fury", twistHits = 1, judge = "wait" },
                { upTo = 40, main = "righteousness", hits = 3, twist = "command", twistHits = 1, judge = "swap" },
            },
        },
    }
end
