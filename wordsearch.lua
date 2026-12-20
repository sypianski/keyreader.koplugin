--[[
WordSearch — fuzzy picker for words visible on the current screen.

Press D to open. All unique words from the current page are listed
alphabetically. Type to fuzzy-filter, ↑/↓ to move the selection.

  Enter (or tap)        look the selected word up in the KOReader dictionary
                        (ui.dictionary:onLookupWord). No network request.
  Shift+Enter (or hold) ask the AI about the word. Only the word and the one
                        sentence it appears in are sent (aictx.lua), never the
                        page; the first use shows a notice with exactly that.
  Esc/Back              close

The footer of the dialog shows both actions.

Right-column markers:
  ✗  — definitely not a dictionary headword (single char, pure digits, pure punct)
  ?  — possibly not a headword (two Unicode codepoints — short function word)
  (none) — normal word, lookup likely to succeed
]]

local Blitbuffer      = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local Geom            = require("ui/geometry")
local FocusManager    = require("ui/widget/focusmanager")
local Font            = require("ui/font")
local FrameContainer  = require("ui/widget/container/framecontainer")
local InfoMessage     = require("ui/widget/infomessage")
local InputContainer  = require("ui/widget/container/inputcontainer")
local InputText       = require("ui/widget/inputtext")
local LineWidget      = require("ui/widget/linewidget")
local Menu            = require("ui/widget/menu")
local Size            = require("ui/size")
local TextWidget      = require("ui/widget/textwidget")
local UIManager       = require("ui/uimanager")
local Utf8Proc        = require("ffi/utf8proc")
local VerticalGroup   = require("ui/widget/verticalgroup")
local _               = require("gettext")
local T               = require("ffi/util").template
local Screen          = Device.screen

local WordSource = require("paginmapo")
local Pluginaro  = require("pluginaro")
local AiCtx      = require("aictx")
local AiSettings = require("aisettings")

local SELECTED_PREFIX   = "▶ "
local UNSELECTED_PREFIX = "  "

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------

-- Count Unicode codepoints in a UTF-8 string by skipping continuation bytes.
local function utf8_len(s)
    local n = 0
    for i = 1, #s do
        local b = s:byte(i)
        -- Count start bytes: 0x00-0x7F and 0xC0-0xFF (not 0x80-0xBF)
        if b < 0x80 or b >= 0xC0 then n = n + 1 end
    end
    return n
end

-- Strip leading/trailing ASCII punctuation and whitespace from a word string.
local function strip_punct(s)
    return (s:gsub("^[%p%s]+", ""):gsub("[%p%s]+$", ""))
end

-- Return true if this token should be excluded from the word list entirely.
local function skip_word(w)
    if #w == 0            then return true end
    if w:match("^%d")     then return true end  -- starts with digit (numbers, years, …)
    if w:match("^[%p]+$") then return true end  -- pure ASCII punctuation
    return false
end

-- Return a hint marker for words unlikely to be found in a dictionary, or nil.
local function word_hint(w)
    local cp = utf8_len(w)
    if cp <= 1 then return "✗" end  -- single codepoint
    if cp <= 2 then return "?" end  -- two codepoints
    return nil
end

----------------------------------------------------------------------
-- Fuzzy scoring  (same algorithm as palette.lua)
----------------------------------------------------------------------

local function score_subseq(q, target)
    local ti, qi = 1, 1
    local tl, ql = #target, #q
    local first, last = nil, 0
    local consecutive, score = 0, 0
    while qi <= ql and ti <= tl do
        if target:byte(ti) == q:byte(qi) then
            if not first then first = ti end
            if ti == last + 1 then
                consecutive = consecutive + 1
                score = score + 4 + consecutive
            else
                consecutive = 1
                score = score + 1
            end
            last = ti
            qi = qi + 1
        end
        ti = ti + 1
    end
    if qi <= ql then return 0 end
    if first == 1 then score = score + 8 end
    score = score - (last - first - ql + 1)
    return math.max(score, 1)
end

local function score_word(q_lc, word_lc)
    if q_lc == ""      then return 1 end
    if word_lc == q_lc then return 2000 end
    local s = word_lc:find(q_lc, 1, true)
    if s then
        return (s == 1 and 1500 or (1000 - math.min(s, 800))) + #q_lc * 10
    end
    return score_subseq(q_lc, word_lc)
