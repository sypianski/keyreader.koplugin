-- palettecache.lua: flatten once per menu, refresh state only for shown rows. Pure Lua.
package.path = "./?.lua;" .. package.path
local PC = require("palettecache")

local deps = { lower = string.lower, reverse_tr = { Zeige = "Show" } }

-- Mock upper menu with counters on every user function the walk could call.
local calls = { text = 0, enabled = 0, checked = 0, sub = 0 }
local flag = true
local function counted(name, fn) return function() calls[name] = calls[name] + 1; return fn() end end
local function mock_tabs()
    local tabs = {
        { icon = "res/icons/appbar.settings.svg",
          { text_func = counted("text", function() return "Brightness" end),
            callback = function() end,
            enabled_func = counted("enabled", function() return flag end) },
          { text = "Night mode", callback = function() end,
            checked_func = counted("checked", function() return flag end) },
          { text = "More",
            sub_item_table_func = counted("sub", function()
                return {
                    { text = "Deep", callback = function() end },
                    { text = "Rebuild", tap_input = { title = "x" } },      -- walk-only
                    { text = "Hidden", callback = function() end, ignored_by_menu_search = true },
                }
            end) } },
        { text = "Tools", { text = "Zeige", callback = function() end } },
    }
    return tabs
end

local tabs = mock_tabs()
local now = 1000
local cache = PC.new{ now = function() return now end, max_age = 600 }

-- First open: the tree is walked.
local items, built = cache:get(tabs, deps)
assert(built and cache.builds == 1)
assert(#items == 6, "tabs content: " .. #items)  -- Brightness, Night mode, More, Deep, Rebuild, Zeige
local first = { text = calls.text, enabled = calls.enabled, checked = calls.checked, sub = calls.sub }
assert(first.text == 1 and first.enabled == 1 and first.checked == 1 and first.sub == 1,
    "each user function walked exactly once")

local by = {}
for _, it in ipairs(items) do by[it._crumb] = it end
assert(by["Brightness"]._tab == "appbar.settings" and by["Zeige"]._tab == "Tools")
assert(by["Zeige"]._en_crumb == "Show")
assert(by["More \xE2\x80\xBA Deep"]._action and by["More"]._container and not by["More"]._action)
assert(by["More \xE2\x80\xBA Rebuild"] and not by["More \xE2\x80\xBA Rebuild"]._action
    and by["More \xE2\x80\xBA Rebuild"]._path, "tap_input item is walk-only")
assert(by["Night mode"]._label == "\xE2\x98\x91  Night mode")
assert(not by["More \xE2\x80\xBA Hidden"])

-- Second, third open: nothing is walked again.
for _ = 1, 3 do
    local again, rebuilt = cache:get(tabs, deps)
    assert(again == items and not rebuilt)
end
assert(cache.builds == 1)
assert(calls.text == first.text and calls.enabled == first.enabled
    and calls.checked == first.checked and calls.sub == first.sub, "no walk on re-open")

-- State refresh touches only the rows it is given (one page of a longer list).
flag = false
local display = {}
for i, it in ipairs(items) do display[i] = { _src = it } end
local n = PC.refresh_page(display, 1, 2, function(row, it) row.text = it._label end)
assert(n == 2)
local before_checked = calls.checked
assert(calls.sub == first.sub, "refresh never descends into submenus")
for i = 1, 2 do assert(display[i].text == display[i]._src._label) end
-- enabled flips for Brightness only when its row was on the refreshed page.
assert(by["Brightness"]._enabled == false, "Brightness is within page 1 (sorted first)")
assert(by["Night mode"]._enabled == true)
-- "Night mode" sorts into the middle (rows are ordered by crumb), outside page 1:
assert(by["Night mode"]._label == "\xE2\x98\x91  Night mode", "row outside page keeps cached label")
PC.refresh_page(display, 2, 2)
PC.refresh_page(display, 3, 2)
assert(by["Night mode"]._label == "\xE2\x98\x90  Night mode", "label refreshed once its page is shown")
assert(calls.checked == before_checked + 1)

-- Page beyond the end and bad perpage are harmless.
assert(PC.refresh_page(display, 99, 14) == 0)
assert(PC.refresh_page(display, 1, nil) == 0)

-- Invalidation 1: the menu was rebuilt (new tab_item_table identity).
local tabs2 = mock_tabs()
local _, rebuilt = cache:get(tabs2, deps)
assert(rebuilt and cache.builds == 2)

-- Invalidation 2: same table, different shape (an item was added).
table.insert(tabs2[2], { text = "New", callback = function() end })
local items3, rebuilt3 = cache:get(tabs2, deps)
assert(rebuilt3 and cache.builds == 3 and #items3 == 7)

-- Invalidation 3: age.
local _, r4 = cache:get(tabs2, deps); assert(not r4)
now = now + 601
local _, r5 = cache:get(tabs2, deps); assert(r5 and cache.builds == 4)

-- Explicit invalidate.
cache:invalidate()
local _, r6 = cache:get(tabs2, deps); assert(r6 and cache.builds == 5)

-- max_age = 0 disables expiry.
local c2 = PC.new{ now = function() return now end, max_age = 0 }
c2:get(tabs2, deps); now = now + 10 ^ 7
local _, r7 = c2:get(tabs2, deps); assert(not r7)

-- A broken user function never aborts the walk.
local bad = { { text = "Bad", callback = function() end, enabled_func = function() error("x") end,
                checked_func = function() error("y") end },
              { text_func = function() error("z") end, callback = function() end } }
local bi = PC.flatten({ bad }, deps)
assert(#bi == 1 and bi[1]._enabled == true and bi[1]._label == "Bad")

print("palette_cache_test: ok")
