--[[
Hilite — keyboard-driven highlight selector for KOReader.

No dedicated opening key (every safe letter is taken by keyremap globals
or visel actions): open it from the menu — Keyreader → Hilite →
Select highlight. The overlay shows all highlights on the current page,
numbered in the right margin (same style as visel sentence labels).
Navigate between them with ←/→ or Tab/Shift+Tab, then act.

Keys (while the overlay is open):
  → / ←  Tab / S+Tab  next / previous highlight (wraps)
  0-9                  jump to numbered highlight (type the label as drawn: 01, 02, ...)
  Return / Enter       view note and text excerpt
  N                    edit note
  D                    delete highlight (asks for confirmation)
  Y                    copy text to clipboard
  Space / Esc / Back   close
]]

local Blitbuffer     = require("ffi/blitbuffer")
local Device         = require("device")
local Event          = require("ui/event")
local Geom           = require("ui/geometry")
local InfoMessage    = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget     = require("ui/widget/textwidget")
local UIManager      = require("ui/uimanager")
local util           = require("util")
local _              = require("gettext")
local Pluginaro      = require("pluginaro")
local DigitPick      = require("digitpick")
local HiliteList     = require("hilitelist")
local TopGuard       = require("topguard")
local Screen         = Device.screen

local STATUS_FACE = require("ui/font"):getFace("infofont", 14)
local LABEL_FACE  = require("ui/font"):getFace("infofont", 12)

----------------------------------------------------------------------
-- HiliteOverlay — display-only widget; all key handling is in Hilite.
----------------------------------------------------------------------

local HiliteOverlay = InputContainer:extend{
    name    = "hilite_overlay",
    doc     = nil,
    ui      = nil,
    items   = nil,  -- { ann, boxes, sbox } for each on-page highlight
    cur     = 0,    -- 0 = empty, else index into items
    num_buf = "",
}

function HiliteOverlay:init()
    self.dimen = Geom:new{ x=0, y=0, w=Screen:getWidth(), h=Screen:getHeight() }
    self.covers_fullscreen = false
    self.items   = {}
    self.cur     = 0
    self.num_buf = ""
    self:_collect()
end

-- Collect highlights whose screen boxes intersect the current page.
function HiliteOverlay:_collect()
    local anns = self.ui and self.ui.annotation and self.ui.annotation.annotations
    if not anns then return end
    local sh = Screen:getHeight()
    for _, ann in ipairs(anns) do
        if ann.pos0 and ann.pos1 then
            local ok, boxes = pcall(function()
                return self.doc:getScreenBoxesFromPositions(ann.pos0, ann.pos1, true)
            end)
            if ok and boxes and #boxes > 0 then
                local on_screen, min_y, sbox = false, math.huge, nil
                for _, b in ipairs(boxes) do
                    if b.y < sh and b.y + b.h > 0 then
                        on_screen = true
                        if b.y < min_y then min_y = b.y; sbox = b end
                    end
                end
                if on_screen and sbox then
                    table.insert(self.items, { ann = ann, boxes = boxes, sbox = sbox })
                end
            end
        end
    end
    table.sort(self.items, function(a, b) return a.sbox.y < b.sbox.y end)
    self.cur = #self.items > 0 and 1 or 0
end

function HiliteOverlay:_refresh()
    UIManager:setDirty("all", "ui")
end

----------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------

function HiliteOverlay:paintTo(bb, x, y)
    if self.cur > 0 and self.items[self.cur] then
        for _, b in ipairs(self.items[self.cur].boxes) do
            bb:paintRect(x + b.x - 1,       y + b.y, 3, b.h, Blitbuffer.COLOR_BLACK)
            bb:paintRect(x + b.x + b.w - 2, y + b.y, 3, b.h, Blitbuffer.COLOR_BLACK)
        end
    end
    self:_draw_labels(bb, x, y)
    self:_draw_status(bb, x, y)
end

