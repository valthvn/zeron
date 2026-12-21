local PAGE = "#settings-page"
local NAV = "#settings-nav"
local SWITCH = `{PAGE} >> role:switch "Smooth typing"`
local COMPOSER = 'role:textbox "Message"'

type CaretBox = { x: number, y: number, w: number, h: number, hidden: boolean }

local function caret(app: any): CaretBox?
	if not app:has("#composer-caret") then
		return nil
	end
	local line = string.match(app:tree("#composer-caret"), "[^\n]+")
	if line == nil then
		return nil
	end
	local x, y, w, h = string.match(line, " (%-?%d+),(%-?%d+) (%d+)x(%d+)")
	if x == nil then
		return nil
	end
	return {
		x = tonumber(x) or 0,
		y = tonumber(y) or 0,
		w = tonumber(w) or 0,
		h = tonumber(h) or 0,
		hidden = line:find(" hidden", 1, true) ~= nil,
	}
end

local function appearance(): any
	local app = mount("shell_fixture.luau")
	app:resize(1200, 900)
	app:frames(30)
	app:command("shell.settings")
	app:frames(20)
	app:click(`{NAV} >> role:tab "Appearance"`)
	app:frames(30)
	app:scroll(PAGE, 300)
	app:frames(10)
	return app
end

local function smooth_composer(): any
	local app = mount("shell_fixture.luau")
	app:resize(1200, 900)
	app:frames(30)
	app:set_state("settings_smooth_typing", true)
	app:frames(2)
	return app
end

test("smooth typing: Appearance toggles the setting", function()
	local app = appearance()
	expect(app:has(SWITCH)).to_be(true)
	expect(app:state("settings_smooth_typing")).to_be(false)
	app:click(SWITCH)
	app:frames(10)
	expect(app:state("settings_smooth_typing")).to_be(true)
	app:click(SWITCH)
	app:frames(10)
	expect(app:state("settings_smooth_typing")).to_be(false)
	expect(app:error()).to_be(nil)
end)

test("smooth typing: the composer caret appears and disappears at once with focus, selection and the toggle", function()
	local app = smooth_composer()
	-- The composer starts focused: the smooth caret stands on the empty field
	-- without waiting for a keystroke.
	local initial = caret(app)
	expect(initial ~= nil).to_be(true)
	expect((initial :: CaretBox).hidden).to_be(false)

	app:type(COMPOSER, "Hello")
	local typed = caret(app)
	expect(typed ~= nil).to_be(true)
	expect((typed :: CaretBox).hidden).to_be(false)
	expect((typed :: CaretBox).h > 0).to_be(true)
	app:frames(6)
	local settled = caret(app) :: CaretBox
	expect(settled.x > (initial :: CaretBox).x).to_be(true)

	app:key("cmd+a")
	expect(caret(app)).to_be(nil)
	app:key("End")
	local after_end = caret(app)
	expect(after_end ~= nil).to_be(true)
	expect((after_end :: CaretBox).hidden).to_be(false)
	expect((after_end :: CaretBox).x > (initial :: CaretBox).x).to_be(true)

	app:key("Escape")
	expect(caret(app)).to_be(nil)
	app:click(COMPOSER)
	local refocused = caret(app)
	expect(refocused ~= nil).to_be(true)
	expect((refocused :: CaretBox).hidden).to_be(false)

	app:set_state("settings_smooth_typing", false)
	expect(caret(app)).to_be(nil)
	app:set_state("settings_smooth_typing", true)
	local toggled = caret(app)
	expect(toggled ~= nil).to_be(true)
	expect((toggled :: CaretBox).hidden).to_be(false)
	expect(app:error()).to_be(nil)
end)

