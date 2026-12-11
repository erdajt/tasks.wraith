-- the page of the task list: every item of the conversation on screen in one floating window, where the user
-- adds, rewrites, removes and reorders items and moves one between waiting, being worked on and done.
local M = {}

local marks = { pending = "○", active = "●", done = "✓" }
local colours = { pending = "second", active = "accent", done = "muted" }

-- runes counts the characters of a text: rows and spans are placed by character, not by byte.
local function runes(text)
	local _, count = text:gsub("[^\128-\191]", "")
	return count
end

-- new builds the page over a list: todo is the module that keeps it.
function M.new(todo, options)
	options = options or {}
	for key in pairs(options) do
		assert(
			key == "keys" or key == "width" or key == "height" or key == "hints",
			"unknown tasks list option: " .. tostring(key)
		)
	end
	local hints = options.hints == nil or options.hints
	assert(hints == true or hints == false or hints == "tips", 'tasks list hints is true, false or "tips"')

	local keys = {
		add = "a",
		edit = "e",
		done = "x",
		start = "s",
		delete = "dd",
		down = "J",
		up = "K",
		clear = "C",
		close = "q",
	}
	local order = { "add", "edit", "done", "start", "delete", "down", "up", "clear", "close" }
	local said = {
		add = "add",
		edit = "edit",
		done = "done/pending",
		start = "start/pause",
		delete = "delete",
		down = "move down",
		up = "move up",
		clear = "clear done",
		close = "close",
	}
	assert(options.keys == nil or type(options.keys) == "table", "tasks list keys must be a table")
	for action, key in pairs(options.keys or {}) do
		assert(keys[action] ~= nil, "unknown tasks list binding: " .. tostring(action))
		assert(
			key == false or type(key) == "string" and #key > 0 and #key <= 128,
			"invalid tasks list binding: " .. action
		)
		keys[action] = key
	end
	for _, key in pairs(keys) do
		if key then
			wraith.keymap.validate("buffer.normal", key)
		end
	end

	local width, height = options.width or 72, options.height or 16
	assert(type(width) == "number" and width >= 40 and width <= 200, "tasks list width is 40 to 200")
	assert(type(height) == "number" and height >= 6 and height <= 60, "tasks list height is 6 to 60")

	local buffer, window, session
	local tips = true
	local api = {}

	local function shown()
		return window ~= nil and pcall(wraith.windows.get, window)
	end

	-- take keeps the conversation on screen and whether keys are named, from any callback that says so.
	local function take(ctx)
		local status = ctx and ctx.status
		if not status then
			return
		end
		tips = hints == true or hints == "tips" and status.tips ~= false
		session = status.session or session
	end

	-- draw writes the items, one a row, and the keys under them.
	local function draw()
		if not buffer or not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
			return
		end
		local lines, spans = {}, {}
		local function paint(line, from, to, style)
			if to > from then
				spans[#spans + 1] =
					{ start = { line = line, column = from }, ["end"] = { line = line, column = to }, style = style }
			end
		end
		local items = session and todo.items(session) or {}
		for _, item in ipairs(items) do
			lines[#lines + 1] = marks[item.state] .. " " .. item.text
			paint(#lines - 1, 0, 1, { foreground = colours[item.state] })
			paint(
				#lines - 1,
				2,
				2 + runes(item.text),
				{ bold = item.state == "active", foreground = item.state == "done" and "muted" or nil }
			)
		end
		if #items == 0 then
			lines[1] = "no tasks yet"
			paint(0, 0, runes(lines[1]), { foreground = "muted" })
		end
		if tips then
			lines[#lines + 1] = ""
			local row, column = "", 0
			for _, action in ipairs(order) do
				local key = keys[action]
				if key then
					local label = key .. " " .. said[action] .. "  "
					paint(
						#lines,
						column,
						column + runes(key),
						{ foreground = action == "close" and "hint_quit" or "accent" }
					)
					row, column = row .. label, column + runes(label)
				end
			end
			lines[#lines + 1] = (row:gsub("%s+$", ""))
		end
		wraith.buffers.set_lines(buffer, 0, -1, lines)
		wraith.buffers.set_spans(buffer, spans)
	end

	-- at is the number of the item on the row under the cursor, or nothing on a row that holds none.
	local function at(ctx)
		if not buffer or not session or not ctx.input then
			return nil
		end
		local offset, row = ctx.input.cursor, 1
		for _, line in ipairs(wraith.buffers.get(buffer).lines) do
			local count = runes(line)
			if offset <= count then
				break
			end
			offset, row = offset - count - 1, row + 1
		end
		return row <= #todo.items(session) and row or nil
	end

	function api.close()
		if shown() then
			wraith.windows.close(window)
		end
		window = nil
	end

	-- ask opens a field for an item's text and gives what was typed to then.
	local function ask(title, initial, done)
		wraith.ui.input({ title = title, initial = initial }, function(ctx)
			if ctx.data.cancelled then
				return
			end
			local text = todo.tidy(ctx.data.value or "")
			if text ~= "" then
				done(text)
			end
		end)
	end

	local function bind()
		-- on runs an action on the item under the cursor.
		local function on(run)
			return function(ctx)
				take(ctx)
				local index = at(ctx)
				if not index then
					wraith.notify("put the cursor on a task")
					return
				end
				run(index)
			end
		end
		-- turn moves the item under the cursor between a state and pending.
		local function turn(state)
			return on(function(index)
				todo.edit(session, function(items)
					items[index].state = items[index].state == state and "pending" or state
				end)
			end)
		end
		-- move swaps the item under the cursor with the one a step away.
		local function move(step)
			return on(function(index)
				todo.edit(session, function(items)
					local other = index + step
					if items[other] then
						items[index], items[other] = items[other], items[index]
					end
				end)
			end)
		end
		local actions = {
			add = function(ctx)
				take(ctx)
				if not session then
					return
				end
				ask("new task", "", function(text)
					if not todo.add(session, text) then
						wraith.notify("the task list holds at most " .. todo.most .. " items")
					end
				end)
			end,
			edit = on(function(index)
				local was = todo.items(session)[index].text
				ask("task", was, function(text)
					local found = false
					todo.edit(session, function(items)
						local at = items[index] and items[index].text == was and index or nil
						for other, item in ipairs(items) do
							at = at or (item.text == was and other or nil)
						end
						if at then
							items[at].text, found = text, true
						end
					end)
					if not found then
						wraith.notify("that task is no longer on the list")
					end
				end)
			end),
			done = turn("done"),
			start = turn("active"),
			delete = on(function(index)
				todo.edit(session, function(items)
					table.remove(items, index)
				end)
			end),
			down = move(1),
			up = move(-1),
			clear = function(ctx)
				take(ctx)
				if not session then
					return
				end
				todo.edit(session, function(items)
					for index = #items, 1, -1 do
						if items[index].state == "done" then
							table.remove(items, index)
						end
					end
				end)
			end,
			close = function()
				api.close()
			end,
		}
		for action, key in pairs(keys) do
			if key then
				wraith.buffers.set_keymap(buffer, "buffer.normal", key, actions[action], said[action] .. " a task")
			end
		end
	end

	-- changed draws the page anew when the list it shows has changed.
	function api.changed(changed)
		if shown() and changed == session then
			draw()
		end
	end

	-- follow shows the list of the conversation that came on screen.
	function api.follow(ctx)
		take(ctx)
		if shown() then
			draw()
		end
	end

	-- open shows the page in the middle of the screen.
	function api.open(ctx)
		take(ctx)
		if buffer and not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
		end
		if not buffer then
			buffer = wraith.buffers.create({ name = "tasks", lines = { "tasks" } })
			bind()
		end
		draw()
		if shown() then
			wraith.windows.focus(window)
			return
		end
		local place = { position = "right", focus = true, title = "tasks" }
		if wraith.capabilities.window_center then
			place.kind, place.position, place.width, place.height = "float", "center", width, height
		end
		window = wraith.windows.open(buffer, place)
	end

	-- toggle opens the page, or closes it when it is the one open.
	function api.toggle(ctx)
		if shown() then
			api.close()
		else
			api.open(ctx)
		end
	end

	-- command is /todo: alone it opens the page, "add" with words adds an item, "clear" empties the list.
	function api.command(ctx)
		take(ctx)
		local argument = (ctx.argument or ""):gsub("^%s+", ""):gsub("%s+$", "")
		if argument == "" then
			return api.toggle(ctx)
		end
		if not session then
			return
		end
		local verb, rest = argument:match("^(%S+)%s*(.*)$")
		if verb == "add" and rest ~= "" then
			if not todo.add(session, rest) then
				wraith.notify("the task list holds at most " .. todo.most .. " items")
			end
		elseif verb == "clear" and rest == "" then
			todo.edit(session, function(items)
				for index = #items, 1, -1 do
					table.remove(items, index)
				end
			end)
		else
			wraith.notify("usage: /todo, /todo add <task> or /todo clear")
		end
	end

	return api
end

return M
