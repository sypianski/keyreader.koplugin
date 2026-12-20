--[[
menuopts — on/off switches for menupage's three look-and-feel changes, checked
at draw time (no restart):

  letter_hints   letter shortcuts in menus: the circular A/B/C hint boxes, the
                 letter keys that jump to a row, and the focus manicule that
                 replaces the focus underline
  toc_indicator  table of contents: the chapter-indicator override (page
                 numbers hidden by default; Navi settings -> Chapter indicator)
  filelist       file list (CoverBrowser list view): percentage column on the
                 left, no right-hand column (size/date/progress), no dogear

All default to on (= how keyreader always behaved). Persisted in the plugin's
own settings file settings/keyreader_menu.lua. Pure Lua: the store is injected,
so it is unit-tested (the real store is a lazily opened LuaSettings).
]]

local M = {}

-- Fixed order = order in the menu.
M.OPTIONS = {
    { key = "letter_hints",  text = "Menu letter shortcuts (hint boxes and keys)" },
    { key = "toc_indicator", text = "Table of contents: chapter indicator override" },
    { key = "filelist",      text = "File list: left percentage, no right column" },
}

-- Build a switch set on a store { get(key, default), set(key, value) }.
function M.new(store)
    local self = { store = store }

    function self.enabled(key)
        local ok, v = pcall(store.get, key, true)
        if not ok or v == nil then return true end
        return v ~= false
    end

    function self.set(key, value)
        pcall(store.set, key, value and true or false)
    end

    function self.toggle(key)
        self.set(key, not self.enabled(key))
    end

    -- Menu rows (checkbox style) in the fixed order. `translate` is gettext.
    function self.menu_items(translate)
        translate = translate or function(s) return s end
        local items = {}
        for _, opt in ipairs(M.OPTIONS) do
            items[#items + 1] = {
                text = translate(opt.text),
                checked_func = function() return self.enabled(opt.key) end,
                callback = function() self.toggle(opt.key) end,
                keep_menu_open = true,
            }
        end
        return items
    end

    return self
end

-- Real store: LuaSettings file, opened on first use.
local file_store
local function open_file()
    if file_store then return file_store end
    local ok, s = pcall(function()
        local DataStorage = require("datastorage")
        local LuaSettings = require("luasettings")
        return LuaSettings:open(DataStorage:getSettingsDir() .. "/keyreader_menu.lua")
    end)
    if ok then file_store = s end
    return file_store
end

local default_store = {
    get = function(key, default)
        local s = open_file()
        if not s then return default end
        local v = s:readSetting(key)
        if v == nil then return default end
        return v
    end,
    set = function(key, value)
        local s = open_file()
        if not s then return end
        s:saveSetting(key, value)
        s:flush()
    end,
}

local default_inst
function M.default()
    if not default_inst then default_inst = M.new(default_store) end
    return default_inst
end

-- Shorthand used from the draw paths: M.enabled("letter_hints"). Any failure = on.
function M.enabled(key)
    local ok, v = pcall(function() return M.default().enabled(key) end)
    if not ok then return true end
    return v
end

return M
