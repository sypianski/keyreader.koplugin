-- hilitelist.lua: deleting a highlight / changing its note and the
-- AnnotationsModified event + counters that go with it. Pure Lua; ui is a
-- stand-in for the parts of ReaderUI that hilite and visel touch.
package.path = "./?.lua;" .. package.path
local HL = require("hilitelist")

local function new_event(name, args) return { name = name, args = args } end

-- Build a fake ui. `with_api` adds ui.highlight.deleteHighlight, which
-- mimics KOReader's ReaderHighlight:deleteHighlight ->
-- ReaderBookmark:removeItemByIndex (remove, then notes -1 / highlights -1).
local function make_ui(anns, with_api, api_fails)
    local ui = { annotation = { annotations = anns }, events = {}, api_calls = {} }
    function ui:handleEvent(ev) table.insert(self.events, ev) end
    if with_api then
        ui.highlight = {}
        function ui.highlight:deleteHighlight(index)
            table.insert(ui.api_calls, index)
            if api_fails then error("boom") end
            local item = table.remove(anns, index)
            local args = { item, index_modified = -index }
            if item.note then args.nb_notes_added = -1
            elseif item.drawer then args.nb_highlights_added = -1 end
            ui:handleEvent(new_event("AnnotationsModified", args))
        end
    end
    return ui
end

local function mk(text, note)
    return { text = text, note = note, drawer = "lighten", pos0 = "a", pos1 = "b" }
end

local function expect_event(ui, n, item, hl, notes)
    local ev = ui.events[n]
    assert(ev and ev.name == "AnnotationsModified", "event " .. n .. " missing")
    assert(ev.args[1] == item, "event carries the wrong annotation")
    assert(ev.args.nb_highlights_added == hl,
        ("nb_highlights_added: got %s want %s"):format(tostring(ev.args.nb_highlights_added), tostring(hl)))
    assert(ev.args.nb_notes_added == notes,
        ("nb_notes_added: got %s want %s"):format(tostring(ev.args.nb_notes_added), tostring(notes)))
end

-- 1. pure helpers
do
    assert(HL.has_note(mk("x", "n")) and not HL.has_note(mk("x")) and not HL.has_note(mk("x", "")))
    local c = HL.removal_counters(mk("x"))
    assert(c.nb_highlights_added == -1 and c.nb_notes_added == nil)
    c = HL.removal_counters(mk("x", "n"))
    assert(c.nb_notes_added == -1 and c.nb_highlights_added == nil)
    c = HL.note_counters(nil, "new")
    assert(c.nb_highlights_added == -1 and c.nb_notes_added == 1)
    c = HL.note_counters("old", nil)
    assert(c.nb_highlights_added == 1 and c.nb_notes_added == -1)
    c = HL.note_counters("", "")
    assert(next(c) == nil)
    c = HL.note_counters("old", "newer")
    assert(next(c) == nil, "editing an existing note must not change counters")
    assert(HL.find_index({ 1, 2 }, 2) == 2 and HL.find_index({ 1 }, 9) == nil and HL.find_index(nil, 1) == nil)
end

