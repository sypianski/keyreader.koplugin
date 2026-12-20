--[[
TopGuard — "is my overlay still the window that owns the keyboard?"

Visel and hilite overlays are plain windows on UIManager's stack. Their key
handlers live in the reader's active_widgets, which UIManager reaches AFTER
the top window declined an event (sendEvent: top non-toast window first, then
its active_widgets, then the rest of the stack). So a dictionary popup, an AI
answer, a ConfirmBox or a note InputDialog opened from the overlay lets every
key it does not consume fall through to the overlay's handlers — typing in
the note field would move, extend or even delete the selection underneath.

The fix is one question asked at the top of every handler: is the overlay the
topmost NON-TOAST window of UIManager._window_stack? (Toasts are stacked above
everything and never stop events — see UIManager:sendEvent.) This is a stack
walk, not a class whitelist, so it also covers windows wrapped in a
CenterContainer and dialogs no whitelist knows about.

No KOReader requires at load time: the manager is injected (tests) or
resolved lazily, so tests/topguard_test.lua loads this under plain Lua.
]]

local TopGuard = {}

-- Set in tests (or by a host that wants a different manager); nil = the real
-- UIManager, required lazily.
TopGuard.manager = nil

local function resolve(manager)
    if manager then return manager end
    if TopGuard.manager then return TopGuard.manager end
    local ok, m = pcall(require, "ui/uimanager")
    if ok then return m end
    return nil
end

local function stack_of(manager)
    local m = resolve(manager)
    local stack = m and m._window_stack
    if type(stack) == "table" then return stack end
    return nil
end

-- The topmost window that is not a toast, or nil (empty / unreadable stack).
function TopGuard.top_widget(manager)
    local stack = stack_of(manager)
    if not stack then return nil end
    for i = #stack, 1, -1 do
        local win = stack[i]
        local w = type(win) == "table" and win.widget or nil
        if w and not w.toast then return w end
    end
    return nil
end

-- Where `widget` sits relative to the keyboard owner:
--   "top"     it is the topmost non-toast window
--   "covered" it is on the stack, but another non-toast window is above it
--   "gone"    it is not on the stack at all (closed behind the controller's back)
--   "unknown" the stack cannot be read — callers treat this as "top"
function TopGuard.state(widget, manager)
    local stack = stack_of(manager)
    if not stack or not widget then return "unknown" end
    local found = false
    for i = #stack, 1, -1 do
        local win = stack[i]
        local w = type(win) == "table" and win.widget or nil
        if w then
            if w == widget then
                return found and "covered" or "top"
            end
            if not w.toast then found = true end
        end
    end
    return "gone"
end

function TopGuard.is_covered(widget, manager)
    return TopGuard.state(widget, manager) == "covered"
end

-- Wrap every handler named in obj.key_events (`on<Name>`) so it returns false
-- — letting the event flow to the window on top — while the controller's
-- overlay is covered. opts:
--   overlay(self)     -> the overlay widget, or nil when none is open (then the
--                        handler runs unchanged: opening keys etc.)
--   blocked(self)     -> optional extra reason to stand down (e.g. `confirming`)
--   on_gone(self, ov) -> optional cleanup when the overlay vanished from the
--                        stack without the controller noticing; the handler
--                        then runs as if no overlay were open
--   manager           -> optional UIManager stand-in (tests)
-- Handlers reached some other way (kopad's provided functions call
-- self:onViselMoveNext() etc.) are covered too, because the wrapper replaces
-- the method on the instance.
function TopGuard.guard_handlers(obj, opts)
    if type(obj) ~= "table" or type(obj.key_events) ~= "table" then return end
    opts = opts or {}
    for name in pairs(obj.key_events) do
        local key = "on" .. name
        local handler = obj[key]
        if type(handler) == "function" then
            obj[key] = function(self, ...)
                local ov = opts.overlay and opts.overlay(self)
                if ov then
                    if opts.blocked and opts.blocked(self) then return false end
                    local st = TopGuard.state(ov, opts.manager)
                    if st == "covered" then return false end
                    if st == "gone" and opts.on_gone then
                        pcall(opts.on_gone, self, ov)
                    end
                end
                return handler(self, ...)
            end
        end
    end
end

return TopGuard
