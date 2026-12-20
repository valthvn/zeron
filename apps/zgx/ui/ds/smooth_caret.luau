-- Optional smooth caret for the composer (Settings → Appearance → Smooth typing).
--
-- zgx draws the editor's native caret. While smooth typing is on, the composer
-- makes that caret transparent and draws this overlay instead: it glides to
-- each new place in 80 ms and blinks on the native 500 ms phase once the caret
-- rests. Reduced motion keeps the native caret.

local motion = require("@self/motion")
local prefs = require("@app/screens/settings/prefs")

local M = {}

local MOVE_MS = 80
local BLINK_MS = 500
local DEFAULT_WIDTH = 2

export type Options = {
	field: any,
	value: State<string>,
	width: any?,
	height: any?,
}

export type Caret = {
	native_color: () -> string,
	overlay: Node,
	on_caret: (anchor: number, focus: number) -> (),
	on_focus: (focused: boolean) -> (),
	refresh: () -> (),
}

local function pick_box(box: any): { x: number, y: number, width: number, height: number }?
	if type(box) ~= "table" then
		return nil
	end
	local x, y, w, h = box.x, box.y, box.width, box.height
	if type(x) ~= "number" or type(y) ~= "number" or type(h) ~= "number" or h <= 0 then
		return nil
	end
	return {
		x = x,
		y = y,
		width = if type(w) == "number" and w > 0 then w else DEFAULT_WIDTH,
		height = h,
	}
end

-- The host function is absent in a bare zgx test VM; the editor's own range
-- boxes still place the caret well enough for the composer's overlay there.
local function fallback_box(props: Options): any
	local el = props.field:peek()
	if el == nil or el.mounted == false then
		return nil
	end
	local a, b = el:selection_bytes()
	if a == nil or b == nil or a ~= b then
		return nil
	end
	local text = props.value:peek()
	local chars = if a > 0 then (utf8.len(text, 1, a) or 0) else 0
	local total = utf8.len(text) or #text
	local next_boxes = if chars < total then el:range_boxes(chars, chars + 1) else {}
	local prev_boxes = if chars > 0 then el:range_boxes(chars - 1, chars) else {}
	local bx: number?, by: number?, bh: number? = nil, nil, nil
	if #next_boxes > 0 and string.sub(text, a + 1, a + 1) ~= "\n" then
		local box = next_boxes[1]
		bx, by, bh = box.x, box.y, box.height
	end
	if bx == nil and #prev_boxes > 0 then
		local box = prev_boxes[#prev_boxes]
		bx, by, bh = box.x + box.width, box.y, box.height
	end
	if bx == nil or by == nil or bh == nil then
		return nil
	end
	return {
		x = bx - (el.x or 0),
		y = by - (el.y or 0),
		width = DEFAULT_WIDTH,
		height = bh,
	}
end

function M.use(props: Options): Caret
	local smooth = prefs.smooth_typing
	local overlay_on = ui.computed(function(): boolean
		return smooth:get() and not motion.reduced()
	end)
	local focused = ui.use_state(false)
	local visible = ui.use_state(false)
	local blink_on = ui.use_state(true)
	local pos_x = ui.use_state(0)
	local pos_y = ui.use_state(0)
	local pos_w = ui.use_state(DEFAULT_WIDTH)
	local pos_h = ui.use_state(0)

	local refresh_pending = false
	local last_move = 0
	local blink_pending = false

	local function window_active(): boolean
		local active = ui.window and ui.window.active
		return active == nil or active:peek() ~= false
	end
	local function shown(): boolean
		return visible:peek() and focused:peek() and overlay_on:peek() and window_active()
	end
	local function hide()
		if visible:peek() then
			visible:set(false)
		end
		blink_on:set(true)
	end
	local function restart_blink()
		if not shown() then
			return
		end
		blink_on:set(true)
		last_move = ui.now()
		if blink_pending then
			return
		end
		blink_pending = true
		local function step()
			blink_pending = false
			if not shown() then
				return
			end
			local idle = ui.now() - last_move
			if idle < BLINK_MS then
				blink_pending = true
				ui.after(BLINK_MS - idle, step)
				return
			end
			blink_on:set(not blink_on:peek())
			blink_pending = true
			ui.after(BLINK_MS, step)
		end
		ui.after(BLINK_MS, step)
	end
	local function sync()
		refresh_pending = false
		if not focused:peek() or not overlay_on:peek() or not window_active() then
			hide()
			return
		end
		local ok, box = pcall(ui.call_sync, "composer.caret_box")
		local placed = pick_box(if ok then box else fallback_box(props))
		if placed == nil then
			hide()
			return
		end
		local was = visible:peek()
		local moved = math.abs(pos_x:peek() - placed.x) > 0.01
			or math.abs(pos_y:peek() - placed.y) > 0.01
			or math.abs(pos_w:peek() - placed.width) > 0.01
			or math.abs(pos_h:peek() - placed.height) > 0.01
		if was and not moved then
			return
		end
		if not was then
			ui.batch(function()
				pos_x:set(placed.x)
				pos_y:set(placed.y)
				pos_w:set(placed.width)
				pos_h:set(placed.height)
				blink_on:set(true)
				visible:set(true)
			end)
			last_move = ui.now()
			restart_blink()
			return
		end
		ui.batch(function()
			pos_x:set(placed.x)
			pos_y:set(placed.y)
			pos_w:set(placed.width)
			pos_h:set(placed.height)
		end)
		restart_blink()
	end
	local function refresh()
		if refresh_pending then
			return
		end
		refresh_pending = true
		ui.after(0, sync)
	end

	ui.effect(function()
		local _ = overlay_on:get()
		local _ = focused:get()
		local _ = ui.theme.current:get()
		local _ = props.value:get()
		if props.width then
			local _ = props.width:get()
		end
		if props.height then
			local _ = props.height:get()
		end
		if ui.window and ui.window.active then
			local _ = ui.window.active:get()
		end
		refresh()
		ui.on_cleanup(function()
			refresh_pending = false
		end)
	end)

	local function native_color(): string
		return if overlay_on:get() then "#00000000" else "$zeron.composer.caret"
	end

	local overlay = ui.show(visible, function(): Node
		local glide = { duration = MOVE_MS, ease = motion.EASE }
		return ui.div {
			id = "composer-caret",
			absolute = true,
			pointer_events = "none",
			aria_hidden = true,
			left = motion.tween(pos_x, glide),
			top = motion.tween(pos_y, glide),
			w = motion.tween(pos_w, glide),
			h = motion.tween(pos_h, glide),
			bg = "$zeron.composer.caret",
			opacity = function(): number
				return if blink_on:get() then 1 else 0
			end,
		}
	end)

	return {
		native_color = native_color,
		overlay = overlay,
		on_caret = function(_anchor: number, _focus: number)
			refresh()
		end,
		on_focus = function(now: boolean)
			if focused:peek() ~= now then
				focused:set(now)
			end
		end,
		refresh = refresh,
	}
end

return M