-- 2. delete through the KOReader API: plain highlight, then one with a note
for _, case in ipairs({ { note = nil, hl = -1, notes = nil }, { note = "keep me", hl = nil, notes = -1 } }) do
    local a, b, c = mk("a"), mk("b", case.note), mk("c")
    local anns = { a, b, c }
    local ui = make_ui(anns, true)
    assert(HL.delete(ui, b, new_event) == true)
    assert(#anns == 2 and anns[1] == a and anns[2] == c, "wrong annotation removed")
    assert(#ui.api_calls == 1 and ui.api_calls[1] == 2, "deleteHighlight not called with the index")
    assert(#ui.events == 1)
    expect_event(ui, 1, b, case.hl, case.notes)
end

-- 3. delete by hand (no ui.highlight API): same counters, index_modified
for _, case in ipairs({ { note = nil, hl = -1, notes = nil }, { note = "keep me", hl = nil, notes = -1 } }) do
    local a, b = mk("a"), mk("b", case.note)
    local anns = { a, b }
    local ui = make_ui(anns, false)
    assert(HL.delete(ui, b, new_event) == true)
    assert(#anns == 1 and anns[1] == a)
    assert(#ui.events == 1)
    expect_event(ui, 1, b, case.hl, case.notes)
    assert(ui.events[1].args.index_modified == -2)
end

-- 4. API raises before removing anything -> manual path, exactly one removal
do
    local a, b = mk("a"), mk("b", "n")
    local anns = { a, b }
    local ui = make_ui(anns, true, true)
    assert(HL.delete(ui, a, new_event) == true)
    assert(#anns == 1 and anns[1] == b)
    assert(#ui.events == 1)
    expect_event(ui, 1, a, -1, nil)
end

-- 5. delete of something not in the list / no annotation store
do
    local anns = { mk("a") }
    local ui = make_ui(anns, true)
    assert(HL.delete(ui, mk("zzz"), new_event) == false)
    assert(#anns == 1 and #ui.events == 0)
    assert(HL.delete({}, anns[1], new_event) == false)
    assert(HL.delete(nil, anns[1], new_event) == false)
end

-- 6. a failing event handler never propagates
do
    local a = mk("a")
    local ui = make_ui({ a }, false)
    function ui:handleEvent() error("handler exploded") end
    assert(HL.delete(ui, a, new_event) == true)
end

-- 7. set_note: new note, edit, clear, unchanged, "" normalisation
do
    local a = mk("a")
    local ui = make_ui({ a }, false)
    assert(HL.set_note(ui, a, "first", new_event) == true and a.note == "first")
    expect_event(ui, 1, a, -1, 1)
    assert(ui.events[1].args.index_modified == nil, "edits must not set index_modified")

    -- editing an existing note: event still sent (datetime stamp) but no counters
    assert(HL.set_note(ui, a, "second", new_event) == true and a.note == "second")
    expect_event(ui, 2, a, nil, nil)

    -- unchanged note: nothing happens
    assert(HL.set_note(ui, a, "second", new_event) == false)
    assert(#ui.events == 2)

    -- clearing: "" is stored as nil (KOReader treats "" as a note)
    assert(HL.set_note(ui, a, "", new_event) == true and a.note == nil)
    expect_event(ui, 3, a, 1, -1)

    -- clearing a note that is already absent
    assert(HL.set_note(ui, a, "", new_event) == false)
    assert(#ui.events == 3)
end

-- 8. confirmation policy and text
do
    local plain, noted = mk("a"), mk("b", "my note")
    local saved = HL.CONFIRM_ALL
    HL.CONFIRM_ALL = true
    assert(HL.needs_confirm(plain) and HL.needs_confirm(noted))
    HL.CONFIRM_ALL = false
    assert(not HL.needs_confirm(plain) and HL.needs_confirm(noted),
        "a highlight with a note must always be confirmed")
    HL.CONFIRM_ALL = saved
    assert(HL.confirm_text(plain) == "Delete this highlight?")
    local t = HL.confirm_text(noted)
    assert(t:find("its note", 1, true) and t:find("my note", 1, true))
    local long = HL.confirm_text(mk("c", string.rep("x", 500)))
    assert(#long < 260 and long:find("...", 1, true))
    assert(HL.confirm_text(plain, function(s) return "<" .. s .. ">" end) == "<Delete this highlight?>")
end

-- 9. collect: on-screen filter, topmost box, sort, failing get_boxes skipped
do
    local a = { pos0 = 1, pos1 = 2, id = "a" }
    local b = { pos0 = 3, pos1 = 4, id = "b" }
    local off = { pos0 = 5, pos1 = 6, id = "off" }
    local bad = { pos0 = 7, pos1 = 8, id = "bad" }
    local nopos = { id = "nopos" }
    local boxes = {
        a   = { { x = 0, y = 500, w = 10, h = 20 }, { x = 0, y = 480, w = 10, h = 20 } },
        b   = { { x = 0, y = 100, w = 10, h = 20 } },
        off = { { x = 0, y = 2000, w = 10, h = 20 } },
    }
    local items = HL.collect({ a, b, off, bad, nopos }, function(ann)
        if ann.id == "bad" then error("no boxes") end
        return boxes[ann.id]
    end, 1000)
    assert(#items == 2)
    assert(items[1].ann == b and items[2].ann == a, "sorted top-down")
    assert(items[2].sbox.y == 480, "topmost on-screen box is the label anchor")
    assert(#HL.collect(nil, function() end, 1000) == 0)
end

-- 10. remove_item / details_text
do
    local x, y = {}, {}
    local list = { x, y }
    assert(HL.remove_item(list, x) == true and #list == 1 and list[1] == y)
    assert(HL.remove_item(list, x) == false and #list == 1)
    assert(HL.details_text({}) == "(no details)")
    local t = HL.details_text({ note = "n", text = string.rep("z", 400), datetime = "d" })
    assert(t:find("^Note: n\n\nText: z+\xE2\x80\xA6\n\nAdded: d$"), t)
    assert(HL.details_text({ text = "short" }) == "Text: short")
end

-- 11. edit_note_dialog with injected widgets: Save stores the note, emits the
-- event and calls on_saved; Cancel changes nothing.
do
    local shown, closed = {}, 0
    local UIM = { show = function(_, d) table.insert(shown, d) end,
                  close = function() closed = closed + 1 end }
    local ID = { new = function(_, o) o.getInputText = function() return o._typed end; return o end }
    local ann = { text = "t" }
    local anns = { ann }
    local ui = make_ui(anns, false)
    local saved = 0
    local dlg = HL.edit_note_dialog(ui, ann, {
        UIManager = UIM, InputDialog = ID, tr = function(x) return x end,
        new_event = new_event, on_saved = function() saved = saved + 1 end,
    })
    assert(shown[1] == dlg and dlg.title == "Edit note" and dlg.input == "")
    local cancel, save = dlg.buttons[1][1], dlg.buttons[1][2]
    cancel.callback()
    assert(closed == 1 and ann.note == nil and saved == 0 and #ui.events == 0)
    dlg._typed = "hello"
    save.callback()
    assert(closed == 2 and ann.note == "hello" and saved == 1)
    assert(#ui.events == 1 and ui.events[1].args.nb_notes_added == 1)
end

print("hilitelist_test: ok")
