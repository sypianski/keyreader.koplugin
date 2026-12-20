-- fuzzy.lua: the fuzzy-match scoring of the command palette and the word
-- picker. Pure Lua.
package.path = "./?.lua;" .. package.path
local F = require("fuzzy")

-- subseq: all query bytes in order, else 0
assert(F.subseq("abc", "xaxbxc") > 0)
assert(F.subseq("abc", "acb") == 0)
assert(F.subseq("abc", "ab") == 0)
-- tight run beats scattered; match at start beats match later
assert(F.subseq("abc", "abcxx") > F.subseq("abc", "axbxc"))
assert(F.subseq("ab", "abx") > F.subseq("ab", "xab"))
-- never below 1 for a match
assert(F.subseq("ae", "a" .. string.rep("x", 100) .. "e") == 1)

-- token: substring beats subsequence; prefix beats inner substring
assert(F.token("tab", "table of contents") == 1500 + 30)
assert(F.token("of", "table of contents") == 1000 - 7 + 20)
assert(F.token("toc", "table of contents") < 1000)
assert(F.token("toc", "table of contents") > 0)
assert(F.token("zzz", "table of contents") == 0)
assert(F.token("a", "") == 0)

-- item: AND over tokens; English fallback weighted
assert(F.item({ "tab", "con" }, "table of contents", nil, 0.5) == (1500 + 30) + (1000 - 10 + 30))
assert(F.item({ "tab", "zzz" }, "table of contents", nil, 0.5) == 0)
-- translated target misses, English hits at half weight
assert(F.item({ "font" }, "czcionka", "font size", 0.5) == math.floor((1500 + 40) * 0.5))
-- same English and translated target: English not counted twice
assert(F.item({ "font" }, "font", "font", 0.5) == 1500 + 40)
assert(F.item({}, "x", nil, 0.5) == 0)

-- word: empty query keeps all, exact match wins, then prefix, substring, subseq
assert(F.word("", "anything") == 1)
assert(F.word("the", "the") == 2000)
assert(F.word("the", "there") == 1500 + 30)
assert(F.word("her", "there") == 1000 - 2 + 30)
assert(F.word("tre", "there") > 0 and F.word("tre", "there") < 1000)
assert(F.word("xyz", "there") == 0)
-- ordering used by the picker
local words = { "other", "the", "there", "tether" }
table.sort(words, function(a, b) return F.word("the", a) > F.word("the", b) end)
assert(words[1] == "the" and words[2] == "there", table.concat(words, ","))

print("fuzzy_test: ok")
