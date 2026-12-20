-- aictx.lua: cutting the sentence that contains a word out of page text,
-- and the surrounding-text helper. Pure Lua, KOReader not needed.
package.path = "./?.lua;" .. package.path
local AiCtx = require("aictx")

local function swd(text, word, opts) return AiCtx.sentence_with_word(text, word, opts) end

-- 1. plain sentences, word in the middle
do
    local t = "It was a dark night. The wolf crossed the river slowly. Nobody saw it."
    assert(swd(t, "river") == "The wolf crossed the river slowly.", swd(t, "river"))
    assert(swd(t, "RIVER") == "The wolf crossed the river slowly.", "case-insensitive")
end

-- 2. word at the very start and the very end of the text
do
    local t = "Wolves howl. The night is long and cold"
    assert(swd(t, "wolves") == "Wolves howl.", swd(t, "wolves"))
    assert(swd(t, "cold") == "The night is long and cold", swd(t, "cold"))
    assert(swd("Hello", "hello") == "Hello")
end

-- 3. word missing from the text, empty inputs, whole-word matching
do
    assert(swd("The wolf runs.", "bear") == nil)
    assert(swd("The wolf runs.", "") == nil)
    assert(swd("The wolf runs.", "   ") == nil)
    assert(swd(nil, "wolf") == nil)
    assert(swd("The wolf runs.", nil) == nil)
    assert(swd("A catalog of cats. The cat sleeps.", "cat") == "The cat sleeps.",
        "must not match inside catalog / cats")
end

-- 4. periods in abbreviations and initials do not end the sentence
do
    local t = "He met Dr. Smith at the station. They left."
    assert(swd(t, "station") == "He met Dr. Smith at the station.", swd(t, "station"))
    assert(swd(t, "Smith") == "He met Dr. Smith at the station.", swd(t, "Smith"))
    local u = "The M.I.T. library opened. Everyone came."
    assert(swd(u, "library") == "The M.I.T. library opened.", swd(u, "library"))
    local v = "Bring apples, e.g. green ones, to J. Kowalski. Then go."
    assert(swd(v, "green") == "Bring apples, e.g. green ones, to J. Kowalski.", swd(v, "green"))
    assert(swd(v, "go") == "Then go.")
    local w = "Zob. rozdz. Pierwszy. Potem drugi, np. tak. Koniec."
    assert(swd(w, "drugi") == "Potem drugi, np. tak.", swd(w, "drugi"))
    -- decimals never split
    assert(swd("Pi is 3.14 roughly. Next.", "roughly") == "Pi is 3.14 roughly.")
end

-- 5. quotes and ?! endings
do
    local t = 'She said, "Where is the wolf?" Nobody answered. "Run!" he cried.'
    assert(swd(t, "wolf") == 'She said, "Where is the wolf?"', swd(t, "wolf"))
    assert(swd(t, "Nobody") == "Nobody answered.", swd(t, "Nobody"))
    assert(swd(t, "Run") == '"Run!" he cried.', swd(t, "Run"))
    -- a lowercase dialogue tag after ?! stays with the quote
    local u = '"Really?" he asked quietly. The end.'
    assert(swd(u, "quietly") == '"Really?" he asked quietly.', swd(u, "quietly"))
    -- typographic quotes
    local v = "\u{201C}Come here.\u{201D} \u{201C}Why?\u{201D} she asked."
    assert(swd(v, "Why") == "\u{201C}Why?\u{201D} she asked.", swd(v, "Why"))
end

-- 6. newlines end a sentence (paragraph break); whitespace is collapsed
do
    local t = "First paragraph ends here\nSecond   paragraph\twith   gaps."
    assert(swd(t, "gaps") == "Second paragraph with gaps.", swd(t, "gaps"))
    assert(swd(t, "first") == "First paragraph ends here")
end

-- 7. non-ASCII text, custom lowercase, uppercase detection after a period
do
    local t = "Zażółć gęślą jaźń. Łódź jest dużym miastem. Ala ma kota."
    local lower = function(s) return (s:gsub("Ł", "ł"):gsub("Z", "z"):lower()) end
    assert(swd(t, "Łódź", { lower = lower }) == "Łódź jest dużym miastem.", swd(t, "Łódź", { lower = lower }))
    assert(swd(t, "miastem") == "Łódź jest dużym miastem.", swd(t, "miastem"))
    -- a lowercase function that changes the byte length falls back safely
    local bad = function(s) return s .. "x" end
    assert(swd("Hello world. Bye.", "world", { lower = bad }) == "Hello world.")
    -- word with a non-ASCII neighbour is not matched as a part of a longer word
    assert(swd("Jaźń jest. Ja idę.", "ja") == "Ja idę.", swd("Jaźń jest. Ja idę.", "ja"))
end

-- 8. length cap: cut around the word, "…" marks the cuts, never more than max_len
do
    local long = ("alpha "):rep(100) .. "TARGET" .. (" omega"):rep(100) .. "."
    local r = swd(long, "target", { max_len = 60 })
    assert(r and r:find("TARGET", 1, true), "word kept")
    assert(AiCtx.cp_len(r) <= 60 + 2, "length " .. AiCtx.cp_len(r))
    assert(r:sub(1, 3) == "…" and r:sub(-3) == "…", "cuts marked: " .. r)
    -- default cap
    local d = swd(long, "target")
    assert(AiCtx.cp_len(d) <= AiCtx.SENTENCE_LIMIT + 2)
    -- cut must not split a multi-byte char
    local pl = ("żółć "):rep(80) .. "cel " .. ("łąka "):rep(80)
    local c = swd(pl, "cel", { max_len = 31 })
    assert(c and c:find("cel", 1, true))
    assert(utf8.len(c), "valid UTF-8 after the cut")
    -- a short sentence is left whole
    assert(swd("Short one.", "short", { max_len = 60 }) == "Short one.")
