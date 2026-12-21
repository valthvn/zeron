-- The browser agent's bridge: the built-in browser plugin sends requests here,
-- and this module drives the same visible WebView the person uses in the right
-- panel, with that account's profile and cookies.

local state = require("@app/screens/panel/state")
local api = require("@app/screens/panel/browser_api")
local data = require("@app/screens/panel/browser_data")
local Browser = require("@app/screens/panel/browser")
local SCRIPT = require("@app/screens/panel/browser_agent_script")

local shell_view: any = nil
do
	local ok, found = pcall(function(): any
		return (require :: any)("@app/screens/shell/view")
	end)
	if ok then
		shell_view = found
	end
end

local route: any = nil
do
	local ok, found = pcall(function(): any
		return (require :: any)("@app/screens/shell/route")
	end)
	if ok then
		route = found
	end
end

local requests = ui.shared("browser.agent.requests", {} :: { [string]: any })
local results = ui.shared("browser.agent.results", {} :: { [string]: any })

local REQUEST_TTL = 90
local RESULT_KEEP = 32
local WAIT_CEILING = 24000
local PAGE_TIMEOUT = 10000

local ACTIONS = {
	click = true,
	focus = true,
	hover = true,
	type = true,
	fill = true,
	clear = true,
	select = true,
	check = true,
	uncheck = true,
	drag = true,
	press = true,
	submit = true,
	scroll = true,
}

local ACTION_KEEP = 40
local timelines: { [string]: { { [string]: any } } } = {}
local action_seq = 0

local function iso_now(): string
	return os.date("!%Y-%m-%dT%H:%M:%SZ", os.time()) or ""
end

local function action_start(tab_id: string, action: string): { [string]: any }
	action_seq += 1
	local entry: { [string]: any } = {
		id = `a{action_seq}`,
		action = action,
		status = "running",
		started_at = iso_now(),
		started_ms = ui.now(),
	}
	local list = timelines[tab_id]
	if not list then
		list = {}
		timelines[tab_id] = list
	end
	table.insert(list, entry)
	if #list > ACTION_KEEP then
		table.remove(list, 1)
	end
	return entry
end

local function action_finish(entry: { [string]: any }?, err: any?)
	if not entry then
		return
	end
	local started = entry.started_ms
	entry.started_ms = nil
	entry.completed_at = iso_now()
	if type(started) == "number" then
		entry.duration_ms = math.max(0, math.floor(ui.now() - started))
	end
	entry.status = if err then "failed" else "succeeded"
	entry.error = if err then string.sub(tostring(err), 1, 300) else nil
end

local function timeline_for(tab_id: string): { { [string]: any } }
	local out: { { [string]: any } } = {}
	for _, entry in timelines[tab_id] or {} do
		local copy = table.clone(entry)
		copy.started_ms = nil
		table.insert(out, copy)
	end
	return out
end

local function theme_colour(name: string, fallback: string): string
	local ok, value = pcall(function(): any
		return ui.theme.get(name)
	end)
	if ok and type(value) == "string" and value ~= "" then
		return value
	end
	return fallback
end

local function cursor_theme(): { primary: string, background: string }
	local kind = ui.theme.kind()
	local dark = kind == "dark" or kind == "high-contrast"
	return {
		primary = theme_colour("accent", "#2563eb"),
		background = theme_colour("popover.bg", if dark then "#18181b" else "#ffffff"),
	}
end

local BLOCKED_SCHEMES = {
	javascript = true,
	data = true,
	file = true,
	about = true,
	blob = true,
	vbscript = true,
	mailto = true,
	tel = true,
	ftp = true,
	ws = true,
	wss = true,
	chrome = true,
	["chrome-extension"] = true,
	["view-source"] = true,
}

local function clip(value: any, limit: number): string
	local text = tostring(value or "")
	if #text <= limit then
		return text
	end
	return `{string.sub(text, 1, limit - 1)}…`
end

local function read_string(value: any): string?
	if type(value) == "string" then
		return value
	end
	return nil
end

local function clamp_int(value: any, default: number, low: number, high: number): number
	local n = tonumber(value)
	if not n or n ~= n then
		return default
	end
	return math.clamp(math.floor(n), low, high)
