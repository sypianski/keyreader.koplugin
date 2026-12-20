--[[
Keyreader — physical-keyboard kit for KOReader.

Bundles five sub-controllers under one plugin:
  • keyremap   — Colemak global shortcuts (T/A or ,/.  = next/prev, L=ToC, …)
  • palette    — fuzzy command palette over the upper menu (O)
  • wordsearch — fuzzy picker over visible screen words (D)
  • visel      — visual sentence/word selection on EPUB (Space)
  • menupage   — . / , page Menu and TouchMenu; smaller circular hint
                 boxes; in-box ☞ on focus; shrunk ToC collapse arrows

On load, the plugin also permanently disables the built-in crosshair text
selector (H / StartHighlightIndicator in ReaderHighlight) — it conflicts with
physical-keyboard workflows and cannot be suppressed via active_widgets alone.

Each sub-controller is its own InputContainer instance: it self-registers in
self.ui.active_widgets so it receives key events even when sub-dialogs sit on
top of the reader, and it owns its own key_events table. We instantiate them
here so the user only has one entry in Settings → Plugin management.
]]

local Blitbuffer      = require("ffi/blitbuffer")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local UIManager       = require("ui/uimanager")
local logger          = require("logger")
local _               = require("gettext")
local Pluginaro       = require("pluginaro")
local KeyStrip        = require("keystrip")
local SafeWrap        = require("safewrap")
local MenuOrder       = require("menuorder")
local MenuOpts        = require("menuopts")

local Keyreader = WidgetContainer:extend{
    name        = "keyreader",
    is_doc_only = false,
}

local function safe_require(modname)
    local ok, mod = pcall(require, modname)
    if not ok then
        logger.warn("keyreader: failed to load " .. modname .. ": " .. tostring(mod))
        return nil
    end
    return mod
end

function Keyreader:init()
    self.subs = {}

    local menupage = safe_require("menupage")
    if menupage then menupage.install() end

    local KeyRemap = safe_require("keyremap")
    if KeyRemap then
        self.subs.keyremap = KeyRemap:new{ ui = self.ui }
    end

    local Palette = safe_require("palette")
    if Palette then
        self.subs.palette = Palette:new{ ui = self.ui }
    end

    -- Visel, Hilite and WordSearch are reader-only (CRengine rolling documents only).
    -- Skip in FileManager and PDF/MuPDF to avoid registering dead key handlers.
    -- Each :new{} is wrapped in pcall so a crash in one sub-controller doesn't
    -- prevent the rest from loading.
    if self.ui and self.ui.rolling then
        local function safe_new(mod_name)
            local Mod = safe_require(mod_name)
            if not Mod then return nil end
            local ok, inst = pcall(Mod.new, Mod, { ui = self.ui })
            if not ok then
                logger.warn("keyreader: " .. mod_name .. ":new failed: " .. tostring(inst))
                return nil
            end
            return inst
        end
        self.subs.visel      = safe_new("visel.controller")
        self.subs.hilite     = safe_new("hilite")
        self.subs.wordsearch = safe_new("wordsearch")
        if self.subs.visel and self.subs.hilite then
            self.subs.visel.hilite = self.subs.hilite
        end
    end

    -- Built-in bindings that collide with keyreader: the H crosshair
    -- selector, the screenshot key and Space -> next page / pan.  UIManager
    -- hands an event to the top widget before it walks active_widgets, so
    -- these can only be removed from the modules' own key_events.  KOReader
    -- rebuilds key_events whenever a physical keyboard is (dis)connected
    -- (registerKeyEvents / onPhysicalKeyboardConnected / onRegisterDPadEvents),
    -- so keystrip strips again after every rebuild, not just once here.
    -- Binding shapes, rebuild points and names (KeyPressShoot is the real
    -- screenshot event; "Screenshot" is kept for older builds): see keystrip.lua.
    local function strip(widget, opts)
        if not widget then return end
        local ok, err = pcall(KeyStrip.install, widget, opts)
        if not ok then
            logger.warn("keyreader: keystrip failed for " .. tostring(opts.label) .. ": " .. tostring(err))
        end
    end
    local ui = self.ui
    strip(ui and ui.highlight,  { events = { "StartHighlightIndicator" },
                                  label = "highlight", log = logger })
    strip(ui and ui.screenshot, { events = { "KeyPressShoot", "Screenshot" },
                                  label = "screenshot", log = logger })
    -- Space is keyreader's visel / selector key.
    strip(ui and ui.rolling,    { keys = KeyStrip.SPACE_KEYS, label = "rolling", log = logger })
    strip(ui and ui.paging,     { keys = KeyStrip.SPACE_KEYS, label = "paging",  log = logger })

    -- Register the umbrella plugin with the main menu. Sub-controllers expose
    -- their entries through getMenuItems() so everything lives under one
    -- "Keyreader" menu in Tools.
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

