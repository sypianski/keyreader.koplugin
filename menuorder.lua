--[[
menuorder — stable order of the sub-controller entries in the Keyreader menu.
The entries used to be collected with pairs() over a table, so their order
changed between runs. Pure Lua (unit-tested).
]]

local M = {}

-- Explicit order; a sub-controller not listed here goes after these, sorted by
-- name, so the order is still the same on every start.
M.ORDER = { "keyremap", "palette", "visel", "hilite", "wordsearch" }

-- subs: map name -> sub-controller. Returns an array of { name = , sub = }.
function M.ordered(subs, order)
    order = order or M.ORDER
    local list, seen = {}, {}
    for _, name in ipairs(order) do
        if subs[name] ~= nil and not seen[name] then
            seen[name] = true
            list[#list + 1] = { name = name, sub = subs[name] }
        end
    end
    local rest = {}
    for name in pairs(subs) do
        if not seen[name] then rest[#rest + 1] = name end
    end
    table.sort(rest, function(a, b) return tostring(a) < tostring(b) end)
    for _, name in ipairs(rest) do
        list[#list + 1] = { name = name, sub = subs[name] }
    end
    return list
end

-- Flat list of menu rows: each sub's getMenuItems() in the fixed order.
-- `fetch(sub)` returns the rows of one sub or nil (main.lua passes a pcall'd
-- getMenuItems; injected so the test needs no KOReader).
function M.build_items(subs, fetch, order)
    local items = {}
    for _, entry in ipairs(M.ordered(subs, order)) do
        local rows = fetch(entry.sub, entry.name)
        if type(rows) == "table" then
            for _, row in ipairs(rows) do items[#items + 1] = row end
        end
    end
    return items
end

return M
