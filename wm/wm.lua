local ffi = require("cffi")
local wau = require("wau")
local lume = require("lume")
local xkbcommon = require("wm.xkbcommon")
local raw = require("wau.core.raw")

ffi.cdef [[
    typedef long time_t;
    typedef int pid_t;
    typedef unsigned long nfds_t;
    typedef void (*sighandler_t)(int);

    struct timespec {
        time_t tv_sec;
        long tv_nsec;
    };

    struct pollfd {
        int fd;
        short events;
        short revents;
    };

    int clock_gettime(int clk_id, struct timespec *tp);
    pid_t fork(void);
    int execl(const char *pathname, const char *arg, ...);
    void _exit(int status);
    int setenv(const char *name, const char *value, int overwrite);
    int unsetenv(const char *name);
    sighandler_t signal(int signum, sighandler_t handler);
    int poll(struct pollfd *fds, nfds_t nfds, int timeout);
    int *__errno_location(void);
    char *strerror(int errnum);
]]

local CLOCK_MONOTONIC = 1
local EINTR = 4
local SIGCHLD = 17
local SIG_DFL = ffi.cast("sighandler_t", 0)
local SIG_IGN = ffi.cast("sighandler_t", 1)
local POLLIN = 0x0001
local POLLERR = 0x0008
local POLLHUP = 0x0010

wau:require("wm.protocol.river-window-management-v1")
wau:require("wm.protocol.river-xkb-bindings-v1")
wau:require("wm.protocol.river-layer-shell-v1")
wau:require("wm.protocol.river-input-management-v1")
wau:require("wm.protocol.river-libinput-config-v1")

local globals = {}
local required_globals = {
	["river_window_manager_v1"] = 4,
	["river_xkb_bindings_v1"] = 2,
}
local optional_globals = {
	["river_layer_shell_v1"] = 1,
	["river_input_manager_v1"] = 2,
	["river_libinput_config_v1"] = 2,
}

local Mods = wau.river_seat_v1.Modifiers

local repo = env.get("AQUAMOON_DIR") or path.join(env.get("HOME") or "", ".aquamoon")
local config_path = env.get("AQUAMOON_CONFIG") or path.join(repo, "toml", "aquamoon.toml")

local function warn(message)
	io.stderr:write("wm: " .. message .. "\n")
end

local function is_list(tbl)
	local count = 0
	for k in pairs(tbl) do
		if type(k) ~= "number" then return false end
		count = count + 1
	end
	return count > 0
end

