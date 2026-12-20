-- aictx.lua: the messages that go to the model, with a fake llm.
-- TASK-10 AC: selection is the subject; no page text unless the option is on;
-- the context is capped. TASK-9: a looked-up word sends one sentence at most.
package.path = "./?.lua;" .. package.path
local AiCtx = require("aictx")

local function fake_llm()
    local llm = { calls = {} }
    function llm.ask(ui, messages, opts)
        llm.calls[#llm.calls + 1] = { ui = ui, messages = messages, opts = opts }
    end
    return llm
end

local function wire(messages)
    local parts = {}
    for _, m in ipairs(messages) do parts[#parts + 1] = m.role .. ": " .. m.content end
    return table.concat(parts, "\n")
end

local PAGE = "Sentence one is secret page text. The selected passage is right here. "
    .. "Sentence three is more secret page text."
local SEL  = "The selected passage is right here."

-- 1. selection mode, context OFF: the selection is sent, no page text, and the
-- page text is not even requested
do
    local llm, requested = fake_llm(), false
    AiCtx.ask_selection(llm, "UI", {
        selection = SEL, include_context = false, lang = "Polish", title = "AI",
        page_text = function() requested = true; return PAGE end,
    })
    assert(#llm.calls == 1)
    local sent = wire(llm.calls[1].messages)
    assert(sent:find(SEL, 1, true), "selection present")
    assert(not sent:find("secret page text", 1, true), "no page text without the option")
    assert(not sent:find("Surrounding", 1, true))
    assert(not requested, "page text not even gathered")
    assert(sent:find("Polish", 1, true))
    assert(llm.calls[1].ui == "UI" and llm.calls[1].opts.title == "AI")
    local user = llm.calls[1].messages[2].content
    assert(user:find("Selected text:\n" .. SEL, 1, true), "selection is the subject of the question")
end

-- 2. option absent (nil) behaves like off
do
    local llm = fake_llm()
    AiCtx.ask_selection(llm, nil, { selection = SEL, page_text = PAGE })
    assert(not wire(llm.calls[1].messages):find("secret page text", 1, true))
end

-- 3. context ON: neighbours are sent, fenced off and labelled as background
do
    local llm = fake_llm()
    AiCtx.ask_selection(llm, nil, { selection = SEL, include_context = true, page_text = PAGE })
    local user = llm.calls[1].messages[2].content
    assert(user:find("Selected text:\n" .. SEL, 1, true))
    local fence = user:find("Surrounding text (background only", 1, true)
    assert(fence, "context is labelled")
    assert(fence > user:find(SEL, 1, true), "context comes after the selection")
    assert(user:find("[before] Sentence one is secret page text.", 1, true))
    assert(user:find("[after] Sentence three is more secret page text.", 1, true))
end

-- 4. context ON but the selection cannot be located on the page: nothing extra
do
    local llm = fake_llm()
    AiCtx.ask_selection(llm, nil, { selection = "not on this page", include_context = true, page_text = PAGE })
    assert(not wire(llm.calls[1].messages):find("secret page text", 1, true))
    -- and a failing page_text function never aborts the question
    local llm2 = fake_llm()
    AiCtx.ask_selection(llm2, nil, {
        selection = SEL, include_context = true, page_text = function() error("boom") end,
    })
    assert(#llm2.calls == 1)
end

-- 5. length limit on the context, whatever the caller passes
do
    local big = ("filler "):rep(500)
    local page = big .. "Pick this one. " .. big
    local llm = fake_llm()
    AiCtx.ask_selection(llm, nil, { selection = "Pick this one.", include_context = true, page_text = page })
    local user = llm.calls[1].messages[2].content
    local ctx = user:match("Surrounding text %(background only; do not explain it%):(.*)$")
    assert(ctx, "context block present")
    -- 600 codepoints of context plus the two "[before] "/"[after] " labels
    assert(AiCtx.cp_len(ctx) <= AiCtx.CONTEXT_LIMIT + 30, "context length " .. AiCtx.cp_len(ctx))

    -- a context handed straight to the builder is clamped too
    local msgs = AiCtx.build_selection_messages{
        selection = "x", context = { before = ("a"):rep(5000), after = ("b"):rep(5000) },
    }
    local u = msgs[2].content
    local na = select(2, u:gsub("a", "a")) -- counts a's (also in the fixed prompt text)
    local nb = select(2, u:gsub("b", "b"))
    assert(nb < 400 and na < 400, "clamped (a=" .. na .. ", b=" .. nb .. ")")
    local msgs2 = AiCtx.build_selection_messages{ selection = "x", context = ("z"):rep(5000) }
    assert(select(2, msgs2[2].content:gsub("z", "z")) <= AiCtx.CONTEXT_LIMIT)
    -- an explicit smaller limit wins
    local msgs3 = AiCtx.build_selection_messages{ selection = "x", context = ("z"):rep(5000), limit = 40 }
    assert(select(2, msgs3[2].content:gsub("z", "z")) <= 40)
end

-- 6. empty selection: nothing is sent
do
    local llm = fake_llm()
    assert(AiCtx.ask_selection(llm, nil, { selection = "   ", include_context = true, page_text = PAGE }) == nil)
    assert(AiCtx.ask_selection(llm, nil, { selection = nil }) == nil)
    assert(#llm.calls == 0)
end

-- 7. very long selection is capped (safety), not dropped
do
    local msgs = AiCtx.build_selection_messages{ selection = ("q"):rep(AiCtx.SELECTION_LIMIT + 1000) }
    assert(select(2, msgs[2].content:gsub("q", "q")) <= AiCtx.SELECTION_LIMIT + 5)
end

-- 8. word mode: one sentence, never the page
do
    local llm = fake_llm()
    AiCtx.ask_word(llm, "UI", {
        word = "passage", page_text = function() return PAGE end, lang = "German",
        title = "Dictionary (AI)", format = function(t) return t end, err_msg = "no AI",
    })
    local sent = wire(llm.calls[1].messages)
    assert(sent:find('Define "passage"', 1, true))
    assert(sent:find("Sentence: " .. SEL, 1, true), "the one sentence")
    assert(not sent:find("secret page text", 1, true), "no other sentence leaves")
    assert(sent:find("German", 1, true))
    assert(llm.calls[1].opts.title == "Dictionary (AI)" and llm.calls[1].opts.err_msg == "no AI")
    assert(llm.calls[1].opts.format)
end

-- 9. word mode: word not found on the page -> only the word is sent
do
    local llm = fake_llm()
    AiCtx.ask_word(llm, nil, { word = "zebra", page_text = PAGE })
    local sent = wire(llm.calls[1].messages)
    assert(sent:find('Define "zebra"', 1, true))
    assert(not sent:find("secret", 1, true) and not sent:find("Sentence:", 1, true))
    -- no page text at all
    local llm2 = fake_llm()
    AiCtx.ask_word(llm2, nil, { word = "zebra" })
    assert(#llm2.calls == 1)
    assert(AiCtx.ask_word(llm2, nil, { word = " " }) == nil)
end

-- 10. word mode: a sentence longer than the cap is cut
do
    local page = ("blah "):rep(300) .. "needle " .. ("blah "):rep(300) .. "."
    local llm = fake_llm()
    AiCtx.ask_word(llm, nil, { word = "needle", page_text = page })
    local user = llm.calls[1].messages[2].content
    local sentence = user:match("Sentence: (.*)$")
    assert(sentence:find("needle", 1, true))
    assert(AiCtx.cp_len(sentence) <= AiCtx.SENTENCE_LIMIT + 2, AiCtx.cp_len(sentence))
end

-- 11. one-time notice gate
do
    local store = {}
    local settings = {
        get = function(k) return store[k] end,
        set = function(k, v) store[k] = v end,
    }
    local shown, proceeded = {}, 0
    local function show(text, on_accept) shown[#shown + 1] = { text = text, accept = on_accept } end
    local function proceed() proceeded = proceeded + 1 end

    AiCtx.gate(settings, "selection", show, proceed, false)
    assert(#shown == 1 and proceeded == 0, "notice first, nothing sent yet")
    assert(shown[1].text:find("selected text", 1, true))
    assert(not shown[1].text:find("characters around", 1, true))
    shown[1].accept()
    assert(proceeded == 1 and store.ai_notice_selection == true)
    AiCtx.gate(settings, "selection", show, proceed, false)
    assert(#shown == 1 and proceeded == 2, "no second notice")

    -- the other mode has its own notice
    AiCtx.gate(settings, "word", show, proceed)
    assert(#shown == 2 and shown[2].text:find("one sentence", 1, true))
    assert(store.ai_notice_word == nil)

    -- context on: the notice says so
    local t = AiCtx.notice_text("selection", true)
    assert(t:find("600", 1, true) and t:find("background", 1, true))

    -- cancelled notice (accept never called): nothing sent
    local p2 = 0
    AiCtx.gate({ get = function() end, set = function() end }, "word", show, function() p2 = p2 + 1 end)
    assert(p2 == 0)
    -- no way to show the notice: nothing is sent
    assert(AiCtx.gate({ get = function() end, set = function() end }, "word", nil, function() p2 = p2 + 1 end) == false)
    assert(p2 == 0)
end

print("aimessages_test: ok")
