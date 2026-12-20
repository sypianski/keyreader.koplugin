--[[
HiliteList — the logic shared by the two "act on a saved highlight" UIs
(hilite.lua and the highlight focus of visel/overlay.lua): deleting a
highlight and changing its note, with the AnnotationsModified bookkeeping
KOReader expects.

No KOReader requires at load time (the Event class is resolved lazily, or
injected by tests), so tests/hilitelist_test.lua loads it under plain Lua.

KOReader's counting convention (readerannotation.lua
getNumberOfHighlightsAndNotes, readerbookmark.lua removeItemByIndex,
bookmarkbrowser.lua editBookmarkNote): an annotation WITH a note counts as a
note only, one WITHOUT a note counts as a highlight only. The statistics
plugin adds the nb_highlights_added / nb_notes_added fields of the event to
its per-book counters, so:
  delete highlight          -> { nb_highlights_added = -1 }
  delete highlight + note   -> { nb_notes_added = -1 }
  add a note                -> { nb_highlights_added = -1, nb_notes_added =  1 }
  remove a note             -> { nb_highlights_added =  1, nb_notes_added = -1 }
  change an existing note   -> no counter change
]]

local HiliteList = {}

-- Ask for confirmation before deleting ANY highlight (true), or only one that
-- carries a note (false). A noted highlight is always confirmed.
HiliteList.CONFIRM_ALL = true

local function default_new_event(name, args)
    return require("ui/event"):new(name, args)
end

-- KOReader keeps an absent note as nil; "" would still count as a note there.
local function norm_note(note)
    if note == nil or note == "" then return nil end
    return note
end

function HiliteList.has_note(ann)
    return type(ann) == "table" and norm_note(ann.note) ~= nil
end

-- Index of `ann` (by identity) in the annotations array, or nil.
function HiliteList.find_index(anns, ann)
    if type(anns) ~= "table" then return nil end
    for i = #anns, 1, -1 do
        if anns[i] == ann then return i end
    end
    return nil
end

-- Counter fields for deleting `ann`.
function HiliteList.removal_counters(ann)
    if HiliteList.has_note(ann) then
        return { nb_notes_added = -1 }
    end
    return { nb_highlights_added = -1 }
end

-- Counter fields for replacing a note `old` by `new`; empty table = no change.
function HiliteList.note_counters(old, new)
    local had, has = norm_note(old) ~= nil, norm_note(new) ~= nil
    if not had and has then
        return { nb_highlights_added = -1, nb_notes_added = 1 }
    elseif had and not has then
        return { nb_highlights_added = 1, nb_notes_added = -1 }
    end
    return {}
end

function HiliteList.needs_confirm(ann)
    return HiliteList.CONFIRM_ALL or HiliteList.has_note(ann)
end

-- Text of the confirmation box. `tr` is an optional gettext function.
function HiliteList.confirm_text(ann, tr)
    tr = tr or function(s) return s end
    if not HiliteList.has_note(ann) then
        return tr("Delete this highlight?")
    end
    local note = ann.note
    if #note > 160 then note = note:sub(1, 160) .. "..." end
    return tr("Delete this highlight and its note?") .. "\n\n" .. note
end

local function emit(ui, new_event, args)
    return pcall(function()
        ui:handleEvent((new_event or default_new_event)("AnnotationsModified", args))
    end)
end

-- Delete `ann` from the book. Prefers KOReader's own API
-- (ReaderHighlight:deleteHighlight -> ReaderBookmark:removeItemByIndex, which
-- removes the item, sends AnnotationsModified with the right counters and
-- updates the footer); falls back to doing the same by hand when the API is
-- missing or fails. Returns true when the annotation is gone.
function HiliteList.delete(ui, ann, new_event)
    local anns = ui and ui.annotation and ui.annotation.annotations
    if type(anns) ~= "table" then return false end
    local idx = HiliteList.find_index(anns, ann)
    if not idx then return false end
    local rh = ui.highlight
    if rh and type(rh.deleteHighlight) == "function" then
        pcall(rh.deleteHighlight, rh, idx)
        if not HiliteList.find_index(anns, ann) then return true end
        -- API failed before removing anything: fall through to the manual path.
        idx = HiliteList.find_index(anns, ann)
    end
    local args = HiliteList.removal_counters(ann)
    table.remove(anns, idx)
    table.insert(args, 1, ann)
    args.index_modified = -idx
    emit(ui, new_event, args)
    return true
end

-- Set (or clear) the note of `ann` and tell KOReader. Returns true when the
-- note actually changed.
function HiliteList.set_note(ui, ann, note, new_event)
    if type(ann) ~= "table" then return false end
    note = norm_note(note)
    if note == norm_note(ann.note) then return false end
    local args = HiliteList.note_counters(ann.note, note)
    ann.note = note
    table.insert(args, 1, ann)
    -- No index_modified: ReaderAnnotation:onAnnotationsModified then stamps
    -- datetime_updated, which is right for an edited annotation.
    emit(ui, new_event, args)
    return true
end

-- Wrap every key handler named in obj.key_events so that it stands down
-- (returns false) while `blocked(obj)` is true — used while a ConfirmBox sits
-- on top of an overlay, so keys that fall through the dialog don't also drive
-- the overlay underneath.
function HiliteList.guard_handlers(obj, blocked)
    if type(obj) ~= "table" or type(obj.key_events) ~= "table" then return end
    for name in pairs(obj.key_events) do
        local key = "on" .. name
        local handler = obj[key]
        if type(handler) == "function" then
            obj[key] = function(self, ...)
                if blocked(self) then return false end
                return handler(self, ...)
            end
        end
    end
end

return HiliteList
