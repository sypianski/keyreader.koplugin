-- keystrip.lua: removing bindings (Space, named events) from KOReader-shaped
-- key_events tables, flat and nested, and re-stripping after a rebuild.
package.path = "./?.lua;" .. package.path
local K = require("keystrip")

local function count_keys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- 1. nested shape exactly as in readerrolling/readerpaging: Space is one of
--    several alternatives; other alternatives survive.
do
    local ke = {
        MoveDown = { { { "RPgFwd", " " } }, event = "Panning", args = { 0, 1 } },
        GotoNextPage = { { { "RPgFwd", "LPgFwd", " " } }, event = "GotoViewRel", args = 1 },
        MoveUp = { { "RPgBack" }, event = "Panning" },
    }
    local n = K.strip_keys(ke, K.SPACE_KEYS)
    assert(n == 2, "removed " .. n)
    assert(#ke.MoveDown[1][1] == 1 and ke.MoveDown[1][1][1] == "RPgFwd")
    assert(#ke.GotoNextPage[1][1] == 2)
    assert(ke.MoveDown.event == "Panning" and ke.MoveDown.args[2] == 1) -- hash fields kept
    assert(ke.MoveUp[1][1] == "RPgBack")
end

-- 2. flat shape, both spellings; event with no combos left is dropped
do
    local ke = {
        A = { { " " } },
        B = { { "Space" }, { "Home" } },
        C = { { "Home" } },
    }
    local n = K.strip_keys(ke, K.SPACE_KEYS)
    assert(n == 2)
    assert(ke.A == nil)
    assert(#ke.B == 1 and ke.B[1][1] == "Home")
    assert(ke.C[1][1] == "Home")
end

-- 3. group holding only Space: combo and event disappear; "Space" name in a group
do
    local ke = { A = { { { " " } } }, B = { { { "Space", "X" } } } }
    local n = K.strip_keys(ke, K.SPACE_KEYS)
    assert(n == 2)
    assert(ke.A == nil)
    assert(#ke.B[1][1] == 1 and ke.B[1][1][1] == "X")
end

-- 4. chords are not touched; `false` placeholders (hasFewKeys) do not break
do
    local ke = {
        Chord = { { "Shift", " " } },
        Fewkeys = { { { "RPgFwd", "LPgFwd", false } }, event = "X" },
        Mixed = { { "Shift", { "A", " " } } },
    }
    local n = K.strip_keys(ke, K.SPACE_KEYS)
    assert(n == 0, "removed " .. n)
    assert(#ke.Chord[1] == 2)
    assert(#ke.Fewkeys[1][1] == 3)
    assert(#ke.Mixed[1][2] == 2)
end

-- 5. garbage in, zero out; nothing to remove = 0
assert(K.strip_keys(nil, K.SPACE_KEYS) == 0)
assert(K.strip_keys({ X = "str", Y = { { "A" } } }, K.SPACE_KEYS) == 0)
assert(K.strip_keys({}, K.SPACE_KEYS) == 0)

-- 6. remove_events by name
do
    local ke = { StartHighlightIndicator = { { "H" } }, Keep = { { "J" } } }
    assert(K.remove_events(ke, { "StartHighlightIndicator", "Screenshot" }) == 1)
    assert(ke.StartHighlightIndicator == nil and ke.Keep)
    assert(count_keys(ke) == 1)
end

-- 7. install(): strip now, then again after KOReader rebuilds key_events
do
    local log = { info = {}, warn = {} }
    function log.info_(m) end
    local logger = {
        info = function(m) log.info[#log.info + 1] = m end,
        warn = function(m) log.warn[#log.warn + 1] = m end,
    }
    local Widget = {}
    Widget.__index = Widget
    function Widget:registerKeyEvents()
        self.key_events.MoveDown = { { { "RPgFwd", " " } }, event = "Panning" }
        self.key_events.StartHighlightIndicator = { { "H" } }
    end
    Widget.onPhysicalKeyboardConnected = Widget.registerKeyEvents -- class-level alias, as in KOReader
    Widget.onRegisterDPadEvents = Widget.registerKeyEvents
    local w = setmetatable({ key_events = {} }, Widget)
    w:registerKeyEvents()
    assert(#w.key_events.MoveDown[1][1] == 2)

    local first = K.install(w, { keys = K.SPACE_KEYS, events = { "StartHighlightIndicator" },
        label = "rolling", log = logger })
    assert(first == 2)
    assert(#w.key_events.MoveDown[1][1] == 1 and w.key_events.StartHighlightIndicator == nil)
    assert(#log.info == 1 and #log.warn == 0)

    -- keyboard connected later: KOReader rebuilds, bindings come back, we strip again
    w:onPhysicalKeyboardConnected()
    assert(#w.key_events.MoveDown[1][1] == 1, "space came back after keyboard connect")
    assert(w.key_events.StartHighlightIndicator == nil)
    w.key_events = {}
    w:onRegisterDPadEvents()
    assert(#w.key_events.MoveDown[1][1] == 1)
    w.key_events = {}
    w:registerKeyEvents()
    assert(#w.key_events.MoveDown[1][1] == 1)
    assert(#log.info == 4)

    -- idempotent: a second install does not stack wrappers
    K.install(w, { keys = K.SPACE_KEYS, events = { "StartHighlightIndicator" }, label = "rolling", log = logger })
    local before = #log.info
    w:onPhysicalKeyboardConnected()
    assert(#log.info - before == 1, "single wrapper layer")

    -- nothing to remove -> warning
    local w2 = setmetatable({ key_events = { X = { { "A" } } } }, Widget)
    local lw = { warn = 0 }
    K.install(w2, { keys = K.SPACE_KEYS, label = "idle",
        log = { info = function() end, warn = function() lw.warn = lw.warn + 1 end } })
    assert(lw.warn >= 1)
end

-- 8. widget without key_events: no crash
assert(K.install({}, { keys = K.SPACE_KEYS }) == 0)

print("keystrip_test: ok")
