--[[
First-letter matching for flash search (visel overlay): UTF-8 aware, with an
optional fold of Latin diacritics to the base letter.

Pure Lua, no KOReader requires, no `utf8` library (KOReader runs LuaJIT, which
has none): characters are walked by their lead byte.

A typed buffer is matched as a PREFIX of the word, character by character, so
the old ASCII behaviour ("th" matches "the") is a special case.  Every
character, on both sides, is first normalised:

  * case is dropped (ASCII, Latin-1/Extended-A via the tables below, Greek and
    Cyrillic by code point arithmetic);
  * with `fold` (the default) Latin letters carrying a diacritic, plus a few
    letters that have no decomposition (ł, ø, ð, đ, ß, æ, œ, þ, ı), become
    their base letter: a plain "e" finds "é", "è", "ę", "ě" and a typed "ę"
    finds "e" as well.  The mapping is deliberately lossy and one character to
    one character (ß -> s, æ -> a, œ -> o, þ -> t);
  * Greek, Cyrillic, Arabic, Hebrew, CJK and everything else is matched by the
    exact character (only Greek/Cyrillic case is dropped); accents on Greek
    letters are NOT stripped.

With fold == false only the case is dropped.
]]

local FirstLetter = {}

local floor = math.floor

-- Length in bytes of the UTF-8 sequence starting with lead byte `b`.
local function seq_len(b)
    if not b or b < 0xC0 then return 1 end   -- ASCII, or a stray continuation byte
    if b < 0xE0 then return 2 end
    if b < 0xF0 then return 3 end
    return 4
end