end

local function success(value: any): any
	return { ok = true, value = value }
end

local function failed(message: any): any
	return { ok = false, error = tostring(message) }
end

local function current_key(): string?
	if not route then
		return nil
	end
	if route.current then
		local ok, now = pcall(function(): any
			return route.current:peek()
		end)
		if ok and type(now) == "table" and now.name == "settings" then
			return nil
		end
	end
	local session = if route.session and route.session.peek then route.session:peek() else nil
	local project = if route.project and route.project.peek then route.project:peek() else nil
	local page = if route.page and route.page.peek then route.page:peek() else nil
	return state.key(session, project, page)
end

local function current_chat(): string?
	local page_session = ui.shared("zeron.page_session", nil :: string?):peek()
	if type(page_session) == "string" and page_session ~= "" then
		return page_session
	end
	if route and route.session then
		local session = route.session:peek()
		if type(session) == "table" and type(session.id) == "string" then
			return session.id
		elseif type(session) == "string" and session ~= "" then
			return session
		end
	end
	return nil
end

local function valid_chat(value: any): string?
	if type(value) ~= "string" or value == "" or #value > 200 or string.find(value, "%c") then
		return nil
	end
	return value
end

local function chat_for(req: any): string?
	return valid_chat(req.chat) or current_chat()
end

local function chat_key(chat: string): string
	return state.key(chat, nil, nil) or `chat:{chat}`
end

local function panel_open(): boolean
	local files = if shell_view then shell_view.files else nil
	return files ~= nil and files:peek() == true
end

local function show_panel_for(key: string)
	if shell_view and shell_view.set_files and current_key() == key then
		shell_view.set_files(true)
	end
end

local function find_tab(key: string, tab_id: any): (state.Tab?, string?)
	local id = read_string(tab_id)
	if not id or id == "" then
		return nil, nil
	end
	local tab = state.find(key, id)
	if not tab then
		return nil, `There is no tab named "{clip(id, 80)}" in this chat's panel.`
	end
	if tab.kind ~= "browser" then
		return nil, `Tab "{clip(id, 80)}" is not a browser tab.`
	end
	return tab, nil
end

local function default_tab(key: string): state.Tab?
	local session = state.of(key)
	if session.active then
		local active = state.find(key, session.active)
		if active and active.kind == "browser" then
			return active
		end
	end
	for _, id in session.visited do
		local tab = state.find(key, id)
		if tab and tab.kind == "browser" then
			return tab
		end
	end
	for i = #session.tabs, 1, -1 do
		local tab = session.tabs[i]
		if tab.kind == "browser" then
			return tab
		end
	end
	return nil
end

local function require_tab(key: string, args: any): (state.Tab?, string?)
	local tab, err = find_tab(key, args.tab_id)
	if err then
		return nil, err
	end
	if tab then
		return tab, nil
	end
	tab = default_tab(key)
	if not tab then
		return nil, "No browser tab is open in this chat. Call browser_open first."
	end
	return tab, nil
end

local function wait_profile(timeout_ms: number): string?
	local deadline = ui.now() + timeout_ms
	while true do
		local profile = data.profile()
		if profile then
			return profile
		end
		if ui.now() >= deadline then
			return nil
		end
		ui.sleep(30):await()
	end
end

local function controller_for(tab: state.Tab): (any?, string?)
	local profile = wait_profile(2500)
	if not profile then
		return nil, "Zeron is still restoring this account's browser profile. Try again in a moment."
	end
	local ok, web = pcall(Browser.controller, tab.id, profile)
	if not ok then
		return nil, tostring(web)
	end
	if not web then
		return nil, "Couldn't create the built-in browser page for that tab."
	end
	return web, nil
end

local function wait_mounted(key: string, tab_id: string, timeout_ms: number): boolean
	if Browser.is_mounted(tab_id) then
		return true
	end
	local limit = if current_key() == key then timeout_ms else math.min(timeout_ms, 300)
	local deadline = ui.now() + limit
	while true do
		if Browser.is_mounted(tab_id) then
			return true
		end
		if ui.now() >= deadline then
			return false
		end
		ui.sleep(25):await()
	end
