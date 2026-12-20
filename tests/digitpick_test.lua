-- digitpick.lua: label drawing and digit-buffer matching. Pure Lua.
package.path = "./?.lua;" .. package.path
local D = require("digitpick")

-- Type the digits of `s` one by one the way the overlay does (buffer grows);
-- stop at the first key that resolves ("pick") or is rejected ("none") and
-- return that outcome; "wait" when all keys were consumed without a verdict.
local function type_keys(s, total)
    local buf, status, idx = "", nil, nil
    for ch in s:gmatch(".") do
        buf = buf .. ch
        status, idx = D.match(buf, total)
        if status ~= "wait" then return status, idx end
    end
    return status, idx
end

-- Labels
assert(D.label(1, 9) == "1" and D.label(9, 9) == "9")
assert(D.label(1, 10) == "01" and D.label(10, 10) == "10")
assert(D.label(1, 99) == "01" and D.label(99, 99) == "99")
assert(D.label(1, 100) == "001" and D.label(42, 150) == "042" and D.label(150, 150) == "150")
assert(D.width(0) == 1 and D.width(9) == 1 and D.width(10) == 2 and D.width(100) == 3)

-- { total, keys, expected status, expected idx }
local cases = {
    -- 1-9 entries: every entry is one digit
    { 1, "1", "pick", 1 },
    { 5, "1", "pick", 1 },
    { 5, "5", "pick", 5 },
    { 5, "6", "none" },
    { 5, "0", "none" },
    { 9, "9", "pick", 9 },
    -- 10-99 entries: labels are 01..NN
    { 12, "01", "pick", 1 },
    { 12, "09", "pick", 9 },
    { 12, "10", "pick", 10 },
    { 12, "12", "pick", 12 },
    { 12, "1", "wait" },          -- 10, 11, 12 still possible
    { 12, "0", "wait" },          -- 01..09
    { 12, "13", "none" },
    { 12, "2", "none" },          -- no label starts with 2 (entry 2 is "02")
    { 12, "00", "none" },
    { 10, "1", "pick", 10 },      -- only "10" starts with 1
    { 10, "01", "pick", 1 },
    { 99, "99", "pick", 99 },
    { 99, "5", "wait" },
    { 99, "05", "pick", 5 },
    { 25, "3", "none" },
    { 25, "2", "wait" },
    { 25, "25", "pick", 25 },
    { 25, "26", "none" },
    -- more than 99 entries: labels are 001..NNN
    { 150, "001", "pick", 1 },
    { 150, "042", "pick", 42 },
    { 150, "099", "pick", 99 },
    { 150, "100", "pick", 100 },
    { 150, "15", "pick", 150 },   -- only "150" starts with 15
    { 150, "14", "wait" },        -- 140..149
    { 150, "149", "pick", 149 },
    { 150, "16", "none" },        -- nothing above 159 exists
    { 150, "1", "wait" },
    { 150, "0", "wait" },
    { 150, "00", "wait" },
    { 150, "000", "none" },
    { 150, "2", "none" },
    { 100, "1", "pick", 100 },    -- "100" is the only 1xx label
    { 100, "0", "wait" },
    { 100, "099", "pick", 99 },
    { 1000, "0001", "pick", 1 },
}
for _, c in ipairs(cases) do
    local total, keys, want_status, want_idx = c[1], c[2], c[3], c[4]
    local status, idx = type_keys(keys, total)
    assert(status == want_status and idx == want_idx,
        ("total=%d keys=%s: got %s/%s, want %s/%s"):format(
            total, keys, tostring(status), tostring(idx),
            tostring(want_status), tostring(want_idx)))
end

-- Every entry of every list size is reachable by typing exactly its label.
for _, total in ipairs({ 1, 2, 9, 10, 11, 57, 99, 100, 101, 250 }) do
    for i = 1, total do
        local status, idx = type_keys(D.label(i, total), total)
        assert(status == "pick" and idx == i,
            ("total=%d: label %s did not select %d"):format(total, D.label(i, total), i))
    end
end

-- Degenerate input never errors
assert(D.match("", 5) == "none")
assert(D.match("1", 0) == "none")
assert(D.match("x", 5) == "none")
assert(D.match(nil, 5) == "none")
assert(D.match("1", nil) == "none")

print("digitpick_test: ok")
