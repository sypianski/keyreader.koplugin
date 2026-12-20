--[[
llm.lua — thin, self-contained LLM transport for the plugin family.

Purpose: give keyreader/visel, kopad, wordsearch a way to run a one-shot chat
completion WITHOUT routing through assistant.koplugin's `querier` object. The
only thing we ever borrowed from assistant was a single POST to OpenRouter; this
module owns that POST outright, built purely on KOReader core modules
(socket.http / ssl.https / ltn12 / json). No assistant require, no fragile reach
into `self.ui.assistant.querier`.

Config lives in a vendored, gitignored `llm_config.lua` at each consumer plugin's
root (same pattern as assistant's own `configuration.lua`). See
`lib/llm_config.sample.lua`. When absent, `LLM.available()` returns false and
call sites fall back to the assistant path, so migration is non-breaking.

Vendored the same way as paginmapo.lua / pluginaro.lua: canonical source is
`lib/llm.lua`; `bin/sync-llm.fish` propagates verbatim copies into each consumer
plugin; the pre-commit hook fails on drift.

API:
  LLM.available()            -> bool     (true iff llm_config.lua has an api_key)
  LLM.config()               -> table|nil (resolved config, or nil)
  LLM.query(messages, opts)  -> text, err (blocking POST; run inside NetworkMgr,
                                          LLM.ask runs it in a subprocess)
  LLM.url_allowed(url, cfg)  -> bool     (https always; http only on loopback/tailnet or with allow_http)
  LLM.show_result(ui, title, text)        (rich viewer if assistant present, else core TextViewer)
]]

local http        = require("socket.http")
require("ssl.https") -- loaded for its side effect: https support for socket.http
local ltn12       = require("ltn12")
local socket      = require("socket")
local socketutil  = require("socketutil")
local json        = require("json")
local koutil      = require("util")
local logger      = require("logger")
local UIManager   = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _           = require("gettext")

local LLM = {}

-- Resolve config from the vendored, gitignored llm_config.lua. Returns nil when
-- the file is missing or carries no usable api_key (opt-in: absent = fall back).
function LLM.config()
    local ok, cfg = pcall(require, "llm_config")
    if not ok or type(cfg) ~= "table" then return nil end
    if type(cfg.api_key) ~= "string" or cfg.api_key == "" then return nil end
    return cfg
end

function LLM.available()
    return LLM.config() ~= nil
end

-- The request carries a Bearer key and book text, so plain http is accepted only
-- where the transport is already private: loopback, the tailnet (100.64.0.0/10,
-- *.ts.net), or when the user opts in with `allow_http = true` in llm_config.lua.
function LLM.url_allowed(url, cfg)
    if type(url) ~= "string" then return false end
    if url:sub(1, 8):lower() == "https://" then return true end
    if url:sub(1, 7):lower() ~= "http://" then return false end
    if type(cfg) == "table" and cfg.allow_http == true then return true end
    local host = url:sub(8):match("^([^/:?#]+)")
    if not host then return false end
    host = host:lower()
    if host == "localhost" or host:match("^127%.%d+%.%d+%.%d+$") then return true end
    if host:match("%.ts%.net$") then return true end
    local a, b = host:match("^(%d+)%.(%d+)%.%d+%.%d+$")
    a, b = tonumber(a), tonumber(b)
    return a == 100 and b ~= nil and b >= 64 and b <= 127
end

-- Blocking POST of an OpenAI/OpenRouter-shape chat completion. `messages` is the
-- standard {{role=, content=}, ...} list. Returns (text, nil) on success or
-- (nil, err_string) on failure. Must be called from inside
-- NetworkMgr:runWhenOnline (network may be down otherwise).
function LLM.query(messages, opts)
    opts = opts or {}
    local cfg = LLM.config()
    if not cfg then return nil, _("LLM not configured.") end

    local body = json.encode({
        model       = cfg.model,
        messages    = messages,
        max_tokens  = cfg.max_tokens or 4096,
        temperature = cfg.temperature or 0.7,
        stream      = false,
    })
    -- Content-Length explicitly: without it luasocket (KOReader's pinned
    -- lunarmodules/luasocket, http.lua adjustrequest) falls back to
    -- Transfer-Encoding: chunked, which OpenRouter accepts but some
    -- OpenAI-compatible servers and proxies (local llama.cpp front-ends,
    -- simple reverse proxies) answer with 411/400 or an empty body.
    local headers = {
        ["Content-Type"]   = "application/json",
        ["Content-Length"] = tostring(#body),
        ["Authorization"]  = "Bearer " .. cfg.api_key,
        ["HTTP-Referer"]   = "https://github.com/sypianski/koreader-konfig",
        ["X-Title"]        = "koreader-konfig",
    }

    local url = cfg.base_url or "https://openrouter.ai/api/v1/chat/completions"
    if not LLM.url_allowed(url, cfg) then
        logger.warn("llm.query: refusing plain-http base_url outside localhost/tailnet")
        return nil, _("LLM endpoint must use https (set allow_http in llm_config.lua to override).")
    end

    local sink = {}
    socketutil:set_timeout(opts.timeout or 20, opts.maxtime or 45)
    -- TLS: we do NOT touch certificate verification here. KOReader's patched
    -- luasec verifies the peer (and its hostname) whenever a CA bundle is
    -- found, and degrades by itself when the device has none. An earlier
    -- version of this module forced `https.cert_verify = false` for the request,
    -- which put the API key and the page text at the mercy of whoever ran the
    -- Wi-Fi; never reintroduce that.
    local ok_req, code = pcall(function()
        return socket.skip(1, http.request{
            url     = url,
            method  = "POST",
            headers = headers,
            source  = ltn12.source.string(body),
            sink    = ltn12.sink.table(sink),
        })
    end)
    socketutil:reset_timeout()
    if not ok_req then
        logger.warn("llm.query: request raised", code)
        return nil, _("Network error.")
    end
    local content = table.concat(sink)

    if code == socketutil.TIMEOUT_CODE or code == socketutil.SSL_HANDSHAKE_CODE
            or code == socketutil.SINK_TIMEOUT_CODE then
        return nil, _("Request timed out.")
    end
    if type(code) ~= "number" then
        return nil, _("Network error.")
    end

    local ok, data = pcall(json.decode, content)
    if ok and type(data) == "table" then
        local text = koutil.tableGetValue(data, "choices", 1, "message", "content")
        if text then return text end
        local api_err = koutil.tableGetValue(data, "error", "message")
        if api_err then return nil, api_err end
    end
    logger.warn("llm.query: bad response", code, content)
    return nil, _("Error: ") .. tostring(code)
end

-- Display an answer. When assistant.koplugin is installed we borrow its nicer
-- scrollable ChatGPTViewer (markdown + follow-up chat); otherwise fall back to
-- KOReader's core TextViewer. This is display-only reuse — no query/key coupling.
function LLM.show_result(ui, title, text)
    local assistant = ui and ui.assistant
    if assistant then
        local ok, ChatGPTViewer = pcall(require, "assistant_viewer")
        if ok then
            UIManager:show(ChatGPTViewer:new{
                assistant = assistant,
                ui        = ui,
                title     = title,
                text      = text or "",
            })
            return
        end
    end
    local TextViewer = require("ui/widget/textviewer")
    UIManager:show(TextViewer:new{
        title = title,
        text  = text or "",
    })
end

-- User-facing text for a failed own-transport request.
local function T_failed(err)
    return _("AI request failed:") .. " " .. tostring(err or _("unknown error"))
end

-- Query `messages`, showing the answer; never blocks the UI thread and can be
-- cancelled while waiting. Backend order:
--   1. our own transport (LLM.query) when llm_config.lua is present;
--   2. assistant.koplugin's querier when our transport is NOT configured.
-- When the configured own transport fails (bad key, limit, timeout, HTTP
-- error), the user is told why. The same question (with the same book text) is
-- sent to assistant.koplugin — a different, separately configured provider —
-- only with explicit consent: `fallback_to_assistant = true` in llm_config.lua,
-- or the "Ask Assistant" button on the error dialog (TASK-17).
-- When no backend is available, shows opts.err_msg (default "AI not available").
-- opts:
--   title      (string)      result + loading title (default "AI")
--   format(t)  -> string      transform applied to the answer before display
--   err_msg    (string)       message when no backend at all is available
--   err_timeout(number)       timeout for the no-backend InfoMessage
function LLM.ask(ui, messages, opts)
    opts = opts or {}
    local title  = opts.title or _("AI")
    local format = opts.format or function(t) return t end
    local NetworkMgr = require("ui/network/manager")

    local function assistant_available()
        local assistant = ui and ui.assistant
        if not assistant or not assistant.querier then return false end
        return (pcall(require, "assistant_viewer"))
    end

    -- Assistant path (streaming querier → needs Trapper:wrap). Returns false
    -- when assistant.koplugin is absent so the caller can report no-backend.
    local function assistant_fallback()
        if not assistant_available() then return false end
        local assistant = ui.assistant
        local ChatGPTViewer = require("assistant_viewer")
        local Trapper = require("ui/trapper")
        NetworkMgr:runWhenOnline(function()
            Trapper:wrap(function()
                local ret, err = assistant.querier:query(messages, _("Looking up…"))
                if err then assistant.querier:showError(err); return end
                UIManager:show(ChatGPTViewer:new{
                    assistant = assistant, ui = ui, title = title, text = format(ret or ""),
                })
            end)
        end)
        return true
    end

    local function no_backend()
        UIManager:show(InfoMessage:new{
            text = opts.err_msg or _("AI not available"), timeout = opts.err_timeout,
        })
    end

    -- The configured own transport failed: say why; go to assistant only
    -- with consent (setting or button).
    local function own_failed(err)
        logger.warn("llm.ask: own transport failed:", err)
        local cfg = LLM.config() or {}
        local reason = T_failed(err)
        if not assistant_available() then
            UIManager:show(InfoMessage:new{ text = reason })
            return
        end
        if cfg.fallback_to_assistant == true then
            logger.info("llm.ask: fallback_to_assistant set, asking assistant.koplugin")
            assistant_fallback()
            return
        end
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = reason .. "\n\n"
                .. _("Send the same question through the Assistant plugin? It uses its own provider and model."),
            ok_text = _("Ask Assistant"),
            ok_callback = function() assistant_fallback() end,
        })
    end

    if LLM.available() then
        NetworkMgr:runWhenOnline(function()
            local Trapper = require("ui/trapper")
            Trapper:wrap(function()
                -- The HTTP roundtrip runs in a forked child (TASK-15): the UI
                -- loop keeps running, and a tap or key on the message cancels
                -- — Trapper then SIGKILLs the child and collects it, and the
                -- answer is dropped (completed == false). Same core pattern
                -- as vortpaf_ai.lua queryViaSubprocess.
                local info = InfoMessage:new{
                    text = _("Looking up…") .. "\n" .. _("Tap or press a key to cancel."),
                }
                UIManager:show(info)
                UIManager:forceRePaint()
                local completed, ret, err = Trapper:dismissableRunInSubprocess(function()
                    return LLM.query(messages, { title = title })
                end, info)
                if not completed then
                    -- Either the user dismissed the message (it is gone), or
                    -- the child could not be forked (message still up).
                    if UIManager.isWidgetShown and UIManager:isWidgetShown(info) then
                        info.dismiss_callback = nil
                        UIManager:close(info)
                        return own_failed(_("could not start the request"))
                    end
                    logger.info("llm.ask: cancelled by the user")
                    return
                end
                -- InfoMessage calls dismiss_callback from onCloseWidget; drop
                -- Trapper's callback first so our own close is not a "cancel".
                info.dismiss_callback = nil
                UIManager:close(info)
                if ret == nil and err == nil then
                    err = _("no answer from the request process")
                end
                if err then return own_failed(err) end
                LLM.show_result(ui, title, format(ret or ""))
            end)
        end)
        return
    end

    -- No own config → assistant is the primary path.
    if not assistant_fallback() then no_backend() end
