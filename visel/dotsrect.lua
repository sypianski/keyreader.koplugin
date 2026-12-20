--[[
DotsRect — the screen rectangle that the "generating" dots occupy.

The waiting animation in visel/overlay.lua used to refresh the whole screen
every 0.35 s, which on e-ink means a flashing page for as long as the AI
answers. Only the dots change between frames, so only their rectangle is sent
to the panel (fast mode).

The dots are right-aligned at the band's right edge (panel_right) on the second
status line, which starts at status-bar height `bar_h` and is `sec_h` high.
Frames of 1..3 dots all fit in the width of three dots, so one rectangle
covers every frame; a small margin absorbs glyph side bearings.

Pure Lua (tests/dotsrect_test.lua).
]]

local DotsRect = {}

local MARGIN = 6

-- ox, oy: where the status bar is painted (paintTo origin).
-- bar_h, sec_h: heights of the status bar and of the second line pane.
-- panel_right: x of the right edge the dots are aligned to.
-- max_dots_w: width of the widest frame (three dots).
-- screen_w: clamp, so the rectangle never leaves the screen.
-- Returns { x, y, w, h } in screen coordinates.
function DotsRect.compute(ox, oy, bar_h, sec_h, panel_right, max_dots_w, screen_w)
    local x0 = panel_right - max_dots_w - MARGIN
    local x1 = panel_right + MARGIN
    if screen_w then
        if x0 < ox then x0 = ox end
        if x1 > ox + screen_w then x1 = ox + screen_w end
    end
    return { x = x0, y = oy + bar_h, w = math.max(x1 - x0, 1), h = math.max(sec_h, 1) }
end

return DotsRect
