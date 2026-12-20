-- pagewords.lua (page word list beyond the 400 cap) and boxrefresh.lua. Pure Lua.
package.path = "./?.lua;" .. package.path
local PageWords = require("pagewords")
local BoxRefresh = require("boxrefresh")

-- Fake document: N words "w1".."wN"; xpointer = word index as string.
local function fake_doc(n)
    local doc = { n = n }
    function doc:getXPointer() return "1" end
    function doc:getCurrentPos() return 0 end
    return doc
end

-- Fake WordSource.collect_words: walks the words from doc:getXPointer(), cap 3
-- (like paginmapo, "getNextVisibleWordStart" of a word start returns that word).
local function fake_source(cap)
    local calls = 0
    local src = { calls = function() return calls end }
    function src.collect_words(doc, screen_h)
        calls = calls + 1
        local start = tonumber(doc:getXPointer())
        local out = {}
        for i = start, math.min(doc.n, start + cap - 1) do
            out[#out + 1] = { text = "w" .. i, xp0 = tostring(i),
                              next_xp0 = (i < doc.n) and tostring(i + 1) or nil,
                              sbox = { x = 0, y = i, w = 10, h = 5 } }
        end
        return out
    end
    return src
end

-- Under the cap: the source's own table is returned untouched, one call.
do
    local src = fake_source(3)
    local words, trunc = PageWords.collect(src, fake_doc(2), 1000, 3, 4)
    assert(#words == 2 and not trunc and src.calls() == 1)
end

-- Over the cap: every word of the page is collected, in order, no duplicates.
do
    local src = fake_source(3)
    local words, trunc = PageWords.collect(src, fake_doc(8), 1000, 3, 4)
    assert(#words == 8 and not trunc, "got " .. #words)
    for i, w in ipairs(words) do assert(w.xp0 == tostring(i), "order at " .. i) end
end

-- Exactly the cap and nothing more: stops after one extra call, no duplicates.
do
    local src = fake_source(3)
    local words = PageWords.collect(src, fake_doc(3), 1000, 3, 4)
    assert(#words == 3 and src.calls() <= 2)
end

-- Round limit: reports truncation instead of looping forever.
do
    local src = fake_source(3)
    local words, trunc = PageWords.collect(src, fake_doc(100), 1000, 3, 2)
    assert(#words == 3 + 2 * 2 and trunc, "got " .. #words)
end

-- Words below the screen end the scan (the last word is already off-page).
do
    local src = fake_source(3)
    local words = PageWords.collect(src, fake_doc(50), 4, 3, 4)  -- sbox.y == word index
    assert(#words == 3 or #words <= 6, "scan stops near the bottom: " .. #words)
end

-- A failing continuation keeps what was already collected.
do
    local src = fake_source(3)
    local first = true
    local real = src.collect_words
    src.collect_words = function(doc, h)
        if first then first = false; return real(doc, h) end
        error("boom")
    end
    local words = PageWords.collect(src, fake_doc(10), 1000, 3, 4)
    assert(#words == 3)
end

-- The shared (cached) table is never mutated.
do
    local src = fake_source(3)
    local shared = src.collect_words(fake_doc(8), 1000)
    local fixed = { collect_words = function() return shared end }
    local before = #shared
    local words = PageWords.collect(fixed, fake_doc(8), 1000, 3, 4)
    assert(#shared == before and words ~= shared)
end

-- BoxRefresh: stale boxes are replaced; off-screen items lose their box.
do
    local boxes_for = { a = { x = 5, y = 50, w = 20, h = 10 }, b = { x = 5, y = -40, w = 20, h = 10 } }
    local doc = { getScreenBoxesFromPositions = function(_, xp0)
        local b = boxes_for[xp0]
        return b and { b } or {}
    end }
    local sents = {
        { xp0 = "a", xp1 = "a2", sbox = { x = 0, y = 900, w = 1, h = 1 },
          word_list = { { xp0 = "a", xp1 = "a2", sbox = { x = 0, y = 900, w = 1, h = 1 } },
                        { xp0 = "zz", xp1 = "zz2", sbox = { x = 0, y = 900, w = 1, h = 1 } } } },
        { xp0 = "b", xp1 = "b2", sbox = { x = 0, y = 100, w = 1, h = 1 },
          word_list = { { xp0 = "b", xp1 = "b2", sbox = { x = 0, y = 100, w = 1, h = 1 } } } },
    }
    BoxRefresh.refresh(doc, sents, 800)
    assert(sents[1].sbox.y == 50 and sents[1].word_list[1].sbox.y == 50, "moved to the new page")
    assert(sents[1].word_list[2].sbox == nil, "word without a box")
    assert(sents[2].sbox == nil and sents[2].word_list[1].sbox == nil, "box above the screen dropped")
    -- a failing document leaves nil boxes, no error
    local bad = { getScreenBoxesFromPositions = function() error("x") end }
    BoxRefresh.refresh(bad, sents, 800)
    assert(sents[1].sbox == nil)
    -- plain words
    local ws = { { xp0 = "a", xp1 = "a2" } }
    BoxRefresh.refresh(doc, ws, 800)
    assert(ws[1].sbox.y == 50)
end
print("pagewords_test: ok")