end


----------------------------------------------------------------------
-- Vendored-copy check (TASK-18; decision PC-009 in ~/utensili/koreader/decyzje)
--
-- Every consumer plugin ships its own copy of this file, but require("llm")
-- resolves through ONE process-wide package.loaded: the copy that loads
-- first serves every plugin.  (KOReader PluginLoader:_load puts a plugin's
-- root first on package.path only while its main.lua runs, then appends
-- every plugin dir; nothing clears package.loaded.)  Copies are meant to be
-- byte-identical; after a partial update (one plugin from the gallery) they
-- are not, and the others silently run untested code.  So, once per process
-- and on the next UI tick after loading, this copy compares its own source
-- with every other llm.lua on package.path and logs a warning naming the
-- copies that differ.  Detection is by content, so it works even when
-- someone forgets to bump VENDORED_VERSION; the number only makes the log
-- line readable.  Bump it on every change of the canonical lib/llm.lua.
----------------------------------------------------------------------
local VENDORED_VERSION = 1
LLM.VERSION = VENDORED_VERSION

local function vendored_read(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- Returns the list of differing copies ({ path=, version= }) and logs them.
-- `self_file` is this copy's path, `path` a package.path-style string.
function LLM._vendored_check(name, self_file, path)
    local mine = self_file and vendored_read(self_file)
    if not mine then return {} end
    local seen, differing = { [self_file] = true }, {}
    for tmpl in (path or package.path):gmatch("[^;]+") do
        local p = (tmpl:gsub("%?", name))
        if not seen[p] then
            seen[p] = true
            local src = vendored_read(p)
            if src and src ~= mine then
                local v = src:match("local VENDORED_VERSION%s*=%s*(%d+)")
                table.insert(differing, { path = p, version = tonumber(v) })
            end
        end
    end
    for _, d in ipairs(differing) do
        logger.warn(("vendored %s: loaded copy %s (v%d) differs from %s (v%s);"
            .. " every plugin uses the loaded one — update all plugins together"):format(
            name, self_file, VENDORED_VERSION, d.path, d.version and tostring(d.version) or "?"))
    end
    return differing
end

do
    local src = debug and debug.getinfo and debug.getinfo(1, "S")
    local self_file = src and type(src.source) == "string" and src.source:match("^@(.+)$")
    local ok_ui, ui_manager = pcall(require, "ui/uimanager")
    if self_file and ok_ui and type(ui_manager) == "table" and ui_manager.nextTick then
        ui_manager:nextTick(function()
            pcall(LLM._vendored_check, "llm", self_file, package.path)
        end)
    end
end

return LLM
