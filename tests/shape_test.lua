-- visel/shape.lua: column-aware normalisation of multi-line selection boxes. Pure Lua.
package.path = "./?.lua;" .. package.path
local shape = require("visel.shape")

local function box(x, y, w, h) return { x = x, y = y, w = w, h = h or 20 } end

-- Single column: line 1 keeps its left edge and runs to the right edge,
-- last line starts at the left edge and keeps its right end.
do
    local n = shape.normalize_box_edges({ box(150, 100, 100), box(50, 120, 200), box(50, 140, 80) })
    assert(n[1].x == 150 and n[1].x + n[1].w == 250)
    assert(n[2].x == 50 and n[2].x + n[2].w == 250)
    assert(n[3].x == 50 and n[3].x + n[3].w == 130)
    assert(#shape.split_columns({ box(150, 100, 100), box(50, 120, 200), box(50, 140, 80) }) == 1)
end

-- Two columns, left x 50..250 and right x 350..550. Selection runs from the
-- middle of the left column's bottom into the top of the right column.
do
    local boxes = {
        box(150, 500, 100),      -- left col, last visible line, starts mid-line
        box(50, 520, 200),       -- left col
        box(50, 540, 200),       -- left col (bottom)
        box(350, 100, 200),      -- right col top: y jumps back up
        box(350, 120, 120),      -- right col, selection ends mid-line
    }
    local runs = shape.split_columns(boxes)
    assert(#runs == 2 and #runs[1] == 3 and #runs[2] == 2, "two column runs")
    local n = shape.normalize_box_edges(boxes)
    assert(#n == 5)
    for i = 1, 3 do
        assert(n[i].x >= 50 and n[i].x + n[i].w <= 250, "left run stays inside the left column, box " .. i)
    end
    for i = 4, 5 do
        assert(n[i].x >= 350 and n[i].x + n[i].w <= 550, "right run stays inside the right column, box " .. i)
    end
    -- exact edges: first line of the right run keeps its left edge (350), runs to 550
    assert(n[4].x == 350 and n[4].x + n[4].w == 550)
    assert(n[5].x == 350 and n[5].x + n[5].w == 470)

    -- Corner flags are per run: the right run's first box has outer top
    -- corners, the left run's last box has outer bottom corners.
    local lay = shape.layout(boxes)
    assert(lay[3].bl and lay[3].br, "left run closes its own shape")
    assert(lay[4].tl and lay[4].tr, "right run opens its own shape")
    assert(not lay[2].bl or lay[2].x == lay[3].x)
end

-- A selection entirely inside the right column is untouched.
do
    local boxes = { box(400, 100, 150), box(350, 120, 200), box(350, 140, 90) }
    assert(#shape.split_columns(boxes) == 1)
    local n = shape.normalize_box_edges(boxes)
    assert(n[1].x == 400 and n[2].x == 350 and n[3].x == 350)
end

-- Two boxes on ONE line (line broken at a footnote mark) are not columns.
do
    assert(#shape.split_columns({ box(50, 100, 100), box(150, 100, 100), box(50, 120, 100) }) == 1)
end

-- Degenerate inputs.
assert(#shape.layout({}) == 0)
assert(#shape.normalize_box_edges({ box(1, 2, 3, 4) }) == 1)

-- draw_boxes paints the two column runs as separate shapes (spy on fill_fn).
do
    local left_max, right_min = -math.huge, math.huge
    local function fill(_, ax, ay, aw, ah)
        if ax + aw <= 300 then left_max = math.max(left_max, ax + aw) end
        if ax >= 300 then right_min = math.min(right_min, ax) end
        assert(not (ax < 300 and ax + aw > 300), "a strip must not cross the gutter")
    end
    shape.draw_boxes(nil, 0, 0, {
        box(150, 500, 100), box(50, 520, 200), box(350, 100, 200), box(350, 120, 120),
    }, fill)
    assert(left_max <= 250 + shape.SEL_PAD + 1)
    assert(right_min >= 350 - shape.SEL_PAD - shape.SEL_BOW - 1)
end
print("shape_test: ok")
