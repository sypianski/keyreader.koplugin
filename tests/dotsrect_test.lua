-- visel/dotsrect.lua: the rectangle refreshed by the waiting animation. Pure Lua.
package.path = "./?.lua;" .. package.path
local R = require("visel.dotsrect")

local r = R.compute(0, 0, 60, 40, 900, 30, 1000)
assert(r.y == 60 and r.h == 40, "second status line only")
assert(r.x <= 900 - 30 and r.x + r.w >= 900, "covers the widest frame up to panel_right")
assert(r.w < 100, "tiny compared with the screen")
assert(r.w * r.h < 1000 * 1400 / 50, "far below 2% of a full-screen refresh")

-- Clamped to the screen.
local edge = R.compute(0, 0, 60, 40, 995, 30, 1000)
assert(edge.x + edge.w <= 1000)
local left = R.compute(0, 0, 60, 40, 10, 30, 1000)
assert(left.x >= 0)

-- Non-zero origin.
local o = R.compute(5, 7, 60, 40, 500, 30, 1000)
assert(o.y == 67)

-- Degenerate sizes never produce an empty rectangle.
local z = R.compute(0, 0, 0, 0, 100, 0, 1000)
assert(z.w >= 1 and z.h >= 1)
print("dotsrect_test: ok")
