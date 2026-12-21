local function eventually(app: any, ok: () -> boolean, ms: number?): boolean
	for _ = 1, math.ceil((ms or 8000) / 50) do
		if ok() then
			return true
		end
		app:wait('"never shown, only waited past"', { timeout_ms = 50 })
	end
	return ok()
end

local function open_panel(): any
	local app = mount("panel_fixture.luau")
	app:resize(900, 640)
	app:frames(10)
	expect(app:error()).to_be_nil()
	expect(app:wait("#panel-empty", { timeout_ms = 15000 })).to_be(true)
	return app
end

local seq = 0
local function ask(app: any, action: string, args: any?, chat: string?): string
	seq += 1
	local id = `agent-{seq}-{os.time()}`
	app:set_state("browser.agent.requests", {
		[id] = {
			id = id,
			action = action,
			args = args or {},
			chat = if chat == nil then "chat-1" else chat,
			at = os.time(),
		},
	})
	return id
end

local function answer(app: any, id: string, ms: number?): any
	local got: any = nil
	expect(eventually(app, function(): boolean
		local all = app:state("browser.agent.results") or {}
		got = all[id]
		return got ~= nil
	end, ms or 8000)).to_be(true)
	return got
end

local function run(app: any, action: string, args: any?, chat: string?): any
	local id = ask(app, action, args, chat)
	return answer(app, id)
end

local function calls(app: any): string
	return app:state("test_web_calls") or ""
end

local function agent_calls(app: any): string
	return app:state("test_browser_agent_calls") or ""
end

local function tab_count(app: any, chat: string?): number
	local all = app:state("panel_sessions") or {}
	local session = all[`chat:{chat or "chat-1"}`]
	if not session then
		return 0
	end
	local count = 0
	for _, tab in session.tabs do
		if tab.kind == "browser" then
			count += 1
		end
	end
	return count
end

test("browser agent: opens a real browser tab in the chat panel with the panel profile and loads its page", function()
	local app = open_panel()
	local got = run(app, "open", { url = "example.com" })
	expect(got.ok).to_be(true)
	local value = got.value
	expect(type(value.tab_id)).to_be("string")
	expect(value.created).to_be(true)
	expect(value.visible).to_be(true)
	expect(value.url).to_be("https://example.com/")
	expect(value.settled).to_be(true)
	expect(string.find(calls(app), "load:https://example.com/", 1, true) ~= nil).to_be(true)
	local options = app:state("test_web_options") or {}
	expect(options.profile).to_be("zeron-local")
	expect(options.messages).to_be(true)
	expect(options.new_windows).to_be(true)
	expect(eventually(app, function(): boolean
		return app:tree("#panel-strip"):find("Page at example.com", 1, true) ~= nil
	end)).to_be(true)
	expect(app:state("test_web_last_id")).never.to_be_nil()
end)