end

local function ensure_visible(key: string, tab: state.Tab): (boolean, string?)
	if Browser.is_mounted(tab.id) then
		return true, nil
	end
	state.activate(key, tab.id)
	show_panel_for(key)
	if wait_mounted(key, tab.id, 1200) then
		return true, nil
	end
	local here = current_key()
	if here ~= nil and here ~= key then
		return false, "This browser tab belongs to another chat. Open that chat in Zeron, select the browser tab, then try again."
	end
	return false, "The browser panel isn't visible. Open this chat in Zeron, select the browser tab, then try again."
end

local function url_error(err: any): string
	local key = if type(err) == "string" then err else tostring(err)
	if key == "panel.browser_api.empty" then
		return "Enter a web address or search text."
	elseif key == "panel.browser_api.credentials" then
		return "Addresses with a username or password aren't allowed."
	elseif key == "panel.browser_api.scheme" then
		return "Only http:// and https:// pages can open in the built-in browser."
	elseif key == "panel.browser_api.local_file" then
		return "Local files can't be opened in the built-in browser."
	elseif key == "panel.browser_api.invalid_characters" then
		return "That web address contains invalid characters."
	elseif key == "panel.browser_api.invalid" then
		return "That isn't a valid web address."
	end
	return key
end

local function resolve_url(text: string): (string?, string?, boolean?)
	local raw = string.match(text, "^%s*(.-)%s*$") or text
	local scheme = string.lower(string.match(raw, "^(%a[%w+.-]*):") or "")
	if BLOCKED_SCHEMES[scheme] then
		return nil, "Only http:// and https:// pages can open in the built-in browser.", nil
	end
	local url, err, searched = api.resolve(text, data.engine_url())
	if not url then
		return nil, url_error(err), nil
	end
	return url, nil, searched == true
end

local function meta(web: any, tab: state.Tab, visible: boolean): { [string]: any }
	local url = web.url
	if type(url) ~= "string" or url == "" then
		url = tab.url or ""
	end
	local title = web.title
	if type(title) ~= "string" or title == "" then
		title = Browser.title(tab) or ""
	end
	return {
		tab_id = tab.id,
		url = url,
		title = title,
		loading = web.loading == true,
		progress = if type(web.progress) == "number" then web.progress else nil,
		error = if type(web.error) == "string" then web.error else nil,
		can_go_back = web.can_go_back == true,
		can_go_forward = web.can_go_forward == true,
		focused = web.focused == true,
		visible = visible,
	}
end

local function eval_js(web: any, source: string, timeout_ms: number): (any?, string?)
	local done = false
	local value: any = nil
	local why: any = nil
	local ok, raised = pcall(function()
		web:eval(source, function(v: any, e: any)
			done = true
			value = v
			why = e
		end)
	end)
	if not ok then
		return nil, tostring(raised)
	end
	local deadline = ui.now() + timeout_ms
	while not done and ui.now() < deadline do
		ui.sleep(10):await()
	end
	if not done then
		return nil, "The page didn't answer. Make sure this chat's browser panel is open and visible, then try again."
	end
	if why ~= nil then
		return nil, tostring(why)
	end
	return value, nil
end

local function limited(value: any, depth: number?): any
	local at = depth or 0
	local kind = type(value)
	if kind == "string" then
		if #value > 30000 then
			return `{string.sub(value, 1, 29999)}…`
		end
		return value
	end
	if kind ~= "table" then
		return value
	end
	if at >= 8 then
		return "[truncated]"
	end
	local count = 0
	local is_list = true
	for key in value do
		count += 1
		if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then
			is_list = false
			break
		end
	end
	if is_list then
		for i = 1, count do
			if value[i] == nil then
				is_list = false
				break
			end
		end
	end
	local out = {}
	if is_list then
		for i = 1, math.min(count, 1000) do
			out[i] = limited(value[i], at + 1)
		end
		if count > 1000 then
			out[1001] = "[truncated]"
		end
		return out
	end
	local seen = 0
	for key, item in value do
		seen += 1
		if seen > 1000 then
			out._truncated = true
			break
		end
		out[key] = limited(item, at + 1)
	end
	return out
