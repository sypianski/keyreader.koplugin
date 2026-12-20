-- glosstoken.lua: a late Vortuyo gloss answer is ignored after the selection
-- changed, the lookup was cancelled or the overlay closed. Pure Lua; the
-- "overlay" is a stand-in with the same state the real one keeps.
package.path = "./?.lua;" .. package.path
local GlossToken = require("glosstoken")

-- Minimal overlay: selection key, loading flag, resolved marker, refresh count.
local function make_overlay()
    local ov = { sel = "a|b", loading = false, saved = nil, refreshes = 0, stopped = 0 }
    function ov:key() return self.sel end
    function ov:stop() self.loading = false; self.stopped = self.stopped + 1 end
    function ov:refresh() self.refreshes = self.refreshes + 1 end
    return ov
end

-- Starts a lookup the way overlay._do_vortuyo does and returns the answer
-- callback the vortuyo plugin would call later.
local function start_lookup(ov)
    ov.loading = true
    local token = GlossToken.begin(ov, ov:key())
    local answer = GlossToken.guard(ov, token, function() return ov:key() end, {
        current = function(gloss)
            ov:stop()
            if gloss and gloss ~= "" then ov.saved = gloss end
            ov:refresh()
        end,
        moved = function() ov:stop(); ov:refresh() end,
    })
    return token, answer
end

-- 1. answer arrives while nothing changed: applied
do
    local ov = make_overlay()
    local token, answer = start_lookup(ov)
    assert(GlossToken.check(ov, token, ov:key()) == "current")
    answer("meaning")
    assert(ov.saved == "meaning" and not ov.loading and ov.refreshes == 1)
end

-- 2. new flash / reset before the answer: ignored (nothing touched)
do
    local ov = make_overlay()
    local _, answer = start_lookup(ov)
    GlossToken.invalidate(ov)               -- overlay._gloss_reset()
    ov.loading = false
    answer("old meaning")
    assert(ov.saved == nil and ov.refreshes == 0 and ov.stopped == 0, "stale answer must do nothing")
end

-- 3. a newer lookup supersedes the older one; only the newer answer counts,
--    in either arrival order
do
    local ov = make_overlay()
    local _, first = start_lookup(ov)
    ov.sel = "c|d"
    local _, second = start_lookup(ov)
    first("old")
    assert(ov.saved == nil and ov.refreshes == 0, "first answer superseded")
    second("new")
    assert(ov.saved == "new" and ov.refreshes == 1)

    local ov2 = make_overlay()
    local _, a = start_lookup(ov2)
    local _, b = start_lookup(ov2)
    b("B"); a("A")
    assert(ov2.saved == "B", "late older answer must not overwrite")
end

-- 4. overlay closed: ignored, even if the answer is the current generation
do
    local ov = make_overlay()
    local _, answer = start_lookup(ov)
    GlossToken.close(ov)                    -- overlay._will_dismiss()
    answer("meaning")
    assert(ov.saved == nil and ov.refreshes == 0)
    -- and a token begun after close is still dead
    local ov2 = make_overlay()
    GlossToken.close(ov2)
    local t = GlossToken.begin(ov2, "k")
    assert(GlossToken.check(ov2, t, "k") == "stale")
end

-- 5. cancelled lookup (Esc: vortuyo marks token.cancelled): ignored
do
    local ov = make_overlay()
    local token, answer = start_lookup(ov)
    token.cancelled = true
    answer("meaning")
    assert(ov.saved == nil and ov.refreshes == 0)
end

-- 6. selection moved but same generation: waiting stops, result not shown
do
    local ov = make_overlay()
    local token, answer = start_lookup(ov)
    ov.sel = "x|y"
    assert(GlossToken.check(ov, token, ov:key()) == "moved")
    answer("meaning")
    assert(ov.saved == nil and not ov.loading and ov.refreshes == 1)
end

-- 7. no selection key given: only generation / cancel / close matter
do
    local ov = make_overlay()
    local token = GlossToken.begin(ov, "k")
    assert(GlossToken.check(ov, token) == "current")
    assert(GlossToken.check(ov, nil) == "stale")
    assert(GlossToken.check(ov, "junk") == "stale")
end

-- 8. missing handler for a state is tolerated; return value passes through
do
    local ov = make_overlay()
    local token = GlossToken.begin(ov, "k")
    local cb = GlossToken.guard(ov, token, nil, { current = function(x) return x * 2 end })
    assert(cb(21) == 42)
    ov.sel = "z"
    local cb2 = GlossToken.guard(ov, token, function() return "other" end, { current = function() error("no") end })
    assert(cb2() == nil, "moved without a handler does nothing")
end

print("gloss_token_test: ok")
