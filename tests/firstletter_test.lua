-- firstletter.lua: UTF-8 aware first-letter / prefix matching. Pure Lua.
package.path = "./?.lua;" .. package.path
local F = require("firstletter")

local function eq(a, b, msg) assert(a == b, (msg or "") .. ": got " .. tostring(a) .. " expected " .. tostring(b)) end

-- chars
local cs = F.chars("aé中x")
eq(#cs, 4, "chars count"); eq(cs[2], "é"); eq(cs[3], "中")
eq(#F.chars(""), 0)

-- ASCII behaves as before (case-insensitive prefix)
assert(F.prefix_match("The", "th"))
assert(F.prefix_match("the", "T"))
assert(not F.prefix_match("the", "ta"))
assert(not F.prefix_match("the", ""))
assert(not F.prefix_match("t", "th"))

-- Polish
assert(F.prefix_match("łódź", "l"), "ł -> l")
assert(F.prefix_match("łódź", "ł"))
assert(F.prefix_match("Łódź", "ło"))
assert(F.prefix_match("źdźbło", "z"))
assert(F.prefix_match("żółć", "zo"))
assert(F.prefix_match("ąb", "a") and F.prefix_match("ęb", "e") and F.prefix_match("ćma", "c"))
assert(F.prefix_match("ńa", "n") and F.prefix_match("śa", "s") and F.prefix_match("ó", "o"))
-- French
assert(F.prefix_match("éléphant", "e") and F.prefix_match("éléphant", "ele"))
assert(F.prefix_match("Œuvre", "o") and F.prefix_match("çà", "c") and F.prefix_match("île", "i"))
assert(F.prefix_match("où", "ou"))
-- German
assert(F.prefix_match("Über", "u") and F.prefix_match("über", "Ü"))
assert(F.prefix_match("Ärger", "a") and F.prefix_match("öl", "o") and F.prefix_match("ßa", "s"))
-- Italian / Spanish / Portuguese
assert(F.prefix_match("è", "e") and F.prefix_match("ñandú", "n") and F.prefix_match("ñandú", "nan"))
assert(F.prefix_match("ação", "a") and F.prefix_match("Íñigo", "i"))
-- Turkish / Czech / Nordic / Romanian / Hungarian
assert(F.prefix_match("İstanbul", "i") and F.prefix_match("ışık", "i"))
assert(F.prefix_match("şeker", "s") and F.prefix_match("ğa", "g"))
assert(F.prefix_match("čaj", "c") and F.prefix_match("řeka", "r") and F.prefix_match("žába", "z"))
assert(F.prefix_match("Åre", "a") and F.prefix_match("øl", "o") and F.prefix_match("đa", "d"))
assert(F.prefix_match("țară", "t") and F.prefix_match("őr", "o") and F.prefix_match("ű", "u"))
-- typed accented letter also finds the plain base (optional diacritics)
assert(F.prefix_match("elephant", "é"))
assert(F.prefix_match("eléphant", "elé") and F.prefix_match("elephant", "elé"))
-- without folding only case is dropped
assert(not F.prefix_match("elephant", "é", false))
assert(F.prefix_match("Élan", "é", false) and not F.prefix_match("elan", "é", false))
assert(F.prefix_match("Łódź", "ł", false))
assert(not F.prefix_match("lodz", "ł", false))

-- Greek / Cyrillic: exact character, case dropped, accents kept
assert(F.prefix_match("λόγος", "λ") and F.prefix_match("Λόγος", "λ") and F.prefix_match("λόγος", "Λ"))
assert(not F.prefix_match("λόγος", "α"))
assert(not F.prefix_match("άνθρωπος", "α"), "Greek accent is not stripped")
assert(F.prefix_match("άνθρωπος", "ά"))
assert(F.prefix_match("Αθήνα", "α"))
assert(F.prefix_match("σοφός", "ς") and F.prefix_match("ος", "ο"))
assert(F.prefix_match("Привет", "п") and F.prefix_match("привет", "П") and F.prefix_match("Ёж", "ё"))
assert(not F.prefix_match("привет", "p"), "no Latin look-alike matching")
-- Arabic / Hebrew / CJK: exact first character
assert(F.prefix_match("كتاب", "ك") and not F.prefix_match("كتاب", "ت"))
assert(F.prefix_match("كتاب", "كت"))
assert(F.prefix_match("שלום", "ש") and F.prefix_match("中文", "中"))
assert(not F.prefix_match("中文", "文"))

-- first()
eq(F.first("Éa"), "e"); eq(F.first("Λ"), "λ"); eq(F.first(""), ""); eq(F.first("كتاب"), "ك")

-- drop_last handles multi-byte characters
eq(F.drop_last("abé"), "ab"); eq(F.drop_last("é"), ""); eq(F.drop_last(""), ""); eq(F.drop_last("中文"), "中")

-- grace: keystrokes that continue the resolved word are absorbed
do
    local grace = F.norm("Łódź")          -- "lodz"
    local len = F.grace_step(grace, 1, "o")   -- 1 char ("ł") already typed
    eq(len, 2)
    len = F.grace_step(grace, len, "ó")        -- accented keystroke continues "o"? grace has "d" next
    eq(len, nil, "wrong continuation")
    len = F.grace_step(grace, 2, "d"); eq(len, 3)
    eq(F.grace_step(grace, 3, "ź"), 4, "accented letter absorbed via fold")
    eq(F.grace_step(grace, 4, "x"), nil, "past the end")
    local g2 = F.norm("λόγος")
    eq(F.grace_step(g2, #F.norm("λ"), "ό"), #F.norm("λό"))
end

assert(F.has_non_ascii("é") and not F.has_non_ascii("abc") and not F.has_non_ascii(""))
print("firstletter_test: ok")
