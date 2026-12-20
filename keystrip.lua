--[[
keystrip — remove built-in key bindings from KOReader widgets' key_events,
and keep them removed.  Pure Lua (no KOReader requires) so it is unit-tested.

Shape of a KOReader key_events table (checked against KOReader v2026.03 and
master, frontend/apps/reader/modules/readerrolling.lua / readerpaging.lua and
frontend/ui/widget/container/inputcontainer.lua):

    key_events = {
        MoveDown = { { { "RPgFwd", " " } }, event = "Panning", args = {0, 1} },
        --           ^^^^^^^^^^^^^^^^^^^^^ array part: list of key combos
        --           one combo = { { "RPgFwd", " " } }: a sequence (chord) of
        --           elements, here a single element that is itself a group of
        --           ALTERNATIVES ("RPgFwd" or " ")
        Home     = { { "Home" } },            -- flat combo: one plain key
        Press    = { { "Shift", "Press" } },  -- chord Shift+Press
    }                                            -- event/args/is_inactive are hash fields

The old filter looked for combos of the exact form { " " } on the first level,
so it never matched the nested { { "RPgFwd", " " } } that KOReader really uses.

Rules implemented here:
  * a flat combo that is exactly one of the unwanted keys is dropped;
  * a combo made of ONE alternatives group loses the unwanted keys from that
    group (the other alternatives keep working); an emptied group drops the
    combo;
  * chords (several elements, e.g. Shift+Space) are never touched;
  * an event left with no combos is removed from key_events;
  * both key spellings are recognised: " " and "Space".

KOReader rebuilds key_events from registerKeyEvents() when a physical keyboard
is (dis)connected (onPhysicalKeyboardConnected / onRegisterDPadEvents, and
InputContainer:onPhysicalKeyboardDisconnected), so install() wraps those on the
widget instance and strips again after every rebuild.
]]

local M = {}

M.SPACE_KEYS = { [" "] = true, Space = true }

-- Strip `keys` (set) from one event's combo list. Returns number of removed
-- bindings (combos dropped + alternatives removed).
local function strip_combos(combos, keys)
    local removed = 0
    for i = #combos, 1, -1 do
        local combo = combos[i]
        if type(combo) == "string" then
            -- tolerate a hand-written { " " } shorthand: { "Space" }
            if keys[combo] then
                table.remove(combos, i)
                removed = removed + 1
            end
        elseif type(combo) == "table" and #combo == 1 then
            local el = combo[1]
            if type(el) == "string" then
                if keys[el] then
                    table.remove(combos, i)
                    removed = removed + 1
                end
            elseif type(el) == "table" then
                for j = #el, 1, -1 do
                    if type(el[j]) == "string" and keys[el[j]] then
                        table.remove(el, j)
                        removed = removed + 1
                    end
                end
                if #el == 0 then
                    table.remove(combos, i)
                end
            end
        end
    end
    return removed
end

-- Strip `keys` from every event of key_events. Returns removed count.
function M.strip_keys(key_events, keys)
    if type(key_events) ~= "table" then return 0 end
    keys = keys or M.SPACE_KEYS
    local removed = 0
    local empty = {}
    for name, combos in pairs(key_events) do
        if type(combos) == "table" then
            local n = strip_combos(combos, keys)
            if n > 0 then
                removed = removed + n
                if #combos == 0 then empty[#empty + 1] = name end
            end
        end
    end
    for _, name in ipairs(empty) do key_events[name] = nil end
    return removed
end

-- Remove whole events by name. Returns how many were present.
function M.remove_events(key_events, names)
    if type(key_events) ~= "table" or type(names) ~= "table" then return 0 end
    local removed = 0
    for _, name in ipairs(names) do
        if key_events[name] ~= nil then
            key_events[name] = nil
            removed = removed + 1
        end
    end
    return removed
end

-- One cleaning pass over a widget. opts: keys (set), events (names).
function M.clean(widget, opts)
    opts = opts or {}
    if not (widget and type(widget.key_events) == "table") then return 0 end
    local n = 0
    if opts.keys then n = n + M.strip_keys(widget.key_events, opts.keys) end
    if opts.events then n = n + M.remove_events(widget.key_events, opts.events) end
    return n
end

M.REBUILD_METHODS = {
    "registerKeyEvents",           -- called directly and by onPhysicalKeyboardDisconnected
    "onPhysicalKeyboardConnected", -- class-level alias of the original function
    "onRegisterDPadEvents",        -- ditto (readerrolling / readerpaging)
    "onPhysicalKeyboardDisconnected",
}

local function report(opts, count, reason)
    local log = opts.log
    if not log then return end
    local msg = string.format("keyreader: %s key bindings removed from %s (%s)",
        tostring(count), tostring(opts.label or "widget"), reason)
    if count > 0 then
        if log.info then log.info(msg) end
    elseif log.warn then
        log.warn(msg)
    end
end

-- Clean `widget` now and again after every KOReader rebuild of its key_events.
-- opts: keys, events, label, log (logger-like with info/warn).
-- `reason` goes to the log. Idempotent per widget. Returns the first pass count.
function M.install(widget, opts)
    if not (widget and type(widget.key_events) == "table") then return 0 end
    opts = opts or {}
    if not widget._keyreader_keystrip then
        widget._keyreader_keystrip = true
        for _, name in ipairs(M.REBUILD_METHODS) do
            local orig = widget[name]
            if type(orig) == "function" then
                widget[name] = function(self, ...)
                    local r = table.pack(orig(self, ...))
                    local n = M.clean(self, opts)
                    -- 0 on a rebuild is normal for events that do not exist on
                    -- this device; still logged (warn) so a miss is visible.
                    report(opts, n, "after " .. name)
                    return table.unpack(r, 1, r.n)
                end
            end
        end
    end
    local n = M.clean(widget, opts)
    report(opts, n, "at start")
    return n
end

return M