-- Returns a fill function for invert/lighten highlight styles, or nil for linear ones.
function Keyreader:_makeFillFn(view, drawer, color)
    if drawer == "invert" then
        return function(bb, ax, ay, aw, ah)
            bb:invertRect(ax, ay, aw, ah)
        end
    elseif drawer == "lighten" then
        local factor = view.highlight.lighten_factor
        if not color then
            return function(bb, ax, ay, aw, ah)
                bb:darkenRect(ax, ay, aw, ah, factor)
            end
        end
        return function(bb, ax, ay, aw, ah)
            if bb:getInverse() == 1 then
                -- Software nightmode: MUL doesn't work on black, switch to OVER.
                local c = Blitbuffer.ColorRGB32(color.r, color.g, color.b, 0xFF * factor):invert()
                bb:blendRectRGB32(ax, ay, aw, ah, c)
            else
                bb:multiplyRectRGB(ax, ay, aw, ah, color)
            end
        end
    end
    return nil
end

function Keyreader:onReaderReady()
    local view = self.ui and self.ui.view
    if not view or view._smooth_highlights_patched then return end
    local ok_shape, shape = pcall(require, "visel.shape")
    if not ok_shape then return end
    view._smooth_highlights_patched = true

    local self_kr   = self
    local orig_rect = view.drawHighlightRect  -- fallback: linear styles + note marks

    -- Draw one annotation's span with normalize_box_edges + per-corner rounding.
    -- No SEL_PAD / SEL_BOW: saved highlights hug the word (unlike visel's sentence
    -- selections which expand for breathing room).
    local function draw_span(v, bb, ox, oy, raw_boxes, drawer, color, note_box)
        local fill_fn = self_kr:_makeFillFn(v, drawer, color)
        if fill_fn then
            local pct = G_reader_settings:readSetting("highlight_height_pct")
            local adj = {}
            for _, b in ipairs(raw_boxes) do
                if pct then
                    local h = math.floor(b.h * pct / 100)
                    local y = b.y + math.ceil((b.h - h) / 2)
                    table.insert(adj, { x = b.x, y = y, w = b.w, h = h })
                else
                    table.insert(adj, b)
                end
            end
            local norm = shape.normalize_box_edges(adj)
            local n    = #norm
            for i, b in ipairs(norm) do
                local prev = norm[i - 1]
                local nxt  = norm[i + 1]
                local tl = (i == 1) or (prev.x         > b.x        )
                local tr = (i == 1) or (prev.x + prev.w < b.x + b.w )
                local bl = (i == n) or (nxt.x          > b.x        )
                local br = (i == n) or (nxt.x  + nxt.w  < b.x + b.w  )
                shape.draw_shaped_box(bb, ox, oy, b.x, b.y, b.w, b.h, tl, tr, bl, br, fill_fn, 0)
            end
            if note_box and v.highlight.note_mark then
                orig_rect(v, bb, ox, oy, note_box, nil, color, true)
            end
        else
            -- Linear/unknown: original per-rect behavior.
            for _, b in ipairs(raw_boxes) do
                orig_rect(v, bb, ox, oy, b, drawer, color, (b == note_box) and true or nil)
            end
        end
    end

    -- Replace drawXPointerSavedHighlight (rolling / EPUB) to render each
    -- annotation's boxes as a normalized span — matching visel's temporary
    -- selection style.
    --
    -- This is a COPY of ReaderView:drawXPointerSavedHighlight, not a wrapper:
    -- the stock function draws every box as a separate rectangle through
    -- drawHighlightRect, so rounded joined spans cannot be had by wrapping it.
    -- Copied from KOReader v2026.03 (frontend/apps/reader/modules/readerview.lua);
    -- re-checked against master / v2026.07.1, where two lines differ and are
    -- handled below: the end position is the 3rd return value of
    -- getPosFromXPointer (rect bottom), and the colour comes from
    -- ui.highlight:getHighlightColor().  Update when upstream changes this
    -- function.
    --
    -- Safety net (safewrap): the copy runs inside pcall.  On the first error
    -- one line is logged and the stock KOReader function takes over for good,
    -- so a KOReader change cannot turn the paint path into an error loop.
    local function draw_saved_highlights(self, bb, x, y)
        self.highlight.visible_boxes = {}
        local do_cache = self.view_mode == "page"
        local colorful
        local page = self.document:getCurrentPage()

        if self.highlight.page_boxes[page] ~= nil then  -- cached
            local cached = self.highlight.page_boxes[page]
            local i = 1
            while i <= #cached do
                local first = cached[i]
                table.insert(self.highlight.visible_boxes, first)
                if first.colorful then colorful = true end
                local span  = { first.rect }
                local note_raw = first.draw_mark and first.rect or nil
                local j = i + 1
                while j <= #cached and cached[j].index == first.index do
                    local b = cached[j]
                    table.insert(self.highlight.visible_boxes, b)
                    if b.colorful then colorful = true end
                    table.insert(span, b.rect)
                    if b.draw_mark then note_raw = b.rect end
                    j = j + 1
                end
                draw_span(self, bb, x, y, span, first.drawer, first.color, note_raw)
                i = j
            end

        else  -- not cached
            if do_cache then self.highlight.page_boxes[page] = {} end
            local cur_view_top = self.document:getCurrentPos()
            local cur_view_bottom
            if self.view_mode == "page" and self.document:getVisiblePageCount() > 1 then
                cur_view_bottom = cur_view_top + 2 * self.ui.dimen.h
            else
                cur_view_bottom = cur_view_top + self.ui.dimen.h
            end
            for index, item in ipairs(self.ui.annotation.annotations) do
                if item.drawer then
                    local start_pos = self.document:getPosFromXPointer(item.pos0)
                    if start_pos > cur_view_bottom then break end
                    local end_rets = { self.document:getPosFromXPointer(item.pos1) }
                    local end_pos = end_rets[3] or end_rets[1]  -- master: rect bottom
                    if end_pos >= cur_view_top then
                        local boxes = self.document:getScreenBoxesFromPositions(item.pos0, item.pos1, true)
                        if boxes then
                            local drawer = item.drawer
                            local hl     = self.ui.highlight
                            local color  = item.color and (
                                (hl and hl.getHighlightColor and hl:getHighlightColor(item.color))
                                or Blitbuffer.colorFromName(item.color))
                            if not colorful and color and not Blitbuffer.isColor8(color) then
                                colorful = true
                            end
                            local span, note_raw = {}, nil
                            for _, box in ipairs(boxes) do
                                if box.h ~= 0 then
                                    table.insert(span, box)
                                    if item.note and not note_raw then note_raw = box end
                                    local hl_box = {
                                        index     = index,
                                        rect      = box,
                                        drawer    = drawer,
                                        color     = color,
                                        draw_mark = (note_raw == box) and true or false,
                                        colorful  = colorful,
                                    }
                                    if do_cache then
                                        table.insert(self.highlight.page_boxes[page], hl_box)
                                    end
                                    table.insert(self.highlight.visible_boxes, hl_box)
                                end
                            end
                            if #span > 0 then
                                draw_span(self, bb, x, y, span, drawer, color, note_raw)
                            end
                        end
                    end
                end
            end
        end
        return colorful
    end

    if not SafeWrap.install(view, "drawXPointerSavedHighlight", draw_saved_highlights,
            { name = "ReaderView:drawXPointerSavedHighlight", log = logger }) then
        -- No stock function to fall back to: leave the view untouched.
        view._smooth_highlights_patched = nil
        logger.warn("keyreader: ReaderView:drawXPointerSavedHighlight not found; saved highlights keep the stock style")
    end
