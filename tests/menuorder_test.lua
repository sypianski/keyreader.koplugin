-- menuorder.lua + menuopts.lua: fixed order of plugin menu entries, and the
-- appearance switches (default on, toggled, stored).
package.path = "./?.lua;" .. package.path
local MenuOrder = require("menuorder")
local MenuOpts  = require("menuopts")

local function names(list) local t = {} for i, e in ipairs(list) do t[i] = e.name end return table.concat(t, ",") end

-- 1. explicit order, independent of insertion order, same on every run
do
    local want = "keyremap,palette,visel,hilite,wordsearch"
    local a = { wordsearch = {}, hilite = {}, visel = {}, palette = {}, keyremap = {} }
    local b = {}
    for _, n in ipairs({ "keyremap", "visel", "palette", "wordsearch", "hilite" }) do b[n] = {} end
    for _ = 1, 20 do
        assert(names(MenuOrder.ordered(a)) == want)
        assert(names(MenuOrder.ordered(b)) == want)
    end
end

-- 2. missing subs are skipped; unknown subs come last, sorted by name
do
    local subs = { zeta = {}, wordsearch = {}, alpha = {}, keyremap = {} }
    assert(names(MenuOrder.ordered(subs)) == "keyremap,wordsearch,alpha,zeta")
    assert(names(MenuOrder.ordered({})) == "")
end

-- 3. build_items concatenates rows in that order, skips subs without rows
do
    local subs = {
        visel = { rows = { { text = "V1" }, { text = "V2" } } },
        keyremap = { rows = { { text = "K1" } } },
        palette = { rows = nil },
        hilite = { rows = { { text = "H1" } } },
    }
    local fetch = function(sub) return sub.rows end
    local function texts(items) local t = {} for i, r in ipairs(items) do t[i] = r.text end return table.concat(t, " ") end
    for _ = 1, 10 do
        assert(texts(MenuOrder.build_items(subs, fetch)) == "K1 V1 V2 H1")
    end
end

-- 4. menuopts: default on, toggle, stored in the injected store, fixed row order
do
    local data = {}
    local store = {
        get = function(k, d) if data[k] == nil then return d end return data[k] end,
        set = function(k, v) data[k] = v end,
    }
    local o = MenuOpts.new(store)
    for _, opt in ipairs(MenuOpts.OPTIONS) do assert(o.enabled(opt.key) == true) end
    o.toggle("filelist")
    assert(o.enabled("filelist") == false and data.filelist == false)
    assert(o.enabled("letter_hints") == true and o.enabled("toc_indicator") == true)
    o.toggle("filelist")
    assert(o.enabled("filelist") == true)

    local items = o.menu_items(function(s) return s end)
    assert(#items == 3)
    assert(items[1].text:find("letter") and items[2].text:find("Table of contents") and items[3].text:find("File list"))
    items[2].callback()
    assert(items[2].checked_func() == false and items[1].checked_func() == true)
    assert(items[1].keep_menu_open == true)

    -- a failing store never disables a patch by accident
    local bad = MenuOpts.new({ get = function() error("disk") end, set = function() error("disk") end })
    assert(bad.enabled("letter_hints") == true)
    bad.set("letter_hints", false) -- no throw
end

print("menuorder_test: ok")
