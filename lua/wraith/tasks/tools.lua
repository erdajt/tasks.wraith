local M = {}

-- what a reply needs beside its lines: the lines that say which job it is and how much of its output this is.
local overhead = 320

local stoppers = {
	user = "the user",
	model = "the assistant",
	extension = "an extension",
	decline = "a declined request",
	quit = "wraith quitting",
}

local id = {
	type = "string",
	pattern = "^[a-f0-9]{6,24}$",
	description = "the job's id as a receipt, result or notification gave it; its first 8 characters are enough",
}

local limit = {
	type = "integer",
	minimum = 0,
	maximum = 200,
	description = "how many lines to return; 80 when omitted",
}

-- elapsed writes a running time the way a person would say it.
local function elapsed(ms)
	if ms < 1000 then
		return ms .. "ms"
	end
	local seconds = ms / 1000
	if seconds < 60 then
		return string.format("%.1fs", seconds)
	end
	if seconds < 3600 then
		return string.format("%dm%02ds", math.floor(seconds / 60), math.floor(seconds % 60))
	end
	return string.format("%dh%02dm", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

-- running reports whether a job has not ended yet.
local function running(record)
	return record.status == "running" or record.status == "starting"
end

-- outcome says how a job ended on one line, with an error the runner recorded on a line of its own.
local function outcome(record, ms)
	local text = "status: " .. record.status
	local who = stoppers[record.stopped]
	if who then
		text = text .. " (stopped by " .. who .. ")"
	end
	text = text .. " · exit " .. record.exit_code
	if ms and ms > 0 then
		text = text .. " · " .. elapsed(ms)
	end
	if record.error and record.error ~= "" then
		text = text .. "\nerror: " .. record.error
	end
	return text
end

-- name is what a job is called on a row: its label, short enough to leave room for what was read.
local function name(record)
	local label = record.label
	if type(label) ~= "string" or label == "" then
		return "job " .. record.id:sub(1, 8)
	end
	local characters = {}
	for character in label:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		characters[#characters + 1] = character
	end
	if #characters > 44 then
		return table.concat(characters, "", 1, 43) .. "…"
	end
	return label
end

-- head begins a reply with the job it is about and how the job stands.
local function head(record, ms)
	local text = "job: " .. name(record) .. "\nid: " .. record.id:sub(1, 8) .. "\n"
	if running(record) then
		text = text .. "status: running"
		if ms and ms > 0 then
			text = text .. " · " .. elapsed(ms)
		end
		return text
	end
	return text .. outcome(record, ms)
end

-- fit keeps the lines the conversation has room for and says where the next call starts.
local function fit(page, budget)
	local room, size, lines = math.max(64, budget - overhead), 0, {}
	local next = page.next
	for _, line in ipairs(page.lines or {}) do
		local text = line.text
		if #text + 12 > room then
			text = "[line too long to return]"
		end
		size = size + #text + 12
		if size > room then
			next = line.line
			break
		end
		lines[#lines + 1] = { line = line.line, text = text }
	end
	return lines, next
end

-- render writes a page of a job's output: which lines these are, then the lines. a read returns them as they
-- were written; a search numbers each one, because its lines are not consecutive.
local function render(record, page, search, budget)
	local stats = page.stats
	local so = running(record) and " so far" or ""
	local lines, next = fit(page, budget)
	local total = math.max(stats.last_line or 0, stats.retained_lines or 0)
	if #lines > 0 then
		-- a page from before the last line was recorded still never claims fewer lines than it shows.
		total = math.max(total, lines[#lines].line)
	end
	local text, summary = head(record, stats.elapsed_ms), nil
	local verb = search and "searched " or "read "
	if #lines == 0 and search then
		text = text .. string.format("\nno line matches in the %d lines of output%s", total, so)
		summary = verb .. name(record) .. " · no matching lines"
	elseif #lines == 0 and total == 0 then
		text = text .. "\noutput: none" .. so
		summary = verb .. name(record) .. " · no output" .. so
	elseif #lines == 0 then
		text = text .. string.format("\nno lines at this offset: the output has %d lines%s", total, so)
		summary = verb .. name(record) .. " · no lines at this offset"
	elseif search then
		text = text
			.. string.format(
				"\n%d matching lines in %d lines of output%s; each line below starts with its number:",
				stats.matched_lines,
				total,
				so
			)
		for _, line in ipairs(lines) do
			text = text .. "\n" .. line.line .. ": " .. line.text
		end
		summary = verb .. name(record) .. " · " .. stats.matched_lines .. " matching lines"
	else
		local held = "lines " .. lines[1].line .. "-" .. lines[#lines].line
		if #lines == 1 then
			held = "line " .. lines[1].line
		end
		text = text .. string.format("\n%s of %d%s:", held, total, so)
		for _, line in ipairs(lines) do
			text = text .. "\n" .. line.text
		end
		summary = verb .. name(record) .. " · " .. held .. " of " .. total
	end
	if next and next ~= 0 then
		text = text .. "\nmore follows: repeat the call with offset " .. next
	end
	if page.capture_truncated then
		text = text
			.. "\nthe capture kept only the start and the end of this output; lines between them were not stored"
	end
	if running(record) then
		summary = summary .. " · running"
	end
	return { text = text, summary = summary }
end

-- refused answers a call with why the host would not serve it.
local function refused(call, result)
	local message = "the job could not be reached"
	if type(result.error) == "table" and type(result.error.message) == "string" then
		message = result.error.message
	end
	wraith.invocation.fail(call, message)
end

-- read answers task_output and task_search: one page of a job's output, never output the user withheld.
local function read(ctx, search)
	local call, arguments = ctx.invocation.id, ctx.data.arguments
	local query = {
		id = arguments.id,
		session = ctx.data.session,
		from = arguments.offset or 0,
		limit = arguments.limit or 0,
	}
	if search then
		query.pattern = arguments.pattern
		query.regex = arguments.regex or false
		query.ignore_case = arguments.ignore_case or false
		query.before = arguments.before or 0
		query.after = arguments.after or 0
	end
	local function serve(from)
		query.from = from
		wraith.jobs.output(query, function(done)
			local result = done.data
			if not result.ok then
				return refused(call, result)
			end
			local record = result.result.record
			if not record.share_output or record.output_hidden then
				return wraith.invocation.fail(call, "output withheld by user")
			end
			wraith.invocation.finish(call, render(record, result.result.page, search, ctx.data.budget))
		end)
	end
	if query.from >= 0 then
		return serve(query.from)
	end
	-- a negative offset counts back from the end, which is known only once the output has been read.
	wraith.jobs.output({ id = query.id, session = query.session, limit = 1 }, function(done)
		local result = done.data
		if not result.ok then
			return refused(call, result)
		end
		local last = result.result.page.stats.last_line or 0
		serve(math.max(1, last + 1 + query.from))
	end)
end

-- stop answers task_stop once the job has ended, so the reply says how.
local function stop(ctx)
	local call = ctx.invocation.id
	wraith.jobs.stop({ id = ctx.data.arguments.id, session = ctx.data.session }, function(done)
		local result = done.data
		if not result.ok then
			return refused(call, result)
		end
		local record, text, summary = result.result.record, nil, nil
		if not result.result.stopped then
			text = "this job was not running, so nothing was stopped\n" .. head(record)
			summary = name(record) .. " · was not running"
		elseif running(record) then
			text = "asked to stop; the job has not ended yet, and its notification says how it ends\n" .. head(record)
			summary = "stopping " .. name(record)
		else
			text = "stopped\n" .. head(record)
			summary = "stopped " .. name(record)
		end
		wraith.invocation.finish(call, { text = text, summary = summary })
	end)
end

-- setup registers the three tools that act on a job of the conversation that calls them.
function M.setup()
	wraith.tools.register("task_output", {
		description = "Read lines of a job's output by the job's id, whether the job still runs or has finished. "
			.. "Use it for the lines a result or notification says are not shown, or to look at what a background "
			.. "job has written so far. offset is a one-based line number, line 1 when omitted; a negative offset "
			.. "counts back from the last line, so -20 reads the last 20 lines. The reply says which lines it "
			.. "holds and, when more follows, the offset to ask for next. Reading a running job does not make it "
			.. "finish sooner and its notification arrives by itself, so never read in a loop to wait. Output the "
			.. "user withheld cannot be read. The id may also be the conversation id of an agent you started.",
		inline = true,
		parameters = {
			type = "object",
			additionalProperties = false,
			required = { "id" },
			properties = {
				id = id,
				offset = {
					type = "integer",
					minimum = -200,
					description = "one-based line number to start at; negative counts back from the last line",
				},
				limit = limit,
			},
		},
		run = function(ctx)
			read(ctx, false)
		end,
	})
	wraith.tools.register("task_search", {
		description = "Search a job's output for text and get the matching lines, each with its line number. "
			.. "pattern is literal text unless regex is true. before and after add 0-10 lines of context around "
			.. "each match; offset and limit page through the output as in task_output. Prefer it to reading a "
			.. "long output page by page. Private values appear as wraith::NAME references, and a pattern may "
			.. "use them.",
		inline = true,
		parameters = {
			type = "object",
			additionalProperties = false,
			required = { "id", "pattern" },
			properties = {
				id = id,
				pattern = { type = "string", minLength = 1, maxLength = 4096 },
				regex = { type = "boolean" },
				ignore_case = { type = "boolean" },
				before = { type = "integer", minimum = 0, maximum = 10 },
				after = { type = "integer", minimum = 0, maximum = 10 },
				offset = { type = "integer", minimum = 0, description = "one-based line number to start at" },
				limit = limit,
			},
		},
		run = function(ctx)
			read(ctx, true)
		end,
	})
	wraith.tools.register("task_stop", {
		description = "Stop a running job of this conversation by its id: a background command, or an agent "
			.. "you started. The reply says how the job ended. A job whose output the user withheld can still "
			.. "be stopped.",
		inline = true,
		parameters = {
			type = "object",
			additionalProperties = false,
			required = { "id" },
			properties = { id = id },
		},
		run = stop,
	})
end

return M
