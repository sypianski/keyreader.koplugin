--[[
PaletteCache — flattening of KOReader's upper menu for the command palette,
plus a cache so the walk happens once per menu, not once per opening.

Walking the tree is the expensive part: it calls every text_func,
enabled_func, checked_func and sub_item_table_func in the menu (third-party
code, some of it slow). The flat list of crumbs/paths/callbacks only changes
when the menu itself is rebuilt, so it is cached; what changes cheaply and
often — enabled / checked state and dynamic labels — is refreshed on demand
for the rows that are actually shown (refresh_item, refresh_page).

Cache key: the identity of ui.menu.tab_item_table (ReaderMenu/FileManagerMenu
set it to nil in teardownMenu and build a fresh table in setUpdateItemTable)
plus a cheap shape signature (tab count + top-level item count per tab, no
user functions called). max_age bounds staleness of dynamic submenus
(sub_item_table_func output, e.g. profile lists) when neither changes.

Pure Lua, no KOReader requires: every dependency is injected, so
tests/palette_cache_test.lua runs it against a mock menu.
]]

local PaletteCache = {}

local MAX_DEPTH = 10
local CHECKED   = "\xE2\x98\x91  "  -- "☑  "
local UNCHECKED = "\xE2\x98\x90  "  -- "☐  "

------------------------------------------------------------------
-- Item helpers (moved here from palette.lua, behaviour unchanged)
------------------------------------------------------------------

local function safe_text(v)
    local ok, text = pcall(function()
        return v.text_func and v.text_func() or v.text
    end)
    if ok and type(text) == "string" and text ~= "" then return text end
    return nil
end

local function is_enabled(v)
    if v.enabled == false then return false end
    if v.enabled_func then
        local ok, en = pcall(v.enabled_func)
        if ok and en == false then return false end
    end
    return true
end

local function get_sub_items(v)
    if v.sub_item_table then return v.sub_item_table end
    if v.sub_item_table_func then
        local ok, t = pcall(v.sub_item_table_func)
        if ok then return t end
    end
end

local function get_checked_prefix(v)
    if v.checked_func then
        local ok, c = pcall(v.checked_func)
        if ok and c then return CHECKED end
        if ok then return UNCHECKED end
    elseif v.checked then
        return CHECKED
    end
    return ""
end

local function make_label(v, text, is_container)
    local label = get_checked_prefix(v) .. text
    if is_container then label = label .. " \xE2\x80\xBA" end  -- " ›"
    return label
end

-- Does the item have anything to run itself (as opposed to being a pure
-- submenu container)? Mirrors TouchMenu:onMenuSelect (callback_func / callback).
local function has_callback(v)
    return v.callback ~= nil or v.callback_func ~= nil
end

-- tap_input items have no callback: TouchMenu feeds them to :onInput() itself.
local function needs_live_menu(v)
    return v.tap_input ~= nil or v.tap_input_func ~= nil
end

------------------------------------------------------------------
-- Flattening
------------------------------------------------------------------

-- deps: { lower = function(s) -> s, reverse_tr = {localised -> english} }
local function collect(deps, item_table, path_prefix, breadcrumb, en_breadcrumb, tab_label, out, depth)
    if not item_table or item_table.ignored_by_menu_search then return end
    depth = depth + 1
    if depth > MAX_DEPTH then return end
    local reverse_tr = deps.reverse_tr or {}
    for i, v in ipairs(item_table) do
        if type(v) == "table" and not v.ignored_by_menu_search then
            local text = safe_text(v)
            if text then
                local path = path_prefix .. "." .. i
                local en_text = reverse_tr[text] or text
                local crumb = breadcrumb and (breadcrumb .. " \xE2\x80\xBA " .. text) or text
                local en_crumb = en_breadcrumb and (en_breadcrumb .. " \xE2\x80\xBA " .. en_text) or en_text
                local sub = get_sub_items(v)
                local own = has_callback(v)
                -- Include leaf actions AND submenu containers: tap/Enter walks
                -- to the position in the upper menu, which for a container
                -- means opening it. Items that only work against the live
                -- menu (tap_input) are walk-only. Long-press on a leaf runs
                -- the callback directly (with a stand-in menu, fakemenu.lua).
                if own or sub or needs_live_menu(v) then
                    local container = sub ~= nil and not own
                    out[#out + 1] = {
                        _crumb = crumb,
                        _en_crumb = en_crumb,
                        _crumb_lc = deps.lower(crumb),
                        _en_crumb_lc = deps.lower(en_crumb),
                        _fav_key = en_crumb,  -- stable across UI language
                        _enabled = is_enabled(v),
                        _path = path,
                        _v = v,               -- live menu item, for state refresh and running
                        _action = (own and not needs_live_menu(v)) or nil,
                        _text = text,
                        _container = container,
                        _label = make_label(v, text, container),
                        _tab = tab_label,
                    }
                end
                if sub then
                    collect(deps, sub, path, crumb, en_crumb, tab_label, out, depth)
                end
            end
        end
    end
