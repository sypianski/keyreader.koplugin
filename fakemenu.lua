--[[
FakeMenu — a stand-in for the `touchmenu_instance` argument of menu callbacks.

KOReader's TouchMenu:onMenuSelect calls `callback(self)`; a large share of the
callbacks use that argument (surveyed in frontend/ + plugins/ of KOReader
master: `:updateItems()` ~214x, `.item_table` 22x, `:closeMenu()` 10x, `.page`,
`.item_table_stack`, `:onClose()`, `:backToUpperMenu()`). The command palette
runs callbacks without any live TouchMenu, so it hands them this object:
every method is a harmless no-op, the list fields exist and are empty tables.

What the stand-in cannot do is *show* anything: an item that rebuilds its
submenu (`touchmenu_instance.item_table = self:getSubMenuItems()`) changes only
this object. The palette therefore routes such items — recognisable only by
their data, see needs_live_menu — through its walk-to-menu path instead.

Pure Lua, no KOReader requires (tests/fakemenu_test.lua loads it directly).
]]

local FakeMenu = {}

-- Methods of TouchMenu that callbacks are known to call. All no-ops.
local NOOP_METHODS = {
    "updateItems", "closeMenu", "backToUpperMenu", "onClose", "switchMenuTab",
    "onNextPage", "onPrevPage", "onFirstPage", "onLastPage", "onGotoPage",
    "onBack", "onHome", "onInput", "openMenu", "restoreState", "search",
}

-- Create a fresh stand-in. `calls` records every method call as
-- { name = "updateItems", args = { ... } } so tests (and logs) can see what a
-- callback tried to do.
function FakeMenu.new()
    local fake = {
        is_fake_menu = true,
        item_table = {},
        item_table_stack = {},
        path_stack = {},
        page = 1,
        calls = {},
    }
    local function record(name)
        return function(self, ...)
            local calls = rawget(self, "calls")
            if calls then calls[#calls + 1] = { name = name, args = { ... } } end
        end
    end
    for _, name in ipairs(NOOP_METHODS) do fake[name] = record(name) end
    -- Any other method-looking key (TouchMenu grows new methods over time)
    -- resolves to a recording no-op rather than "attempt to call a nil value".
    -- Plain data fields (lower-case dotted access like `.dimen`) stay nil.
    setmetatable(fake, {
        __index = function(t, key)
            if type(key) == "string" and key:match("^on%u") then
                local fn = record(key)
                rawset(t, key, fn)
                return fn
            end
        end,
    })
    return fake
end

-- Names of the methods a callback called on the stand-in, in order.
function FakeMenu.called(fake)
    local out = {}
    for i, c in ipairs(fake.calls or {}) do out[i] = c.name end
    return out
end

-- True when the item can only work against the live menu, so the palette must
-- open the menu at its position (walk_to) instead of calling the callback.
-- Recognised from data alone:
--   * tap_input / tap_input_func — TouchMenu:onMenuSelect hands these to its
--     own :onInput(), there is no callback to run at all.
-- Anything else is run with the stand-in.
function FakeMenu.needs_live_menu(item)
    if type(item) ~= "table" then return false end
    return (item.tap_input ~= nil or item.tap_input_func ~= nil)
end

-- The callback KOReader would run for this item:
-- `item.callback_func and item.callback_func() or item.callback`.
-- callback_func is evaluated lazily here (never while flattening the menu).
function FakeMenu.resolve_callback(item)
    if type(item) ~= "table" then return nil end
    if item.callback_func then
        local ok, cb = pcall(item.callback_func)
        if ok and cb then return cb end
    end
    return item.callback
end

-- True when the item has something to run (callback or callback_func).
function FakeMenu.has_callback(item)
    return type(item) == "table" and (item.callback ~= nil or item.callback_func ~= nil)
end

-- Run the item's callback with a stand-in menu, the way TouchMenu does
-- (`callback(touchmenu_instance)`). Returns ok, err, fake. Errors are caught.
function FakeMenu.run(item)
    local fake = FakeMenu.new()
    local cb = FakeMenu.resolve_callback(item)
    if not cb then return false, "no callback", fake end
    local ok, err = pcall(cb, fake)
    return ok, err, fake
end

return FakeMenu
