-- Optional smooth caret for the composer (Settings → Appearance → Smooth typing).
--
-- zgx draws the editor's native caret. While smooth typing is on, the composer
-- draws this overlay in its place and makes the native caret transparent only
-- while the overlay really shows: it glides to each new place in 80 ms and
-- blinks on the native 500 ms phase once the caret rests. Reduced motion keeps
-- the native caret.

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
	local bx: number?, by: number?, bh: number? = nil, nil, nil
	-- Prefer the caret's own empty-range box when the editor lays one out;
	-- otherwise use the edge of the neighbouring glyph (the previous one at
	-- the end of a line), and finally the editor's own top-left.
	local here = el:range_boxes(chars, chars)
	if #here > 0 then
		local box = here[1]
		bx, by, bh = box.x, box.y, box.height
	end
	if bx == nil then
		local next_boxes = el:range_boxes(chars, chars + 1)
		if #next_boxes > 0 and string.sub(text, a + 1, a + 1) ~= "\n" then
			local box = next_boxes[1]
			bx, by, bh = box.x, box.y, box.height
		end
		if bx == nil and chars > 0 then
			local prev_boxes = el:range_boxes(chars - 1, chars)
			if #prev_boxes > 0 then
				local box = prev_boxes[#prev_boxes]
				bx, by, bh = box.x + box.width, box.y, box.height
			end
		end
	end
	if bx == nil then
		bx, by, bh = el.x or 0, el.y or 0, math.max(1, el.height or 0)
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

	local alive = true
	local syncing = false
	local sync_again = false
	local blink_stop: (() -> ())? = nil
	local refresh_stop: (() -> ())? = nil
	local last_anchor: number? = nil
	local last_focus: number? = nil

	local function window_active(): boolean
		local active = ui.window and ui.window.active
		return active == nil or active:peek() ~= false
	end
	local function shown(): boolean
		return visible:peek() and focused:peek() and overlay_on:peek() and window_active()
	end
	local function stop_blink()
		if blink_stop then
			blink_stop()
			blink_stop = nil
		end
	end
	local function stop_refresh_later()
		if refresh_stop then
			refresh_stop()
			refresh_stop = nil
		end
	end
	local function hide()
		stop_blink()
		if visible:peek() or not blink_on:peek() then
			ui.batch(function()
				visible:set(false)
				blink_on:set(true)
			end)
		end
	end
	local function restart_blink()
		stop_blink()
		if not shown() then
			if not blink_on:peek() then
				blink_on:set(true)
			end
			return
		end
		if not blink_on:peek() then
			blink_on:set(true)
		end
		local function step()
			if not alive or not shown() then
				blink_stop = nil
				return
			end
			blink_on:set(not blink_on:peek())
			blink_stop = ui.after(BLINK_MS, step)
		end
		blink_stop = ui.after(BLINK_MS, step)
	end
	local function sync()
		if not alive then
			return
		end
		if syncing then
			sync_again = true
			return
		end
		syncing = true
		repeat
			sync_again = false
			if not focused:peek() or not overlay_on:peek() or not window_active() then
				hide()
			else
				local ok, box = pcall(ui.call_sync, "composer.caret_box")
				local placed = pick_box(if ok then box else fallback_box(props))
				if placed == nil then
					hide()
				else
					local was = visible:peek()
					local moved = math.abs(pos_x:peek() - placed.x) > 0.01
						or math.abs(pos_y:peek() - placed.y) > 0.01
						or math.abs(pos_w:peek() - placed.width) > 0.01
						or math.abs(pos_h:peek() - placed.height) > 0.01
					if not was or moved then
						ui.batch(function()
							pos_x:set(placed.x)
							pos_y:set(placed.y)
							pos_w:set(placed.width)
							pos_h:set(placed.height)
							blink_on:set(true)
							if not was then
								visible:set(true)
							end
						end)
						restart_blink()
					end
				end
			end
		until not sync_again
		syncing = false
	end
	local function refresh()
		sync()
	end
	-- A read after the editor's own redraw and the frame's layout, for the
	-- rare changes that keep the caret where it was (a replacement at the
	-- same offset, a theme or font change).
	local function refresh_later()
		if not alive or refresh_stop then
			return
		end
		refresh_stop = ui.after(0, function()
			refresh_stop = nil
			if alive then
				sync()
			end
		end)
	end

	ui.effect(function()
		local _ = overlay_on:get()
		if ui.window and ui.window.active then
			local _ = ui.window.active:get()
		end
		if props.width then
			local _ = props.width:get()
		end
		if props.height then
			local _ = props.height:get()
		end
		sync()
	end)

	ui.effect(function()
		local _ = props.value:get()
		if not focused:peek() then
			return
		end
		-- Typing changes the selection, and the editor's on_caret callback
		-- reads the new box synchronously once it redraws; only a text change
		-- that kept the selection needs a read after the redraw.
		local el = props.field:peek()
		local a, b = nil, nil
		if el ~= nil and el.mounted ~= false then
			a, b = el:selection_bytes()
		end
		if a == nil or b == nil or a ~= last_anchor or b ~= last_focus then
			return
		end
		refresh_later()
	end)

	ui.effect(function()
		local _ = ui.theme.current:get()
		refresh_later()
	end)

	ui.on_cleanup(function()
		alive = false
		syncing = false
		stop_blink()
		stop_refresh_later()
	end)

	local function native_color(): string
		return if overlay_on:get() and focused:get() and visible:get() then
			"#00000000"
		else
			"$zeron.composer.caret"
	end

	local overlay = ui.show(visible, function(): Node
		local glide = { duration = MOVE_MS, ease = motion.EASE }
		return ui.div {
			id = "composer-caret",
			absolute = true,
			left = 0,
			top = 0,
			pointer_events = "none",
			aria_hidden = true,
			x = motion.tween(pos_x, glide),
			y = motion.tween(pos_y, glide),
			w = function(): number
				return pos_w:get()
			end,
			h = function(): number
				return pos_h:get()
			end,
			bg = "$zeron.composer.caret",
			opacity = function(): number
				return if blink_on:get() then 1 else 0
			end,
		}
	end)

	return {
		native_color = native_color,
		overlay = overlay,
		on_caret = function(anchor: number, focus: number)
			last_anchor, last_focus = anchor, focus
			sync()
		end,
		on_focus = function(now: boolean)
			if focused:peek() ~= now then
				focused:set(now)
			end
			if now then
				sync()
			else
				hide()
			end
		end,
		refresh = refresh,
	}
end

return M
