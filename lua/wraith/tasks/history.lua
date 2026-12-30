local rows = require("wraith.tasks.rows")

local M = {}

-- a page of the list is what one question brings, and most is where the list ends.
local page, most = 50, 1000
local usage = "/history lists the commands · /history <id> opens one, add follow or edit"
local months = { "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec" }

-- when writes the time a job started, which is kept in utc, as the clock of the user says it.
local function when(started)
	local year, month, day, hour, min = tostring(started):match("^(%d+)%-(%d+)%-(%d+)T(%d+):(%d+)")
	if not year then
		return ""
	end
	local read = os.time({ year = year, month = month, day = day, hour = hour, min = min })
	local here = os.date("*t", read + os.difftime(read, os.time(os.date("!*t", read))))
	return ("%s %02d %02d:%02d"):format(months[here.month], here.day, here.hour, here.min)
end

-- new builds the history: one window that lists every command wraith has kept, the newest first, and what /history
-- does with an id. hints says whether the frame names its keys.
function M.new(output, hints)
	local buffer, window
	local jobs, lines, spans, reading = {}, {}, {}, 0
	local live, gone = {}, {}
	local under = "reading…"
	local width, height = 88, 20
	local api = {}

	local function shown()
		return window ~= nil and pcall(wraith.windows.get, window)
	end

	-- put writes the row of a job.
	local function put(index, job)
		local said = when(job.started) .. " · " .. tostring(job.status)
		if not output.running(job) then
			said = said .. " · exit " .. tostring(job.exit_code)
		end
		local name = rows.first(job.command, width - 6 - rows.runes(said))
		jobs[index], lines[index] = job, name .. "  " .. said
		spans[index] = {
			start = { line = index - 1, column = rows.runes(name) + 2 },
			["end"] = { line = index - 1, column = rows.runes(lines[index]) },
			style = { foreground = "muted" },
		}
	end

	local function draw()
		lines[#jobs + 1] = under
		wraith.buffers.set_lines(buffer, 0, -1, lines)
		wraith.buffers.set_spans(buffer, spans)
	end

	-- finish brings the row of a job that has ended up to its end.
	local function finish(index)
		local mine = reading
		output.read(jobs[index].id, function(ended)
			if mine == reading and shown() then
				put(index, ended)
				draw()
			end
		end)
	end

	-- pages asks for the kept jobs page after page, the newest first, until each says to stop or there are no more.
	local function pages(each, done, cursor)
		wraith.jobs.list({ all = true, limit = page, cursor = cursor }, function(answer)
			if not answer.data.ok then
				done(answer.data.error.message)
				return
			end
			local result = answer.data.result
			if each(result.active or {}, result.page.items) then
				return
			end
			if result.page.complete then
				done()
			else
				pages(each, done, result.page.next)
			end
		end)
	end

	local function read()
		reading = reading + 1
		local mine, known = reading, {}
		jobs, lines, spans, under = {}, {}, {}, "reading…"
		pages(function(active, saved)
			if mine ~= reading or not shown() then
				return true
			end
			for _, list in ipairs({ active, saved }) do
				for _, job in ipairs(list) do
					if not known[job.id] and #jobs < most then
						known[job.id] = true
						put(#jobs + 1, job)
						if gone[job.id] and output.running(job) then
							finish(#jobs)
						end
					end
				end
			end
			if #jobs >= most then
				under = "older commands open with /history <id>"
			end
			draw()
			return #jobs >= most
		end, function(failure)
			if mine ~= reading or not shown() then
				return
			end
			under = #jobs == 0 and "no command has run yet" or nil
			if failure then
				under = "the list ends here: it could not be read"
				wraith.notify("history: " .. failure)
			end
			draw()
		end)
	end

	-- jobs notices which jobs of this wraith have ended since the last event. those of another one are not followed.
	function api.jobs(items)
		local before, over = live, {}
		live = {}
		for _, job in ipairs(items) do
			live[job.id] = job.running or nil
		end
		for id in pairs(before) do
			over[id] = not live[id] or nil
		end
		if not shown() then
			gone = {}
			return
		end
		for id in pairs(over) do
			gone[id] = true
		end
		for index, job in ipairs(jobs) do
			if over[job.id] and output.running(job) then
				finish(index)
			end
		end
	end

	function api.close()
		if shown() then
			wraith.windows.close(window)
		end
		window = nil
	end

	local function title(status)
		local named = hints == nil or hints == true or hints == "tips" and status.tips ~= false
		return named and "history · enter opens · / search · q close" or "history"
	end

	local function list(status)
		if shown() then
			api.close()
			return
		end
		if not buffer or not pcall(wraith.buffers.get, buffer) then
			buffer = wraith.buffers.create({ name = "history" })
			local function on(key, about, act)
				wraith.buffers.set_keymap(buffer, "buffer.normal", key, function(ctx)
					local job = jobs[rows.under(buffer, ctx.input.cursor)]
					if job then
						act(job)
					end
				end, about)
			end
			on("<CR>", "open the output of the command", function(job)
				api.close()
				output.open(job.id)
			end)
			on("x", "stop the command", output.stop)
			for _, key in ipairs({ "q", "<Esc>" }) do
				wraith.buffers.set_keymap(buffer, "buffer.normal", key, api.close, "close the history")
			end
		end
		wraith.buffers.set_lines(buffer, 0, -1, { "reading…" })
		window = wraith.windows.open(buffer, {
			kind = "float",
			position = "center",
			width = width,
			height = height,
			title = title(status),
			focus = true,
		})
		read()
	end

	-- find completes the start of an id: among the jobs of the conversation on screen, then among all that are kept.
	local function find(start, session, done)
		wraith.jobs.get({ id = start, session = session }, function(got)
			if got.data.ok then
				done(got.data.result.id)
				return
			end
			local found = {}
			pages(function(...)
				for _, list in ipairs({ ... }) do
					for _, job in ipairs(list) do
						if job.id:sub(1, #start) == start then
							found[job.id] = true
						end
					end
				end
			end, function(failure)
				local id = next(found)
				if failure then
					wraith.notify("history: " .. failure)
				elseif not id then
					wraith.notify("no job " .. start)
				elseif next(found, id) then
					wraith.notify("several jobs match " .. start)
				else
					done(id)
				end
			end)
		end)
	end

	-- command is /history: alone it lists, with an id, or six characters of its start or more, it opens an output.
	function api.command(ctx)
		local id, how, more = (ctx.argument or ""):match("^%s*(%S*)%s*(%S*)%s*(.-)$")
		if id == "" then
			list(ctx.status)
		elseif more ~= "" or how ~= "" and how ~= "follow" and how ~= "edit" then
			wraith.notify(usage)
		elseif #id < 6 or #id > 24 or id:find("[^%x]") or id:find("%u") then
			wraith.notify("no job " .. id)
		elseif #id == 24 then
			output.open(id, how)
		else
			find(id, ctx.status.session, function(found)
				output.open(found, how)
			end)
		end
	end

	return api
end

return M
