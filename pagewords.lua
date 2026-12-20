--[[
Words of the current page without paginmapo's per-page cap.

paginmapo.collect_words stops after MAX_WORDS_PER_PAGE (400) words, so on a
dense page (small font, wide margins, two columns) the last words never reached
visel: no sentence, no flash candidate.  paginmapo is vendored and must stay
byte-identical, so this wrapper continues the scan itself: when the first
result is exactly at the cap it calls collect_words again on a thin proxy of
the document whose "top of the page" is the last word found, drops the words it
already has and appends the rest (a few rounds at most).

Pure Lua, no KOReader requires: the word source is passed in, so tests can use
a fake.  The result is a NEW table; the cached table paginmapo returns is
shared and read-only, so it is never mutated.
]]

local PageWords = {}

PageWords.CAP    = 400  -- paginmapo.MAX_WORDS_PER_PAGE (not exported there)
PageWords.ROUNDS = 4    -- extra rounds: at most (1 + ROUNDS) * CAP words

-- A document stand-in that reports `top_xp` as the top-of-view xpointer and
-- forwards everything else to the real document (re-binding self).
local function proxy_doc(doc, top_xp)
    return setmetatable({ getXPointer = function() return top_xp end }, {
        __index = function(_, k)
            local v = doc[k]
            if type(v) == "function" then
                return function(_, ...) return v(doc, ...) end
            end
            return v
        end,
    })
end

-- word_source: table with collect_words(doc, screen_h) (paginmapo's WordSource).
-- Returns the page's words; `truncated` is true when the extra rounds ran out
-- while the page still seemed to continue.
function PageWords.collect(word_source, doc, screen_h, cap, rounds)
    cap, rounds = cap or PageWords.CAP, rounds or PageWords.ROUNDS
    local words = word_source.collect_words(doc, screen_h)
    if type(words) ~= "table" or #words < cap then return words, false end

    local merged, seen = {}, {}
    for i, w in ipairs(words) do merged[i] = w; seen[w.xp0] = true end

    for _ = 1, rounds do
        local last = merged[#merged]
        if not last or not last.next_xp0 then return merged, false end
        if last.sbox and last.sbox.y > screen_h then return merged, false end
        local ok, tail = pcall(word_source.collect_words, proxy_doc(doc, last.xp0), screen_h)
        if not ok or type(tail) ~= "table" then return merged, false end
        local added = 0
        for _, w in ipairs(tail) do
            if not seen[w.xp0] then
                seen[w.xp0] = true
                merged[#merged + 1] = w
                added = added + 1
            end
        end
        if added == 0 then return merged, false end
        if #tail < cap then return merged, false end
    end
    return merged, true
end

return PageWords
