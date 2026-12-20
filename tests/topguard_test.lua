-- topguard.lua: overlay key handlers stand down while another window sits
-- above the overlay on UIManager's stack. Pure Lua; the stack is a stand-in
-- with the real shape ({ {x=, y=, widget=} ... }, bottom to top).
package.path = "./?.lua;" .. package.path
local TopGuard = require("topguard")

local function win(widget) return { x = 0, y = 0, widget = widget } end
local function manager(...)
    local stack = {}
    for _, w in ipairs({ ... }) do stack[#stack + 1] = win(w) end
    return { _window_stack = stack }
end

local reader  = { name = "reader" }
local overlay = { name = "overlay" }
local dict    = { name = "dict" }
local ai      = { name = "ai answer" }
local confirm = { name = "confirm", modal = true }
local note    = { name = "note dialog" }
local toast   = { name = "toast", toast = true }
-- a window wrapped in a CenterContainer: the stack holds the container
local centered = { name = "centered menu", { name = "inner" } }

-- 1. top_widget / state
do
    local m = manager(reader, overlay)
    assert(TopGuard.top_widget(m) == overlay)
    assert(TopGuard.state(overlay, m) == "top")
    assert(TopGuard.state(reader, m) == "covered")

    m = manager(reader, overlay, dict)
    assert(TopGuard.top_widget(m) == dict)
    assert(TopGuard.state(overlay, m) == "covered")
    assert(TopGuard.is_covered(overlay, m))

    -- toasts above the overlay do not count (UIManager keeps them on top and
    -- never lets them stop events)
    m = manager(reader, overlay, toast)
    assert(TopGuard.top_widget(m) == overlay)
    assert(TopGuard.state(overlay, m) == "top")
    m = manager(reader, overlay, dict, toast)
    assert(TopGuard.top_widget(m) == dict)
    assert(TopGuard.state(overlay, m) == "covered")

    -- not on the stack at all
    m = manager(reader, dict)
    assert(TopGuard.state(overlay, m) == "gone")

    -- unreadable stack / empty stack / no widget
    assert(TopGuard.state(overlay, {}) == "unknown")
    assert(TopGuard.state(nil, manager(reader)) == "unknown")
    assert(TopGuard.top_widget({}) == nil)
    assert(TopGuard.top_widget(manager()) == nil)
    assert(TopGuard.state(overlay, manager()) == "gone")

    -- every window a toast: nothing owns the keyboard
    assert(TopGuard.top_widget(manager(toast)) == nil)
end

-- A controller shaped like Visel / Hilite: key_events, handlers that mutate
-- state, one handler per kind (navigate, extend, delete, opener).
local function make_controller(m, overlay_widget, opts)
    local c = { active_overlay = overlay_widget, calls = {}, gone = 0 }
    c.key_events = {
        ViselMoveNext = { { "Right" } },
        ViselExtend   = { { "Shift", "Right" } },
        ViselFlash_X  = { { "X" } },      -- delete highlight
        ViselFlash_N  = { { "N" } },      -- note
        ViselSpace    = { { " " } },
    }
    function c:onViselMoveNext() table.insert(self.calls, "next"); return true end
    function c:onViselExtend()   table.insert(self.calls, "extend"); return true end
    function c:onViselFlash_X()  table.insert(self.calls, "delete"); return true end
    function c:onViselFlash_N()  table.insert(self.calls, "note"); return "note-result", 2 end
    function c:onViselSpace()    table.insert(self.calls, "space"); return true end
    c.confirming = false
    TopGuard.guard_handlers(c, {
        manager = m,
        overlay = function(me) return me.active_overlay end,
        blocked = function(me) return me.confirming end,
        on_gone = function(me) me.gone = me.gone + 1; me.active_overlay = nil end,
    })
    return c
end

local function fires_nothing(c)
    for _, h in ipairs({ "onViselMoveNext", "onViselExtend", "onViselFlash_X", "onViselFlash_N", "onViselSpace" }) do
        assert(c[h](c) == false, h .. " must return false while covered")
    end
    assert(#c.calls == 0, "no handler body may run: " .. table.concat(c.calls, ","))
end

-- 2. covered by each kind of window opened from the overlay: nothing fires,
--    every handler returns false so the event reaches the window on top
do
    for _, top in ipairs({ dict, ai, confirm, note, centered }) do
        local m = manager(reader, overlay, top)
        fires_nothing(make_controller(m, overlay))
    end
    -- two layers: AI answer on top of a dictionary on top of the overlay
    fires_nothing(make_controller(manager(reader, overlay, dict, ai), overlay))
end

-- 3. on top: handlers run exactly as before (same args, same return values)
do
    local m = manager(reader, overlay)
    local c = make_controller(m, overlay)
    assert(c:onViselMoveNext() == true)
    assert(c:onViselFlash_X() == true)
    local a, b = c:onViselFlash_N()
    assert(a == "note-result" and b == 2, "return values pass through")
    assert(table.concat(c.calls, ",") == "next,delete,note")

    -- a toast over the overlay does not make it "covered"
    m = manager(reader, overlay, toast)
    c = make_controller(m, overlay)
    assert(c:onViselExtend() == true)
    assert(#c.calls == 1)
end

-- 4. the dialog closes: the overlay is on top again and works again
do
    local m = manager(reader, overlay, note)
    local c = make_controller(m, overlay)
    assert(c:onViselFlash_X() == false and #c.calls == 0, "typing in the note must not delete")
    table.remove(m._window_stack)               -- note dialog closed
    assert(c:onViselFlash_X() == true and c.calls[1] == "delete")
end

-- 5. no overlay open: opening keys etc. run unchanged, whatever is on the stack
do
    local c = make_controller(manager(reader, dict), nil)
    assert(c:onViselSpace() == true and c.calls[1] == "space")
end

-- 6. the extra `blocked` reason (confirming) still stands down on its own
do
    local c = make_controller(manager(reader, overlay), overlay)
    c.confirming = true
    assert(c:onViselMoveNext() == false and #c.calls == 0)
    c.confirming = false
    assert(c:onViselMoveNext() == true)
end

-- 7. overlay vanished from the stack without the controller noticing: cleaned
--    up through on_gone, and the handler then runs as if no overlay were open
do
    local m = manager(reader)                   -- overlay not on the stack
    local c = make_controller(m, overlay)
    assert(c:onViselSpace() == true)
    assert(c.gone == 1 and c.active_overlay == nil and c.calls[1] == "space")
end

-- 8. stack unreadable: behave as before the guard existed
do
    local c = make_controller({}, overlay)
    assert(c:onViselMoveNext() == true)
end

-- 9. non-key-event handlers and missing handlers are left alone; calls from
--    outside (kopad's provided functions call self:onViselMoveNext()) are guarded
do
    local m = manager(reader, overlay, dict)
    local c = make_controller(m, overlay)
    function c:onOther() return "x" end
    assert(c:onOther() == "x")
    local provided_move = function() return c:onViselMoveNext() end
    assert(provided_move() == false, "gamepad path is guarded too")
    TopGuard.guard_handlers(nil, {})                    -- tolerated
    TopGuard.guard_handlers({}, {})                     -- no key_events: tolerated
    TopGuard.guard_handlers({ key_events = { Foo = {} } }, {}) -- no handler: tolerated
end

print("topguard_test: ok")