test("smooth typing: the caret glides forward and stays lit while typing fast", function()
	local app = smooth_composer()
	app:type(COMPOSER, "ab")
	app:frames(8)
	local start = caret(app)
	expect(start ~= nil).to_be(true)
	local last = (start :: CaretBox).x
	local moves = 0
	-- Sixteen bursts over more than the 500 ms blink period: the caret must
	-- keep gliding forward and never blink out while keys keep arriving.
	for _ = 1, 16 do
		app:type(COMPOSER, "cd")
		for _ = 1, 2 do
			app:frames(1)
			local now = caret(app)
			expect(now ~= nil).to_be(true)
			local box = now :: CaretBox
			expect(box.hidden).to_be(false)
			expect(box.x >= last).to_be(true)
			if box.x > last then
				moves += 1
			end
			last = box.x
		end
	end
	local before_settle = last
	app:frames(8)
	local settled = caret(app) :: CaretBox
	expect(settled.hidden).to_be(false)
	expect(settled.x >= before_settle).to_be(true)
	expect(settled.x > (start :: CaretBox).x).to_be(true)
	expect(moves >= 16).to_be(true)
	expect(app:error()).to_be(nil)
end)

test("smooth typing: the caret follows wrapped text as the composer grows", function()
	local app = mount("shell_fixture.luau")
	app:resize(520, 800)
	app:frames(30)
	app:set_state("settings_smooth_typing", true)
	app:frames(2)
	local before = caret(app)
	expect(before ~= nil).to_be(true)
	app:fill(COMPOSER, "one two three four five six seven eight nine ten eleven twelve thirteen fourteen")
	for _ = 1, 12 do
		app:frames(1)
		local now = caret(app)
		expect(now ~= nil).to_be(true)
		expect((now :: CaretBox).hidden).to_be(false)
	end
	local after = caret(app) :: CaretBox
	expect(after.y > (before :: CaretBox).y).to_be(true)
	local line = string.match(app:tree(COMPOSER), "[^\n]+") or ""
	local tx, ty, tw, th = string.match(line, " (%-?%d+),(%-?%d+) (%d+)x(%d+)")
	expect(tx ~= nil).to_be(true)
	local x, y, w, h = tonumber(tx) or 0, tonumber(ty) or 0, tonumber(tw) or 0, tonumber(th) or 0
	expect(after.x >= x and after.x <= x + w).to_be(true)
	expect(after.y >= y and after.y + after.h <= y + h + 1).to_be(true)
	expect(app:error()).to_be(nil)
end)

test("smooth typing: the caret blinks on the half-second cycle and lights at once on input", function()
	local app = smooth_composer()
	app:type(COMPOSER, "Hi")
	app:frames(8)
	local lit = caret(app) :: CaretBox
	expect(lit.hidden).to_be(false)

	-- Past 500 ms idle, the caret blinks out; a half-second later it is lit
	-- again, and so on.
	app:frames(32)
	expect((caret(app) :: CaretBox).hidden).to_be(true)
	app:frames(30)
	expect((caret(app) :: CaretBox).hidden).to_be(false)
	app:frames(31)
	expect((caret(app) :: CaretBox).hidden).to_be(true)

	-- A keystroke wakes it in the same turn, without a blink wait.
	app:type(COMPOSER, "a")
	local awake = caret(app)
	expect(awake ~= nil).to_be(true)
	expect((awake :: CaretBox).hidden).to_be(false)

	-- Moving the caret with a key does the same.
	app:frames(32)
	expect((caret(app) :: CaretBox).hidden).to_be(true)
	app:key("ArrowLeft")
	local moved = caret(app)
	expect(moved ~= nil).to_be(true)
	expect((moved :: CaretBox).hidden).to_be(false)
	expect(app:error()).to_be(nil)
end)

test("smooth typing: reduced motion keeps the native caret", function()
	local app = smooth_composer()
	app:set_state("motion_reduce", true)
	app:frames(2)
	app:type(COMPOSER, "Hello")
	app:frames(2)
	expect(app:has("#composer-caret")).to_be(false)
	app:set_state("motion_reduce", false)
	app:frames(2)
	local shown = caret(app)
	expect(shown ~= nil).to_be(true)
	expect((shown :: CaretBox).hidden).to_be(false)
	expect(app:error()).to_be(nil)
end)
