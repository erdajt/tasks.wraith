local M = {}

-- the strip never takes more rows than this from the conversation.
local rows = 6

-- a name longer than this is cut, so the time beside it stays on screen.
local name_width = 64

local accent = { foreground = "accent" }
local muted = { foreground = "muted" }
local strong = { bold = true }

local state = { jobs = {}, region = nil, timer = nil }

-- characters splits text into its characters: spans are placed by character, not by byte.
local function characters(text)
	local found = {}
	for character in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		found[#found + 1] = character
	end
	return found
end

-- cut shortens text to a number of characters.
local function cut(text, limit)
	local found = characters(text)
	if #found <= limit then
		return text
	end
	return table.concat(found, "", 1, limit - 1) .. "…"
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
			local width = #characters(part[1])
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

	local left = #state.jobs
	for _, job in ipairs(state.jobs) do
		-- a command the assistant gave a title has the command itself on a row of its own while the turn waits on it.
		local titled = job.command ~= nil and job.command ~= job.label
		local need = job.waiting and titled and 2 or 1
		-- one row is kept for the count of the jobs that do not fit.
		if #lines + need + (left > 1 and 1 or 0) > rows then
			break
		end
		local name = cut(job.label, name_width)
		if job.command ~= nil and not titled then
			name = "$ " .. name
		end
		local time = " · " .. elapsed(math.max(0, now - math.floor(job.started_ms / 1000)))
		if job.waiting then
			add({
				{ "● ", accent },
				{ name, strong },
				{ time, muted },
				{ " · " .. background_key() .. " to run in background", muted },
			})
			if titled then
				add({ { "└ $ " .. job.command, muted } })
			end
		else
			add({ { "○ ", muted }, { name }, { time, muted } })
		end
		left = left - 1
	end
	if left > 0 then
		add({ { "… " .. left .. " more running · /jobs", muted } })
	end
	return lines, spans
end

-- draw shows the strip while something runs and gives its rows back to the conversation when nothing does.
local function draw()
	if #state.jobs == 0 then
		if state.region then
			pcall(wraith.regions.delete, state.region)
			state.region = nil
		end
		if state.timer then
			pcall(wraith.resource.cancel, state.timer)
			pcall(wraith.resource.release, state.timer)
			state.timer = nil
		end
		return
	end
	local lines, spans = frame(os.time())
	-- a region the host took back, as a reload does, is drawn anew.
	if state.region and not pcall(wraith.regions.set, state.region, { lines = lines, spans = spans }) then
		state.region = nil
	end
	if not state.region then
		state.region = wraith.regions.create({ slot = "activity", lines = lines, spans = spans })
	end
	if not state.timer then
		-- the clock runs only while there is a time to count.
		state.timer = wraith.timer.start(1000, function()
			if state.timer and #state.jobs > 0 then
				draw()
			end
		end, { repeat_ms = 1000 })
	end
end

-- running keeps the jobs of the conversation on screen that still run: the one a turn waits on first, then the oldest.
local function running(data)
	local found = {}
	for _, job in ipairs(data.items or {}) do
		if job.running and job.session == data.session and type(job.label) == "string" then
			found[#found + 1] = job
		end
	end
	table.sort(found, function(left, right)
		if left.waiting ~= right.waiting then
			return left.waiting == true
		end
		if left.started_ms ~= right.started_ms then
			return left.started_ms < right.started_ms
		end
		return left.id < right.id
	end)
	return found
end

-- setup draws the running commands and agents of the conversation on screen above the prompt.
function M.setup()
	assert(
		wraith.capabilities.activity_region and wraith.capabilities.job_event_labels,
		"tasks needs a wraith that offers the activity region and names jobs in its events"
	)
	wraith.events.on("jobs_changed", function(ctx)
		state.jobs = running(ctx.data)
		draw()
	end)
end

return M