end

----------------------------------------------------------------------
-- Word collection
----------------------------------------------------------------------

local function collect_screen_words(doc, screen_h)
    local ok, raw = pcall(WordSource.collect_words, doc, screen_h)
    if not ok or not raw then return {} end

    local seen, out = {}, {}
    for _, w in ipairs(raw) do
        local text = strip_punct(w.text)
        if not skip_word(text) then
            local key = Utf8Proc.lowercase(text)
            if not seen[key] then
                seen[key] = true
                table.insert(out, {
                    text = text,
                    lc   = key,
                    hint = word_hint(text),
                    xp0  = w.xp0,
                    xp1  = w.xp1,
                    sbox = w.sbox,
                })
            end
        end
    end
    table.sort(out, function(a, b) return a.lc < b.lc end)
    return out
end

----------------------------------------------------------------------
-- Dialog widget
----------------------------------------------------------------------

local WordSearchWidget = FocusManager:extend{
    is_always_active = true,
    words = nil,   -- list of word items from collect_screen_words
    ui    = nil,
}

function WordSearchWidget:init()
    self.layout    = {}
    self._filtered = {}
    self._selected = 1

    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local w        = math.floor(screen_w * 0.62)
    local inner_w  = w - 2 * Size.border.window

    local function on_edit()
        if not self.input_widget then return end
        self:_filter(self.input_widget:getText() or "")
    end

    local function on_enter()
        local item = self._filtered[self._selected]
        if item then self:_lookup_dict(item) end
    end

    self.input_widget = InputText:new{
        text           = "",
        hint           = T(_("Filter %1 words…"), #self.words),
        face           = Font:getFace("infont"),
        width          = inner_w - 2 * Size.padding.large,
        height         = nil,
        scroll         = false,
        focused        = true,
        parent         = self,
        edit_callback  = on_edit,
        enter_callback = on_enter,
    }
    table.insert(self.layout, { self.input_widget })

    -- Compute menu_h the same way palette.lua does: measure input first, then
    -- give the menu exactly what remains. This guarantees dialog_frame has a
    -- precise height with no overflow, so all four borders render correctly.
    local input_h    = self.input_widget:getSize().h
    local input_fc_h = input_h + 2 * Size.padding.default
    local line_h     = Screen:scaleBySize(1)
    local h          = math.floor(screen_h * 0.70)

    -- Footer: says what Enter and the AI key do, so the AI request is never a surprise.
    local hint_frame = FrameContainer:new{
        bordersize = 0,
        padding    = Size.padding.default,
        TextWidget:new{
            text      = _("Enter: dictionary  ·  Shift+Enter / hold: AI (word + its sentence)"),
            face      = Font:getFace("smallinfofont"),
            max_width = inner_w - 2 * Size.padding.default,
        },
    }
    local hint_h = hint_frame:getSize().h
    local menu_h = math.max(80, h - 2 * Size.border.window - input_fc_h - line_h - hint_h)

    local items_per_page = 10
    self._items_per_page = items_per_page

    self.menu = Menu:new{
        title           = nil,
        no_title        = true,
        is_borderless   = true,
        is_popout       = false,
        item_table      = {},
        width           = inner_w,
        height          = menu_h,
        single_line     = true,
        items_per_page  = items_per_page,
        items_font_size = Menu.getItemFontSize(items_per_page),
        show_parent     = self,
        close_callback  = function() UIManager:close(self) end,
    }

    -- Tap = dictionary, hold = AI (the same split as Enter / Shift+Enter).
    self.menu.onMenuChoice = function(_menu, item)
        if item._word then self:_lookup_dict(item._word) end
    end
    self.menu.onMenuHold = function(_menu, item)
        if item and item._word then self:_lookup_ai(item._word) end
        return true
    end

    local vgroup = VerticalGroup:new{
        align = "left",
        FrameContainer:new{
            bordersize     = 0,
            padding        = Size.padding.large,
            padding_top    = Size.padding.default,
            padding_bottom = Size.padding.default,
            self.input_widget,
        },
        LineWidget:new{
            dimen      = Geom:new{ w = inner_w, h = line_h },
            background = Blitbuffer.COLOR_DARK_GRAY,
        },
        self.menu,
        hint_frame,
    }

    self.dialog_frame = FrameContainer:new{
        radius     = 0,
        padding    = 0,
        margin     = 0,
        bordersize = Size.border.window,
        background = Blitbuffer.COLOR_WHITE,
        vgroup,
    }

    self[1] = CenterContainer:new{
        dimen          = Screen:getSize(),
        ignore_if_over = "height",
        self.dialog_frame,
    }

    self.key_events.CloseWordSearch = { { "Back" } }
    self.key_events.CloseWordSearchE = { { "Esc" } }
    -- Bind Up/Down directly, same pattern as CommandPaletteWidget.
    -- FocusManager only routes arrows via onFocusMove on DPad devices;
    -- direct key_events works on keyboard devices too.
    self.key_events.WordSearchUp   = { { "Up" } }
    self.key_events.WordSearchDown = { { "Down" } }
    -- AI is a separate, explicit action. Plain letters belong to the filter,
    -- and widget key_events run before InputText sees the key, so a modified
    -- Enter is free (InputText would only use Shift+Enter for its own holdTextBox).
    self.key_events.WordSearchAI = {
        { "Shift", "Press" }, { "Shift", "Enter" }, { "Shift", "Return" },
    }

    -- Show all words on open; typing filters.
    self:_filter("")
end

function WordSearchWidget:onShow()
    UIManager:nextTick(function()
        if self.dialog_frame and self.dialog_frame.dimen then
            UIManager:setDirty(self, function()
                return "ui", self.dialog_frame.dimen
            end)
        end
    end)
    return true
end

function WordSearchWidget:onWordSearchUp()
    self:_moveSelection(-1)
    return true
end

function WordSearchWidget:onWordSearchDown()
    self:_moveSelection(1)
    return true
end

function WordSearchWidget:onWordSearchAI()
    local item = self._filtered[self._selected]
    if item then self:_lookup_ai(item) end
    return true
end

function WordSearchWidget:_filter(query)
    local q = Utf8Proc.lowercase(query or "")
    if q == "" then
        self._filtered = self.words
    else
        local scored = {}
        for _, w in ipairs(self.words) do
            local s = score_word(q, w.lc)
            if s > 0 then
                table.insert(scored, { word = w, score = s })
            end
        end
        table.sort(scored, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            return a.word.lc < b.word.lc
        end)
        self._filtered = {}
        for _, s in ipairs(scored) do
            table.insert(self._filtered, s.word)
        end
    end
    self._selected = 1
    self:_render()
end

function WordSearchWidget:_render()
    local n = #self._filtered
    if n == 0 then
        self.menu:switchItemTable(nil, {}, nil, nil,
            T(_("No matches for '%1'"), self.input_widget and self.input_widget:getText() or ""))
        return
    end
    if self._selected < 1 then self._selected = 1 end
    if self._selected > n then self._selected = n end

    -- Sliding window: never pass more than items_per_page items to the Menu,
    -- keeping the selected item visible. This prevents the pagination footer
    -- from ever appearing (which would add unexpected height to the widget).
    local per = self._items_per_page or 10
    local start_i = math.min(self._selected - math.floor(per / 2), n - per + 1)
    start_i = math.max(1, start_i)
    local end_i = math.min(start_i + per - 1, n)

    local display = {}
    for i = start_i, end_i do
        local w = self._filtered[i]
        local prefix = (i == self._selected) and SELECTED_PREFIX or UNSELECTED_PREFIX
        display[#display + 1] = {
            text      = prefix .. w.text,
            mandatory = w.hint or "",
            bold      = (i == self._selected) or nil,
            _word     = w,
        }
    end
    self.menu:switchItemTable(nil, display, self._selected - start_i + 1)
end

function WordSearchWidget:_moveSelection(delta)
    local n = #self._filtered
    if n == 0 then return end
    self._selected = math.max(1, math.min(n, self._selected + delta))
    self:_render()
end

-- Enter / tap: the KOReader dictionary. Local only — no network request.
function WordSearchWidget:_lookup_dict(w)
    UIManager:close(self)
    local ui = self.ui
    local dict = ui and ui.dictionary
    if not dict then
        UIManager:show(InfoMessage:new{ text = _("Dictionary not available."), timeout = 2 })
        return
    end
    -- Same call visel's X uses: word, is_sane = false (let KOReader clean it),
    -- the word's screen box, and the reader highlight module.
    dict:onLookupWord(w.text, false, w.sbox and { w.sbox } or nil, ui.highlight)
end

-- Shift+Enter / hold: AI, as an explicit action. What leaves the device is
-- the word and the single sentence it sits in (aictx.sentence_with_word);
-- the first use per device shows a notice saying so.
function WordSearchWidget:_lookup_ai(w)
    UIManager:close(self)
    local ui = self.ui
    local doc = ui and ui.document

    -- Only read locally; AiCtx cuts it down to one sentence before sending.
    local function page_text()
        if not doc or doc.info.has_pages then return nil end
        local sh = Screen:getHeight()
        local ok_raw, raw = pcall(WordSource.collect_words, doc, sh)
        if not ok_raw then return nil end
        return AiCtx.page_text(doc, raw, sh)
    end

    local assistant = ui and ui.assistant
    local lang = (assistant and assistant.ui_language) or "English"

    AiCtx.gate(AiSettings, "word", AiSettings.show_notice, function()
        -- Own transport when configured, assistant.koplugin as fallback (see lib/llm.lua).
        AiCtx.ask_word(require("llm"), ui, {
            word      = w.text,
            page_text = page_text,
            lang      = lang,
            lower     = Utf8Proc.lowercase,
            title     = _("Dictionary (AI)"),
            format    = function(ret) return "**" .. w.text .. "**\n\n" .. (ret or "") end,
            err_msg   = _("AI assistant not available."),
        })
    end)
end

function WordSearchWidget:onCloseWordSearch()
    UIManager:close(self)
    return true
end
WordSearchWidget.onCloseWordSearchE = WordSearchWidget.onCloseWordSearch

function WordSearchWidget:onCloseWidget()
    if self.input_widget and self.input_widget.onCloseWidget then
        self.input_widget:onCloseWidget()
    end
end

----------------------------------------------------------------------
-- Sub-controller (InputContainer in active_widgets)
----------------------------------------------------------------------

local WordSearch = InputContainer:extend{
    name = "keyreader_wordsearch",
}

-- Guard the opening key (D): stand down when a modal owns the keyboard or
-- a text input is focused. The dialog's own internal keys (arrows, filter
-- typing, Enter, Esc) stay live because they only fire while the
-- WordSearchWidget is itself top-of-stack.
function WordSearch:onShowWordSearch()
    -- overlay_active: family overlays (visel/hilite/kopad) are plain
    -- widgets is_modal_active() can't see — don't open the search on top.
    if Pluginaro.is_modal_active() or Pluginaro.overlay_active(self.ui)
            or Pluginaro.input_is_active() then return false end
    if not (self.ui and self.ui.document and self.ui.rolling) then return false end

    local screen_h = Screen:getHeight()
    local words    = collect_screen_words(self.ui.document, screen_h)

    if #words == 0 then
        UIManager:show(InfoMessage:new{ text = _("No words found on this page.") })
        return true
    end

    self._widget = WordSearchWidget:new{
        words = words,
        ui    = self.ui,
    }
    UIManager:show(self._widget)
    return true
end

-- Book is closing (Keyreader:onCloseDocument): don't leave the picker open
-- over a document that is about to go away. Idempotent.
function WordSearch:shutdown()
    local w = self._widget
    self._widget = nil
    if w then pcall(UIManager.close, UIManager, w) end
end

function WordSearch:getMenuItems()
    return {
        {
            text = _("Word search  [D]  (Enter: dictionary, Shift+Enter: AI)"),
            callback = function() self:onShowWordSearch() end,
        },
    }
end

function WordSearch:init()
    self.key_events = {
        ShowWordSearch = { { "D" } },
    }
    if self.ui and self.ui.active_widgets then
        table.insert(self.ui.active_widgets, self)
    end
end

return WordSearch
