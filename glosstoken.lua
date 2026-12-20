--[[
GlossToken — generation tokens for the visel "V" (Vortuyo gloss) lookup.

The lookup answers later, from a scheduled task. By then the user may have
started another flash, moved the selection, pressed Esc or closed the
overlay, and the late callback must not paint "saved" / stop the dots for a
selection that is no longer on screen. Every lookup therefore carries a token
{ gen, key } taken from a counter on the owner (the overlay); anything that
invalidates a pending lookup bumps the counter.

check() answers what a late callback should do:
  "current" same generation, same selection  -> apply the result
  "moved"   same generation, selection moved -> only stop the waiting state
  "stale"   superseded, cancelled or closed  -> ignore completely

No KOReader requires, so tests/gloss_token_test.lua loads it under plain Lua.
The token table is also what vortpaf's cancelLookup receives, so it keeps the
`cancelled` field the overlay always used.
]]

local GlossToken = {}

-- Start a lookup for the selection identified by `key` (any comparable
-- value, e.g. the lo/hi xpointers joined). Supersedes every earlier token of
-- this owner and returns the new one.
function GlossToken.begin(owner, key)
    owner._gloss_gen = (owner._gloss_gen or 0) + 1
    return { gen = owner._gloss_gen, key = key, cancelled = false }
end

-- Drop every pending lookup of this owner (new flash, Esc, selection reset).
function GlossToken.invalidate(owner)
    owner._gloss_gen = (owner._gloss_gen or 0) + 1
end

-- The owner is going away (overlay closed): nothing may be applied any more.
function GlossToken.close(owner)
    owner._gloss_closed = true
    GlossToken.invalidate(owner)
end

-- What a late answer carrying `token` should do now; `key_now` identifies the
-- current selection (nil = do not compare selections).
function GlossToken.check(owner, token, key_now)
    if type(token) ~= "table" or token.cancelled then return "stale" end
    if owner._gloss_closed or token.gen ~= owner._gloss_gen then return "stale" end
    if key_now ~= nil and token.key ~= key_now then return "moved" end
    return "current"
end

-- Wrap the lookup callback so it only runs when it still applies.
-- on = { current = fn(...), moved = fn(...) (optional) }; key_fn() returns the
-- selection key right now. A stale answer is dropped without calling anything.
function GlossToken.guard(owner, token, key_fn, on)
    return function(...)
        local st = GlossToken.check(owner, token, key_fn and key_fn() or nil)
        local fn = on[st]
        if fn then return fn(...) end
    end
end

return GlossToken
