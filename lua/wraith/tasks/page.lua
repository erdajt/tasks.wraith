local spoken = require("wraith.tasks.keys").spoken
local rows = require("wraith.tasks.rows")

local M = {}

-- new builds the page of jobs: one floating window that lists what runs and what ended, and acts on a row.
function M.new(options, output)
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
	local known = ""
	local at, api = {}, {}

	local function shown()
		return window ~= nil and pcall(wraith.windows.get, window)
	end

	-- selected returns the job of the row under the cursor.
	local function selected(ctx)
		if not buffer or not ctx.input then
			return
		end
		return at[rows.under(buffer, ctx.input.cursor)]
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
			name = rows.first(name, width - 34)
			lines[#lines + 1] = mark .. " " .. name .. "  " .. said
			at[#lines] = job
			paint(#lines - 1, 0, 1, { foreground = colour })
			paint(#lines - 1, 2, 2 + rows.runes(name), { bold = job.running == true })
			paint(#lines - 1, 4 + rows.runes(name), 4 + rows.runes(name) + rows.runes(said), { foreground = "muted" })
		end

		local now = os.time()
		for _, job in ipairs(running) do
			local said = "running " .. rows.elapsed(math.max(0, now - math.floor(job.started_ms / 1000)))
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
			paint(0, 0, rows.runes(lines[1]), { foreground = "muted" })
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
				local key = keys[action] and spoken(keys[action])
				if key then
					local label = key .. " " .. action .. "  "
					paint(
						#lines,
						column,
						column + rows.runes(key),
						{ foreground = action == "close" and "hint_quit" or "accent" }
					)
					hints, column = hints .. label, column + rows.runes(label)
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
		local query
		query = wraith.jobs.list({ limit = 50 }, function(result)
			if not result.data.ok then
				wraith.notify("jobs: " .. result.data.error.message)
				return
			end
			wraith.workspace.cancel(query)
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

	-- take keeps whether the user wants keys named, which every callback says.
	local function take(ctx)
		local status = ctx and ctx.status
		if not status then
			return
		end
		tips = hints == true or hints == "tips" and status.tips ~= false
	end

	-- conversations keeps the names of those beside the user's own, whose jobs are listed too.
	function api.conversations(ctx)
		names = {}
		for _, item in ipairs(ctx.data.items or {}) do
			if item.parent and item.parent ~= "" then
				names[item.id] = item.label ~= "" and item.label or item.title
			end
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
				output.open(job.id, how)
			end
		end
		local actions = {
			output = on("output", open(nil)),
			follow = on("follow", open("follow")),
			editor = on("editor", open("edit")),
			stop = on("stop", output.stop),
			background = on("background", function(job, ctx)
				if not job.waiting then
					wraith.notify("the assistant is not waiting for that job")
					return
				elseif job.session ~= ctx.status.session then
					wraith.notify("an agent waits for that job: open its conversation first")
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
		local about = {
			output = "open the output of a job",
			follow = "follow the output of a job",
			editor = "open the output of a job in your editor",
			stop = "stop a job",
			background = "let the assistant go on without a job",
			refresh = "read the jobs again",
			close = "close the page",
		}
		wraith.buffers.set_keymap(buffer, "buffer.normal", "<Esc>", actions.close, about.close)
		for action, key in pairs(keys) do
			if key then
				wraith.buffers.set_keymap(buffer, "buffer.normal", key, actions[action], about[action])
			end
		end
	end

	-- jobs takes what runs from the host's event, the one a turn waits on first, then the oldest. what ended is asked for
	-- again only when a job came, ended or went, or another conversation is the user's. one that was over before anybody
	-- was told of it is only named as gone.
	function api.jobs(ctx)
		take(ctx)
		local before, now = known, { tostring(ctx.data.session) }
		running = {}
		for _, job in ipairs(ctx.data.items or {}) do
			now[#now + 1] = job.id .. tostring(job.running)
			if job.running and type(job.label) == "string" then
				running[#running + 1] = job
			end
		end
		known = table.concat(now, " ")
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
			if known ~= before or #(ctx.data.removed or {}) > 0 then
				read()
			end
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
		window = wraith.windows.open(buffer, {
			kind = "float",
			position = "center",
			width = width,
			height = height,
			title = "jobs",
			focus = true,
		})
		if not timer then
			-- a page closed by the user or by a shell that opened over it stops counting.
			timer = wraith.timer.start(1000, function(tick)
				if not shown() then
					window = nil
					rest()
					return
				end
				take(tick)
				draw()
			end, { repeat_ms = 1000 })
		end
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