function HiliteOverlay:_draw_labels(bb, ox, oy)
    if #self.items == 0 then return end
    local sh = Screen:getHeight()
    local sw = Screen:getWidth()
    -- Right margin: find the rightmost edge of any highlight box on the page.
    local page_right = 0
    for _, item in ipairs(self.items) do
        for _, b in ipairs(item.boxes) do
            local edge = b.x + b.w
            if edge > page_right then page_right = edge end
        end
    end
    local margin = sw - page_right
    if margin < 8 then return end

    for i, item in ipairs(self.items) do
        local sbox = item.sbox
        if sbox.y >= 0 and sbox.y < sh then
            local active = (i == self.cur)
            local lbl = DigitPick.label(i, #self.items)
            local tw = TextWidget:new{
                text    = lbl,
                face    = LABEL_FACE,
                fgcolor = active and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
            }
            local sz = tw:getSize()
            local r  = math.min(
                math.floor(math.max(sz.w, sz.h) / 2) + 4,
                math.floor(margin / 2) - 2)
            if r >= 4 then
                local cx = ox + page_right + math.floor(margin / 2)
                local cy = oy + sbox.y + math.floor(sbox.h / 2)
                bb:paintCircle(cx, cy, r, Blitbuffer.COLOR_BLACK, r)
                if not active then
                    bb:paintCircle(cx, cy, r - 2, Blitbuffer.COLOR_WHITE, r - 2)
                end
                tw:paintTo(bb, cx - math.floor(sz.w / 2), cy - math.floor(sz.h / 2))
            end
            tw:free()
        end
    end
end

function HiliteOverlay:_draw_status(bb, ox, oy)
    local txt
    if #self.items == 0 then
        txt = "HILITE \xC2\xB7 no highlights \xC2\xB7 Esc quit"
    else
        local item = self.items[self.cur]
        local note = (item and item.ann.note and item.ann.note ~= "") and " [note]" or ""
        local buf  = (self.num_buf ~= "") and (" #"..self.num_buf.."_") or ""
        txt = ("HILITE %d/%d%s%s \xC2\xB7 Ret view \xC2\xB7 N note \xC2\xB7 D del \xC2\xB7 Y cp"):format(
            self.cur, #self.items, buf, note)
    end
    local sw      = Screen:getWidth()
    local TOP_PAD = 18
    local BOT_PAD = 7
    local LINE_GAP = 4

    local mode_txt = (txt or ""):match("^(%S+)") or ""
    local rest_txt = (txt or ""):match("^%S+(.*)") or ""
    local segs = { {t=mode_txt, bold=true, italic=true} }
    local buf  = ""
    for i = 1, #rest_txt do
        local c    = rest_txt:sub(i, i)
        local prev = i > 1           and rest_txt:sub(i-1, i-1) or ""
        local nxt  = i < #rest_txt   and rest_txt:sub(i+1, i+1) or ""
        if c:match("[A-Z]") and not prev:match("[a-zA-Z]") and not nxt:match("[a-zA-Z]") then
            if buf ~= "" then table.insert(segs, {t=buf,      bold=false, italic=false}); buf="" end
            table.insert(segs,                   {t=c:lower(), bold=true,  italic=false})
        else
            buf = buf .. c
        end
    end
    if buf ~= "" then table.insert(segs, {t=buf, bold=false, italic=false}) end

    local widgets = {}
    local total_w, total_h = 0, 0
    for _, seg in ipairs(segs) do
        local tw = TextWidget:new{
            text=seg.t, face=STATUS_FACE, bold=seg.bold, italic=seg.italic,
            fgcolor=Blitbuffer.COLOR_BLACK,
        }
        local sz = tw:getSize()
        table.insert(widgets, {tw=tw, w=sz.w, h=sz.h})
        total_w = total_w + sz.w
        if sz.h > total_h then total_h = sz.h end
    end

    local bar_h  = TOP_PAD + total_h + LINE_GAP + 2 + BOT_PAD
    bb:paintRect(ox, oy, sw, bar_h, Blitbuffer.COLOR_WHITE)

    local line_x = ox + math.floor((sw - total_w) / 2)
    local cx     = line_x
    for _, entry in ipairs(widgets) do
        entry.tw:paintTo(bb, cx, oy + TOP_PAD)
        cx = cx + entry.w
        entry.tw:free()
    end

    bb:paintRect(line_x, oy + TOP_PAD + total_h + LINE_GAP, total_w, 2, Blitbuffer.COLOR_BLACK)
end

----------------------------------------------------------------------
-- Navigation
----------------------------------------------------------------------

function HiliteOverlay:_move(delta)
    if #self.items == 0 then return end
    self.num_buf = ""
    self.cur = ((self.cur - 1 + delta) % #self.items) + 1
    self:_refresh()
end

function HiliteOverlay:_num_input(digit)
    if #self.items == 0 then return end
    self.num_buf = self.num_buf .. digit
    -- Typed digits are matched against the labels exactly as drawn
    -- (zero-padded to the list width), see digitpick.lua.
    local status, n = DigitPick.match(self.num_buf, #self.items)
    if status == "pick" then self.cur = n end
    if status ~= "wait" then self.num_buf = "" end
    self:_refresh()
end

----------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------

function HiliteOverlay:_cur_item()
    return (self.cur > 0) and self.items[self.cur] or nil
end

function HiliteOverlay:_do_view()
    local item = self:_cur_item()
    if not item then return end
    local ann, parts = item.ann, {}
    if ann.note and ann.note ~= "" then
        table.insert(parts, "Note: " .. ann.note)
    end
    local txt = ann.text or ""
    if txt ~= "" then
        local excerpt = txt:sub(1, 300)
        table.insert(parts, "Text: " .. (txt:len() > 300 and excerpt.."…" or excerpt))
    end
    if ann.datetime then table.insert(parts, "Added: " .. ann.datetime) end
    UIManager:show(InfoMessage:new{
        text = #parts > 0 and table.concat(parts, "\n\n") or "(no details)"
    })
end

function HiliteOverlay:_do_yank()
    local item = self:_cur_item()
    local text = item and item.ann.text or ""
    if text == "" then
        UIManager:show(InfoMessage:new{ text = "nothing to copy", timeout = 2 })
        return
    end
    if Device.input and Device.input.setClipboardText then
        Device.input.setClipboardText(util.cleanupSelectedText(text))
        UIManager:show(InfoMessage:new{ text = "copied", timeout = 2 })
    else
        UIManager:show(InfoMessage:new{ text = "clipboard unavailable", timeout = 2 })
    end
end

-- Delete the current highlight after a confirmation (see HiliteList). The
-- ConfirmBox sits on top of the overlay; `confirming` makes the Hilite key
-- handlers stand down until it is answered.
function HiliteOverlay:_do_delete(controller)
    local item = self:_cur_item()
    if not item then return end
    if self.confirming then return end
    local function perform()
        self.confirming = false
        if not HiliteList.delete(self.ui, item.ann, function(name, args)
            return Event:new(name, args)
        end) then
            UIManager:show(InfoMessage:new{ text = _("Could not delete the highlight"), timeout = 3 })
            self:_refresh()
            return
        end
        for i, it in ipairs(self.items) do
            if it == item then table.remove(self.items, i); break end
        end
        if #self.items == 0 then
            self.cur = 0
            controller:_close_overlay()
            return
        end
        if self.cur > #self.items then self.cur = #self.items end
        self:_refresh()
    end
    if not HiliteList.needs_confirm(item.ann) then
        perform()
        return
    end
    local ConfirmBox = require("ui/widget/confirmbox")
    self.confirming = true
    UIManager:show(ConfirmBox:new{
        text            = HiliteList.confirm_text(item.ann, _),
        ok_text         = _("Delete"),
        ok_callback     = perform,
        cancel_callback = function() self.confirming = false end,
    })
end

function HiliteOverlay:_do_note(controller)
    local item = self:_cur_item()
    if not item then return end
    local ann, ui = item.ann, self.ui
    local InputDialog = require("ui/widget/inputdialog")
    local dlg
    dlg = InputDialog:new{
        title = _("Edit note"),
        input = ann.note or "",
        buttons = {{
            {
                text     = _("Cancel"),
                id       = "close",
                callback = function() UIManager:close(dlg) end,
            },
            {
                text             = _("Save"),
                is_enter_default = true,
                callback         = function()
                    local note = dlg:getInputText()
                    UIManager:close(dlg)
                    HiliteList.set_note(ui, ann, note, function(name, args)
                        return Event:new(name, args)
                    end)
                    controller:_close_overlay()
                end,
            },
        }},
    }
    UIManager:show(dlg)
end

----------------------------------------------------------------------
-- Hilite — InputContainer owning key_events and driving HiliteOverlay.
----------------------------------------------------------------------

local Hilite = InputContainer:extend{
    name           = "keyreader_hilite",
    active_overlay = nil,
}

function Hilite:init()
    self.active_overlay = nil
    self.key_events = {
        HiliteSpace    = { { " " } },
        HiliteMoveNext = { { "Tab" }, { "Right" } },
        HiliteMovePrev = { { "Shift", "Tab" }, { "Left" } },
        -- SDL emits keycode 13 (Enter) as the key name "Press", not
        -- "Return"/"Enter" (see overlay.lua and visel controller.lua's
        -- ViselConfirm) — bind all three or Enter is dead on desktop.
        HiliteConfirm  = { { "Return" }, { "Enter" }, { "Press" } },
        HiliteEsc      = { { "Esc" } },
        HiliteBack     = { { "Back" } },
        HiliteN        = { { "N" } },
        HiliteD        = { { "D" } },
        HiliteY        = { { "Y" } },
        HiliteNoop_V   = { { "V" } },
        HiliteNoop_I   = { { "I" } },
        HiliteNoop_F   = { { "F" } },
    }
    for d = 0, 9 do
        self.key_events["HiliteDigit" .. d] = { { tostring(d) } }
    end
    -- Stand down while any other window (the note dialog, the delete
    -- ConfirmBox, an InfoMessage, ...) sits above the overlay on UIManager's
    -- stack, so keys typed there never act on the highlight underneath.
    -- `confirming` is kept as a second, stack-independent reason. The
    -- Hilite* digit handlers are assigned on the class below, so wrap after
    -- they exist (they do: this runs at instantiation time).
    TopGuard.guard_handlers(self, {
        overlay = function(me) return me.active_overlay end,
        blocked = function(me) return me.active_overlay.confirming == true end,
        on_gone = function(me) me:_close_overlay() end,
    })
    if self.ui and self.ui.active_widgets then
        table.insert(self.ui.active_widgets, 1, self)
    end
end

function Hilite:onHiliteSpace()
    if self.active_overlay then
        self:_close_overlay()
        return true
    end
    return false
end

-- Consume V, I, F when hilite overlay is open so they don't reach Visel
-- (V opens Vortuyo, I is page-flash, F is highlight).
function Hilite:onHiliteNoop_V()
    return self.active_overlay ~= nil
end
function Hilite:onHiliteNoop_I()
    return self.active_overlay ~= nil
end
function Hilite:onHiliteNoop_F()
    return self.active_overlay ~= nil
end

----------------------------------------------------------------------
-- Open / close
----------------------------------------------------------------------

function Hilite:onHiliteOpen()
    if self.active_overlay then
        self:_close_overlay()
        return true
    end
    if Pluginaro.overlay_active(self.ui) then return false end
    if not self.ui or not self.ui.document then return false end
    if not self.ui.rolling then return false end
    local ok, ov = pcall(HiliteOverlay.new, HiliteOverlay, {
        doc = self.ui.document,
        ui  = self.ui,
    })
    if not ok then
        UIManager:show(InfoMessage:new{ text = _("Hilite error: ") .. tostring(ov) })
        return true
    end
    self.active_overlay = ov
    Pluginaro.claim_overlay(self.ui, "hilite")
    UIManager:show(ov)
    UIManager:setDirty("all", "ui")
    return true
end

-- Book is closing (Keyreader:onCloseDocument): drop the overlay and its claim.
-- Idempotent.
function Hilite:shutdown()
    local ok = pcall(self._close_overlay, self)
    if not ok then self.active_overlay = nil end
end

function Hilite:_close_overlay()
    if self.active_overlay then
        UIManager:close(self.active_overlay)
        self.active_overlay = nil
        -- Owner-checked release: never drops a claim held by another
        -- family overlay (visel / kopad).
        Pluginaro.release_overlay(self.ui, "hilite")
        UIManager:setDirty(self.ui, "ui")
    end
end

----------------------------------------------------------------------
-- Navigation
----------------------------------------------------------------------

function Hilite:onHiliteMoveNext()
    if not self.active_overlay then return false end
    self.active_overlay:_move(1)
    return true
end

function Hilite:onHiliteMovePrev()
    if not self.active_overlay then return false end
    self.active_overlay:_move(-1)
    return true
end

function Hilite:onHiliteConfirm()
    if not self.active_overlay then return false end
    self.active_overlay:_do_view()
    return true
end

function Hilite:onHiliteEsc()
    if not self.active_overlay then return false end
    self:_close_overlay()
    return true
end

function Hilite:onHiliteBack() return self:onHiliteEsc() end

----------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------

function Hilite:onHiliteN()
    if not self.active_overlay then return false end
    self.active_overlay:_do_note(self)
    return true
end

function Hilite:onHiliteD()
    if not self.active_overlay then return false end
    self.active_overlay:_do_delete(self)
    return true
end

function Hilite:onHiliteY()
    if not self.active_overlay then return false end
    self.active_overlay:_do_yank()
    return true
end

----------------------------------------------------------------------
-- Digit jump
----------------------------------------------------------------------

do
    for d = 0, 9 do
        Hilite["onHiliteDigit" .. d] = function(self)
            if not self.active_overlay then return false end
            self.active_overlay:_num_input(tostring(d))
            return true
        end
    end
end

----------------------------------------------------------------------
-- Menu
----------------------------------------------------------------------

function Hilite:getMenuItems()
    return {
        {
            text = _("Hilite"),
            sub_item_table = {
                {
                    text     = _("Select highlight"),
                    callback = function() self:onHiliteOpen() end,
                },
            },
        },
    }
end

return Hilite