end

-- 9. head / tail are codepoint-safe
do
    assert(AiCtx.head("żółw", 2) == "żó")
    assert(AiCtx.tail("żółw", 2) == "łw")
    assert(select(2, AiCtx.head("abc", 5)) == false)
    assert(select(2, AiCtx.head("abcdef", 3)) == true)
    assert(select(2, AiCtx.tail("abcdef", 3)) == true)
end

-- 10. sentences(): ranges are trimmed and cover the right text
do
    local t = "One two.  Three four!\nFive."
    local s = AiCtx.sentences(t)
    assert(#s == 3, #s)
    assert(t:sub(s[1].s, s[1].e) == "One two.")
    assert(t:sub(s[2].s, s[2].e) == "Three four!")
    assert(t:sub(s[3].s, s[3].e) == "Five.")
    assert(#AiCtx.sentences("") == 0 and #AiCtx.sentences(nil) == 0)
end

-- 11. surrounding(): neighbouring sentences, limit, selection not on the page
do
    local page = "Sentence one is here. Sentence two follows it. The chosen part is exactly this. "
        .. "Sentence four comes after. Sentence five ends it."
    local ctx = AiCtx.surrounding(page, "The chosen part is exactly this.", 600)
    assert(ctx.before == "Sentence one is here. Sentence two follows it.", ctx.before)
    assert(ctx.after == "Sentence four comes after. Sentence five ends it.", ctx.after)
    assert(not (ctx.before .. ctx.after):find("chosen"), "selection itself is not repeated")
    -- tight limit: nearest sentences first, never more than the limit
    local small = AiCtx.surrounding(page, "The chosen part is exactly this.", 100)
    assert(AiCtx.cp_len(small.before) + AiCtx.cp_len(small.after) <= 100)
    assert(small.before:find("two follows", 1, true) and small.after:find("four comes", 1, true))
    -- selection inside a sentence: the rest of that sentence is context
    local mid = AiCtx.surrounding("Alpha beta gamma delta. Next one.", "beta gamma", 600)
    assert(mid.before == "Alpha" and mid.after == "delta. Next one.", mid.before .. "|" .. mid.after)
    -- whitespace differences between selection and page text do not matter
    assert(AiCtx.surrounding("A b\n\n  c   d. E f.", "c d.", 600))
    -- not found / empty
    assert(AiCtx.surrounding(page, "absent words", 600) == nil)
    assert(AiCtx.surrounding(page, "", 600) == nil)
    assert(AiCtx.surrounding(nil, "x", 600) == nil)
    assert(AiCtx.surrounding(page, "The chosen part is exactly this.", 0) == nil)
    -- a very long neighbour is clipped, not dropped
    local big = ("word "):rep(300) .. "Pick me. " .. ("more "):rep(300)
    local c = AiCtx.surrounding(big, "Pick me.", 600)
    assert(AiCtx.cp_len(c.before) <= 300 and AiCtx.cp_len(c.after) <= 300)
    assert(c.before:sub(1, 3) == "…" and c.after:sub(-3) == "…")
end

-- 12. page_text(): walks back past a straddling last word, tolerates failure
do
    local seen
    local doc = { getTextFromXPointers = function(_, a, b) seen = { a, b }; return "text" end }
    local raw = {
        { xp0 = "a0", xp1 = "a1", sbox = { y = 10, h = 20 } },
        { xp0 = "b0", xp1 = "b1", sbox = { y = 100, h = 20 } },
        { xp0 = "c0", xp1 = "c1", sbox = { y = 590, h = 20 } },  -- straddles 600
    }
    assert(AiCtx.page_text(doc, raw, 600) == "text")
    assert(seen[1] == "a0" and seen[2] == "b1", "ended at the last fully visible word")
    assert(AiCtx.page_text(doc, {}, 600) == nil)
    assert(AiCtx.page_text(nil, raw, 600) == nil)
    local bad = { getTextFromXPointers = function() error("boom") end }
    assert(AiCtx.page_text(bad, raw, 600) == nil)
end

-- 13. context_text(): sentence when it reads, otherwise the guarded page text;
--     never asks for a range ending in a word that straddles the page bottom
do
    local calls = {}
    local doc = { getTextFromXPointers = function(_, a, b)
        table.insert(calls, { a, b })
        if a == "s0" then return "Just the sentence." end
        return "page text"
    end }
    local raw = {
        { xp0 = "a0", xp1 = "a1", sbox = { y = 10, h = 20 } },
        { xp0 = "c0", xp1 = "c1", sbox = { y = 590, h = 20 } },  -- straddles 600
    }
    assert(AiCtx.context_text(doc, { xp0 = "s0", xp1 = "s1" }, raw, 600) == "Just the sentence.")
    calls = {}
    assert(AiCtx.context_text(doc, nil, raw, 600) == "page text")
    assert(#calls == 1 and calls[1][1] == "a0" and calls[1][2] == "a1", "page fallback stops before the straddling word")
    local failing = { getTextFromXPointers = function(_, a) if a == "s0" then error("boom") end return "page text" end }
    assert(AiCtx.context_text(failing, { xp0 = "s0", xp1 = "s1" }, raw, 600) == "page text")
    assert(AiCtx.context_text(doc, nil, {}, 600) == nil)
end

print("aictx_test: ok")
