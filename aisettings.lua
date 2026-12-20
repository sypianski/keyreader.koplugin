--[[
aisettings.lua — persistent flags for the AI features (KOReader glue).

Own settings file (settings/keyreader_ai.lua) so it never races with the
LuaSettings instance visel keeps on keyreader.lua. Keys:
  ai_context          bool  send a little surrounding text with a visel selection (default false)
  ai_notice_selection bool  the one-time "what is sent" notice was accepted (visel AI)
  ai_notice_word      bool  same for the word-search AI

Plain dot calls (AiSettings.get / .set) so the module doubles as the
`settings` argument of aictx.gate.
]]

local AiSettings = {}

local inst

local function open()
    if inst then return inst end
    local ok, s = pcall(function()
        local DataStorage = require("datastorage")
        local LuaSettings = require("luasettings")
        return LuaSettings:open(DataStorage:getSettingsDir() .. "/keyreader_ai.lua")
    end)
    if ok then inst = s end
    return inst
end

function AiSettings.get(key, default)
    local s = open()
    if not s then return default end
    local v = s:readSetting(key)
    if v == nil then return default end
    return v
end

function AiSettings.set(key, value)
    local s = open()
    if not s then return end
    s:saveSetting(key, value)
    s:flush()
end

-- Show the one-time notice as a confirmation; on_accept runs only on "Send".
function AiSettings.show_notice(text, on_accept)
    local UIManager = require("ui/uimanager")
    local ConfirmBox = require("ui/widget/confirmbox")
    local _ = require("gettext")
    UIManager:show(ConfirmBox:new{
        text        = text,
        ok_text     = _("Send"),
        cancel_text = _("Cancel"),
        ok_callback = on_accept,
    })
end

return AiSettings
