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

-- 9. guard_handlers
do
    local calls = {}
    local obj = { key_events = { Foo = {}, Bar = {} }, blocked = false }
    function obj:onFoo() table.insert(calls, "foo"); return true end
    -- no onBar handler: must be skipped silently
    HL.guard_handlers(obj, function(me) return me.blocked end)
    assert(obj:onFoo() == true and #calls == 1)
    obj.blocked = true
    assert(obj:onFoo() == false and #calls == 1, "handler must stand down while blocked")
    obj.blocked = false
    assert(obj:onFoo() == true and #calls == 2)
    assert(obj.onBar == nil)
    HL.guard_handlers(nil, function() return true end)
    HL.guard_handlers({}, function() return true end)
end

print("hilitelist_test: ok")