-- Split `s` into an array of UTF-8 characters (invalid bytes are kept alone);
-- `limit` stops after that many characters.
function FirstLetter.chars(s, limit)
    local out, i, n = {}, 1, #s
    while i <= n and (not limit or #out < limit) do
        local l = seq_len(s:byte(i))
        if i + l - 1 > n then l = n - i + 1 end
        out[#out + 1] = s:sub(i, i + l - 1)
        i = i + l
    end
    return out
end

local function decode(ch)
    local b1 = ch:byte(1)
    if not b1 then return nil end
    if b1 < 0x80 then return b1 end
    if b1 < 0xE0 and #ch == 2 then
        return (b1 - 0xC0) * 64 + (ch:byte(2) - 0x80)
    end
    if b1 < 0xF0 and #ch == 3 then
        return (b1 - 0xE0) * 4096 + (ch:byte(2) - 0x80) * 64 + (ch:byte(3) - 0x80)
    end
    return nil  -- 4-byte or malformed: leave untouched
end

local function encode(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then
        return string.char(0xC0 + floor(cp / 64), 0x80 + cp % 64)
    end
    return string.char(0xE0 + floor(cp / 4096),
                       0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
end

-- base letter -> every Latin character (both cases) folded onto it.
local BASE = {
    a = "àáâãäåāăąǎǻæÀÁÂÃÄÅĀĂĄǍǺÆ",
    c = "çćĉċčÇĆĈĊČ",
    d = "ďđðĎĐÐ",
    e = "èéêëēĕėęěÈÉÊËĒĔĖĘĚ",
    g = "ĝğġģĜĞĠĢ",
    h = "ĥħĤĦ",
    i = "ìíîïĩīĭįıǐÌÍÎÏĨĪĬĮİǏ",
    j = "ĵĴ",
    k = "ķĶ",
    l = "ĺļľŀłĹĻĽĿŁ",
    n = "ñńņňŉÑŃŅŇ",
    o = "òóôõöøōŏőơǒœÒÓÔÕÖØŌŎŐƠǑŒ",
    r = "ŕŗřŔŖŘ",
    s = "śŝşšșßŚŜŞŠȘẞ",
    t = "ţťŧțþŢŤŦȚÞ",
    u = "ùúûüũūŭůűųưǔÙÚÛÜŨŪŬŮŰŲƯǓ",
    w = "ŵŴ",
    y = "ýÿŷÝŸŶ",
    z = "źżžŹŻŽ",
}

local FOLD = {}   -- UTF-8 char -> base letter (Latin, diacritics + case)
for base, set in pairs(BASE) do
    for _, ch in ipairs(FirstLetter.chars(set)) do FOLD[ch] = base end
end

-- Case-only normalisation of one character (no diacritic stripping).
local function lower_char(ch)
    local b = ch:byte(1)
    if not b then return ch end
    if b < 0x80 then return ch:lower() end
    local cp = decode(ch)
    if not cp then return ch end
    if cp >= 0x391 and cp <= 0x3A9 and cp ~= 0x3A2 then return encode(cp + 32) end -- Greek
    if cp == 0x3C2 then return encode(0x3C3) end                                  -- final sigma
    if cp >= 0x410 and cp <= 0x42F then return encode(cp + 32) end                -- Cyrillic
    if cp >= 0x400 and cp <= 0x40F then return encode(cp + 80) end                -- Cyrillic ext.
    -- Latin-1 / Extended-A letters are handled by FOLD when folding; without
    -- folding keep their own lower-case form (Latin-1 upper range, Ext-A pairs).
    if cp >= 0xC0 and cp <= 0xDE and cp ~= 0xD7 then return encode(cp + 32) end
    if cp == 0x178 then return encode(0xFF) end
    if (cp >= 0x100 and cp <= 0x137) or (cp >= 0x14A and cp <= 0x177) then
        if cp % 2 == 0 then return encode(cp + 1) end              -- even = upper
    elseif (cp >= 0x139 and cp <= 0x148) or (cp >= 0x179 and cp <= 0x17E) then
        if cp % 2 == 1 then return encode(cp + 1) end              -- odd = upper
    end
    return ch
end

-- Normalise one character: case dropped, optionally diacritics folded.
function FirstLetter.fold_char(ch, fold)
    if fold == nil then fold = true end
    if #ch == 1 then return ch:lower() end
    if fold then
        local f = FOLD[ch]
        if f then return f end
    end
    return lower_char(ch)
end

-- Normalise a whole string (concatenation of normalised characters).
function FirstLetter.norm(s, fold)
    local out = {}
    for i, ch in ipairs(FirstLetter.chars(s or "")) do
        out[i] = FirstLetter.fold_char(ch, fold)
    end
    return table.concat(out)
end

-- Normalised first character of `text` ("" for an empty string).
function FirstLetter.first(text, fold)
    local c = FirstLetter.chars(text or "")[1]
    return c and FirstLetter.fold_char(c, fold) or ""
end

-- True when the typed buffer `buf` is a character prefix of `text`.
function FirstLetter.prefix_match(text, buf, fold)
    if buf == nil or buf == "" then return false end
    local bchars = FirstLetter.chars(buf)
    local tchars = FirstLetter.chars(text or "", #bchars)  -- only the head is compared
    if #tchars < #bchars then return false end
    for i, ch in ipairs(bchars) do
        if FirstLetter.fold_char(tchars[i], fold) ~= FirstLetter.fold_char(ch, fold) then
            return false
        end
    end
    return true
end

-- `buf` without its last UTF-8 character (backspace in the flash buffer).
function FirstLetter.drop_last(buf)
    local cs = FirstLetter.chars(buf or "")
    cs[#cs] = nil
    return table.concat(cs)
end

-- Post-resolve grace: `grace` is the NORMALISED text of the resolved word and
-- `len` how many bytes of it are already consumed.  When `ch` continues the
-- word, returns the new consumed length; otherwise nil.
function FirstLetter.grace_step(grace, len, ch, fold)
    local nch = FirstLetter.fold_char(ch, fold)
    if nch ~= "" and grace:sub(len + 1, len + #nch) == nch then
        return len + #nch
    end
    return nil
end

-- True when `text` contains a byte >= 0x80 (i.e. is not plain ASCII).
function FirstLetter.has_non_ascii(text)
    return type(text) == "string" and text:find("[\128-\255]") ~= nil
end

return FirstLetter
