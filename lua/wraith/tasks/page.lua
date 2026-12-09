local M = {}

-- runes counts the characters of a text: rows and spans are placed by character, not by byte.
local function runes(text)
	local _, count = text:gsub("[^\128-\191]", "")
	return count
end

-- cut shortens text to a number of characters.
local function cut(text, limit)
	if runes(text) <= limit then
		return text
	end
	local kept, count = {}, 0
	for character in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		count = count + 1
		if count >= limit then
			break
		end
		kept[#kept + 1] = character
	end
	return table.concat(kept) .. "…"
end

-- elapsed says how long a job has run the way a person would.
local function elapsed(seconds)
	if seconds < 60 then
		return seconds .. "s"
	end
	if seconds < 3600 then
		return string.format("%dm %02ds", math.floor(seconds / 60), seconds % 60)
	end
	return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

-- new builds the page of jobs: one floating window that lists what runs and what ended, and acts on a row.
function M.new(options)
	options = options or {}
	for key in pairs(options) do
		assert(
			key == "keys" or key == "width" or key == "height" or key == "recent" or key == "hints",
			"unknown tasks page option: " .. tostring(key)
		)
	end
	local hints = options.hints == nil or options.hints
	assert(hints == true or hints == false or hints == "tips", 'tasks page hints is true, false or "tips"')

	local keys = {
		output = "<CR>",
		follow = "f",
		editor = "e",
		stop = "x",
		background = "b",
		refresh = "r",
		close = "q",
	}
	assert(options.keys == nil or type(options.keys) == "table", "tasks page keys must be a table")
	for action, key in pairs(options.keys or {}) do
		assert(keys[action] ~= nil, "unknown tasks page binding: " .. tostring(action))
		assert(
			key == false or type(key) == "string" and #key > 0 and #key <= 128,
			"invalid tasks page binding: " .. action
		)
		keys[action] = key
	end
	for _, key in pairs(keys) do
		if key then
			wraith.keymap.validate("buffer.normal", key)
		end
	end

	local width, height, recent = options.width or 88, options.height or 20, options.recent or 8
	assert(type(width) == "number" and width >= 50 and width <= 200, "tasks page width is 50 to 200")
	assert(type(height) == "number" and height >= 8 and height <= 60, "tasks page height is 8 to 60")
	assert(type(recent) == "number" and recent >= 0 and recent <= 50, "tasks page recent is 0 to 50")

	local buffer, window, timer
	local running, ended, names, tips = {}, {}, {}, true
	local at, api = {}, {}

	local function shown()
		return window ~= nil and pcall(wraith.windows.get, window)
	end

	-- selected returns the job of the row under the cursor.
	local function selected(ctx)
		if not buffer or not ctx.input then
			return
		end
		local offset, row = ctx.input.cursor, 1
		for _, line in ipairs(wraith.buffers.get(buffer).lines) do
			local count = runes(line)
			if offset <= count then
				break
			end
			offset, row = offset - count - 1, row + 1
		end
		return at[row]
	end

	-- draw writes what runs, then what ended last.
	local function draw()
		if not buffer or not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
			return
		end
		local lines, spans = {}, {}
		at = {}
		local function paint(line, from, to, style)
			if to > from then
				spans[#spans + 1] =
					{ start = { line = line, column = from }, ["end"] = { line = line, column = to }, style = style }
			end
		end
		local function row(mark, colour, name, said, job)
			name = cut(name, width - 34)
			lines[#lines + 1] = mark .. " " .. name .. "  " .. said
			at[#lines] = job
			paint(#lines - 1, 0, 1, { foreground = colour })
			paint(#lines - 1, 2, 2 + runes(name), { bold = job.running == true })
			paint(#lines - 1, 4 + runes(name), 4 + runes(name) + runes(said), { foreground = "muted" })
		end

		local now = os.time()
		for _, job in ipairs(running) do
			local said = "running " .. elapsed(math.max(0, now - math.floor(job.started_ms / 1000)))
			if job.waiting then
				said = said .. " · the assistant waits for it"
			else
				said = said .. " · background"
			end
			if names[job.session] then
				said = said .. " · " .. names[job.session]
			end
			row(job.waiting and "●" or "○", job.waiting and "accent" or "second", job.label, said, job)
		end
		if #running == 0 then
			lines[#lines + 1] = "nothing runs"
			paint(0, 0, runes(lines[1]), { foreground = "muted" })
		end

		local listed = 0
		for _, job in ipairs(ended) do
			if listed == recent then
				break
			end
			if listed == 0 then
				lines[#lines + 1] = ""
			end
			local failed = job.status ~= "completed" and job.status ~= "success"
			local said = tostring(job.status)
			if job.exit_code ~= nil and job.status ~= "cancelled" then
				said = said .. " · exit " .. tostring(job.exit_code)
			end
			row(failed and "✗" or "✓", failed and "warn" or "muted", job.label or job.command or job.id, said, job)
			listed = listed + 1
		end

		if tips then
			lines[#lines + 1] = ""
			local hints, column = "", 0
			for _, action in ipairs({ "output", "follow", "editor", "stop", "background", "refresh", "close" }) do
				local key = keys[action]
				if key then
					local label = key .. " " .. action .. "  "
					paint(
						#lines,
						column,
						column + runes(key),
						{ foreground = action == "close" and "hint_quit" or "accent" }
					)
					hints, column = hints .. label, column + runes(label)
				end
			end
			lines[#lines + 1] = (hints:gsub("%s+$", ""))
		end

		wraith.buffers.set_lines(buffer, 0, -1, lines)
		wraith.buffers.set_spans(buffer, spans)
	end

	-- read asks for the jobs that ended last; what runs comes with the events.
	local function read()
		if recent == 0 then
			return
		end
		wraith.jobs.list({ limit = 50 }, function(result)
			if not result.data.ok then
				return
			end
			ended = {}
			for _, job in ipairs(result.data.result.page.items) do
				if job.status ~= "running" and job.status ~= "starting" then
					ended[#ended + 1] = job
				end
			end
			table.sort(ended, function(left, right)
				return tostring(left.finished) > tostring(right.finished)
			end)
			draw()
		end)
	end

	-- take keeps what the host says about the agents and the tips with every callback that carries it.
	local function take(ctx)
		local status = ctx and ctx.status
		if not status then
			return
		end
		tips = hints == true or hints == "tips" and status.tips ~= false
		names = {}
		for _, agent in ipairs(status.agents or {}) do
			names[agent.id] = agent.name
		end
	end

	local function rest()
		if timer then
			pcall(wraith.resource.cancel, timer)
			pcall(wraith.resource.release, timer)
			timer = nil
		end
	end

	function api.close()
		if shown() then
			wraith.windows.close(window)
		end
		window = nil
		rest()
	end

	local function bind()
		local function on(action, run)
			return function(ctx)
				take(ctx)
				local job = selected(ctx)
				if not job then
					wraith.notify("put the cursor on a job")
					return
				end
				run(job, ctx)
			end,
				action
		end
		local function open(how)
			return function(job)
				api.close()
				wraith.commands.run("history", { argument = job.id .. (how and " " .. how or "") })
			end
		end
		local actions = {
			output = on("output", open(nil)),
			follow = on("follow", open("follow")),
			editor = on("editor", open("edit")),
			stop = on("stop", function(job)
				if not job.running then
					wraith.notify("that job has ended")
					return
				end
				wraith.jobs.stop({ id = job.id, session = job.session }, function(result)
					if not result.data.ok then
						wraith.notify("stop: " .. tostring(result.data.error.message))
					end
				end)
			end),
			background = on("background", function(job)
				if not job.waiting then
					wraith.notify("the assistant is not waiting for that job")
					return
				end
				wraith.commands.run("background")
			end),
			refresh = function(ctx)
				take(ctx)
				read()
				draw()
			end,
			close = function()
				api.close()
			end,
		}
		for action, key in pairs(keys) do
			if key then
				wraith.buffers.set_keymap(buffer, "buffer.normal", key, actions[action], action .. " a job")
			end
		end
	end

	-- jobs takes what runs from the host's event, the one a turn waits on first, then the oldest.
	function api.jobs(ctx)
		take(ctx)
		running = {}
		for _, job in ipairs(ctx.data.items or {}) do
			if job.running and type(job.label) == "string" then
				running[#running + 1] = job
			end
		end
		table.sort(running, function(left, right)
			if left.waiting ~= right.waiting then
				return left.waiting == true
			end
			if left.started_ms ~= right.started_ms then
				return left.started_ms < right.started_ms
			end
			return left.id < right.id
		end)
		if shown() then
			read()
			draw()
		end
	end

	-- open shows the page in the middle of the screen and keeps it current while it is there.
	function api.open(ctx)
		take(ctx)
		if buffer and not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
		end
		if not buffer then
			buffer = wraith.buffers.create({ name = "jobs", lines = { "jobs" } })
			bind()
		end
		draw()
		if shown() then
			wraith.windows.focus(window)
			read()
			return
		end
		local place = { position = "right", focus = true, title = "jobs" }
		if wraith.capabilities.window_center then
			place.kind, place.position, place.width, place.height = "float", "center", width, height
		end
		window = wraith.windows.open(buffer, place)
		if not timer then
			timer = wraith.timer.start(1000, function(tick)
				-- a page closed by the user or by a shell that opened over it stops counting.
				if not shown() then
					window = nil
					rest()
					return
				end
				take(tick)
				draw()
			end, { repeat_ms = 1000 })
		end
		-- what ended is asked for last: the window is there before the answer is.
		read()
	end

	-- toggle opens the page, or closes it when it is the one open.
	function api.toggle(ctx)
		if shown() then
			api.close()
		else
			api.open(ctx)
		end
	end

	return api
end

return M
