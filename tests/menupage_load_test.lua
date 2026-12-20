-- menupage.lua: load + install() under stand-ins for the KOReader modules it
-- patches. Checks that every patch lands (one function per class after the
-- TASK-22 split), that install() is idempotent (nothing is wrapped twice) and
-- a few behaviours that need no rendering: ./, page keys, letter shortcuts,
-- the Chapter-indicator menu entry, the menuopts switch fall-through.
package.path = "./?.lua;" .. package.path

local function class(fields)
    local c = fields or {}
    c.__index = c
    function c:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
    function c:new(o) o = o or {}; setmetatable(o, self); if o.init then o:init() end; return o end
    return c
end

local logs = {}
local switches = { letter_hints = true, toc_indicator = true, filelist = true }
local settings = { values = {}, deleted = {} }
function settings:readSetting(k) return self.values[k] end
function settings:saveSetting(k, v) self.values[k] = v end
function settings:delSetting(k) self.deleted[k] = true end
function settings:nilOrTrue(k) return self.values[k] ~= false end
_G.G_reader_settings = settings

local calls = {}
local function counter(name) return function(...) calls[name] = (calls[name] or 0) + 1; return "orig:" .. name end end

local Menu = {
    getItemShortCutIcon = counter("getItemShortCutIcon"),
    onPress = counter("onPress"), onHold = counter("onHold"), onFocusMove = counter("onFocusMove"),
    init = function(self) self.key_events = { NextPage = { { "Right" } }, PrevPage = { { "Left" } } } end,
    updateItems = counter("Menu.updateItems"),
}
local TouchMenu = {
    init = function(self) self.key_events = { NextPage = { { "Right" } }, PrevPage = { { "Left" } } } end,
    updateItems = counter("TouchMenu.updateItems"),
}
local FrameContainer = class{ paintTo = counter("FrameContainer.paintTo") }
local Button = { init = counter("Button.init") }
local ReaderToc = { addToMainMenu = function(_, items) items.base = true end, onShowToc = counter("onShowToc") }
local order = { navi_settings = { "toc_items_with_dots", "other" } }
local ListMenu = { _updateItemsBuildUI = counter("_updateItemsBuildUI"), _recalculateDimen = counter("_recalculateDimen") }