test("browser agent: reuses the existing browser tab, opens new tabs on request and reports visible tabs", function()
	local app = open_panel()
	local first = run(app, "open", { url = "example.com" })
	local again = run(app, "open", { url = "zeron.sh/docs" })
	expect(again.ok).to_be(true)
	expect(again.value.tab_id).to_be(first.value.tab_id)
	expect(again.value.created).to_be(false)
	expect(again.value.url).to_be("https://zeron.sh/docs")
	expect(string.find(calls(app), "load:https://example.com/", 1, true) ~= nil).to_be(true)
	expect(string.find(calls(app), "load:https://zeron.sh/docs", 1, true) ~= nil).to_be(true)

	local second = run(app, "open", { url = "https://docs.example/", new_tab = true })
	expect(second.ok).to_be(true)
	expect(second.value.created).to_be(true)
	expect(second.value.tab_id).never.to_be(first.value.tab_id)
	expect(second.value.visible).to_be(true)
	expect(tab_count(app)).to_be(2)

	local status = run(app, "status", {})
	expect(status.ok).to_be(true)
	expect(#status.value.tabs).to_be(2)
	expect(status.value.tabs[2].tab_id).to_be(second.value.tab_id)
	expect(status.value.tabs[2].active).to_be(true)
	expect(status.value.tabs[2].visible).to_be(true)
	expect(status.value.tabs[1].active).to_be(false)
	expect(status.value.tabs[1].visible).to_be(false)
end)

test("browser agent: navigates URLs and search, handles back/forward/reload/stop, and refuses unsafe addresses", function()
	local app = open_panel()
	local opened = run(app, "open", { url = "example.com" })
	local tab_id = opened.value.tab_id

	local localhost = run(app, "navigate", { tab_id = tab_id, url = "localhost:3000" })
	expect(localhost.ok).to_be(true)
	expect(localhost.value.url).to_be("http://localhost:3000/")
	expect(localhost.value.action).to_be("load")

	local search = run(app, "navigate", { tab_id = tab_id, url = "zeron browser agent" })
	expect(search.ok).to_be(true)
	expect(string.find(search.value.url, "https://www.google.com/search?q=zeron+browser+agent", 1, true) ~= nil).to_be(true)

	local back = run(app, "navigate", { tab_id = tab_id, back = true })
	expect(back.ok).to_be(true)
	expect(string.find(calls(app), "back", 1, true) ~= nil).to_be(true)

	local forward = run(app, "navigate", { tab_id = tab_id, forward = true })
	expect(forward.ok).to_be(true)
	expect(string.find(calls(app), "forward", 1, true) ~= nil).to_be(true)

	local reloaded = run(app, "navigate", { tab_id = tab_id, reload = true })
	expect(reloaded.ok).to_be(true)
	expect(string.find(calls(app), "reload", 1, true) ~= nil).to_be(true)

	local stopped = run(app, "navigate", { tab_id = tab_id, stop = true })
	expect(stopped.ok).to_be(true)
	expect(string.find(calls(app), "stop", 1, true) ~= nil).to_be(true)

	local unsafe = run(app, "navigate", { tab_id = tab_id, url = "javascript:alert(1)" })
	expect(unsafe.ok).to_be(false)
	expect(string.find(unsafe.error, "Only http://", 1, true) ~= nil).to_be(true)

	local local_file = run(app, "navigate", { tab_id = tab_id, url = "/Users/me/page.html" })
	expect(local_file.ok).to_be(false)
	expect(string.find(local_file.error, "Local files", 1, true) ~= nil).to_be(true)

	local blank = run(app, "open", { new_tab = true })
	expect(blank.ok).to_be(true)
	local no_back = run(app, "navigate", { tab_id = blank.value.tab_id, back = true })
	expect(no_back.ok).to_be(false)
	expect(string.find(no_back.error, "no previous page", 1, true) ~= nil).to_be(true)
	local no_reload = run(app, "navigate", { tab_id = blank.value.tab_id, reload = true })
	expect(no_reload.ok).to_be(false)
	expect(string.find(no_reload.error, "no page to reload", 1, true) ~= nil).to_be(true)
end)

test("browser agent: snapshot returns nodes and text, act forwards actions, evaluate returns JSON", function()
	local app = open_panel()
	local opened = run(app, "open", { url = "example.com" })
	local tab_id = opened.value.tab_id

	app:set_state("test_browser_snapshot", {
		url = "https://example.com/",
		title = "Example Domain",
		readyState = "complete",
		nodes = {
			{ ref = "e1", tag = "button", role = "button", name = "Save" },
			{ ref = "e2", tag = "input", role = "textbox", name = "Name", value = "Ada" },
		},
		text = "Settings for Ada",
		truncated = false,
	})
	local snap = run(app, "snapshot", { tab_id = tab_id, max_nodes = 42, text_chars = 1234 })
	expect(snap.ok).to_be(true)
	expect(snap.value.tab_id).to_be(tab_id)
	expect(snap.value.visible).to_be(true)
	expect(snap.value.nodes[1].ref).to_be("e1")
	expect(snap.value.nodes[1].name).to_be("Save")
	expect(snap.value.text).to_be("Settings for Ada")
	local snap_args = app:state("test_browser_snapshot_args") or {}
	expect(snap_args.max_nodes).to_be(42)
	expect(snap_args.text_chars).to_be(1234)

	local filled = run(app, "act", { tab_id = tab_id, action = "fill", ref = "e1", value = "hello" })
	expect(filled.ok).to_be(true)
	local act_args = app:state("test_browser_act_args") or {}
	expect(act_args.action).to_be("fill")
	expect(act_args.ref).to_be("e1")
	expect(act_args.value).to_be("hello")
	expect(string.find(agent_calls(app), "act:fill", 1, true) ~= nil).to_be(true)

	local bad = run(app, "act", { tab_id = tab_id, action = "explode" })
	expect(bad.ok).to_be(false)
	expect(string.find(bad.error, "Unknown action", 1, true) ~= nil).to_be(true)
	expect(string.find(agent_calls(app), "act:explode", 1, true)).to_be_nil()

	app:set_state("test_browser_eval_value", { title = "Example Domain", count = 2 })
	local evaluated = run(app, "evaluate", { tab_id = tab_id, script = "__fixture_eval__" })
	expect(evaluated.ok).to_be(true)
	expect(evaluated.value.result.title).to_be("Example Domain")
	expect(evaluated.value.result.count).to_be(2)
	expect(string.find(agent_calls(app), "evaluate", 1, true) ~= nil).to_be(true)
end)

test("browser agent: wait_for polls until a page condition matches and times out with the current page", function()
	local app = open_panel()
	local opened = run(app, "open", { url = "example.com" })
	local tab_id = opened.value.tab_id

	app:set_state("test_browser_check_hits", 2)
	local matched = run(app, "wait_for", { tab_id = tab_id, selector = "#ready", timeout_ms = 3000 })
	expect(matched.ok).to_be(true)
	expect(matched.value.matched).to_be(true)
	expect(matched.value.tab_id).to_be(tab_id)
	local check_args = app:state("test_browser_check_args") or {}
	expect(check_args.selector).to_be("#ready")

	app:set_state("test_browser_check_hits", -1)
	local timed_out = run(app, "wait_for", { tab_id = tab_id, text = "Never appears", timeout_ms = 350 })
	expect(timed_out.ok).to_be(false)
	expect(string.find(timed_out.error, "Timed out", 1, true) ~= nil).to_be(true)
	expect(string.find(timed_out.error, "Never appears", 1, true) ~= nil).to_be(true)
end)

test("browser agent: pointer actions glide the cursor in phases and record the action timeline", function()
	local app = open_panel()
	local opened = run(app, "open", { url = "example.com" })
	local tab_id = opened.value.tab_id

	app:set_state("test_browser_snapshot", {
		url = "https://example.com/",
		title = "Example",
		readyState = "complete",
		nodes = {},
		text = "Example",
		truncated = false,
	})
	local clicked = run(app, "act", {
		tab_id = tab_id,
		action = "click",
		locator = "aria-ref=z1-e1",
		button = "right",
		click_count = 2,
	})
	expect(clicked.ok).to_be(true)
	expect(string.find(agent_calls(app), "act:click:move", 1, true) ~= nil).to_be(true)
	expect(string.find(agent_calls(app), "act:click:commit", 1, true) ~= nil).to_be(true)
	local act_args = app:state("test_browser_act_args") or {}
	expect(act_args.locator).to_be("aria-ref=z1-e1")
	expect(act_args.button).to_be("right")
	expect(act_args.click_count).to_be(2)
	expect(act_args.phase).to_be("commit")

	local snap = run(app, "snapshot", { tab_id = tab_id })
	expect(snap.ok).to_be(true)
	local timeline = snap.value.action_timeline or {}
	expect(#timeline).to_be(1)
	expect(timeline[1].action).to_be("click")
	expect(timeline[1].status).to_be("succeeded")

	local dragged = run(app, "act", {
		tab_id = tab_id,
		action = "drag",
		source = "z1-e1",
		target = "z1-e2",
	})
	expect(dragged.ok).to_be(true)
	expect(string.find(agent_calls(app), "act:drag:move", 1, true) ~= nil).to_be(true)
	expect(string.find(agent_calls(app), "act:drag:down", 1, true) ~= nil).to_be(true)
	expect(string.find(agent_calls(app), "act:drag:up", 1, true) ~= nil).to_be(true)
end)

test("browser agent: refuses DOM control in a chat that is not visible and needs a chat for every request", function()
	local app = open_panel()
	local other = run(app, "open", { url = "example.com" }, "chat-2")
	expect(other.ok).to_be(true)
	expect(other.value.visible).to_be(false)
	expect(type(other.value.hint)).to_be("string")
	expect(tab_count(app, "chat-2")).to_be(1)
	expect(tab_count(app, "chat-1")).to_be(0)

	local status = run(app, "status", {}, "chat-2")
	expect(status.ok).to_be(true)
	expect(#status.value.tabs).to_be(1)
	expect(status.value.tabs[1].visible).to_be(false)

	local snap = run(app, "snapshot", { tab_id = other.value.tab_id }, "chat-2")
	expect(snap.ok).to_be(false)
	expect(string.find(snap.error, "isn't visible", 1, true) ~= nil).to_be(true)

	local no_chat = run(app, "status", {}, "")
	expect(no_chat.ok).to_be(false)
	expect(string.find(no_chat.error, "needs a chat", 1, true) ~= nil).to_be(true)
end)
