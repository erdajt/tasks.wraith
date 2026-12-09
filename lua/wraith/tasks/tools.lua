local M = {}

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
	minimum = 1,
	maximum = 200,
	description = "how many lines to return; 80 when omitted",
}

-- clip shortens text to a number of characters without splitting one.
local function clip(text, most)
	local characters = {}
	for character in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		characters[#characters + 1] = character
		if #characters > most then
			return table.concat(characters, "", 1, most - 1) .. "…"
		end
	end
	return text
end

-- count writes a number with its noun, singular for one.
local function count(number, noun)
	if number == 1 then
		return "1 " .. noun
	end
	return number .. " " .. noun .. "s"
end

-- elapsed writes a running time the way a person would say it.
local function elapsed(ms)
	if ms < 1000 then
		return ms .. "ms"
	end
	local seconds = ms / 1000
	if seconds < 60 then
		return string.format("%.1fs", math.floor(seconds * 10) / 10)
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
		text = text .. "\nerror: " .. clip(record.error:gsub("%s+", " "), 240)
	end
	return text
end

-- name is what a job is called on a row: its label, short enough to leave room for what was read.
-- the host hands a tool the label with private values already written as references, so a cut cannot split one.
local function name(record)
	local label = record.label
	if type(label) ~= "string" or label == "" then
		return "job " .. record.id:sub(1, 8)
	end
	return clip(label, 44)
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

-- the longest the lines a reply writes about its output can get, beside the head and the output itself.
local account = 360

-- fit keeps the lines the reply has room for and says where the next call starts. numbered says whether each
-- line is written with its number. a line that no reply of this size can hold is named and passed over, so the
-- next call still moves on.
local function fit(page, room, numbered)
	local size, lines, following = 0, {}, page.next
	for _, line in ipairs(page.lines or {}) do
		local text = line.text
		local prefix = numbered and #tostring(line.line) + 2 or 0
		if prefix + #text + 1 > room then
			text = "[this line is left out: its " .. #text .. " bytes are more than one reply can hold here]"
		end
		size = size + prefix + #text + 1
		if size > room and #lines > 0 then
			following = line.line
			break
		end
		lines[#lines + 1] = { line = line.line, text = text }
	end
	return lines, following
end

-- render writes a page of a job's output. everything the tool itself says comes first, in the lines up to the
-- colon, and the output follows to the end of the reply, so no line of output can pass for the tool's words.
-- from is the line a search started at, and context says whether it asked for lines around each match.
local function render(record, page, search, budget, from, context)
	local stats = page.stats
	local so = running(record) and " so far" or ""
	local top = head(record, stats.elapsed_ms)
	local gap = page.capture_truncated
	-- lines that follow one another are written as they are; a search, or a read across lines the capture did
	-- not keep, writes each line with its number.
	local all = page.lines or {}
	local numbered = search or not (#all > 0 and all[#all].line - all[1].line + 1 == #all)
	local verb = search and "searched " or "read "

	-- compose writes the reply for a given room for output, and reports how long its own words came to.
	local function compose(room)
		local lines, following = fit(page, room, numbered)
		local total = math.max(stats.last_line or 0, stats.retained_lines or 0)
		local stored = stats.retained_lines or total
		if #lines > 0 then
			-- a page from before the last line was recorded still never claims fewer lines than it shows.
			total = math.max(total, lines[#lines].line)
		end
		local searched = count(total, "line") .. " of output" .. so
		if gap and stored < total then
			searched = "the " .. count(stored, "stored line") .. " of " .. total .. so
		end
		local text, summary
		if #lines == 0 and total == 0 and (stats.observed_bytes or 0) > 0 and running(record) then
			text = "output: no complete line yet; "
				.. count(stats.observed_bytes, "byte")
				.. " written without a line end, as a prompt or a progress bar does"
			summary = verb .. name(record) .. " · no complete line yet"
		elseif #lines == 0 and search and (stats.matched_lines or 0) > 0 then
			text = "no line matches at or after line "
				.. from
				.. "; "
				.. count(stats.matched_lines, "line")
				.. (stats.matched_lines == 1 and " matches" or " match")
				.. " before it in "
				.. searched
			summary = verb .. name(record) .. " · no matching lines from line " .. from
		elseif #lines == 0 and search then
			text = "no line matches in " .. searched
			summary = verb .. name(record) .. " · no matching lines"
		elseif #lines == 0 and total == 0 then
			text = "output: none" .. so
			summary = verb .. name(record) .. " · no output" .. so
		elseif #lines == 0 then
			text = "no lines at this offset: the output has " .. count(total, "line") .. so
			summary = verb .. name(record) .. " · no lines at this offset"
		elseif search then
			text = count(stats.matched_lines, "matching line") .. " in " .. searched
			summary = verb .. name(record) .. " · " .. count(stats.matched_lines, "matching line")
		else
			local held = "lines " .. lines[1].line .. "-" .. lines[#lines].line
			if #lines == 1 then
				held = "line " .. lines[1].line
			elseif numbered then
				held = #lines .. " lines between line " .. lines[1].line .. " and line " .. lines[#lines].line
			end
			text = held .. " of " .. total .. so
			summary = verb .. name(record) .. " · " .. held .. " of " .. total
		end
		if following and following ~= 0 then
			text = text .. "; more follows: repeat the call with offset " .. following
		end
		if gap then
			text = text
				.. "\nthe capture kept only the start and the end of this output; the lines between them were not stored"
		end
		if #lines > 0 then
			if numbered then
				text = text .. "\neach line below starts with its number"
				if context then
					text = text .. ", lines of context included"
				end
			end
			text = text .. ":"
		end
		local said = #text
		for _, line in ipairs(lines) do
			text = text .. "\n" .. (numbered and line.line .. ": " or "") .. line.text
		end
		if running(record) then
			summary = summary .. " · running"
		end
		return text, summary, said
	end

	-- the first pass leaves the most its own words can take; the second gives the output what they left over.
	local text, summary, said = compose(budget - #top - account)
	if said + 48 < account then
		text, summary = compose(budget - #top - said - 48)
	end
	return { text = top .. "\n" .. text, summary = summary }
end

-- refused answers a call with why the host would not serve it.
local function refused(call, result)
	local message = "the job could not be reached"
	if type(result.error) == "table" and type(result.error.message) == "string" then
		message = result.error.message
	end
	wraith.invocation.fail(call, message)
end

-- ask makes a host query and answers the call with the reason if the host will not take it.
local function ask(call, query, options, done)
	local ok, problem = pcall(query, options, done)
	if not ok then
		wraith.invocation.fail(call, (tostring(problem):gsub("^.-:%d+: ", "")))
	end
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
		ask(call, wraith.jobs.output, query, function(done)
			local result = done.data
			if not result.ok then
				return refused(call, result)
			end
			local record = result.result.record
			-- the host refuses withheld output to a tool; this is the same rule, kept where the reply is written.
			if not record.share_output or record.output_hidden then
				return wraith.invocation.fail(call, "output withheld by user")
			end
			wraith.invocation.finish(
				call,
				render(
					record,
					result.result.page,
					search,
					ctx.data.budget,
					math.max(1, from),
					search and (query.before > 0 or query.after > 0)
				)
			)
		end)
	end
	if query.from >= 0 then
		return serve(query.from)
	end
	-- a negative offset counts back from the end, which is known only once the output has been read.
	ask(call, wraith.jobs.output, { id = query.id, session = query.session, limit = 1 }, function(done)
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
	ask(call, wraith.jobs.stop, { id = ctx.data.arguments.id, session = ctx.data.session }, function(done)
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
		elseif record.status ~= "cancelled" then
			-- the stop was asked for, but the job got to its own end first.
			text = "asked to stop, but the job ended by itself first\n" .. head(record)
			summary = name(record) .. " · ended by itself"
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
			.. "user withheld cannot be read. An agent you started can also be named by the session id its "
			.. "report gives.",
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
			.. "pattern is literal text unless regex is true; a regex uses RE2 syntax, without lookaround or "
			.. "backreferences. before and after add 0-10 lines of context around each match. offset starts "
			.. "the search at that line number and limit caps the lines returned; the reply gives the offset to "
			.. "ask for when more follows. Prefer it to reading a long output page by page. Private values "
			.. "appear as wraith::NAME references in the output; search for the reference, since the value "
			.. "itself is not there to match.",
		inline = true,
		parameters = {
			type = "object",
			additionalProperties = false,
			required = { "id", "pattern" },
			properties = {
				id = id,
				pattern = { type = "string", minLength = 1, maxLength = 1024 },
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
			.. "you started. The reply says whether the stop ended the job and how the job ended. A job whose "
			.. "output the user withheld can still be stopped.",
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