end

-- Flatten ui.menu.tab_item_table. Returns items (sorted by crumb), or nil, err.
function PaletteCache.flatten(tabs, deps)
    local items = {}
    for i = 1, #tabs do
        local tab = tabs[i]
        local label
        if tab.text and tab.text ~= "" then
            label = tab.text
        elseif tab.icon then
            -- extract filename stem: "res/icons/foo-bar.svg" -> "foo-bar"
            local stem = tab.icon:match("([^/]+)$") or tab.icon
            label = stem:match("^(.-)%.[^.]+$") or stem
        end
        label = label or tostring(i)
        collect(deps, tab, tostring(i), nil, nil, label, items, 0)
    end
    table.sort(items, function(a, b) return a._crumb < b._crumb end)
    return items
end

------------------------------------------------------------------
-- Per-row state refresh (cheap: enabled_func, checked_func, text_func of
-- ONE item; never descends into submenus)
------------------------------------------------------------------

function PaletteCache.refresh_item(it)
    local v = it._v
    if not v then return it end
    it._enabled = is_enabled(v)
    local text = safe_text(v) or it._text
    it._label = make_label(v, text, it._container)
    return it
end

-- Refresh the rows of a Menu page. `display` is the item_table handed to the
-- Menu: rows are copies carrying `_src` (the cached item). `decorate(row, it)`
-- re-applies row text/colours from the refreshed item. Returns rows refreshed.
function PaletteCache.refresh_page(display, page, perpage, decorate)
    if not display or not perpage or perpage < 1 then return 0 end
    local first = ((page or 1) - 1) * perpage + 1
    local last  = math.min(first + perpage - 1, #display)
    local n = 0
    for idx = first, last do
        local row = display[idx]
        local it = row and row._src
        if it then
            PaletteCache.refresh_item(it)
            row._enabled = it._enabled
            if decorate then decorate(row, it, idx) end
            n = n + 1
        end
    end
    return n
end

------------------------------------------------------------------
-- The cache
------------------------------------------------------------------

-- Cheap shape signature: no user function is called.
local function signature(tabs)
    local parts = { #tabs }
    for i = 1, #tabs do parts[#parts + 1] = type(tabs[i]) == "table" and #tabs[i] or 0 end
    return table.concat(parts, ",")
end

local Cache = {}
Cache.__index = Cache

-- opts: { now = function() -> seconds (default os.time), max_age = seconds
-- (default 600; 0 disables expiry) }
function PaletteCache.new(opts)
    opts = opts or {}
    return setmetatable({
        now = opts.now or os.time,
        max_age = opts.max_age == nil and 600 or opts.max_age,
        builds = 0,
    }, Cache)
end

function Cache:invalidate()
    self.items, self.tabs, self.sig, self.built_at = nil, nil, nil, nil
end

function Cache:_valid(tabs)
    if not self.items or self.tabs ~= tabs then return false end
    if self.sig ~= signature(tabs) then return false end
    if self.max_age > 0 and (self.now() - self.built_at) > self.max_age then return false end
    return true
end

-- Return the flat item list for `tabs`, flattening only when the cache is
-- stale. Second return value: true when this call (re)built the list.
function Cache:get(tabs, deps)
    if self:_valid(tabs) then return self.items, false end
    local items = PaletteCache.flatten(tabs, deps)
    self.items, self.tabs, self.sig, self.built_at = items, tabs, signature(tabs), self.now()
    self.builds = self.builds + 1
    return items, true
end

PaletteCache.is_enabled = is_enabled
PaletteCache.safe_text = safe_text

return PaletteCache
