-- fakemenu.lua: stand-in touchmenu_instance for callbacks run by the palette. Pure Lua.
package.path = "./?.lua;" .. package.path
local F = require("fakemenu")

-- A typical KOReader item: callback(touchmenu_instance) calls updateItems and closeMenu.
local seen_arg
local item = {
    text = "Toggle something",
    callback = function(touchmenu_instance)
        seen_arg = touchmenu_instance
        touchmenu_instance:updateItems()
        touchmenu_instance:closeMenu()
    end,
}
local ok, err, fake = F.run(item)
assert(ok, err)
assert(seen_arg == fake, "callback must receive the stand-in object")
local names = F.called(fake)
assert(#names == 2 and names[1] == "updateItems" and names[2] == "closeMenu")

-- Without the stand-in the same callback fails (what the palette did before).
assert(not pcall(item.callback), "sanity: bare call must error")

-- Methods and fields KOReader callbacks use (survey: updateItems, closeMenu,
-- backToUpperMenu, onClose, item_table, item_table_stack, page).
local ok2, err2 = F.run({ callback = function(tm)
    tm:backToUpperMenu()
    tm:onClose()
    tm:updateItems(1)
    tm.item_table = { "rebuilt" }          -- presets/profiles pattern
    tm.page = 1
    table.remove(tm.item_table_stack)      -- profiles pattern on an empty stack
    assert(#tm.item_table_stack == 0 and #tm.path_stack == 0)
    local upper = tm.item_table_stack[#tm.item_table_stack]
    assert(upper == nil)
    tm:onSomethingNewInKOReader()          -- unknown on* method: still a no-op
end })
assert(ok2, err2)

-- Errors inside the callback are caught and reported, not thrown.
local ok3, err3 = F.run({ callback = function() error("boom") end })
assert(ok3 == false and tostring(err3):find("boom"))

-- callback_func is resolved lazily, like TouchMenu:onMenuSelect does.
local got
local lazy = { callback_func = function() return function(tm) got = tm end end }
assert(F.has_callback(lazy))
local ok4, _, fake4 = F.run(lazy)
assert(ok4 and got == fake4)
assert(F.run({ text = "no callback" }) == false)

-- Items that need the live menu are recognised from data.
assert(F.needs_live_menu({ tap_input = { title = "x" } }))
assert(F.needs_live_menu({ tap_input_func = function() end }))
assert(not F.needs_live_menu(item))
assert(not F.needs_live_menu({ sub_item_table = {} }))

-- Independent instances.
local a, b = F.new(), F.new()
a:updateItems()
assert(#a.calls == 1 and #b.calls == 0 and a.item_table ~= b.item_table)

print("fakemenu_test: ok")
