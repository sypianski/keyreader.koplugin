--[[
Re-measure the on-screen boxes of already collected sentences/words.

visel keeps a screen box (sbox) on every sentence and word.  After the overlay
scrolls the document (selection extended onto the next page) those boxes still
describe the PREVIOUS page, so labels and flash underlines were drawn at stale
positions.  refresh() recomputes them for the page that is shown now; an item
that is no longer on screen ends up with sbox == nil, which every drawing path
already treats as "nothing to draw".

Pure Lua, no KOReader requires (the document is a parameter).
]]

local BoxRefresh = {}

-- First screen box of the span xp0..xp1, or nil when it has none / on error.
function BoxRefresh.first_box(doc, xp0, xp1)
    if not xp0 or not xp1 then return nil end
    local ok, boxes = pcall(doc.getScreenBoxesFromPositions, doc, xp0, xp1, true)
    if ok and type(boxes) == "table" then return boxes[1] end
    return nil
end

-- items: sentences ({ xp0, xp1, sbox, word_list }) or plain words.
-- screen_h (optional): boxes entirely outside [0, screen_h) become nil.
function BoxRefresh.refresh(doc, items, screen_h)
    local function on_screen(b)
        if not b then return nil end
        if screen_h and (b.y >= screen_h or b.y + b.h <= 0) then return nil end
        return b
    end
    for _, item in ipairs(items) do
        local wl = item.word_list
        if wl then
            for _, w in ipairs(wl) do
                w.sbox = on_screen(BoxRefresh.first_box(doc, w.xp0, w.xp1))
            end
            -- A sentence is labelled where its first word is.
            item.sbox = wl[1] and wl[1].sbox or nil
        else
            item.sbox = on_screen(BoxRefresh.first_box(doc, item.xp0, item.xp1))
        end
    end
    return items
end

return BoxRefresh
