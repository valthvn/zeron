--!strict

local zeron = require("./zeron")("browser")

local requests = ui.shared("browser.agent.requests", {} :: { [string]: any })
local results = ui.shared("browser.agent.results", {} :: { [string]: any })
local seq = ui.state("browser_agent_plugin_seq", 0)

local WAIT_MS = 27000
local POLL_MS = 50

local function new_id(): string
	local n = seq:peek() + 1
	seq:set(n)
	local tick = math.floor(ui.now())
	local clock = math.floor(os.clock() * 1000000) % 1000000
	local random = math.random(100000, 999999)
	return `{os.time()}-{tick}-{clock}-{n}-{random}`
end

local function ask(action: string, args: any, call: any): any
	local id = new_id()
	local chat = if type(call) == "table" and type(call.chat) == "string" and call.chat ~= "" then call.chat else nil
	requests:set_key(id, {
		id = id,
		action = action,
		args = if type(args) == "table" then args else {},
		chat = chat,
		at = os.time(),
	})
	local deadline = ui.now() + WAIT_MS
	while ui.now() < deadline do
		local answer = results:peek()[id]
		if answer ~= nil then
			results:set_key(id, nil)
			if answer.ok == true then
				return answer.value
			end
			error(tostring(answer.error or "The browser action failed."), 0)
		end
		ui.sleep(POLL_MS):await()
	end
	requests:set_key(id, nil)
	error("The built-in browser took too long to answer. Open this chat's browser panel and try again.", 0)
end

zeron.tool {
	name = "browser_open",
	run = function(args: any, call: any): any
		return ask("open", args, call)
	end,
}

zeron.tool {
	name = "browser_status",
	run = function(args: any, call: any): any
		return ask("status", args, call)
	end,
}

zeron.tool {
	name = "browser_navigate",
	run = function(args: any, call: any): any
		return ask("navigate", args, call)
	end,
}

zeron.tool {
	name = "browser_snapshot",
	run = function(args: any, call: any): any
		return ask("snapshot", args, call)
	end,
}

zeron.tool {
	name = "browser_act",
	run = function(args: any, call: any): any
		return ask("act", args, call)
	end,
}

zeron.tool {
	name = "browser_evaluate",
	run = function(args: any, call: any): any
		return ask("evaluate", args, call)
	end,
}

zeron.tool {
	name = "browser_wait_for",
	run = function(args: any, call: any): any
		return ask("wait_for", args, call)
	end,
}
