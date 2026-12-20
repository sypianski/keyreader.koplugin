--[[
Digit-pick: choosing a numbered list entry by typing the digits of its label.

Pure Lua, no KOReader requires — shared by hilite.lua and visel/overlay.lua so
that the label that is DRAWN and the digits that are MATCHED can never drift.

Labels are zero-padded to the width of the list length: with 7 entries they
are "1".."7", with 12 entries "01".."12", with 150 entries "001".."150".
Every entry therefore has exactly one unambiguous digit string, and a typed
buffer is matched as a prefix of those strings.
]]

local DigitPick = {}

-- Number of digits in every label of a list of `total` entries.
function DigitPick.width(total)
    return #tostring(math.max(tonumber(total) or 0, 1))
end

-- The label drawn for entry `i` of `total`.
function DigitPick.label(i, total)
    return string.format("%0" .. DigitPick.width(total) .. "d", i)
end

-- Match a typed digit buffer against the labels of a list of `total` entries.
-- Returns:
--   "none", nil   buffer matches no label  -> caller should clear the buffer
--   "wait", nil   buffer is a proper prefix of several labels -> keep typing
--   "pick", idx   buffer selects entry idx (a full label, or the only label
--                 with that prefix)          -> caller should act and clear
function DigitPick.match(buf, total)
    total = tonumber(total) or 0
    if total < 1 or type(buf) ~= "string" or buf == "" or buf:find("%D") then
        return "none", nil
    end
    local w = DigitPick.width(total)
    if #buf > w then return "none", nil end
    local count, first = 0, nil
    for i = 1, total do
        if DigitPick.label(i, total):sub(1, #buf) == buf then
            count = count + 1
            first = first or i
            if count > 1 then break end
        end
    end
    if count == 0 then return "none", nil end
    if count == 1 or #buf == w then return "pick", first end
    return "wait", nil
end

return DigitPick
