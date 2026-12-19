local _, ns = ...

-- A rotation is a list of weapon speed windows, slowest last. A window starts where the one
-- before it ends and includes its "upTo" speed.

function ns.WindowStart(rotation, index)
    return index == 1 and ns.MIN_SPEED or rotation.windows[index - 1].upTo + 1
end

-- The window for a weapon speed. The first and the last one also cover everything beyond the bar.
function ns.WindowFor(rotation, speed)
    for i, window in ipairs(rotation.windows) do
        if speed <= window.upTo then return i end
    end
    return #rotation.windows
end

local function Width(rotation, index)
    return rotation.windows[index].upTo - ns.WindowStart(rotation, index) + 1
end

-- Cuts a window in half; both halves keep its settings. If it covers a single speed only, the
-- widest window is cut instead. Returns the index of the new window.
function ns.SplitWindow(rotation, index)
    local windows = rotation.windows
    if #windows >= ns.MAX_WINDOWS then return index end
    if Width(rotation, index) < 2 then
        for i = 1, #windows do
            if Width(rotation, i) > Width(rotation, index) then index = i end
        end
    end
    local first = CopyTable(windows[index])
    first.upTo = ns.WindowStart(rotation, index) + math.floor(Width(rotation, index) / 2) - 1
    table.insert(windows, index, first)
    return index + 1
end

-- Removes a window; the one before it takes over its speeds (or the one after it, for the first
-- window). The last window left can't be removed. Returns the index to select next.
function ns.RemoveWindow(rotation, index)
    local windows = rotation.windows
    if #windows == 1 then return 1 end
    local removed = table.remove(windows, index)
    if index == 1 then return 1 end
    windows[index - 1].upTo = removed.upTo
    return index - 1
end

-- Moves the edge between a window and the next one. Every window keeps at least one speed.
function ns.MoveEdge(rotation, index, upTo)
    local lowest = ns.WindowStart(rotation, index)
    local highest = rotation.windows[index + 1].upTo - 1
    rotation.windows[index].upTo = math.min(math.max(upTo, lowest), highest)
end

function ns.FormatSpeed(speed)
    return string.format("%.1f", speed / 10)
end

function ns.FormatRange(rotation, index)
    local from, upTo = ns.WindowStart(rotation, index), rotation.windows[index].upTo
    if from == upTo then return ns.FormatSpeed(from) end
    return ns.FormatSpeed(from) .. " - " .. ns.FormatSpeed(upTo)
end

-- The name in the language of the client, e.g. "Seal of Command".
function ns.SealName(key)
    return C_Spell.GetSpellName(ns.SEALS[key].spells[1]) or key
end

function ns.SealTexture(key)
    return C_Spell.GetSpellTexture(ns.SEALS[key].spells[1]) or 134400 -- question mark
end

function ns.DescribeWindow(window)
    return string.format("%dx %s, then %dx %s", window.hits, ns.SealName(window.main),
        window.twistHits, ns.SealName(window.twist))
end