end

local function helper_missing(err: any): boolean
	local text = string.lower(tostring(err or ""))
	return string.find(text, "__zeronbrowseragent", 1, true) ~= nil
		or string.find(text, "settheme", 1, true) ~= nil
		or string.find(text, "can't find variable", 1, true) ~= nil
		or string.find(text, "is not defined", 1, true) ~= nil
end

local function helper_call(web: any, method: string, args: any, timeout_ms: number): (any?, string?)
	local encoded = ui.json.encode(args or {})
	local theme = ui.json.encode(cursor_theme())
	local call = `window.__zeronBrowserAgent.setTheme({theme});window.__zeronBrowserAgent.{method}({encoded})`
	local value, err = eval_js(web, call, timeout_ms)
	if err and helper_missing(err) then
		value, err = eval_js(web, `{SCRIPT}\n;{call}`, timeout_ms)
	end
	if err then
		return nil, err
	end
	if type(value) == "table" and value.ok == false then
		return nil, tostring(value.error or "The browser action failed.")
	end
	return value, nil
end

local function load_settle(web: any, visible: boolean, timeout_ms: number): boolean
	ui.sleep(120):await()
	local deadline = ui.now() + timeout_ms
	local saw_loading = web.loading == true
	while ui.now() < deadline do
		local loading = web.loading == true
		if loading then
			saw_loading = true
		end
		if web.error ~= nil then
			return false
		end
		if not loading then
			if visible then
				local probe, probe_err = eval_js(web, "({ href: location.href, ready: document.readyState })", 800)
				if not probe_err and type(probe) == "table" then
					if probe.ready == "complete" and (saw_loading or (type(probe.href) == "string" and probe.href ~= "about:blank")) then
						return true
					end
				end
			elseif saw_loading then
				return true
			else
				return false
			end
		end
		ui.sleep(120):await()
	end
	return false
end

