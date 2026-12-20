--[[
aictx.lua — what Keyreader sends to an external AI, and nothing more.

Pure Lua: no KOReader requires, so tests/*.lua can load it directly. Everything
here is about *limiting* the text that leaves the device:

  * sentence_with_word  — the single sentence around a word (word-search AI)
  * surrounding         — a few characters of neighbouring text (visel AI,
                          only when the user switches the option on)
  * build_*_messages    — the chat messages; the only place a prompt is made
  * ask_selection / ask_word — build, then hand over to an injected `llm`
  * gate                — one-time "this is what gets sent" notice

Must stay LuaJIT/5.1 compatible (KOReader's runtime): no utf8 library, no goto,
no integer division.
]]

local AiCtx = {}

-- Limits in Unicode codepoints.
AiCtx.CONTEXT_LIMIT   = 600   -- neighbouring text around a selection (both sides together)
AiCtx.SENTENCE_LIMIT  = 400   -- the sentence sent with a looked-up word
AiCtx.SELECTION_LIMIT = 4000  -- the selection itself (the user chose it; this is a safety cap)

local sbyte, ssub, sfind = string.byte, string.sub, string.find

----------------------------------------------------------------------
-- UTF-8 helpers
----------------------------------------------------------------------

-- Decode the char starting at byte i: returns codepoint, byte length.
local function decode(s, i)
    local b = sbyte(s, i)
    if not b then return nil, 0 end
    if b < 0x80 then return b, 1 end
    if b < 0xC0 or b >= 0xF8 then return b, 1 end  -- stray continuation / invalid
    local len, cp
    if b >= 0xF0 then len, cp = 4, b - 0xF0
    elseif b >= 0xE0 then len, cp = 3, b - 0xE0
    else len, cp = 2, b - 0xC0 end
    for k = 1, len - 1 do
        local c = sbyte(s, i + k)
        if not c or c < 0x80 or c >= 0xC0 then return b, 1 end
        cp = cp * 64 + (c - 0x80)
    end
    return cp, len
end

-- Start index of the char that ends at byte i.
local function char_start(s, i)
    local j = i
    while j > 1 and i - j < 3 do
        local b = sbyte(s, j)
        if b >= 0x80 and b < 0xC0 then j = j - 1 else break end
    end
    local _, len = decode(s, j)
    if j + len - 1 ~= i then return i end
    return j
end

local function cp_len(s)
    return (select(2, s:gsub("[^\128-\191]", "")))
end

-- First n codepoints; second result true when something was cut.
local function head(s, n)
    if n <= 0 then return "", #s > 0 end
    local i, count, len = 1, 0, #s
    while i <= len and count < n do
        local _, l = decode(s, i)
        i = i + l
        count = count + 1
    end
    return ssub(s, 1, i - 1), i <= len
end

-- Last n codepoints; second result true when something was cut.
local function tail(s, n)
    if n <= 0 then return "", #s > 0 end
    local j, count = #s + 1, 0
    while j > 1 and count < n do
        j = char_start(s, j - 1)
        count = count + 1
    end
    return ssub(s, j), j > 1
end

AiCtx.head, AiCtx.tail, AiCtx.cp_len = head, tail, cp_len

local function is_space(cp)
    return cp == 32 or (cp and cp >= 9 and cp <= 13) or cp == 0xA0
        or (cp and cp >= 0x2000 and cp <= 0x200A) or cp == 0x202F or cp == 0x3000
end

local function is_digit(cp) return cp and cp >= 48 and cp <= 57 end

-- Letters and digits, any script. Non-ASCII is a letter unless it is in a
-- punctuation / symbol block.
local function is_wordchar(cp)
    if not cp then return false end
    if cp < 0x80 then
        return (cp >= 48 and cp <= 57) or (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122)
    end
    if cp <= 0xBF then return cp == 0xAA or cp == 0xB5 or cp == 0xBA end
    if cp == 0xD7 or cp == 0xF7 then return false end
    if cp >= 0x2000 and cp <= 0x206F then return false end
    if cp >= 0x20A0 and cp <= 0x20CF then return false end
    if cp >= 0x2190 and cp <= 0x2BFF then return false end
    if cp >= 0x3000 and cp <= 0x303F then return false end
    return true
end

local function is_letter(cp) return is_wordchar(cp) and not is_digit(cp) end

local function is_upper(cp)
    if not cp then return false end
    if cp < 0x80 then return cp >= 65 and cp <= 90 end
    if cp >= 0xC0 and cp <= 0xDE then return cp ~= 0xD7 end
    if cp >= 0x100 and cp <= 0x137 then return cp % 2 == 0 end
    if cp >= 0x139 and cp <= 0x148 then return cp % 2 == 1 end
    if cp >= 0x14A and cp <= 0x177 then return cp % 2 == 0 end
    if cp == 0x178 then return true end
    if cp >= 0x179 and cp <= 0x17E then return cp % 2 == 1 end
    if cp >= 0x218 and cp <= 0x21B then return cp % 2 == 0 end  -- Romanian Ș Ț
    if cp >= 0x391 and cp <= 0x3A9 then return true end         -- Greek
    if cp >= 0x400 and cp <= 0x42F then return true end         -- Cyrillic
    if cp >= 0x1E00 and cp <= 0x1EFF then return cp % 2 == 0 end
    return false
end

----------------------------------------------------------------------
-- Sentence splitting
----------------------------------------------------------------------

local TERMINATORS = { [33] = true, [63] = true, [46] = true, [0x2026] = true }  -- ! ? . …
-- Closing quotes / brackets that stay glued to the end of a sentence.
local CLOSERS = {
    [34] = true, [39] = true, [41] = true, [93] = true, [125] = true,
    [0x201D] = true, [0x2019] = true, [0xBB] = true, [0x203A] = true,
}
-- Characters that may open the next sentence before its first letter.
local OPENERS = {
    [34] = true, [39] = true, [40] = true, [91] = true, [123] = true,
    [0x201C] = true, [0x2018] = true, [0xAB] = true, [0x201E] = true, [0x201A] = true,
    [0x2039] = true, [0xBF] = true, [0xA1] = true, [0x2014] = true, [0x2013] = true,
}

-- Lowercase abbreviations after which a single period does not end a sentence.
-- "etc", "itd", "itp" are left out on purpose: they usually do end one.
local ABBREVIATIONS = {}
for w in ([[mr mrs ms mx dr prof sr jr st mt vs cf fig figs no nr approx inc ltd co corp
    gen col lt sgt capt rev hon ed eds vol pp ch sec dept
    m mme mlle mm ul im pl al ks np tzn tzw godz tys mln mld zł mgr inż hab św Św Inż
    pt ww wg ang łac gr por zob ew art ust poz wyd red tłum]]):gmatch("%S+") do
    ABBREVIATIONS[w] = true
end

-- Is the period at byte i (a single '.') the end of an abbreviation or initial?
local function is_abbreviation(text, i)
    local ts = i
    while ts > 1 do
        local j = char_start(text, ts - 1)
        local cp = decode(text, j)
        if is_wordchar(cp) or cp == 46 then ts = j else break end
    end
    local tok = ssub(text, ts, i - 1)
    if tok == "" then return false end
    if tok:find(".", 1, true) then return true end            -- M.I.T.  e.g.  i.e.
    if cp_len(tok) == 1 and is_letter(decode(tok, 1)) then return true end  -- initials: J. Smith
    return ABBREVIATIONS[tok] or ABBREVIATIONS[tok:lower()] or false
end

-- Split text into sentences: list of { s = first byte, e = last byte }, trimmed.
-- A sentence ends at a newline, or at . ! ? … (plus closing quotes) followed by
-- whitespace and then an uppercase letter (or the end of the text). A lone
-- period after an abbreviation or initial never ends one.
function AiCtx.sentences(text)
    local out = {}
    if type(text) ~= "string" then return out end
    local n = #text

    local function push(s, e)
        while s <= e do
            local cp, l = decode(text, s)
            if is_space(cp) then s = s + l else break end
        end
        while e >= s do
            local j = char_start(text, e)
            if is_space(decode(text, j)) then e = j - 1 else break end
        end
        if s <= e then out[#out + 1] = { s = s, e = e } end
    end

    local start, i = 1, 1
    while i <= n do
        local cp, l = decode(text, i)
        if cp == 10 then
            push(start, i - 1)
            start = i + 1
            i = i + 1
        elseif TERMINATORS[cp] then
            local k, run = i, 0
            while k <= n do
                local c, cl = decode(text, k)
                if TERMINATORS[c] then run = run + 1; k = k + cl else break end
            end
            while k <= n do
                local c, cl = decode(text, k)
                if CLOSERS[c] then k = k + cl else break end
            end
            local boundary = false
            if k > n then
                boundary = true
            else
                local c = decode(text, k)
                if is_space(c) then
                    -- look past whitespace and opening quotes to the next letter
                    local m, newline = k, false
                    while m <= n do
                        local c2, cl2 = decode(text, m)
                        if not is_space(c2) then break end
                        if c2 == 10 then newline = true end
                        m = m + cl2
                    end
                    if m > n or newline then
                        boundary = true
                    else
                        while m <= n do
                            local c2, cl2 = decode(text, m)
                            if OPENERS[c2] then m = m + cl2 else break end
                        end
                        boundary = m > n or is_upper(decode(text, m))
                    end
                end
            end
            if boundary and run == 1 and cp == 46 and is_abbreviation(text, i) then
                boundary = false
            end
            if boundary then
                push(start, k - 1)
                start = k
            end
            i = k
        else
            i = i + l
        end
    end
    push(start, n)
    return out
end

----------------------------------------------------------------------
-- Word in a sentence
----------------------------------------------------------------------

local function collapse(s)
    return (s:gsub("%s+", " "))
end

-- First occurrence of lw (already lowercased) in lt (lowercased text) that sits
-- on word boundaries. Returns start, end byte indexes into the original text.
local function find_word(text, lt, lw, from)
    local pos = from or 1
    while true do
        local s, e = sfind(lt, lw, pos, true)
        if not s then return nil end
        local ok_before, ok_after = true, true
        if s > 1 then
            ok_before = not is_wordchar(decode(text, char_start(text, s - 1)))
        end
        if e < #text then
            ok_after = not is_wordchar(decode(text, e + 1))
        end
        if ok_before and ok_after then return s, e end
        pos = s + 1
    end
end

-- The sentence of `text` that contains the first whole-word occurrence of
-- `word`, whitespace collapsed and clipped to opts.max_len codepoints (cut
-- evenly around the word, "…" marking cuts). nil when the word is not there.
-- opts.lower: lowercase function (default string.lower, ASCII only).
function AiCtx.sentence_with_word(text, word, opts)
    opts = opts or {}
    if type(text) ~= "string" or type(word) ~= "string" then return nil end
    word = word:match("^%s*(.-)%s*$")
    if word == "" then return nil end
    local max_len = opts.max_len or AiCtx.SENTENCE_LIMIT

    local lower = opts.lower or string.lower
    local ok, lt = pcall(lower, text)
    if not ok or type(lt) ~= "string" or #lt ~= #text then
        -- a lowercase that changes byte length would shift every index
        lower = string.lower
        lt = text:lower()
    end
    local ok_w, lw = pcall(lower, word)
    if not ok_w or type(lw) ~= "string" or lw == "" then lw = word:lower() end

    local s, e = find_word(text, lt, lw)
    if not s then return nil end

    local range
    for _, r in ipairs(AiCtx.sentences(text)) do
        if r.s <= s and s <= r.e then range = r; break end
    end
    local rs, re = range and range.s or s, range and range.e or e
    if e > re then re = e end

    local pre  = collapse(ssub(text, rs, s - 1))
    local mid  = collapse(ssub(text, s, e))
    local post = collapse(ssub(text, e + 1, re))

    local budget = max_len - cp_len(mid)
    if budget < 0 then budget = 0 end
    local lp, lq = cp_len(pre), cp_len(post)
    if lp + lq <= budget then return pre .. mid .. post end

    local half = math.floor(budget / 2)
    local b_pre, b_post = half, budget - half
    if lp < b_pre then b_post = b_post + (b_pre - lp); b_pre = lp end
    if lq < b_post then b_pre = b_pre + (b_post - lq); b_post = lq end
    local pre_t, cut_pre   = tail(pre, b_pre)
    local post_h, cut_post = head(post, b_post)
    return (cut_pre and "…" or "") .. pre_t .. mid .. post_h .. (cut_post and "…" or "")
end

----------------------------------------------------------------------
-- Context around a selection (opt-in)
----------------------------------------------------------------------

local function normalize(s)
    s = s:gsub("[ \t\r\f\v]+", " ")
    s = s:gsub(" ?\n%s*", "\n")
    return (s:match("^%s*(.-)%s*$"))
end

-- Up to `limit` codepoints of text next to `selection` on the page (half
-- before, half after, whole sentences where they fit). Returns
-- { before = "…", after = "…" } or nil when the selection is not in the text.
function AiCtx.surrounding(page_text, selection, limit)
    limit = limit or AiCtx.CONTEXT_LIMIT
    if type(page_text) ~= "string" or type(selection) ~= "string" or limit <= 0 then return nil end
    local page, sel = normalize(page_text), normalize(selection)
    if page == "" or sel == "" then return nil end
    local a, b = sfind(page, sel, 1, true)
    if not a then return nil end

    local sents = AiCtx.sentences(page)
    local ia, ib
    for k, r in ipairs(sents) do
        if not ia and r.e >= a then ia = k end
        if r.s <= b then ib = k end
    end
    if not ia or not ib then return nil end

    local function trim(s) return (s:match("^%s*(.-)%s*$")) end
    local half = math.floor(limit / 2)

    -- Nearest-first lists of text pieces on each side.
    local before_pieces, after_pieces = {}, {}
    if sents[ia].s < a then before_pieces[#before_pieces + 1] = trim(ssub(page, sents[ia].s, a - 1)) end
    for k = ia - 1, 1, -1 do before_pieces[#before_pieces + 1] = ssub(page, sents[k].s, sents[k].e) end
    if sents[ib].e > b then after_pieces[#after_pieces + 1] = trim(ssub(page, b + 1, sents[ib].e)) end
    for k = ib + 1, #sents do after_pieces[#after_pieces + 1] = ssub(page, sents[k].s, sents[k].e) end

    local function gather(pieces, budget, from_end)
        local out, used = {}, 0
        for _, p in ipairs(pieces) do
            if p ~= "" then
                local need = cp_len(p) + (#out > 0 and 1 or 0)
                if used + need <= budget then
                    out[#out + 1] = p
                    used = used + need
                else
                    local room = budget - used - (#out > 0 and 1 or 0) - 1  -- 1 for "…"
                    if room >= 20 then
                        if from_end then
                            out[#out + 1] = "…" .. tail(p, room)
                        else
                            out[#out + 1] = head(p, room) .. "…"
                        end
                    end
                    break
                end
            end
        end
        return out
    end

    local bl = gather(before_pieces, half, true)
    local al = gather(after_pieces, limit - half, false)
    local before, after = {}, {}
    for k = #bl, 1, -1 do before[#before + 1] = bl[k] end  -- nearest-first -> reading order
    for k = 1, #al do after[#after + 1] = al[k] end
    local ctx = { before = table.concat(before, " "), after = table.concat(after, " ") }
    if ctx.before == "" and ctx.after == "" then return nil end
    return ctx
end

----------------------------------------------------------------------
-- Messages
----------------------------------------------------------------------

-- Hard-clamp a context (string or { before, after }) to `limit` codepoints in
-- total. Returns { before, after } or nil when empty.
local function clamp_context(ctx, limit)
    if ctx == nil then return nil end
    local half = math.floor(limit / 2)
    local before, after = "", ""
    if type(ctx) == "string" then
        before = head(ctx, limit)
    elseif type(ctx) == "table" then
        if type(ctx.before) == "string" then before = tail(ctx.before, half) end
        if type(ctx.after) == "string" then after = head(ctx.after, limit - half) end
    end
    if before == "" and after == "" then return nil end
    return { before = before, after = after }
end

-- Messages for "explain this selection". o = { selection, context, lang, limit }.
-- The selection is the subject; context (optional, clamped) is fenced off and
-- labelled as background only. Returns nil for an empty selection.
function AiCtx.build_selection_messages(o)
    o = o or {}
    local selection = type(o.selection) == "string" and o.selection:match("^%s*(.-)%s*$") or ""
    if selection == "" then return nil end
    selection = head(selection, AiCtx.SELECTION_LIMIT)
    local lang = o.lang or "English"
    local ctx = clamp_context(o.context, o.limit or AiCtx.CONTEXT_LIMIT)

    local user = "Briefly explain the selected text from the book. Note any difficult words or phrases. "
        .. "Answer in " .. lang .. ". 2-4 sentences.\n\nSelected text:\n" .. selection
    if ctx then
        user = user .. "\n\nSurrounding text (background only; do not explain it):"
        if ctx.before ~= "" then user = user .. "\n[before] " .. ctx.before end
        if ctx.after ~= "" then user = user .. "\n[after] " .. ctx.after end
    end
    return {
        {
            role    = "system",
            content = "You are a concise literary assistant. Be brief and direct. No headers, no bullet lists. "
                   .. "Explain only the selected text; any surrounding text is background.",
        },
        { role = "user", content = user },
    }
end

-- Messages for "define this word". o = { word, sentence, lang }. The sentence
-- is clipped to SENTENCE_LIMIT. Returns nil for an empty word.
function AiCtx.build_word_messages(o)
    o = o or {}
    local word = type(o.word) == "string" and o.word:match("^%s*(.-)%s*$") or ""
    if word == "" then return nil end
    local lang = o.lang or "English"
    local sentence = type(o.sentence) == "string" and collapse(o.sentence):match("^%s*(.-)%s*$") or ""
    sentence = head(sentence, AiCtx.SENTENCE_LIMIT)

    local user
    if sentence ~= "" then
        user = 'Define "' .. word .. '" as used in the sentence below. '
            .. "Answer in " .. lang .. ". "
            .. "Definition first. Only add one short sentence of context if the word is used in an unusual or non-standard way — otherwise omit context entirely."
            .. "\n\nSentence: " .. sentence
    else
        user = 'Define "' .. word .. '". Answer in ' .. lang .. ". Definition first."
    end
    return {
        {
            role    = "system",
            content = "You are a concise dictionary. Give the definition or translation of the word. No literary analysis, no thematic interpretation, no commentary on character or style.",
        },
        { role = "user", content = user },
    }
end

local function resolve_text(v)
    if type(v) == "function" then
        local ok, r = pcall(v)
        v = ok and r or nil
    end
    return type(v) == "string" and v or nil
end

-- Build the selection prompt and send it through llm.ask(ui, messages, opts).
-- o = { selection, include_context, page_text (string or function), lang,
--       title, limit }. The page text is only requested when include_context
-- is true. Returns the messages sent, or nil.
function AiCtx.ask_selection(llm, ui, o)
    local ctx
    if o.include_context == true then
        ctx = AiCtx.surrounding(resolve_text(o.page_text), o.selection, o.limit)
    end
    local messages = AiCtx.build_selection_messages{
        selection = o.selection, context = ctx, lang = o.lang, limit = o.limit,
    }
    if not messages then return nil end
    llm.ask(ui, messages, { title = o.title or "AI" })
    return messages
end

-- Same for a single word: only the sentence containing it is sent.
-- o = { word, page_text (string or function), lang, title, format, err_msg, lower }.
function AiCtx.ask_word(llm, ui, o)
    local sentence = AiCtx.sentence_with_word(resolve_text(o.page_text), o.word, { lower = o.lower })
    local messages = AiCtx.build_word_messages{ word = o.word, sentence = sentence, lang = o.lang }
    if not messages then return nil end
    llm.ask(ui, messages, { title = o.title or "AI", format = o.format, err_msg = o.err_msg })
    return messages
end

----------------------------------------------------------------------
-- Page text (needs a CRengine-like doc; injected, so still testable)
----------------------------------------------------------------------

-- Text of the visible page from `raw` (paginmapo.collect_words result). A last
-- word whose box straddles the page bottom has an xp1 on the next page, which
-- makes getTextFromXPointers crash natively (pcall can't catch it), so walk
-- back to the last word fully on screen when screen_h is given.
function AiCtx.page_text(doc, raw, screen_h)
    if not doc or type(raw) ~= "table" or #raw == 0 then return nil end
    local last = #raw
    if screen_h then
        while last > 0 do
            local s = raw[last].sbox
            if s and s.y + s.h <= screen_h then break end
            last = last - 1
        end
    end
    if last < 1 then return nil end
    local ok, p = pcall(function()
        return doc:getTextFromXPointers(raw[1].xp0, raw[last].xp1)
    end)
    if ok and type(p) == "string" and p ~= "" then return p end
    return nil
end

-- Context for the Vortuyo gloss lookup: the sentence that contains the word
-- when its range is known, else the visible page (guarded, see page_text).
-- `sent` = { xp0, xp1 } or nil.
function AiCtx.context_text(doc, sent, raw, screen_h)
    if doc and type(sent) == "table" and sent.xp0 and sent.xp1 then
        local ok, c = pcall(function() return doc:getTextFromXPointers(sent.xp0, sent.xp1) end)
        if ok and type(c) == "string" and c ~= "" then return c end
    end
    return AiCtx.page_text(doc, raw, screen_h)
end

----------------------------------------------------------------------
-- One-time notice
----------------------------------------------------------------------

function AiCtx.notice_key(mode) return "ai_notice_" .. mode end

-- Text of the one-time notice. mode: "selection" | "word".
function AiCtx.notice_text(mode, context_on)
    if mode == "word" then
        return "AI sends the word and the one sentence it appears in to the external AI service "
            .. "configured for Keyreader (or the assistant plugin). Nothing else from the page leaves the device.\n\n"
            .. "Enter looks the word up in the KOReader dictionary instead, with no network request."
    end
    local ctx = context_on
        and ("Surrounding text is switched on: up to " .. AiCtx.CONTEXT_LIMIT
            .. " characters around the selection are sent too, marked as background.")
        or "Nothing else from the page is sent (Keyreader menu > Visel > AI: send surrounding text can add a little context)."
    return "AI sends the selected text to the external AI service configured for Keyreader "
        .. "(or the assistant plugin).\n\n" .. ctx
end

-- Run proceed() right away when the notice for `mode` was already accepted;
-- otherwise call show_notice(text, on_accept) and run proceed() only after
-- on_accept (which also remembers it). Without a way to show the notice nothing
-- is sent. settings = { get(key), set(key, value) }.
function AiCtx.gate(settings, mode, show_notice, proceed, context_on)
    local key = AiCtx.notice_key(mode)
    if settings and settings.get(key) == true then
        return proceed()
    end
    if type(show_notice) ~= "function" then return false end
    show_notice(AiCtx.notice_text(mode, context_on), function()
        if settings then settings.set(key, true) end
        proceed()
    end)
    return true
end

return AiCtx