local function merge(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" and type(dst[k]) == "table" and not is_list(v) and not is_list(dst[k]) then
			merge(dst[k], v)
		else
			dst[k] = v
		end
	end
	return dst
end

local function resolve_path(base_dir, target)
	if target:sub(1, 2) == "~/" then
		return path.join(env.get("HOME") or "", target:sub(3))
	end
	if target:sub(1, 1) == "/" then
		return target
	end
	return path.join(base_dir, target)
end

local function load_toml(path_arg, visited)
	visited = visited or {}
	if visited[path_arg] then return {} end
	visited[path_arg] = true

	local data = toml.load_file(path_arg)
	if type(data) ~= "table" then return {} end

	local include = data.include
	data.include = nil
	if type(include) == "table" and type(include.files) == "table" then
		local base_dir = fs.parent(path_arg) or "."
		local merged = {}
		for _, file in ipairs(include.files) do
			if type(file) == "string" then
				local child_path = resolve_path(base_dir, file)
				merge(merged, load_toml(child_path, visited))
			end
		end
		data = merge(merged, data)
	end

	return data
end

local config = {}
do
	if fs.exists(config_path) then
		local ok, result = pcall(load_toml, config_path)
		if ok and type(result) == "table" then
			config = result
		else
			warn("unable to parse " .. config_path .. ": " .. tostring(result))
		end
	end
end

local function number(value)
	return math.tointeger(tonumber(value)) or 0
end

local monotonic_ts = ffi.new("struct timespec")
local function monotonic_ms()
	ffi.C.clock_gettime(CLOCK_MONOTONIC, monotonic_ts)
	return tonumber(monotonic_ts.tv_sec) * 1000 + tonumber(monotonic_ts.tv_nsec) / 1000000
end

local MODIFIERS = {
	none = 0,
	shift = Mods.SHIFT,
	ctrl = Mods.CTRL,
	control = Mods.CTRL,
	alt = Mods.MOD1,
	mod1 = Mods.MOD1,
	mod3 = Mods.MOD3,
	super = Mods.MOD4,
	logo = Mods.MOD4,
	mod4 = Mods.MOD4,
	mod5 = Mods.MOD5,
}

local function modifiers(value)
	if value == nil then return 0 end
	if type(value) == "table" then value = table.concat(value, "+") end
	local result = 0
	for part in tostring(value):gmatch("[^+]+") do
		local m = MODIFIERS[part:lower()]
		if m == nil then
			warn("unknown modifier: " .. part)
		else
			result = result | m
		end
	end
	return result
end

local function command(value)
	local t = type(value) == "table" and value or { value }
	local r = {}
	for i, v in ipairs(t) do r[i] = tostring(v) end
	return r
end

local BUTTONS = {
	BTN_LEFT = 0x110,
	BTN_RIGHT = 0x111,
	BTN_MIDDLE = 0x112,
}

local xkb_bindings = {}
local pointer_bindings = {}
do
	local maps = config.map or {}
	for _, binding in ipairs((maps.normal or {}).bindings or {}) do
		if binding.key == nil then
			warn("missing keysym in binding")
		elseif xkbcommon.keysym(binding.key) == 0 then
			warn("unknown keysym: " .. tostring(binding.key))
		else
			xkb_bindings[#xkb_bindings + 1] = {
				key = binding.key,
				mods = modifiers(binding.mod),
				command = command(binding.command),
				on_release = binding.opt == "release",
				is_repeat = binding.opt == "repeat",
			}
		end
	end

	local pointer_maps = config["map-pointer"] or {}
	for _, binding in ipairs((pointer_maps.normal or {}).bindings or {}) do
		local button = BUTTONS[binding.key]
		if button == nil then
			warn("unknown mouse button: " .. tostring(binding.key))
		else
			pointer_bindings[#pointer_bindings + 1] = {
				button = button,
				mods = modifiers(binding.mod),
				command = command(binding.command),
			}
		end
	end
end

local river_options = config.river_options or {}
local border_width = number(river_options["border-width"])

local function color(value)
	local hex = tostring(value or "0xffffff"):gsub("^0[xX]", ""):gsub("^#", "")
	local rgb = math.tointeger(tonumber(hex, 16)) or 0xffffff
	local m = 0xffffffff / 0xff
	return {
		math.floor(((rgb >> 16) & 0xff) * m),
		math.floor(((rgb >> 8) & 0xff) * m),
		math.floor((rgb & 0xff) * m),
		0xffffffff,
	}
end

-- Derive border colors from the current noctalia palette so they stay in sync
-- when the palette changes (e.g. via bin/randomize-theme).  Falls back to the
-- hardcoded values in aquamoon.toml when the palette cannot be loaded.
local function load_palette_border()
	local theme_path = path.join(repo, "toml", "theme.toml")
	if not fs.exists(theme_path) then return nil, nil end

	local ok, theme = pcall(toml.load_file, theme_path)
	if not ok or type(theme) ~= "table" then return nil, nil end

	local theme_section = theme.theme
	if type(theme_section) ~= "table" then return nil, nil end

	local palette_name = theme_section.custom_palette
	if type(palette_name) ~= "string" or palette_name == "" then return nil, nil end

	local mode = theme_section.mode or "dark"
	local palette_path = path.join(repo, "palettes", palette_name .. ".json")
	if not fs.exists(palette_path) then return nil, nil end

	local pok, palette = pcall(json.load_file, palette_path)
	if not pok or type(palette) ~= "table" then return nil, nil end

	local colors = palette[mode]
	if type(colors) ~= "table" then
		-- Fall back to dark variant when the requested mode is missing
		colors = palette.dark or palette.light
	end
	if type(colors) ~= "table" then return nil, nil end

	local focused = colors.mPrimary
	local unfocused = colors.mOutline
	if type(focused) ~= "string" then focused = nil end
	if type(unfocused) ~= "string" then unfocused = nil end
	return focused, unfocused
end

local palette_focused, palette_unfocused = load_palette_border()
local border_focused = color(palette_focused or river_options["border-color-focused"])
local border_unfocused = color(palette_unfocused or river_options["border-color-unfocused"])

local ffc = river_options["focus-follows-cursor"]
local focus_follows_cursor = ffc == true or ffc == "normal" or ffc == "enabled"

local attach_bottom = river_options["default-attach-mode"] == "bottom"

local repeat_rate, repeat_delay = 25, 600
do
	local value = river_options["set-repeat"]
	if type(value) == "table" and value[1] ~= nil and value[2] ~= nil then
		repeat_rate = number(value[1])
		repeat_delay = number(value[2])
	end
	if repeat_rate < 0 or repeat_delay < 0 then
		repeat_rate, repeat_delay = 25, 600
	end
end

local input_rules = {}
do
	for _, input in pairs(config.inputs or {}) do
		if type(input) == "table" and input.device ~= nil then
			input_rules[#input_rules + 1] = input
		end
	end
	table.sort(input_rules, function(a, b)
		return tostring(a.device) < tostring(b.device)
	end)
end

local function normalize_device(name)
	return tostring(name or ""):lower()
	    :gsub("^[%a_]+%-%d+%-%d+%-", "")
	    :gsub("[%s:%-]+", "_")
	    :gsub("_+", "_")
end

local function input_rule_for(name)
	local normalized = normalize_device(name)
	for _, rule in ipairs(input_rules) do
		local device = tostring(rule.device)
		if device == name or normalize_device(device) == normalized then
			return rule
		end
	end
end

local ssd_apps = {}
for _, app_id in pairs((config.window_rules or {}).ssd or {}) do
	ssd_apps[tostring(app_id)] = true
end

local cursor_config = type(config.cursor) == "table" and config.cursor or {}

-- Export cursor theme to environment so client applications (GTK, Qt, etc.)
-- pick up the same cursor theme the compositor uses.
if cursor_config.theme then
	ffi.C.setenv("XCURSOR_THEME", tostring(cursor_config.theme), 1)
end
if cursor_config.size then
	ffi.C.setenv("XCURSOR_SIZE", tostring(cursor_config.size), 1)
end

local inifile = require("lib.inifile")

-- Write GTK settings files to ensure GTK apps use the same cursor theme.
-- This keeps them synchronized with aquamoon.toml cursor config.
local function write_gtk_cursor_settings()
	local cursor_theme = cursor_config.theme or "default"
	local cursor_size = cursor_config.size or 24
	local home = env.get("HOME") or ""
	if home == "" then return end

	for _, version in ipairs({ "3.0", "4.0" }) do
		local config_dir = path.join(home, ".config", "gtk-" .. version)
		local settings_file = path.join(config_dir, "settings.ini")

		fs.mkdir(config_dir)

		-- Load existing settings or create new
		local data = inifile.load(settings_file) or {}
		if not data.Settings then data.Settings = {} end

		-- Update cursor settings
		data.Settings["gtk-cursor-theme-name"] = cursor_theme
		data.Settings["gtk-cursor-theme-size"] = cursor_size

		-- Save
		inifile.save(settings_file, data)
	end
end

write_gtk_cursor_settings()

local function spawn(shell_command)
	if ffi.C.fork() == 0 then
		ffi.C.signal(SIGCHLD, SIG_DFL)
		ffi.C.execl("/bin/sh", "sh", "-c", shell_command, ffi.nullptr)
		ffi.C._exit(127)
	end
end

local function shell_command(value)
	local args = type(value) == "table" and value or { value }
	if #args == 1 then
		local arg = tostring(args[1])
		if arg:sub(1, 1) == '"' and arg:sub(-1) == '"' then
			return arg:sub(2, -2)
		end
		return arg
	end

	local result = {}
	for i, part in ipairs(args) do
		result[i] = tostring(part)
	end
	return table.concat(result, " ")
end

local function start()
	local startup = {}
	for key, value in pairs(config.startup or {}) do
		startup[#startup + 1] = { tonumber(key) or math.huge, value }
	end
	table.sort(startup, function(a, b) return a[1] < b[1] end)
	for _, entry in ipairs(startup) do
		spawn(shell_command(entry[2]))
	end
end

local wm = {
	outputs = {},
	seats = {},
	windows = {},
	view_tags = 1,
	previous_view_tags = 1,
	default_output = nil,
	tiling = true,
	next_window_seq = 0,
}

local function table_index_of(tbl, sought)
	for i, v in ipairs(tbl) do
		if v == sought then return i end
	end
	return 0
end



---- Output ---------------------------
local Output = { mt = {}, listener = {} }
Output.mt.__index = Output

function Output.create(obj)
	local output = {
		obj = obj,
		x = 0,
		y = 0,
		width = 0,
		height = 0,
	}
	setmetatable(output, Output.mt)
	obj:set_user_data(output)
	obj:add_listener(Output.listener)

	local shell = globals["river_layer_shell_v1"]
	if shell ~= nil then
		output.layer_shell = shell:get_output(obj)
		output.layer_shell:add_listener {
			["non_exclusive_area"] = function(_, x, y, width, height)
				output.non_exclusive_area = {
					x = x,
					y = y,
					width = width,
					height = height,
				}
			end,
		}
	end

	return output
end

function Output:area()
	local area = self.non_exclusive_area
	if area ~= nil and area.width > 0 and area.height > 0 then
		return area
	end
	if self.width > 0 and self.height > 0 then
		return {
			x = self.x,
			y = self.y,
			width = self.width,
			height = self.height,
		}
	end
end

function Output:maybe_destroy()
	if self.removed then
		if self.layer_shell ~= nil then
			self.layer_shell:destroy()
		end
		self.obj:destroy()
	else
		return self
	end
end

function Output.listener:removed()
	self:get_user_data().removed = true
end

function Output.listener:position(x, y)
	local o = self:get_user_data(); o.x, o.y = x, y
end

function Output.listener:dimensions(width, height)
	local o = self:get_user_data(); o.width, o.height = width, height
end

---- Helper functions for cursor tracking ----
local function output_at(x, y)
	for _, output in ipairs(wm.outputs) do
		local area = output:area()
		if area ~= nil and
		    x >= area.x and x < area.x + area.width and
		    y >= area.y and y < area.y + area.height then
			return output
		end
	end
end

-- Returns the output under the cursor, preferring seats with keyboard focus.
local function cursor_output()
	local fallback
	for _, seat in ipairs(wm.seats) do
		if seat.cursor_x ~= nil and seat.cursor_y ~= nil then
			local o = output_at(seat.cursor_x, seat.cursor_y)
			if o ~= nil then
				if seat.focused ~= nil then return o end
				fallback = fallback or o
			end
		end
	end
	return fallback or wm.default_output or wm.outputs[1]
end

-- Returns the cursor coordinates, preferring seats with keyboard focus.
local function cursor_position()
	local fx, fy
	for _, seat in ipairs(wm.seats) do
		if seat.cursor_x ~= nil and seat.cursor_y ~= nil then
			if seat.focused ~= nil then return seat.cursor_x, seat.cursor_y end
			fx, fy = seat.cursor_x, seat.cursor_y
		end
	end
	return fx, fy
end


---- Window ---------------------------
local Window = { mt = {}, listener = {} }
Window.mt.__index = Window

function Window.create(obj)
	wm.next_window_seq = wm.next_window_seq + 1
	local window = {
		obj = obj,
		node = obj:get_node(),
		new = true,
		visible = false,
		tags = wm.view_tags,
		seq = wm.next_window_seq,
	}
	setmetatable(window, Window.mt)
	obj:set_user_data(window)
	obj:add_listener(Window.listener)
	return window
end

function Window:maybe_destroy()
	if self.closed then
		self.obj:destroy()
		self.node:destroy()
	else
		return self
	end
end

function Window:set_borders(focused)
	if border_width == 0 then
		return
	end
	local rgba = focused and border_focused or border_unfocused
	self.obj:set_borders(
		1 | 2 | 4 | 8, border_width,
		rgba[1], rgba[2], rgba[3], rgba[4]
	)
end

function Window:update_visibility()
	local visible = (self.tags & wm.view_tags) ~= 0
	if visible ~= self.visible then
		self.visible = visible
		if visible then
			self.obj:show()
		else
			self.obj:hide()
		end
	end
end

function Window:manage()
	if self.new then
		self.new = nil
		if self.ssd then
			self.obj:use_ssd()
		end

		-- Determine which output this window should appear on based on cursor
		local output = cursor_output()
		if output ~= nil and not output.removed then
			self.output = output
		end

		if not wm.tiling then
			-- In floating mode, position the window at the cursor location
			-- on the correct output, so it doesn't default to (0,0) on the wrong display
			local cx, cy = cursor_position()
			if cx ~= nil and cy ~= nil and self.output ~= nil then
				self:set_position(cx, cy)
			else
				self:set_position(0, 0)
			end
			self.obj:propose_dimensions(0, 0)
		end
		self:update_visibility()
		self:set_borders(false)
	end

	local move = self.pointer_move_requested
	if move ~= nil then
		self.pointer_move_requested = nil
		if move.seat ~= nil then
			move.seat:pointer_move(self)
		end
	end

	local resize = self.pointer_resize_requested
	if resize ~= nil then
		self.pointer_resize_requested = nil
		if resize.seat ~= nil then
			resize.seat:pointer_resize(self, resize.edges)
		end
	end
end

function Window:set_position(x, y)
	self.node:set_position(x, y)
	self.x = x
	self.y = y
end

function Window:set_geometry(x, y, width, height)
	if self.fullscreen then
		return
	end

	if self.x ~= x or self.y ~= y then
		self:set_position(x, y)
	end

	if self.tile_width ~= width or self.tile_height ~= height then
		self.tile_width = width
		self.tile_height = height
		self.obj:propose_dimensions(width, height)
	end
end

function Window.listener:closed()
	self:get_user_data().closed = true
end

function Window.listener:dimensions(width, height)
	local w = self:get_user_data(); w.width, w.height = width, height
end

function Window.listener:app_id(app_id)
	local window = self:get_user_data()
	window.app_id = app_id
	if app_id ~= nil and ssd_apps[app_id] then
		window.ssd = true
	end
end

function Window.listener:pointer_move_requested(seat)
	local window = self:get_user_data()
	local s = seat:get_user_data()
	if window == nil or s == nil then return end
	window.pointer_move_requested = {
		seat = s,
	}
end

function Window.listener:pointer_resize_requested(seat, edges)
	local window = self:get_user_data()
	local s = seat:get_user_data()
	if window == nil or s == nil then return end
	local Edges = wau.river_window_v1.Edges
	window.pointer_resize_requested = {
		seat = s,
		edges = {
			left = (edges & Edges.LEFT) ~= 0,
			right = (edges & Edges.RIGHT) ~= 0,
			top = (edges & Edges.TOP) ~= 0,
			bottom = (edges & Edges.BOTTOM) ~= 0,
		},
	}
end

local layout_config = type(config.layout) == "table" and config.layout or {}
local layout_main_ratio = math.max(
	0.1, math.min(0.9, tonumber(layout_config["main-ratio"]) or 2 / 3))
local layout_gaps = math.max(
	0, math.floor(tonumber(layout_config.gaps) or 0))
local layout_smart_gaps = layout_config["smart-gaps"] ~= false
wm.tiling = layout_config.tiled ~= false

local function window_output(window)
	-- When a window hasn't been explicitly positioned yet (e.g. a newly
	-- opened window in tiling mode), its x/y are nil and defaulting to 0
	-- would map to whichever output contains the origin, which is wrong.
	-- In that case, trust the output assigned at creation time (based on
	-- cursor position) rather than the position-based lookup.
	if window.x ~= nil and window.y ~= nil then
		local cx = window.x + (window.width or 0) / 2
		local cy = window.y + (window.height or 0) / 2
		local o = output_at(cx, cy)
		if o ~= nil then return o end
	end

	if window.output ~= nil and not window.output.removed then
		return window.output
	end
	return cursor_output()
end

local function tile_output(output, windows)
	local area = output:area()
	if area == nil or #windows == 0 then
		return
	end

	table.sort(windows, function(a, b) return a.seq < b.seq end)

	local gaps = layout_gaps
	if #windows == 1 and layout_smart_gaps then
		gaps = 0
	end

	local available_width = math.max(1, area.width - gaps * 3)
	local available_height = math.max(1, area.height - gaps * 2)

	if #windows == 1 then
		windows[1]:set_geometry(
			area.x + gaps, area.y + gaps,
			math.max(1, area.width - gaps * 2),
			math.max(1, area.height - gaps * 2))
		return
	end

	local main_width = math.max(
		1, math.floor(available_width * layout_main_ratio))
	local side_width = math.max(1, available_width - main_width)
	local main_height = available_height
	local side_height = math.max(
		1, math.floor(
			(available_height - gaps * (#windows - 2)) / (#windows - 1)))

	windows[1]:set_geometry(
		area.x + gaps, area.y + gaps, main_width, main_height)

	local side_x = area.x + main_width + gaps * 2
	for i = 2, #windows do
		windows[i]:set_geometry(
			side_x,
			area.y + gaps + (i - 2) * (side_height + gaps),
			side_width, side_height)
	end
end

function wm.tile()
	if not wm.tiling then
		return
	end

	local by_output = {}
	for _, output in ipairs(wm.outputs) do
		by_output[output] = {}
	end

	for _, window in ipairs(wm.windows) do
		if window.visible and not window.closed and
		    not window.floating and not window.fullscreen then
			local output = window_output(window)
			if output ~= nil then
				window.output = output
				local windows = by_output[output]
				if windows == nil then
					windows = {}
					by_output[output] = windows
				end
				windows[#windows + 1] = window
			end
		end
	end

	for output, windows in pairs(by_output) do
		if #windows > 0 then
			tile_output(output, windows)
		end
	end
end

local function invalidate_layout()
	for _, window in ipairs(wm.windows) do
		window.tile_width = nil
		window.tile_height = nil
	end
	wm.refresh()
end


---- Input devices --------------------
local input_devices = {}
local libinput_devices = {}
local libinput_by_input_id = {}

local InputDevice = { mt = {}, listener = {} }
InputDevice.mt.__index = InputDevice

function InputDevice.create(obj)
	local device = {
		obj = obj,
		repeat_applied = false,
		libinput_applied = false,
	}
	setmetatable(device, InputDevice.mt)
	obj:set_user_data(device)

	local libinput = libinput_by_input_id[obj:get_id()]
	if libinput ~= nil then
		device.libinput = libinput
		libinput.input = device
	end

	obj:add_listener(InputDevice.listener)
	table.insert(input_devices, device)
	return device
end

function InputDevice:apply()
	if self.done and self.type == 0 and not self.repeat_applied then
		self.repeat_applied = true
		self.obj:set_repeat_info(repeat_rate, repeat_delay)
	end

	if self.libinput_applied or self.libinput == nil or
	    not self.libinput.done or self.name == nil then
		return
	end
	self.libinput_applied = true

	local rule = input_rule_for(self.name)
	if rule ~= nil then
		self.libinput:apply(rule)
	end
end

function InputDevice:maybe_destroy()
	if self.removed then
		self.obj:destroy()
	else
		return self
	end
end

function InputDevice.listener:removed()
	self:get_user_data().removed = true
end

function InputDevice.listener:type(kind)
	local d = self:get_user_data(); d.type = kind; d:apply()
end

function InputDevice.listener:name(name)
	local d = self:get_user_data(); d.name = name; d:apply()
end

function InputDevice.listener:done()
	local d = self:get_user_data(); d.done = true; d:apply()
end

local LibinputDevice = { mt = {}, listener = {} }
LibinputDevice.mt.__index = LibinputDevice

function LibinputDevice.create(obj)
	local device = {
		obj = obj,
		done = false,
		tap_fingers = 0,
	}
	setmetatable(device, LibinputDevice.mt)
	obj:set_user_data(device)
	obj:add_listener(LibinputDevice.listener)
	table.insert(libinput_devices, device)
	return device
end

local function state(value)
	if value == true or value == "enabled" or value == "true" then
		return 1
	elseif value == false or value == "disabled" or value == "false" then
		return 0
	end
end

function LibinputDevice:set(description, result)
	local name = self.input ~= nil and self.input.name or "device"
	if result == nil then
		warn(("%s failed for %s (no result object)"):format(description, name))
		return
	end
	result:add_listener {
		["success"] = function() end,
		["unsupported"] = function()
			warn(("%s is not supported by %s"):format(description, name))
		end,
		["invalid"] = function()
			warn(("%s is invalid for %s"):format(description, name))
		end,
	}
end

function LibinputDevice:apply(rule)
	if self.applied then
		return
	end
	self.applied = true

	local tap = state(rule.tap)
	if tap ~= nil then
		if self.tap_fingers > 0 then
			self:set("tap", self.obj:set_tap(tap))
		else
			warn(("tap is not supported by %s"):format(
				self.input ~= nil and self.input.name or "device"))
		end
	end

	local accel = tonumber(rule["pointer-accel"])
	if accel ~= nil then
		local speed = math.max(-1, math.min(1, accel))
		if speed ~= accel then
			warn(("pointer-accel for %s clamped to %.2f"):format(
				self.input ~= nil and self.input.name or "device", speed))
		end
		self:set("pointer-accel",
			self.obj:set_accel_speed(wau.wl_array.from({ speed }, "f64")))
	end
end

function LibinputDevice:maybe_destroy()
	if self.removed then
		self.obj:destroy()
	else
		return self
	end
end

function LibinputDevice.listener:removed()
	self:get_user_data().removed = true
end

function LibinputDevice.listener:input_device(obj)
	local d = self:get_user_data()
	libinput_by_input_id[obj:get_id()] = d
	local input = obj:get_user_data()
	if input ~= nil then
		d.input = input; input.libinput = d; input:apply()
	end
end

function LibinputDevice.listener:tap_support(fingers)
	self:get_user_data().tap_fingers = fingers
end

function LibinputDevice.listener:done()
	local d = self:get_user_data()
	d.done = true
	if d.input ~= nil then d.input:apply() end
end

---- Tags -----------------------------
-- Cycle through tags 1-9 in order, wrapping around.
local function cycle_tag(direction)
	local tags = wm.view_tags
	wm.previous_view_tags = tags

	if tags == 0 then
		wm.view_tags = 1
		return 1
	end

	-- Find the current tag index (lowest bit position, 0-8)
	local current = 0
	for i = 0, 8 do
		if (tags & (1 << i)) ~= 0 then
			current = i
			break
		end
	end

	if direction == "previous" then
		-- Cycle to previous tag (decrement, wrapping around)
		current = (current - 1) % 9
	else
		-- Cycle to next tag (increment, wrapping around)
		current = (current + 1) % 9
	end

	local new_tags = 1 << current
	wm.view_tags = new_tags
	return new_tags
end

-- Return the adjacent output in the given direction from current.
local function adjacent_output(current, direction)
	if current == nil or #wm.outputs < 2 then return nil end
	local idx = table_index_of(wm.outputs, current)
	local t = direction == "previous"
	    and (idx > 1 and idx - 1 or #wm.outputs)
	    or (idx < #wm.outputs and idx + 1 or 1)
	return wm.outputs[t]
end

-- Center a window on the given output (for floating mode).
local function center_on_output(window, output)
	if not wm.tiling then
		local area = output:area()
		if area ~= nil then
			window:set_position(
				area.x + area.width / 2 - (window.width or 0) / 2,
				area.y + area.height / 2 - (window.height or 0) / 2)
		end
	end
end

function wm.topmost_visible()
	for _, window in lume.ripairs(wm.windows) do
		if window.visible then return window end
	end
end

local function update_visibility()
	for _, window in ipairs(wm.windows) do
		window:update_visibility()
	end
end

-- Make the tags of a window visible without moving focus. Focus is handled by
-- the caller so that the requested window, rather than the topmost visible
-- one, ends up focused.
function wm.reveal_window(window)
	if window == nil or window.closed or window.visible or window.tags == 0 then
		return
	end

	wm.view_tags = window.tags
	update_visibility()
end

function wm.refresh()
	update_visibility()

	for _, seat in ipairs(wm.seats) do
		if seat.focused and not seat.focused.visible then
			seat.focused = nil
		end
		if seat.focused == nil and seat.layer_focus == nil then
			seat:focus(nil)
		end
	end
end

---- Seat -----------------------------
local Seat = { mt = {}, listener = {} }
Seat.mt.__index = Seat

function Seat.create(obj)
	local seat = {
		obj = obj,
		new = true,
		xkb_bindings = {},
		pointer_bindings = {},
	}
	setmetatable(seat, Seat.mt)
	obj:set_user_data(seat)
	obj:add_listener(Seat.listener)

	local shell = globals["river_layer_shell_v1"]
	if shell ~= nil then
		seat.layer_shell = shell:get_seat(obj)
		seat.layer_shell:add_listener {
			["focus_exclusive"] = function(_)
				seat.layer_focus = "exclusive"
			end,
			["focus_non_exclusive"] = function(_)
				seat.layer_focus = "non_exclusive"
			end,
			["focus_none"] = function(_)
				seat.layer_focus = nil
				-- The compositor cleared keyboard focus when the layer
				-- surface went away; send it back to the window.
				seat.refocus = true
			end,
		}
	end

	-- Set XCursor theme for this seat
	if cursor_config.theme then
		obj:set_xcursor_theme(cursor_config.theme or "default", cursor_config.size or 24)
	end

	return seat
end

function Seat:focus(window)
	if window == nil then
		-- Fall back to topmost visible window.
		window = wm.topmost_visible()
	end

	if window ~= nil and not window.visible and not window.closed then
		-- Focus requests for windows on hidden tags (for example from the
		-- window switcher) switch the visible tags instead of being dropped.
		wm.reveal_window(window)
		if not window.visible then
			window = nil
		else
			-- Revealing the window may have hidden the window another seat was
			-- focused on; move that seat to a visible window as well.
			for _, seat in ipairs(wm.seats) do
				if seat ~= self and seat.focused and not seat.focused.visible then
					seat.focused = nil
					seat:focus(nil)
				end
			end
		end
	elseif window ~= nil and window.closed then
		window = nil
	end

	if window then
		if self.focused ~= window then
			if self.focused ~= nil then
				self.focused:set_borders(false)
			end
			self.obj:focus_window(window.obj)
			self.focused = window
			-- Move to top
			local i = table_index_of(wm.windows, window)
			table.remove(wm.windows, i)
			table.insert(wm.windows, window)
			window.node:place_top()
			window:set_borders(true)
		end
	else
		if self.focused ~= nil then
			self.focused:set_borders(false)
		end
		self.obj:clear_focus()
		self.focused = nil
	end
end

function Seat:focus_relative(direction)
	local visible = {}
	for _, window in ipairs(wm.windows) do
		if window.visible then
			visible[#visible + 1] = window
		end
	end
	if #visible == 0 then
		return
	end

	local index = table_index_of(visible, self.focused)
	local target
	if direction == "previous" then
		target = visible[index > 1 and index - 1 or #visible]
	else
		target = visible[index > 0 and index < #visible and index + 1 or 1]
	end
	self:focus(target)
end

function Seat:toggle_fullscreen(window)
	if window == nil then
		return
	end

	if window.fullscreen then
		window.obj:exit_fullscreen()
		window.fullscreen = false
		local geometry = window.saved_geometry
		if geometry ~= nil and geometry.width ~= nil and geometry.height ~= nil then
			window:set_position(geometry.x, geometry.y)
			window.obj:propose_dimensions(geometry.width, geometry.height)
		end
	else
		local output = window.output
		if output == nil or output.removed then
			output = window_output(window)
		end
		if output == nil then
			return
		end
		window.saved_geometry = {
			x = window.x,
			y = window.y,
			width = window.width,
			height = window.height,
		}
		window.obj:fullscreen(output.obj)
		window.fullscreen = true
	end
end

function Seat:pointer_move(window)
	if self.op == nil then
		if wm.tiling then
			window.floating = true
		end
		self:focus(window)
		self.obj:op_start_pointer()
		self.op = {
			type = "move",
			window = window,
			start = { x = window.x, y = window.y },
			dx = 0,
			dy = 0,
		}
	end
end

function Seat:pointer_resize(window, edges)
	if self.op == nil then
		if wm.tiling then
			window.floating = true
		end
		self:focus(window)
		window.obj:inform_resize_start()
		self.obj:op_start_pointer()
		self.op = {
			type = "resize",
			window = window,
			edges = edges,
			start = {
				x = window.x,
				y = window.y,
				width = window.width,
				height = window.height,
			},
			dx = 0,
			dy = 0,
		}
	end
end

function Seat:action(command)
	local action = command[1]

	if action == "spawn" then
		local shell = shell_command(table.move(command, 2, #command, 1, {}))
		if shell ~= "" then spawn(shell) end
	elseif action == "close" then
		if self.focused ~= nil then
			self.focused.obj:close()
		end
	elseif action == "focus-view" then
		self:focus_relative(command[2] or "next")
	elseif action == "set-focused-tags" then
		local tags = number(command[2])
		if tags ~= 0 then
			wm.view_tags = tags
			wm.refresh()
		end
	elseif action == "set-view-tags" then
		local tags = number(command[2])
		if tags ~= 0 and self.focused ~= nil then
			self.focused.tags = tags
			wm.refresh()
		end
	elseif action == "toggle-focused-tags" then
		local tags = number(command[2])
		if (wm.view_tags ~ tags) ~= 0 then
			wm.view_tags = wm.view_tags ~ tags
			wm.refresh()
		end
	elseif action == "toggle-view-tags" then
		local tags = number(command[2])
		if self.focused ~= nil and (self.focused.tags ~ tags) ~= 0 then
			self.focused.tags = self.focused.tags ~ tags
			wm.refresh()
		end
	elseif action == "toggle-fullscreen" then
		self:toggle_fullscreen(self.focused)
	elseif action == "move-view" then
		if self.hovered ~= nil then
			self:pointer_move(self.hovered)
		end
	elseif action == "resize-view" then
		if self.hovered ~= nil then
			self:pointer_resize(self.hovered, { bottom = true, right = true })
		end
	elseif action == "swap-view" then
		if self.focused ~= nil then
			local visible = {}
			for _, window in ipairs(wm.windows) do
				if window.visible and not window.closed then
					visible[#visible + 1] = window
				end
			end
			if #visible >= 2 then
				table.sort(visible, function(a, b) return a.seq < b.seq end)
				local idx = table_index_of(visible, self.focused)
				local direction = command[2] or "next"
				local target
				if direction == "previous" then
					target = visible[idx > 1 and idx - 1 or #visible]
				else
					target = visible[idx < #visible and idx + 1 or 1]
				end
				if target ~= nil and target ~= self.focused then
					local tmp = self.focused.seq
					self.focused.seq = target.seq
					target.seq = tmp
					invalidate_layout()
				end
			end
		end
	elseif action == "toggle-floating" then
		if self.focused ~= nil then
			self.focused.floating = not self.focused.floating
			invalidate_layout()
		end
	elseif action == "toggle-tiling" then
		wm.tiling = not wm.tiling
		invalidate_layout()
	elseif action == "increase-main-ratio" then
		layout_main_ratio = math.max(0.1, math.min(0.9, layout_main_ratio + 0.05))
		invalidate_layout()
	elseif action == "decrease-main-ratio" then
		layout_main_ratio = math.max(0.1, math.min(0.9, layout_main_ratio - 0.05))
		invalidate_layout()
	elseif action == "toggle-smart-gaps" then
		layout_smart_gaps = not layout_smart_gaps
		invalidate_layout()
	elseif action == "focus-output" then
		local target = adjacent_output(
			(self.focused and (self.focused.output or window_output(self.focused)))
			or cursor_output(),
			command[2] or "next")
		if target ~= nil then
			local area = target:area()
			if area ~= nil then
				local cx, cy = area.x + area.width / 2, area.y + area.height / 2
				self.obj:pointer_warp(cx, cy)
				self.cursor_x, self.cursor_y = cx, cy
			end
			for _, w in lume.ripairs(wm.windows) do
				if w.visible and not w.closed and
				    (w.output or window_output(w)) == target then
					self:focus(w)
					break
				end
			end
		end
	elseif action == "send-to-output" then
		if self.focused ~= nil then
			local cur = self.focused.output or window_output(self.focused)
			local target = adjacent_output(cur, command[2] or "next")
			if target ~= nil then
				self.focused.output = target
				center_on_output(self.focused, target)
				invalidate_layout()
			end
		end
	elseif action == "center-view" then
		if self.focused ~= nil and not wm.tiling then
			center_on_output(self.focused,
				self.focused.output or window_output(self.focused))
		end
	elseif action == "next-tag" or action == "previous-tag" then
		wm.view_tags = cycle_tag(action)
		wm.refresh()
	elseif action == "exit" then
		globals["river_window_manager_v1"]:exit_session()
	end
end

function Seat:start_repeat(binding, command)
	if repeat_rate <= 0 then
		return
	end
	self.repeat_state = {
		binding = binding,
		command = command,
		interval = 1000 / repeat_rate,
		next = monotonic_ms() + repeat_delay,
	}
end

function Seat:stop_repeat(binding)
	if self.repeat_state ~= nil and self.repeat_state.binding == binding then
		self.repeat_state = nil
	end
end

function Seat:add_pointer_binding(button, mods, command)
	local obj = self.obj:get_pointer_binding(button, mods)
	local binding = { obj = obj }

	obj:add_listener {
		["pressed"] = function(_)
			self.pending_action = command
		end,
	}
	obj:enable()
	table.insert(self.pointer_bindings, binding)
end

function Seat:add_xkb_binding(key, mods, command, on_release, is_repeat)
	local keysym = xkbcommon.keysym(key)
	local obj = globals["river_xkb_bindings_v1"]:get_xkb_binding(
		self.obj, keysym, mods)
	local binding = { obj = obj }

	obj:add_listener {
		["pressed"] = function(_)
			if not on_release then
				self.pending_action = command
				if is_repeat then
					self:start_repeat(binding, command)
				end
			end
		end,
		["released"] = function(_)
			if on_release then
				self.pending_action = command
			end
			if is_repeat then
				self:stop_repeat(binding)
			end
		end,
		["stop_repeat"] = function(_)
			if is_repeat then
				self:stop_repeat(binding)
			end
		end,
	}
	obj:enable()
	table.insert(self.xkb_bindings, binding)
end

function Seat:manage()
	if self.new then
		self.new = nil

		for _, binding in ipairs(xkb_bindings) do
			self:add_xkb_binding(
				binding.key, binding.mods, binding.command,
				binding.on_release, binding.is_repeat)
		end

		for _, binding in ipairs(pointer_bindings) do
			self:add_pointer_binding(
				binding.button, binding.mods, binding.command)
		end
	end

	if self.focused and (self.focused.closed or not self.focused.visible) then
		self.focused = nil
	end

	if self.layer_focus == nil then
		if self.refocus then
			self.refocus = nil
			if self.focused ~= nil then
				self.obj:focus_window(self.focused.obj)
				self.focused:set_borders(true)
			else
				self:focus(self.interacted)
			end
		else
			self:focus(self.interacted)
		end

		if self.focus_follow ~= nil then
			self:focus(self.focus_follow)
		end
	elseif self.focused ~= nil then
		-- A layer surface owns keyboard focus; don't fight it.
		self.focused:set_borders(false)
	end

	self.interacted = nil
	self.focus_follow = nil

	if self.pending_action ~= nil then
		self:action(self.pending_action)
		self.pending_action = nil
	end

	if self.op and self.op.window then
		local op, window = self.op, self.op.window

		if window.closed then
			self.obj:op_end()
			self.op = nil
		elseif self.op_release then
			if op.type == "resize" then
				window.obj:inform_resize_end()
			end
			self.obj:op_end()
			self.op = nil
		elseif op.type == "resize" then
			local width = math.max(
				1,
				op.edges.left and (op.start.width - op.dx) or
				op.edges.right and (op.start.width + op.dx) or
				op.start.width
			)
			local height = math.max(
				1,
				op.edges.top and (op.start.height - op.dy) or
				op.edges.bottom and (op.start.height + op.dy) or
				op.start.height
			)
			window.obj:propose_dimensions(width, height)
		end
	end

	self.op_release = nil
end

function Seat:render()
	if self.op and self.op.window then
		local op, window = self.op, self.op.window
		if self.op.type == "move" then
			window:set_position(
				op.start.x + op.dx,
				op.start.y + op.dy
			)
		elseif self.op.type == "resize" then
			local x = op.edges.left
			    and (op.start.x + (op.start.width - window.width))
			    or op.start.x
			local y = op.edges.top
			    and (op.start.y + (op.start.height - window.height))
			    or op.start.y
			window:set_position(x, y)
		end
	end
end

function Seat:maybe_destroy()
	if self.removed then
		self.repeat_state = nil
		for _, binding in ipairs(self.xkb_bindings) do
			binding.obj:destroy()
		end
		for _, binding in ipairs(self.pointer_bindings) do
			binding.obj:destroy()
		end
		if self.layer_shell ~= nil then
			self.layer_shell:destroy()
		end
		self.obj:destroy()
	else
		return self
	end
end

function Seat.listener.removed(self)
	self:get_user_data().removed = true
end

function Seat.listener.pointer_enter(self, window)
	local seat = self:get_user_data()
	if seat == nil then return end
	local hovered = window:get_user_data()
	if hovered == nil then return end
	seat.hovered = hovered
	if focus_follows_cursor and hovered.visible then
		seat.focus_follow = hovered
		globals["river_window_manager_v1"]:manage_dirty()
	end
end

function Seat.listener.pointer_position(self, x, y)
	local s = self:get_user_data(); s.cursor_x, s.cursor_y = x, y
end

function Seat.listener.pointer_leave(self)
	self:get_user_data().hovered = nil
end

function Seat.listener.window_interaction(self, window)
	self:get_user_data().interacted = window:get_user_data()
end

function Seat.listener.op_delta(self, dx, dy)
	local s = self:get_user_data()
	if s.op then s.op.dx, s.op.dy = dx, dy end
end

function Seat.listener.op_release(self)
	self:get_user_data().op_release = true
end

---- wm -------------------------------
local function wm_manage()
	wm.outputs = lume.filter(wm.outputs, Output.maybe_destroy)
	wm.windows = lume.filter(wm.windows, Window.maybe_destroy)
	wm.seats = lume.filter(wm.seats, Seat.maybe_destroy)
	input_devices = lume.filter(input_devices, InputDevice.maybe_destroy)
	libinput_devices = lume.filter(libinput_devices, LibinputDevice.maybe_destroy)

	if wm.default_output ~= nil and wm.default_output.removed then
		wm.default_output = nil
	end
	if wm.default_output == nil then
		-- Prefer the output under the cursor, otherwise use the first output
		local output = cursor_output()
		if output == nil or output.removed or output.layer_shell == nil then
			output = wm.outputs[1]
		end
		if output ~= nil and output.layer_shell ~= nil then
			output.layer_shell:set_default()
			wm.default_output = output
		end
	end

	for _, window in ipairs(wm.windows) do
		window:manage()
	end

	for _, seat in ipairs(wm.seats) do
		seat:manage()
	end

	wm.tile()

	globals["river_window_manager_v1"]:manage_finish()
end

local function wm_render()
	for _, seat in ipairs(wm.seats) do
		seat:render()
	end

	globals["river_window_manager_v1"]:render_finish()
end

local wm_handlers = {
	["unavailable"] = function(self)
		io.stderr:write("another window manager is already running\n")
		os.exit(1)
	end,
	["finished"] = function(self)
		os.exit(0)
	end,
	["manage_start"] = wm_manage,
	["render_start"] = wm_render,
	["output"] = function(self, obj)
		table.insert(wm.outputs, Output.create(obj))
	end,
	["seat"] = function(self, obj)
		table.insert(wm.seats, Seat.create(obj))
	end,
	["window"] = function(self, obj)
		table.insert(wm.windows,
			attach_bottom and 1 or #wm.windows + 1,
			Window.create(obj))
	end,
}


---- Entry point ----------------------
display = wau.wl_display.connect()
assert(display, "Failed to connect to wayland compositor")

-- Ensure we exit nonzero if an event handler errors
local function handle_callback_error(proxy, name, func, err)
	io.stderr:write(("-- Error calling event handler for %s %q:")
		:format(tostring(proxy), name))
	io.stderr:write(("%s\n"):format(tostring(err)))
	os.exit(1)
end
wau.wl_proxy.set_error_callback(handle_callback_error)

-- Avoid passing WAYLAND_DEBUG to our children
ffi.C.unsetenv("WAYLAND_DEBUG")

-- Ensure children are automatically reaped
ffi.C.signal(SIGCHLD, SIG_IGN)

local registry = display:get_registry()
registry:add_listener {
	["global"] = function(self, name, iface, version)
		local required_version = required_globals[iface]
		local optional_version = optional_globals[iface]
		if required_version ~= nil then
			assert(required_version <= version,
				("wayland compositor supported %s version too old (need %d, got %d)")
				:format(iface, required_version, version))
			globals[iface] = self:bind(name, wau[iface], required_version)
		elseif optional_version ~= nil then
			globals[iface] = self:bind(name, wau[iface],
				math.min(optional_version, version))
		end

		local global = globals[iface]
		if global ~= nil then
			if iface == "river_window_manager_v1" then
				global:add_listener(wm_handlers)
			elseif iface == "river_input_manager_v1" then
				global:add_listener {
					["input_device"] = function(_, obj)
						InputDevice.create(obj)
					end,
				}
			elseif iface == "river_libinput_config_v1" then
				global:add_listener {
					["libinput_device"] = function(_, obj)
						LibinputDevice.create(obj)
					end,
				}
			end
		end
	end,
}

display:roundtrip()

for k in pairs(required_globals) do
	assert(globals[k] ~= nil, ("wayland compositor does not support %s"):format(k))
end

local function repeat_tick()
	local now = monotonic_ms()
	for _, seat in ipairs(wm.seats) do
		if seat.repeat_state == nil then
			goto continue
		end
		if now < seat.repeat_state.next then
			goto continue
		end
		if seat.removed then
			seat.repeat_state = nil
			goto continue
		end

		seat.repeat_state.next = now + seat.repeat_state.interval
		seat.pending_action = seat.repeat_state.command
		globals["river_window_manager_v1"]:manage_dirty()
		::continue::
	end
end

local function repeat_timeout()
	local now = monotonic_ms()
	local min_remaining = math.huge
	for _, seat in ipairs(wm.seats) do
		if seat.repeat_state ~= nil then
			local remaining = seat.repeat_state.next - now
			if remaining <= 0 then
				return 0
			end
			if remaining < min_remaining then
				min_remaining = remaining
			end
		end
	end
	if min_remaining == math.huge then
		return -1
	end
	return math.ceil(min_remaining)
end

local function event_loop()
	local pointer = ffi.cast("struct wl_display*", display)
	local fd = raw.wl_display_get_fd(pointer)
	local pfd = ffi.new("struct pollfd[1]")
	pfd[0].fd = fd
	pfd[0].events = POLLIN

	while true do
		display:flush()
		pfd[0].revents = 0

		local ready = ffi.C.poll(pfd, 1, repeat_timeout())
		if ready < 0 then
			local err = ffi.C.__errno_location()[0]
			if err ~= EINTR then
				local msg = ffi.string(ffi.C.strerror(err))
				io.stderr:write("wm: poll: " .. msg .. "\n")
				os.exit(1)
			end
		else
			local revents = tonumber(pfd[0].revents)
			if (revents & POLLIN) ~= 0 then
				if not display:dispatch() then
					break
				end
			elseif (revents & (POLLERR | POLLHUP)) ~= 0 then
				break
			else
				-- Timed out for a key repeat; process anything already queued.
				raw.wl_display_dispatch_pending(pointer)
			end
		end

		repeat_tick()
	end
end

start()

event_loop()