local stubs = {
    logger = { info = function(...) table.insert(logs, table.concat({ ... }, " ")) end,
               warn = function(...) table.insert(logs, "W " .. table.concat({ ... }, " ")) end,
               dbg = function() end },
    menuopts = { enabled = function(k) return switches[k] end },
    ["ui/size"] = { line = { thin = 1 } },
    ["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end },
    ["ui/geometry"] = class{},
    ["ffi/blitbuffer"] = { COLOR_WHITE = "white", COLOR_BLACK = "black", COLOR_DARK_GRAY = "dgray" },
    ["ui/widget/textwidget"] = class{ getSize = function() return { w = 10, h = 10 } end },
    ["ui/widget/container/framecontainer"] = FrameContainer,
    ["ui/widget/container/centercontainer"] = class{},
    ["ui/widget/horizontalspan"] = class{},
    ["ui/widget/horizontalgroup"] = class{},
    ["ui/widget/focusmanager"] = { FORCED_FOCUS = 2, onPress = counter("FM.onPress"),
                                   onHold = counter("FM.onHold"), onFocusMove = counter("FM.onFocusMove") },
    device = { screen = { scaleBySize = function(_, v) return v end, getHeight = function() return 800 end } },
    ["ui/widget/menu"] = Menu,
    ["ui/widget/touchmenu"] = TouchMenu,
    ["ui/widget/button"] = Button,
    ["apps/reader/modules/readertoc"] = ReaderToc,
    ["gettext"] = function(s) return s end,
    ["ui/elements/reader_menu_order"] = order,
    ["ui/widget/overlapgroup"] = class{},
    ["ui/widget/container/rightcontainer"] = class{},
    ["ui/widget/container/leftcontainer"] = class{},
    listmenu = ListMenu,
    ["ui/uimanager"] = { nextTick = function(_, f) f() end, setDirty = function() end },
}
for k, v in pairs(stubs) do package.loaded[k] = v end

local M = require("menupage")
assert(type(M.install) == "function")
M.install()

-- every class got its patch
local patched = {
    getItemShortCutIcon = Menu.getItemShortCutIcon, onPress = Menu.onPress, onHold = Menu.onHold,
    onFocusMove = Menu.onFocusMove, onSelectByShortCut = Menu.onSelectByShortCut,
    menu_init = Menu.init, menu_update = Menu.updateItems,
    tm_init = TouchMenu.init, tm_update = TouchMenu.updateItems,
    tm_next = TouchMenu.onFocusNext, tm_A = TouchMenu.onKRTouchShortCut_A, tm_Z = TouchMenu.onKRTouchShortCut_Z,
    fc_paint = FrameContainer.paintTo, button_init = Button.init,
    toc_menu = ReaderToc.addToMainMenu, toc_show = ReaderToc.onShowToc,
    lm_build = ListMenu._updateItemsBuildUI, lm_recalc = ListMenu._recalculateDimen,
}
for name, fn in pairs(patched) do assert(type(fn) == "function", "missing patch: " .. name) end
assert(#Menu.item_shortcuts == 26 and Menu.item_shortcuts[1] == "A")
assert(ReaderToc.toc_items_per_page_default == 18)
assert(settings.deleted._kr_toc_per_page_migrated)
assert(order.navi_settings[2] == "toc_items_mandatory_mode" and #order.navi_settings == 3)

-- idempotent: a second install changes nothing
M.install()
for name, fn in pairs(patched) do assert(fn == (({
    getItemShortCutIcon = Menu.getItemShortCutIcon, onPress = Menu.onPress, onHold = Menu.onHold,
    onFocusMove = Menu.onFocusMove, onSelectByShortCut = Menu.onSelectByShortCut,
    menu_init = Menu.init, menu_update = Menu.updateItems,
    tm_init = TouchMenu.init, tm_update = TouchMenu.updateItems,
    tm_next = TouchMenu.onFocusNext, tm_A = TouchMenu.onKRTouchShortCut_A, tm_Z = TouchMenu.onKRTouchShortCut_Z,
    fc_paint = FrameContainer.paintTo, button_init = Button.init,
    toc_menu = ReaderToc.addToMainMenu, toc_show = ReaderToc.onShowToc,
    lm_build = ListMenu._updateItemsBuildUI, lm_recalc = ListMenu._recalculateDimen,
})[name]), "re-wrapped: " .. name) end
assert(#order.navi_settings == 3)

-- Menu: ./, page keys appended to the upstream bindings
local m = {}; Menu.init(m)
assert(m.key_events.NextPage[2][1] == "." and m.key_events.PrevPage[2][1] == ",")
-- TouchMenu: page keys, Tab, letter keys
local tm = {}; TouchMenu.init(tm)
assert(tm.key_events.NextPage[2][1] == "." and tm.key_events.KRTabNext[1][1] == "Tab")
assert(tm.key_events.KRTouchShortCut_Q[1][1] == "Q")

-- letter_hints switch: off -> upstream shortcut icon, letter keys not consumed
switches.letter_hints = false
assert(Menu.getItemShortCutIcon({}, {}, "A") == "orig:getItemShortCutIcon")
assert(Menu.onSelectByShortCut({}, nil, { key = "A" }) == false)
assert(TouchMenu.onKRTouchShortCut_A({}) == false)
switches.letter_hints = true
assert(TouchMenu.onKRTouchShortCut_A({}) == true)

-- Menu.onPress without Shift falls through to upstream
assert(Menu.onPress({ getFocusItem = function() return nil end }, nil, {}) == "orig:onPress")

-- ReaderToc: Chapter indicator entry
local items = {}
ReaderToc.addToMainMenu({}, items)
assert(items.base and items.toc_items_mandatory_mode
       and #items.toc_items_mandatory_mode.sub_item_table == 3)

-- FrameContainer: decoration stripped only on tagged frames
local f = setmetatable({ _kr_no_decoration = true, radius = 2, bordersize = 3, background = "x" }, FrameContainer)
FrameContainer.paintTo(f)
assert(f.radius == nil and f.bordersize == 0 and f.background == nil)

local installed_logs = 0
for _, l in ipairs(logs) do if l:find("install() ran", 1, true) then installed_logs = installed_logs + 1 end end
assert(installed_logs == 1, "install body must run once")

print("menupage_load_test: ok")
