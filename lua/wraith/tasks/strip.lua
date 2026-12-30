local rows = require("wraith.tasks.rows")

local M = {}

-- what the strip does unless it is told otherwise: up to six rows between the conversation and the prompt,
-- commands and agents alike, each with its time.
local options = {
	position = "prompt",
	rows = 6,
	width = 36,
	name_width = 64,
	commands = true,
	background = false,
	agents = true,
	elapsed = true,
	hints = true,
	tasks = true,
	marks = { waiting = "●", running = "○", task = "▸" },
}

local slots = { prompt = "activity", sidebar = "sidebar", header = "header", footer = "footer" }

local accent = { foreground = "accent" }
local muted = { foreground = "muted" }
local strong = { bold = true }
local warn = { foreground = "warn" }

local state =
	{ jobs = {}, commands = {}, agents = {}, hidden = 0, tips = true, region = nil, timer = nil, session = nil }

-- what the task list of a conversation comes to in one line; init hands it over when the list is kept.
local summary = function() end
local page_key = function() end
local jobs = true

-- task builds the line that stands for the task list of the conversation on screen: the item being worked on
-- and how many are done of all. there is none while the list has nothing left to do.
local function task(width)
	if not options.tasks or not state.session then
		return nil
	end
	local text, done, all, active = summary(state.session)
	if not text then
		return nil
	end
	local parts = {
		{ options.marks.task .. " ", accent },
		{ active and "" or "next: ", muted },
		{ rows.cut(text, width), active and strong or nil },
		{ " · " .. done .. "/" .. all, muted },
	}
	if state.tips and page_key() then
		parts[#parts + 1] = { " · " .. page_key(), muted }
	end
	return parts
end

-- background_key is the key that hands a waited command to the background, as the user configured it.
local function background_key()
	local found, key = pcall(wraith.config.get, "keys.job_background")
	if found and type(key) == "string" and key ~= "" then
		return key
	end
	return "ctrl+b"
end

-- frame builds the rows of the strip and the spans that colour them.
local function frame(now)
	local lines, spans = {}, {}
	local function add(parts)
		local column, text = 0, ""
		for _, part in ipairs(parts) do
			local width = rows.runes(part[1])
			if part[2] and width > 0 then
				spans[#spans + 1] = {
					start = { line = #lines, column = column },
					["end"] = { line = #lines, column = column + width },
					style = part[2],
				}
			end
			column, text = column + width, text .. part[1]
		end
		lines[#lines + 1] = text
	end

	if options.position == "header" or options.position == "footer" then
		local parts, shown = task(28) or {}, 0
		if #parts > 0 and #state.jobs > 0 then
			parts[#parts + 1] = { "  │  ", muted }
		end
		for _, job in ipairs(state.jobs) do
			if shown == 3 then
				break
			end
			if shown > 0 then
				parts[#parts + 1] = { "  │  ", muted }
			end
			parts[#parts + 1] = {
				(job.waiting and options.marks.waiting or options.marks.running) .. " ",
				job.waiting and accent or muted,
			}
			parts[#parts + 1] = { rows.cut(job.label, math.min(options.name_width, 28)), job.waiting and strong or nil }
			if options.elapsed then
				parts[#parts + 1] = { " " .. rows.elapsed(math.max(0, now - math.floor(job.started_ms / 1000))), muted }
			end
			shown = shown + 1
		end
		if #state.jobs + state.hidden > shown then
			parts[#parts + 1] = { "  +" .. (#state.jobs + state.hidden - shown), muted }
		end
		if #parts > 0 then
			add(parts)
		end
		return lines, spans
	end

	local most, name_width = options.rows, options.name_width
	local narrow = options.position == "sidebar"
	if narrow then
		most, name_width = 40, math.max(8, options.width - 12)
	end
	-- a strip of one row is the running job's while one runs.
	local listed = (most > 1 or #state.jobs + state.hidden == 0) and task(name_width)
	if listed then
		add(listed)
	end
	local left = #state.jobs
	for _, job in ipairs(state.jobs) do
		local titled = job.command ~= nil and job.command ~= job.label and not narrow
		local need = job.waiting and titled and 2 or 1
		if #lines + need + (left > 1 and 1 or 0) > most then
			break
		end
		local name = rows.cut(job.label, name_width)
		if job.command ~= nil and not titled then
			name = "$ " .. name
		end
		local time = options.elapsed and " · " .. rows.elapsed(math.max(0, now - math.floor(job.started_ms / 1000)))
			or ""
		if job.waiting then
			add({
				{ options.marks.waiting .. " ", accent },
				{ name, strong },
				{ time, muted },
				{
					state.tips and not narrow and " · " .. background_key() .. " to run in background" or "",
					muted,
				},
			})
			if titled then
				add({ { "└ $ " .. job.command, muted } })
			end
		else
			add({
				{ options.marks.running .. " ", muted },
				{ name },
				{ time, muted },
				{ job.asks and " · asks you" or "", warn },
			})
		end
		left = left - 1
	end
	if left > 0 then
		add({ { "… " .. left .. " more running" .. (state.tips and jobs and " · /jobs" or ""), muted } })
	end
	if state.hidden > 0 and #lines < most then
		local said = state.hidden == 1 and "1 command in background" or state.hidden .. " commands in background"
		add({ { options.marks.running .. " ", muted }, { said .. (state.tips and jobs and " · /jobs" or ""), muted } })
	end
	return lines, spans
end

-- draw shows the strip while something runs or a task is left to do, and gives its rows back to the
-- conversation when neither is so. a region the host took back, as a reload does, is drawn anew.
-- the clock runs only while there is a time to count.
local function draw()
	local counting = #state.jobs + state.hidden > 0
	if not counting and state.timer then
		pcall(wraith.resource.cancel, state.timer)
		pcall(wraith.resource.release, state.timer)
		state.timer = nil
	end
	local lines, spans = frame(os.time())
	if #lines == 0 then
		if state.region then
			pcall(wraith.regions.delete, state.region)
			state.region = nil
		end
		return
	end
	if state.region and not pcall(wraith.regions.set, state.region, { lines = lines, spans = spans }) then
		state.region = nil
	end
	if not state.region then
		local region = { slot = slots[options.position], lines = lines, spans = spans }
		if options.position == "sidebar" then
			region.width = options.width
		end
		state.region = wraith.regions.create(region)
	end
	if counting and not state.timer then
		state.timer = wraith.timer.start(1000, function()
			if state.timer and #state.jobs + state.hidden > 0 then
				draw()
			end
		end, { repeat_ms = 1000 })
	end
end

-- running keeps the jobs of the conversation on screen that still run.
local function running(data)
	local found = {}
	state.hidden = 0
	for _, job in ipairs(data.items or {}) do
		if job.running and job.session == data.session and type(job.label) == "string" then
			local wanted = options.commands
			if not job.waiting then
				wanted = options.background == "rows"
				if options.background == "count" then
					state.hidden = state.hidden + 1
				end
			end
			if wanted then
				found[#found + 1] = job
			end
		end
	end
	return found
end

-- beside keeps the conversations that work for the one on screen.
local function beside(data)
	local found = {}
	for _, item in ipairs(options.agents and data.items or {}) do
		if item.parent == data.session and item.state ~= "resting" and item.started_ms then
			found[#found + 1] = {
				id = item.id,
				label = "agent · " .. (item.label ~= "" and item.label or item.title),
				started_ms = item.started_ms,
				asks = item.state == "asking",
			}
		end
	end
	return found
end

-- join lists what runs: what a turn waits on first, then the oldest.
local function join()
	local found = {}
	for _, list in ipairs({ state.commands, state.agents }) do
		for _, job in ipairs(list) do
			found[#found + 1] = job
		end
	end
	table.sort(found, function(left, right)
		if (left.waiting == true) ~= (right.waiting == true) then
			return left.waiting == true
		end
		if left.started_ms ~= right.started_ms then
			return left.started_ms < right.started_ms
		end
		return left.id < right.id
	end)
	state.jobs = found
end

-- configure takes the user's choices over the defaults and refuses what the strip cannot do.
local function configure(given)
	if given == nil or given == true then
		return
	end
	assert(type(given) == "table", "tasks strip options are a table")
	for name, value in pairs(given) do
		assert(options[name] ~= nil, "unknown tasks strip option: " .. tostring(name))
		if name == "position" then
			assert(slots[value], "tasks strip position is prompt, sidebar, header or footer")
		elseif name == "rows" then
			assert(
				type(value) == "number" and value >= 1 and value <= 6 and value % 1 == 0,
				"tasks strip rows is 1 to 6"
			)
		elseif name == "width" then
			assert(
				type(value) == "number" and value >= 20 and value <= 120 and value % 1 == 0,
				"tasks strip width is 20 to 120"
			)
		elseif name == "name_width" then
			assert(
				type(value) == "number" and value >= 8 and value <= 200 and value % 1 == 0,
				"tasks strip name_width is 8 to 200"
			)
		elseif name == "marks" then
			assert(type(value) == "table", "tasks strip marks is a table")
			for mark, text in pairs(value) do
				assert(options.marks[mark] ~= nil, "unknown tasks strip mark: " .. tostring(mark))
				assert(
					type(text) == "string" and #text > 0 and #text <= 16 and not text:find("%c"),
					"a tasks strip mark is a short text"
				)
			end
		elseif name == "tasks" then
			assert(type(value) == "boolean", "tasks strip tasks is true or false")
		elseif name == "hints" then
			assert(value == true or value == false or value == "tips", 'tasks strip hints is true, false or "tips"')
		elseif name == "background" then
			assert(
				value == "count" or value == "rows" or value == false,
				'tasks strip background is "count", "rows" or false'
			)
		else
			assert(type(value) == "boolean", "tasks strip " .. name .. " is true or false")
		end
	end
	for name, value in pairs(given) do
		if name == "marks" then
			for mark, text in pairs(value) do
				options.marks[mark] = text
			end
		else
			options[name] = value
		end
	end
end

-- redraw draws the strip anew when the task list of the conversation on screen has changed.
function M.redraw(session)
	if session == state.session then
		draw()
	end
end

-- setup draws the running commands and agents of the conversation on screen, above the prompt unless told
-- otherwise, under the line of its task list. tasks is what that line reads the list with, and key says which
-- key opens the list, named beside it for a user who wants keys named. listed says whether there is a page of jobs.
function M.setup(given, tasks, key, listed)
	configure(given)
	summary, page_key, jobs = tasks or summary, key, listed
	local function took(ctx)
		local status = ctx.status
		state.tips = options.hints == true or options.hints == "tips" and (not status or status.tips ~= false)
		if status and status.session then
			state.session = status.session
		end
	end
	wraith.events.on("jobs_changed", function(ctx)
		took(ctx)
		state.session = ctx.data.session or state.session
		state.commands = running(ctx.data)
		join()
		draw()
	end)
	wraith.events.on("conversations_changed", function(ctx)
		took(ctx)
		state.agents = beside(ctx.data)
		join()
		draw()
	end)
	for _, event in ipairs({ "ready", "session_changed" }) do
		wraith.events.on(event, function(ctx)
			took(ctx)
			draw()
		end)
	end
end

return M
