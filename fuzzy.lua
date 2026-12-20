--[[
Fuzzy — the fuzzy-match scoring shared by the command palette (palette.lua)
and the word picker (wordsearch.lua). Pure Lua, no KOReader requires, so
tests/fuzzy_test.lua loads it under plain Lua.

Scores a lowercase query against a lowercase target (bytes, not code
points): substring hits beat subsequence hits; matches at the start beat
matches in the middle; tight runs beat scattered ones. 0 = no match.
]]

local Fuzzy = {}

-- Subsequence score: every query byte must appear in order in the target.
function Fuzzy.subseq(q, target)
    local ti, qi = 1, 1
    local tl, ql = #target, #q
    local first, last = nil, 0
    local consecutive, score = 0, 0
    while qi <= ql and ti <= tl do
        if target:byte(ti) == q:byte(qi) then
            if not first then first = ti end
            if ti == last + 1 then
                consecutive = consecutive + 1
                score = score + 4 + consecutive
            else
                consecutive = 1
                score = score + 1
            end
            last = ti
            qi = qi + 1
        end
        ti = ti + 1
    end
    if qi <= ql then return 0 end  -- not all query chars matched
    if first == 1 then score = score + 8 end
    score = score - (last - first - ql + 1)
    return math.max(score, 1)
end

-- Substring bonus (start of target best, further in = less), else subseq.
local function substring_or_subseq(q, target)
    local s = target:find(q, 1, true)
    if s then
        return (s == 1 and 1500 or (1000 - math.min(s, 800))) + #q * 10
    end
    return Fuzzy.subseq(q, target)
end

-- One query token against one target (palette). Empty target = no match.
function Fuzzy.token(token, target)
    if target == "" then return 0 end
    return substring_or_subseq(token, target)
end

-- Palette item: every token must match (AND), either the translated target
-- or, at `english_weight`, the English one. Returns the summed score or 0.
function Fuzzy.item(tokens, target_translated, target_english, english_weight)
    local total = 0
    for _, t in ipairs(tokens) do
        local s_tr = Fuzzy.token(t, target_translated)
        local s_en = 0
        if target_english and target_english ~= target_translated then
            s_en = math.floor(Fuzzy.token(t, target_english) * english_weight)
        end
        local s = math.max(s_tr, s_en)
        if s == 0 then return 0 end  -- AND semantics: every token must match
        total = total + s
    end
    return total
end

-- Word picker: empty query keeps everything (score 1), an exact word wins.
function Fuzzy.word(q_lc, word_lc)
    if q_lc == ""      then return 1 end
    if word_lc == q_lc then return 2000 end
    return substring_or_subseq(q_lc, word_lc)
end

return Fuzzy
