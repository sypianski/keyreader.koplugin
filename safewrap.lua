--[[
safewrap — run a replacement for a host function, and fall back to the
original for good when the replacement throws.  Pure Lua (no KOReader
requires) so it is unit-tested.

Used for functions that keyreader re-implements instead of wrapping (e.g. the
saved-highlight painter): if a KOReader update changes what the copy relies on,
the first error is logged once and from then on only the original runs, so the
paint path never turns into an error loop.
]]

local M = {}

-- Returns a function with the signature of `orig` that calls `replacement`
-- inside pcall. After the first error: one log line (opts.log.warn), then only
-- `orig` is called. opts: name (for the log), log (logger-like), on_fail(err).
-- The returned guard exposes .failed() and .orig.
function M.guard(orig, replacement, opts)
    opts = opts or {}
    local failed = false
    local guarded = function(...)
        if failed then return orig(...) end
        local res = table.pack(pcall(replacement, ...))
        if res[1] then return table.unpack(res, 2, res.n) end
        failed = true
        if opts.log and opts.log.warn then
            opts.log.warn(string.format(
                "keyreader: replacement for %s failed, falling back to KOReader's original: %s",
                tostring(opts.name or "function"), tostring(res[2])))
        end
        if opts.on_fail then pcall(opts.on_fail, res[2]) end
        return orig(...)
    end
    return guarded, function() return failed end
end

-- Replace obj[name] by guard(original, replacement). The original is kept in
-- obj["_kr_orig_" .. name]. Returns false when obj has no such function.
function M.install(obj, name, replacement, opts)
    local orig = obj and obj[name]
    if type(orig) ~= "function" or type(replacement) ~= "function" then return false end
    opts = opts or {}
    opts.name = opts.name or name
    obj["_kr_orig_" .. name] = orig
    obj[name] = M.guard(orig, replacement, opts)
    return true
end

-- Pass pcall's results through unchanged, logging the error first when the
-- call failed:  local ok, v = SafeWrap.logged(logger, "visel: collect", pcall(f, x))
-- `where` names the place in the log line. Same semantics as the bare pcall.
function M.logged(log, where, ok, ...)
    if not ok and log and log.warn then
        log.warn("keyreader: " .. tostring(where) .. " failed: " .. tostring((...)))
    end
    return ok, ...
end

return M