end

function Keyreader:addToMainMenu(menu_items)
    -- Collect everything into one "Keyreader" menu: operational entries
    -- from addToMainMenu and settings from getSettingsMenuItems.
    -- Fixed order (menuorder): the entries used to come from pairs() over
    -- self.subs, so their order changed between runs.
    local sub_items = MenuOrder.build_items(self.subs or {}, function(sub, name)
        if not sub.getMenuItems then return nil end
        local ok, items = pcall(sub.getMenuItems, sub)
        if not ok then
            logger.warn("keyreader: getMenuItems failed for " .. tostring(name) .. ": " .. tostring(items))
            return nil
        end
        return items
    end)

    -- Look-and-feel switches for menupage's patches (checked at draw time).
    table.insert(sub_items, {
        text = _("Menu appearance"),
        sub_item_table = MenuOpts.default().menu_items(_),
    })

    -- Merge extension rows for keyreader itself and visel (which has no own
    -- top-level menu entry). Visel rows are prefixed "visel: " so the user
    -- can tell whose toggle it is.
    local ext_rows = {}
    for _, row in ipairs(Pluginaro.build_ext_menu("keyreader")) do
        ext_rows[#ext_rows + 1] = row
    end
    for _, row in ipairs(Pluginaro.build_ext_menu("visel", "visel: ")) do
        ext_rows[#ext_rows + 1] = row
    end
    if #ext_rows > 0 then
        table.insert(sub_items, {
            text = _("Extensions"),
            sub_item_table = ext_rows,
        })
    end

    if #sub_items > 0 then
        menu_items.keyreader = {
            text = _("Keyreader"),
            sorting_hint = "more_tools",
            sub_item_table = sub_items,
        }
    end
end

-- Tab / Shift+Tab cycle between dictionary tabs in DictQuickLookup.
--
-- Tab is bound to FocusNext on the popup's button_table (a FocusManager).
-- Events propagate children-first, so button_table consumes Tab before
-- DictQuickLookup can. We override the button_table handlers to call the
-- parent's dict-cycling methods instead. Tradeoff inside this popup: Tab
-- no longer moves focus between the popup's own buttons.
--
-- DictButtonsReady fires before button_table is constructed (the event is
-- dispatched on the line just above `self.button_table = ButtonTable:new{}`
-- in dictquicklookup.lua), so the override is deferred to the next tick.
-- Dispatcher action "show_command_palette" (registered in palette.lua) fires
-- ShowCommandPalette via UIManager:sendEvent, which hands the event to the
-- top window widget (ReaderUI / FileManager) first. Those broadcast to their
-- registered modules — and this plugin instance is one (same path that makes
-- onReaderReady / onDictButtonsReady work) — but NOT to the palette
-- sub-controller, which only sits in active_widgets. Forward it, so gestures
-- and profiles bound to "Command palette" actually open the palette.
function Keyreader:onShowCommandPalette()
    local palette = self.subs and self.subs.palette
    if palette and palette.onShowCommandPalette then
        return palette:onShowCommandPalette()
    end
end

-- The book is closing: let the reader-only sub-controllers drop their
-- overlays and scheduled UIManager tasks (loading-dots animation, refreshes)
-- instead of leaving them referencing a closed document. Both events are
-- handled because the reader closes through either path; shutdown() is
-- idempotent. Never consume the event (return nil), other modules need it.
function Keyreader:_shutdown_subs()
    for _, name in ipairs({ "visel", "hilite", "wordsearch" }) do
        local sub = self.subs and self.subs[name]
        if sub and type(sub.shutdown) == "function" then
            local ok, err = pcall(sub.shutdown, sub)
            if not ok then
                logger.warn("keyreader: " .. name .. " shutdown failed: " .. tostring(err))
            end
        end
    end
end

function Keyreader:onCloseDocument()
    self:_shutdown_subs()
end

function Keyreader:onCloseWidget()
    self:_shutdown_subs()
end

function Keyreader:onDictButtonsReady(dict_popup, dict_buttons)
    if not dict_popup or dict_popup._keyreader_tab_hooked then return end
    dict_popup._keyreader_tab_hooked = true
    UIManager:nextTick(function()
        local bt = dict_popup.button_table
        if not bt then return end
        bt.onFocusNext = function()
            dict_popup:onChangeToNextDict()
            return true
        end
        bt.onFocusPrevious = function()
            dict_popup:onChangeToPrevDict()
            return true
        end
    end)
end

return Keyreader