local function tab_info(key: string, tab: state.Tab, active: string?): { [string]: any }
	local mounted = Browser.is_mounted(tab.id)
	local web = Browser.peek_controller(tab.id)
	local out: { [string]: any } = {
		tab_id = tab.id,
		url = tab.url or "",
		title = Browser.title(tab) or "",
		active = tab.id == active,
		mounted = mounted,
		visible = mounted,
		loading = false,
	}
	if web then
		local fresh = meta(web, tab, mounted)
		for name, value in fresh do
			if name ~= "tab_id" then
				out[name] = value
			end
		end
		if type(out.url) ~= "string" or out.url == "" then
			out.url = tab.url or ""
		end
		if mounted then
			local page = helper_call(web, "meta", {}, 600)
			if type(page) == "table" then
				if type(page.url) == "string" and page.url ~= "" then
					out.url = page.url
				end
				if type(page.title) == "string" and page.title ~= "" then
					out.title = page.title
				end
				out.ready_state = page.readyState
				out.controller = page.controller
				out.viewport = limited(page.viewport)
			end
		end
	end
	local list = timelines[tab.id]
	if list and #list > 0 then
		local last = table.clone(list[#list])
		last.started_ms = nil
		out.last_action = limited(last)
	end
	return out
end

local function open_browser(req: any, args: any): any
	local chat = chat_for(req)
	if not chat then
		return failed("This tool needs a chat. Call it from a chat in Zeron.")
	end
	local key = chat_key(chat)
	local text = read_string(args.url)
	local target_url: string? = nil
	if text and text ~= "" then
		local url, why = resolve_url(text)
		if not url then
			return failed(why)
		end
		target_url = url
	end

	local tab, why = find_tab(key, args.tab_id)
	if why then
		return failed(why)
	end
	local created = false
	local create_new = args.new_tab == true or args.reuse_existing_tab == false
	local reveal = args.open ~= false and args.show ~= false
	local previous_active = state.of(key).active
	if not tab and not create_new then
		tab = default_tab(key)
	end
	if not tab then
		local id = state.open(key, "browser", { url = target_url })
		tab = state.find(key, id)
		created = true
		if not reveal and previous_active then
			state.activate(key, previous_active, false)
		end
	end
	if not tab then
		return failed("Couldn't create a browser tab in this chat.")
	end

	if reveal then
		state.activate(key, tab.id)
		show_panel_for(key)
	end
	local web, page_err = controller_for(tab)
	if not web then
		return failed(page_err)
	end
	local loaded = false
	if target_url then
		local current = web.url
		local already = tab.url == target_url and type(current) == "string" and current ~= "" and current ~= "about:blank"
		if not already then
			state.set_url(key, tab.id, target_url)
			web:load(target_url)
			loaded = true
		end
	end
	local visible = if reveal then wait_mounted(key, tab.id, 1000) else Browser.is_mounted(tab.id)
	local settled = not loaded
	if loaded and visible and args.wait ~= false then
		settled = load_settle(web, visible, PAGE_TIMEOUT)
	end
	tab = state.find(key, tab.id) or tab
	local out = meta(web, tab, visible)
	out.created = created
	out.settled = settled
	if not visible then
		out.hint = if reveal
			then "This chat's browser panel isn't visible. Open this chat in Zeron so the page can be seen and controlled."
			else "Opened in the background. Call browser_snapshot, browser_act or browser_navigate to show it."
	end
	return success(out)
end

local function browser_status(req: any, args: any): any
	local chat = chat_for(req)
	if not chat then
		return failed("This tool needs a chat. Call it from a chat in Zeron.")
	end
	local key = chat_key(chat)
	local session = state.of(key)
	local tabs: { any } = {}
	for _, tab in session.tabs do
		if tab.kind == "browser" then
			table.insert(tabs, tab_info(key, tab, session.active))
		end
	end
	local out: { [string]: any } = {
		chat = chat,
		panel_open = current_key() == key and panel_open(),
		chat_current = current_key() == key,
		tabs = tabs,
	}
	if args.tab_id ~= nil then
		local tab, why = find_tab(key, args.tab_id)
		if why then
			return failed(why)
		end
		if tab then
			out.selected = tab_info(key, tab, session.active)
		end
	end
	return success(out)
end

local function browser_navigate(req: any, args: any): any
	local chat = chat_for(req)
	if not chat then
		return failed("This tool needs a chat. Call it from a chat in Zeron.")
	end
	local key = chat_key(chat)
	local tab, why = require_tab(key, args)
	if not tab then
		return failed(why)
	end
	local text = read_string(args.url)
	local has_url = text ~= nil and text ~= ""
	local back = args.back == true
	local forward = args.forward == true
	local reload = args.reload == true
	local stop = args.stop == true
	local count = (if has_url then 1 else 0) + (if back then 1 else 0) + (if forward then 1 else 0) + (if reload then 1 else 0) + (if stop then 1 else 0)
	if count ~= 1 then
		return failed("Provide exactly one of url, back, forward, reload or stop.")
	end
	local target_url: string? = nil
	if has_url then
		local url, url_why = resolve_url(text :: string)
		if not url then
			return failed(url_why)
		end
		target_url = url
	end
	local entry = action_start(tab.id, "navigate")
	local function finish(result: any): any
		action_finish(entry, if result.ok then nil else result.error)
		return result
	end

	state.activate(key, tab.id)
	show_panel_for(key)
	local web, page_err = controller_for(tab)
	if not web then
		return finish(failed(page_err))
	end
	local visible = wait_mounted(key, tab.id, 1000)
	local action = "load"
	if has_url then
		state.set_url(key, tab.id, target_url)
		web:load(target_url)
	elseif back then
		action = "back"
		if not visible then
			return finish(failed("Make the browser panel visible before going back."))
		end
		if web.can_go_back ~= true then
			return finish(failed("There's no previous page in this tab."))
		end
		web:back()
	elseif forward then
		action = "forward"
		if not visible then
			return finish(failed("Make the browser panel visible before going forward."))
		end
		if web.can_go_forward ~= true then
			return finish(failed("There's no next page in this tab."))
		end
		web:forward()
	elseif reload then
		action = "reload"
		if not visible then
			return finish(failed("Make the browser panel visible before reloading."))
		end
		local current = web.url
		if type(current) ~= "string" or current == "" or current == "about:blank" then
			return finish(failed("There's no page to reload in this tab."))
		end
		web:reload()
	elseif stop then
		action = "stop"
		web:stop()
	end
	local settled = not has_url
	if not stop and visible and args.wait ~= false then
		settled = load_settle(web, visible, PAGE_TIMEOUT)
	end
	tab = state.find(key, tab.id) or tab
	local out = meta(web, tab, visible)
	out.action = action
	out.settled = settled
	if not visible then
		out.hint = "This chat's browser panel isn't visible. Open this chat in Zeron so the page can be seen and controlled."
	end
	return finish(success(out))
end

local function browser_snapshot(req: any, args: any): any
	local chat = chat_for(req)
	if not chat then
		return failed("This tool needs a chat. Call it from a chat in Zeron.")
	end
	local key = chat_key(chat)
	local tab, why = require_tab(key, args)
	if not tab then
		return failed(why)
	end
	local web, page_err = controller_for(tab)
	if not web then
		return failed(page_err)
	end
	local visible, show_err = ensure_visible(key, tab)
	if not visible then
		return failed(show_err)
	end
	local options = {
		max_nodes = clamp_int(args.max_nodes, 250, 1, 800),
		include_text = args.include_text ~= false,
		text_chars = clamp_int(args.text_chars, 6000, 0, 20000),
	}
	local value, err = helper_call(web, "snapshot", options, 6000)
	if not value then
		return failed(err)
	end
	local out = limited(value)
	if type(out) ~= "table" then
		return failed("The page returned an unexpected snapshot.")
	end
	out.tab_id = tab.id
	out.visible = true
	out.loading = web.loading == true
	out.action_timeline = limited(timeline_for(tab.id))
	if web.error ~= nil then
		out.error = web.error
	end
	return success(out)
end

local function browser_act(req: any, args: any): any
	local chat = chat_for(req)
	if not chat then
		return failed("This tool needs a chat. Call it from a chat in Zeron.")
	end
	local key = chat_key(chat)
	local action = string.lower(read_string(args.action) or "")
	if not ACTIONS[action] then
		return failed("Unknown action. Use click, focus, hover, type, fill, clear, select, check, uncheck, drag, press, submit or scroll.")
	end
	local tab, why = require_tab(key, args)
	if not tab then
		return failed(why)
	end
	local entry = action_start(tab.id, action)
	local function finish(result: any): any
		action_finish(entry, if result.ok then nil else result.error)
		return result
	end
	local web, page_err = controller_for(tab)
	if not web then
		return finish(failed(page_err))
	end
	local visible, show_err = ensure_visible(key, tab)
	if not visible then
		return finish(failed(show_err))
	end
	local sent: { [string]: any } = { action = action }
	for _, name in {
		"ref", "locator", "selector", "text", "value", "values", "label", "index", "key",
		"direction", "amount", "x", "y", "delta_x", "delta_y", "modifiers", "by", "ctrl",
		"shift", "alt", "meta", "button", "click_count", "clickCount", "clear", "source", "target",
	} do
		if args[name] ~= nil then
			sent[name] = args[name]
		end
	end
	local function phase_call(name: string): (any?, string?)
		local phased = table.clone(sent)
		phased.phase = name
		return helper_call(web, "act", phased, 6000)
	end
	local value: any = nil
	local err: string? = nil
	if action == "drag" then
		value, err = phase_call("move")
		if value then
			ui.sleep(160):await()
			value, err = phase_call("down")
		end
		if value then
			ui.sleep(160):await()
			value, err = phase_call("up")
		end
	elseif action == "click" or action == "hover" or action == "check" or action == "uncheck" then
		value, err = phase_call("move")
		if value then
			ui.sleep(160):await()
			value, err = phase_call("commit")
		end
	else
		value, err = helper_call(web, "act", sent, 6000)
	end
	if not value then
		return finish(failed(err))
	end
	if action == "click" or action == "submit" or action == "press" then
		ui.sleep(60):await()
	end
	tab = state.find(key, tab.id) or tab
	local out = limited(value)
	if type(out) ~= "table" then
		out = {}
	end
	local fresh = meta(web, tab, true)
	for _, name in { "url", "title", "loading", "error", "can_go_back", "can_go_forward", "focused" } do
		if fresh[name] ~= nil then
			out[name] = fresh[name]
		end
	end
	out.tab_id = tab.id
	out.visible = true
	return finish(success(out))
end

local function browser_evaluate(req: any, args: any): any
	local chat = chat_for(req)
	if not chat then
		return failed("This tool needs a chat. Call it from a chat in Zeron.")
	end
	local key = chat_key(chat)
	local script = read_string(args.script)
	if not script or script == "" then
		return failed("Provide a synchronous JavaScript expression or IIFE in script.")
	end
	if #script > 200000 then
		return failed("That script is too long. Keep it under 200,000 characters.")
	end
	local tab, why = require_tab(key, args)
	if not tab then
		return failed(why)
	end
	local web, page_err = controller_for(tab)
	if not web then
		return failed(page_err)
	end
	local visible, show_err = ensure_visible(key, tab)
	if not visible then
		return failed(show_err)
	end
	local result, err = eval_js(web, script, 6000)
	if err then
		return failed(err)
	end
	tab = state.find(key, tab.id) or tab
	local fresh = meta(web, tab, true)
	return success({
		tab_id = tab.id,
		url = fresh.url,
		title = fresh.title,
		loading = fresh.loading,
		result = limited(result),
		visible = true,
	})
end

local function condition_label(args: any): string
	local parts: { string } = {}
	if args.locator ~= nil then
		table.insert(parts, `locator {clip(args.locator, 120)}`)
	end
	if args.selector ~= nil then
		table.insert(parts, `selector {clip(args.selector, 120)}`)
	end
	if args.text ~= nil then
		table.insert(parts, `text "{clip(args.text, 120)}"`)
	end
	if args.url ~= nil then
		table.insert(parts, `url {clip(args.url, 120)}`)
	end
	if args.ready_state ~= nil then
		table.insert(parts, `ready_state {clip(args.ready_state, 40)}`)
	end
	local label = table.concat(parts, " and ")
	if args.gone == true then
		label = `not ({label})`
	end
	return label
end

local function browser_wait_for(req: any, args: any): any
	local chat = chat_for(req)
	if not chat then
		return failed("This tool needs a chat. Call it from a chat in Zeron.")
	end
	local key = chat_key(chat)
	local wait_url = if args.url ~= nil then args.url else args.url_includes
	local has_condition = args.selector ~= nil or args.locator ~= nil or args.text ~= nil or wait_url ~= nil or args.ready_state ~= nil
	if not has_condition then
		return failed("Wait needs locator, selector, text, url, url_includes or ready_state.")
	end
	local tab, why = require_tab(key, args)
	if not tab then
		return failed(why)
	end
	local web, page_err = controller_for(tab)
	if not web then
		return failed(page_err)
	end
	local visible, show_err = ensure_visible(key, tab)
	if not visible then
		return failed(show_err)
	end
	local timeout_ms = clamp_int(args.timeout_ms, 8000, 100, WAIT_CEILING)
	local options: { [string]: any } = {
		gone = args.gone == true,
		case_sensitive = args.case_sensitive == true,
	}
	for _, name in { "selector", "locator", "text", "ready_state" } do
		if args[name] ~= nil then
			options[name] = args[name]
		end
	end
	if wait_url ~= nil then
		options.url = wait_url
	end
	local wait_args = table.clone(args)
	wait_args.url = wait_url
	local deadline = ui.now() + timeout_ms
	local last_err: string? = nil
	while true do
		if args.ready_state == "loading" and args.gone ~= true and web.loading == true then
			tab = state.find(key, tab.id) or tab
			local fresh = meta(web, tab, true)
			return success({
				matched = true,
				tab_id = tab.id,
				url = fresh.url,
				title = fresh.title,
				readyState = "loading",
				checks = { { kind = "ready_state", ok = true, value = "loading" } },
				scroll = nil,
				visible = true,
			})
		end
		if web.loading ~= true then
			local value, err = helper_call(web, "check", options, 1500)
			if value then
				if type(value) == "table" and value.matched == true then
					tab = state.find(key, tab.id) or tab
					local fresh = meta(web, tab, true)
					return success({
						matched = true,
						tab_id = tab.id,
						url = fresh.url,
						title = fresh.title,
						readyState = value.readyState,
						checks = limited(value.checks),
						scroll = limited(value.scroll),
						controller = value.controller,
						visible = true,
					})
				end
			else
				last_err = err
			end
		end
		if ui.now() >= deadline then
			break
		end
		ui.sleep(150):await()
	end
	tab = state.find(key, tab.id) or tab
	local fresh = meta(web, tab, true)
	local label = condition_label(wait_args)
	local tail = if last_err then ` Last error: {last_err}.` else ""
	return failed(`Timed out after {timeout_ms} ms waiting for {label}. Current page: {fresh.title} ({fresh.url}).{tail}`)
end

local function process(req: any): any
	local action = read_string(req.action) or ""
	local args = if type(req.args) == "table" then req.args else {}
	if action == "open" then
		return open_browser(req, args)
	elseif action == "status" then
		return browser_status(req, args)
	elseif action == "navigate" then
		return browser_navigate(req, args)
	elseif action == "snapshot" then
		return browser_snapshot(req, args)
	elseif action == "act" then
		return browser_act(req, args)
	elseif action == "evaluate" then
		return browser_evaluate(req, args)
	elseif action == "wait_for" then
		return browser_wait_for(req, args)
	end
	return failed(`Unknown browser action "{clip(action, 80)}".`)
end

local function prune_results()
	local all = results:peek() or {}
	local count = 0
	for _ in all do
		count += 1
	end
	if count <= RESULT_KEEP then
		return
	end
	local old: { { id: string, at: number } } = {}
	for id, answer in all do
		local at = if type(answer) == "table" and type(answer.at) == "number" then answer.at else 0
		table.insert(old, { id = id, at = at })
	end
	table.sort(old, function(a, b)
		return a.at < b.at
	end)
	for i = 1, math.max(0, #old - RESULT_KEEP) do
		local answer = all[old[i].id]
		if type(answer) == "table" and os.time() - old[i].at > REQUEST_TTL then
			results:set_key(old[i].id, nil)
		end
	end
end

local function answer_request(req: any, result: any): any
	local out: { [string]: any } = {
		ok = type(result) == "table" and result.ok == true,
		at = os.time(),
	}
	if out.ok then
		out.value = if type(result) == "table" then result.value else nil
	else
		out.error = if type(result) == "table" and result.error ~= nil then tostring(result.error) else "The browser action failed."
	end
	prune_results()
	results:set_key(req.id, out)
	return out
end

local queue: { any } = {}
local claimed: { [string]: boolean } = {}
local pumping = false

local function pump()
	if pumping then
		return
	end
	pumping = true
	ui.task(function()
		while true do
			while #queue > 0 do
				local req = table.remove(queue, 1)
				local ok, result = pcall(process, req)
				if not ok then
					result = failed(result)
				end
				pcall(answer_request, req, result)
				pcall(function()
					requests:set_key(req.id, nil)
				end)
				claimed[req.id] = nil
				ui.sleep(0):await()
			end
			pumping = false
			if #queue == 0 then
				break
			end
			pumping = true
		end
	end)
end

ui.effect(function()
	local all = requests:get() or {}
	local now_s = os.time()
	local stale: { string } = {}
	for id, req in all do
		if type(req) ~= "table" or type(req.id) ~= "string" then
			table.insert(stale, id)
		else
			local at = if type(req.at) == "number" then req.at else now_s
			if now_s - at > REQUEST_TTL then
				table.insert(stale, id)
			elseif not claimed[req.id] then
				claimed[req.id] = true
				table.insert(queue, req)
			end
		end
	end
	for _, id in stale do
		requests:set_key(id, nil)
	end
	if #queue > 0 then
		pump()
	end
end)
