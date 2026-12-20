-- safewrap.lua: a throwing replacement falls back to the original for good,
-- with exactly one log line. Stand-in for ReaderView.
package.path = "./?.lua;" .. package.path
local SafeWrap = require("safewrap")

local function new_view()
    local v = { orig_calls = 0, copy_calls = 0, fail = false, warns = {} }
    function v:drawXPointerSavedHighlight(bb, x, y)
        self.orig_calls = self.orig_calls + 1
        return "orig-colorful"
    end
    return v
end
local logger = function(v)
    return { warn = function(m) v.warns[#v.warns + 1] = m end }
end

-- 1. healthy replacement is used and returns its values
do
    local v = new_view()
    local ok = SafeWrap.install(v, "drawXPointerSavedHighlight", function(self, bb, x, y)
        self.copy_calls = self.copy_calls + 1
        return "copy-colorful", 2
    end, { log = logger(v) })
    assert(ok)
    local a, b = v:drawXPointerSavedHighlight("bb", 1, 2)
    assert(a == "copy-colorful" and b == 2)
    assert(v.copy_calls == 1 and v.orig_calls == 0 and #v.warns == 0)
    assert(type(v._kr_orig_drawXPointerSavedHighlight) == "function")
end

-- 2. exception in the copy -> original is called, log once, and every later
--    call goes straight to the original
do
    local v = new_view()
    SafeWrap.install(v, "drawXPointerSavedHighlight", function(self)
        self.copy_calls = self.copy_calls + 1
        error("attempt to index a nil value (field 'annotation')")
    end, { log = logger(v) })
    local r = v:drawXPointerSavedHighlight("bb", 0, 0)
    assert(r == "orig-colorful", "fell back on first failure")
    assert(v.copy_calls == 1 and v.orig_calls == 1)
    assert(#v.warns == 1 and v.warns[1]:find("falling back"), "logged once")
    for _ = 1, 3 do assert(v:drawXPointerSavedHighlight("bb", 0, 0) == "orig-colorful") end
    assert(v.copy_calls == 1, "copy never called again")
    assert(v.orig_calls == 4)
    assert(#v.warns == 1, "log only once")
end

-- 3. guard() directly: failed() reports the latch; on_fail called with the error
do
    local seen
    local g, failed = SafeWrap.guard(function() return "o" end, function() error("boom") end,
        { on_fail = function(e) seen = e end })
    assert(not failed())
    assert(g() == "o")
    assert(failed() and tostring(seen):find("boom"))
end

-- 4. missing function: install refuses, nothing replaced
do
    local obj = {}
    assert(SafeWrap.install(obj, "nope", function() end) == false)
    assert(obj.nope == nil)
end

-- logged: results pass through, the error is logged once with the place
do
    local SW = require("safewrap")
    local lines = {}
    local log = { warn = function(m) table.insert(lines, m) end }
    local ok, a, b = SW.logged(log, "here", pcall(function() return 1, 2 end))
    assert(ok == true and a == 1 and b == 2 and #lines == 0)
    local ok2, err = SW.logged(log, "there", pcall(function() error("boom", 0) end))
    assert(ok2 == false and err == "boom")
    assert(#lines == 1 and lines[1]:find("there failed: boom", 1, true), lines[1])
    assert(SW.logged(nil, "x", false, "e") == false)   -- no logger: tolerated
end

print("safewrap_test: ok")
