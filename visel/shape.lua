--[[
visel.shape — shared shape primitives for highlight-style boxes.

Used by visel/overlay.lua (temporary black selection) and by the smooth-
highlights monkey-patch (permanent invert highlights). Same constants and
math so temp and saved highlights look identical.
]]

local M = {}

M.SEL_RADIUS = 8
M.SEL_BOW    = 3
M.SEL_PAD    = 2  -- horizontal expansion on each side (breathing room)

-- Split the boxes of one selection into column runs.  Boxes arrive in reading
-- order; inside one column the flow only goes down, so a box whose vertical
-- centre lies above the top of the previous box means the text jumped to the
-- top of the next column.  (Same-line boxes of ONE line, e.g. a line broken at
-- a footnote mark, stay together: they are never "above" each other.)
function M.split_columns(boxes)
    local groups, cur, prev = {}, nil, nil
    for _, b in ipairs(boxes) do
        if not cur or (prev and b.y + b.h / 2 <= prev.y) then
            cur = {}
            groups[#groups + 1] = cur
        end
        cur[#cur + 1] = b
        prev = b
    end
    return groups
end

-- Magazine-style normalization of ONE column run: line 1 keeps its natural
-- left edge (selection start) and extends right to max_right; middle lines
-- span min_x→max_right; last line extends left to min_x and keeps its natural
-- right edge (selection end).  Eliminates ragged edges from hyphens and
-- indent variation.
local function normalize_run(boxes)
    if #boxes <= 1 then return boxes end
    local max_right, min_x = 0, math.huge
    for _, b in ipairs(boxes) do
        if b.x + b.w > max_right then max_right = b.x + b.w end
        if b.x < min_x then min_x = b.x end
    end
    local n = #boxes
    local result = {}
    for i, b in ipairs(boxes) do
        local nx = (i > 1) and min_x or b.x
        local nr = (i < n) and max_right or (b.x + b.w)
        result[i] = { x = nx, y = b.y, w = nr - nx, h = b.h }
    end
    return result
end

-- Normalise every column run on its own, so the shading of a multi-line
-- selection never spreads over the neighbouring column.
function M.normalize_box_edges(boxes)
    local runs = M.split_columns(boxes)
    if #runs <= 1 then return normalize_run(boxes) end
    local result = {}
    for _, run in ipairs(runs) do
        for _, b in ipairs(normalize_run(run)) do result[#result + 1] = b end
    end
    return result
end

-- Normalised boxes plus the outer-corner flags of each one, computed per
-- column run (each run is its own shape with its own first/last line).
-- Returns an array of { x, y, w, h, tl, tr, bl, br }.
function M.layout(boxes)
    local out = {}
    for _, run in ipairs(M.split_columns(boxes)) do
        local norm = normalize_run(run)
        local n = #norm
        for i, b in ipairs(norm) do
            local prev, nxt = norm[i - 1], norm[i + 1]
            out[#out + 1] = {
                x = b.x, y = b.y, w = b.w, h = b.h,
                tl = (i == 1) or (prev.x         > b.x),
                tr = (i == 1) or (prev.x + prev.w < b.x + b.w),
                bl = (i == n) or (nxt.x          > b.x),
                br = (i == n) or (nxt.x + nxt.w  < b.x + b.w),
            }
        end
    end
    return out
end

local function default_fill(bb, ax, ay, aw, ah)
    bb:invertRect(ax, ay, aw, ah)
end

-- Draw one box with per-corner rounding and per-side bow.
-- tl/tr/bl/br = true means that corner is a convex outer corner of the whole shape.
-- Bow is drawn on a side only when BOTH its corners are outer corners.
-- fill_fn(bb, ax, ay, aw, ah) draws a single 1px-tall strip; defaults to invertRect.
-- bow_override: numeric, replaces SEL_BOW for this draw (use 0 to disable bow).
function M.draw_shaped_box(bb, ox, oy, x, y, w, h, tl, tr, bl, br, fill_fn, bow_override)
    fill_fn = fill_fn or default_fill
    local bow = bow_override or M.SEL_BOW
    local r = math.min(M.SEL_RADIUS, math.floor(w / 2), math.floor(h / 2))
    for i = 0, h - 1 do
        local lclip, rclip = 0, 0
        if i < r then
            local dy = r - i
            local c  = r - math.floor(math.sqrt(r * r - dy * dy))
            if tl then lclip = c end
            if tr then rclip = c end
        end
        if i >= h - r then
            local dy = r - (h - 1 - i)
            local c  = r - math.floor(math.sqrt(r * r - dy * dy))
            if bl then lclip = c end
            if br then rclip = c end
        end
        local lbow, rbow = 0, 0
        if h > 1 and bow > 0 then
            local t = 2 * i / (h - 1) - 1
            local f = math.floor(bow * math.sqrt(math.max(0, 1 - t * t)) + 0.5)
            if tl and bl then lbow = f end
            if tr and br then rbow = f end
        end
        local lx = x + lclip - lbow
        local rw = w - lclip - rclip + lbow + rbow
        if rw > 0 then
            fill_fn(bb, ox + lx, oy + y + i, rw, 1)
        end
    end
end

-- Draw a multi-line sequence of boxes, computing which corners of each box are
-- genuine outer corners of the combined shape (per column run).
function M.draw_boxes(bb, ox, oy, boxes, fill_fn)
    for _, b in ipairs(M.layout(boxes)) do
        M.draw_shaped_box(bb, ox, oy, b.x - M.SEL_PAD, b.y, b.w + 2 * M.SEL_PAD, b.h,
                          b.tl, b.tr, b.bl, b.br, fill_fn)
    end
end

return M
