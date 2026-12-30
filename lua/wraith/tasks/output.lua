local keys = require("wraith.tasks.keys")
local rows = require("wraith.tasks.rows")

local M = {}

-- new builds the view of one job's output: a window whose text wraith keeps the same as what the job prints. use gives
-- the key a setting names.
function M.new(options, use)
	for name in pairs(options) do
		assert(
			name == "width"
				or name == "height"
				or name == "follow"
				or name == "editor"
				or name == "stop"
				or name == "share"
				or name == "hints",
			"unknown tasks output option: " .. tostring(name)
		)
	end
	local hints = options.hints == nil or options.hints
	assert(hints == true or hints == false or hints == "tips", 'tasks output hints is true, false or "tips"')
	local width, height = options.width or 88, options.height or 20
	assert(type(width) == "number" and width >= 50 and width <= 200, "tasks output width is 50 to 200")
	assert(type(height) == "number" and height >= 8 and height <= 60, "tasks output height is 8 to 60")

	local view
	local api = {}

	local function shown()
		return view ~= nil and view.window ~= nil and pcall(wraith.windows.get, view.window)
	end

	local function running(job)
		return job.status == "running" or job.status == "starting"
	end
	api.running = running

	-- head is what stands over the output: the command, where it ran and how it stands.
	local function head(job)
		local lines = rows.plain("$ " .. job.command)
		local status = "status: " .. tostring(job.status)
		if not running(job) then
			status = status .. " · exit: " .. tostring(job.exit_code)
		end
		local about = "\ndirectory: " .. job.directory .. "\n" .. status .. "\n"
		if (job.error or "") ~= "" then
			about = about .. job.error .. "\n"
		end
		for _, line in ipairs(rows.plain(about)) do
			lines[#lines + 1] = line
		end
		return lines
	end

	-- given reports whether the conversation on screen has the output of a job already.
	local function given(job, status)
		return view.given or job.share_output and not job.output_hidden and job.session == status.session
	end

	-- title names the keys that do something with the job as it stands.
	local function title(job, status)
		local parts = { "output" }
		local function key(name, does)
			if use(name) then
				parts[#parts + 1] = keys.spoken(use(name)) .. " " .. does
			end
		end
		if hints == true or hints == "tips" and status.tips ~= false then
			key("follow_key", "follow")
			key("editor_key", "editor")
			if running(job) then
				key("stop_key", "stop")
			elseif not given(job, status) then
				key("share_key", "share")
			end
			parts[#parts + 1] = "q close"
		end
		return table.concat(parts, " · ")
	end

	-- read asks for a job, whichever conversation it is of.
	function api.read(id, done)
		wraith.jobs.get({ id = id, all = true }, function(got)
			if got.data.ok then
				done(got.data.result, got.status)
			else
				wraith.notify(got.data.error.message)
			end
		end)
	end

	function api.close()
		if shown() then
			wraith.windows.close(view.window)
		end
		if view and pcall(wraith.buffers.get, view.buffer) then
			wraith.buffers.delete(view.buffer)
		end
		view = nil
	end

	-- edit opens everything that is kept of an output in the user's editor.
	local function edit(buffer, done)
		wraith.editor.open({ buffer = buffer }, function(closed)
			if not closed.data.ok then
				wraith.notify(closed.data.error.message)
			end
			if done then
				done()
			end
		end)
	end

	-- stop ends a job, which the page of jobs does as well.
	function api.stop(job)
		if not running(job) then
			wraith.notify("that job has ended")
			return
		end
		wraith.jobs.stop({ id = job.id, session = job.session, asked = true }, function(result)
			if not result.data.ok then
				wraith.notify("stop: " .. tostring(result.data.error.message))
			end
		end)
	end

	-- refresh brings the head and the title up to the job.
	local function refresh()
		local seen = view
		api.read(seen.job.id, function(job, status)
			if view ~= seen or not shown() then
				return
			end
			view.job = job
			wraith.buffers.set_lines(view.buffer, 0, -1, head(job))
			wraith.windows.configure(view.window, { title = title(job, status) })
		end)
	end

	local function share()
		local seen = view
		wraith.jobs.share({ id = view.job.id }, function(shared)
			if not shared.data.ok then
				wraith.notify(shared.data.error.message)
				return
			end
			if shared.data.result.status == "known" then
				wraith.notify("the assistant has this output already")
			end
			if view == seen and shown() then
				view.given = true
				wraith.windows.configure(view.window, { title = title(view.job, shared.status) })
			end
		end)
	end

	local function follow()
		local follows = not wraith.windows.get(view.window).follow
		wraith.windows.configure(view.window, { follow = follows })
		wraith.notify(follows and "following the output" or "the output stays where you read it")
	end

	-- show puts the output of a job on the screen in place of the one before.
	local function show(job, status, follows)
		api.close()
		view = { job = job, buffer = wraith.buffers.create({ name = "output", job = job.id, lines = head(job) }) }
		local function map(key, act, about)
			if key then
				wraith.buffers.set_keymap(view.buffer, "buffer.normal", key, act, about)
			end
		end
		map(use("follow_key"), follow, "follow the output, or stay where you are")
		map(use("editor_key"), function()
			edit(view.buffer)
		end, "open the output in your editor")
		map(use("stop_key"), function()
			api.stop(view.job)
		end, "stop the job")
		map(use("share_key"), share, "share the output with the assistant")
		map("r", refresh, "read the state of the job again")
		for _, key in ipairs({ "q", "i", "<Esc>" }) do
			map(key, api.close, "close the output")
		end
		view.window = wraith.windows.open(view.buffer, {
			kind = "float",
			position = "center",
			width = width,
			height = height,
			title = title(job, status),
			focus = true,
			follow = follows,
		})
	end

	-- open shows the output of the job with this id: to read, to follow as it is written, or in the editor.
	function api.open(id, how)
		api.read(id, function(job, status)
			if how ~= "edit" then
				show(job, status, how == "follow")
				return
			end
			local buffer = wraith.buffers.create({ name = "output", job = job.id, lines = head(job) })
			edit(buffer, function()
				wraith.buffers.delete(buffer)
			end)
		end)
	end

	-- jobs notices when the job on screen has ended.
	function api.jobs(items)
		if not shown() or not running(view.job) then
			return
		end
		for _, job in ipairs(items) do
			if job.id == view.job.id and job.running then
				return
			end
		end
		refresh()
	end

	return api
end

return M
