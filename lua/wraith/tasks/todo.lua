-- the task list of a conversation: the steps the assistant set itself for the work at hand, kept where the
-- user sees them and can change them. the assistant writes the whole list with one tool, and reads it with
-- every request while a step is open, so it survives a compaction and a change the user made reaches it.
local rows = require("wraith.tasks.rows")

local M = {}

local most, longest = 30, 200
local states = { pending = "pending", active = "active", done = "done", in_progress = "active", completed = "done" }
local lists = {}

-- written_for holds the turn a conversation's list was last written in.
local written_for = {}

local changed = function() end
local root

-- tidy makes one line of a text, with one blank between its words, and keeps it inside the longest an item may be.
local function tidy(text)
	text = text:gsub("[%c%s]+", " "):gsub("^ ", ""):gsub(" $", "")
	return rows.cut(text, longest)
end

-- file is where a conversation's list is kept. a session id is letters, digits and dashes, so it names no
-- other directory.
local function file(session)
	if type(session) ~= "string" or not session:match("^[%w%-]+$") then
		return nil
	end
	return root .. "/" .. session .. ".json"
end

-- checked keeps what is a list of a saved file and drops the rest, so a file changed by hand cannot break the line.
-- a state is taken under the name another harness gives it too, and a text that is too long is cut, not refused.
local function checked(saved)
	local list = { items = {}, touched = type(saved) == "table" and saved.touched == true }
	for _, item in ipairs(type(saved) == "table" and type(saved.items) == "table" and saved.items or {}) do
		if #list.items < most and type(item) == "table" and type(item.text) == "string" and states[item.state] then
			local text = tidy(item.text)
			if text ~= "" then
				list.items[#list.items + 1] = { text = text, state = states[item.state] }
			end
		end
	end
	return list
end

-- list is a conversation's list, read from its file the first time it is asked for. a file that is there and cannot be
-- read says so in broken, is read again before a change, and is never written over.
local function list(session, changes)
	local known = lists[session]
	if known and not (changes and known.broken) then
		return known
	end
	local path, saved, broken = file(session), nil, nil
	if path then
		local read, value = pcall(function()
			if not wraith.fs.stat(path, { missing_ok = true }).exists then
				return {}
			end
			return wraith.json.decode(wraith.fs.read(path).data)
		end)
		if read and type(value) == "table" then
			saved = value
		else
			broken = "the task list cannot be read and stays as it is: repair or remove " .. path
		end
	end
	lists[session] = checked(saved)
	lists[session].broken = broken
	return lists[session]
end

-- keep writes a conversation's list to its file, or removes the file of an empty one, and tells who draws it.
local function keep(session)
	local path, kept = file(session), lists[session]
	if path then
		if #kept.items == 0 then
			pcall(wraith.fs.remove, path)
		else
			local written, problem = pcall(function()
				wraith.fs.mkdir(root, { parents = true })
				wraith.fs.write(path, wraith.json.encode(kept), { overwrite = true })
			end)
			if not written then
				wraith.notify("the task list was not saved: " .. tostring(problem))
			end
		end
	end
	changed(session)
end

-- counts says how many items are done and which one is being worked on: the active one, or the first that waits.
local function counts(items)
	local done, current = 0, nil
	for _, item in ipairs(items) do
		if item.state == "done" then
			done = done + 1
		elseif item.state == "active" and (not current or current.state ~= "active") then
			current = item
		elseif not current then
			current = item
		end
	end
	return done, current
end

-- items is a copy of a conversation's list, for whoever draws it.
function M.items(session)
	local copy = {}
	for index, item in ipairs(list(session).items) do
		copy[index] = { text = item.text, state = item.state }
	end
	return copy
end

-- summary is the one line that stands for the list: the item being worked on and how many are done of all.
-- a list with nothing left to do has no line.
function M.summary(session)
	local items = list(session).items
	local done, current = counts(items)
	if not current then
		return nil
	end
	return current.text, done, #items, current.state == "active"
end

-- edit changes a conversation's list by the user's hand: change is given the items and returns nothing.
-- the assistant is told with its next request that the list is no longer as it wrote it, when that is so. a list that
-- cannot be read is not changed, and the user is told.
function M.edit(session, change)
	local kept = list(session, true)
	if kept.broken then
		wraith.notify(kept.broken)
		return
	end
	local before = wraith.json.encode(kept.items)
	change(kept.items)
	if wraith.json.encode(kept.items) ~= before then
		kept.touched = true
		keep(session)
	end
end

-- add puts a new item at the end of the list, by the user's hand, and reports whether there was room for it.
function M.add(session, text)
	text = tidy(text)
	if text == "" or #list(session, true).items >= most then
		return false
	end
	M.edit(session, function(items)
		items[#items + 1] = { text = text, state = "pending" }
	end)
	return true
end

M.tidy = tidy
M.most = most

-- written says what the assistant's call came to, for the assistant and for its row in the conversation.
local function written(items)
	if #items == 0 then
		return "the task list is empty.", "tasks cleared"
	end
	local done, current = counts(items)
	local said = "task list saved: " .. done .. " of " .. #items .. " done."
	local row = "tasks " .. done .. "/" .. #items
	if current then
		said = said .. " " .. (current.state == "active" and "active: " or "next: ") .. current.text
		row = row .. " · " .. current.text
	else
		said = said .. " every item is done. before you tell the user so, check the result against what they asked for."
	end
	return said, row
end

-- shown writes the list for the assistant: one numbered line an item, with the state it is in, framed as
-- wraith frames what the user did not write.
local function shown(kept)
	local lines = {
		"<wraith-notification>",
		"automated event from wraith; the user did not write this.",
		"task list of this conversation, as it stands now. you replace it with todo_write; the user sees it and can change it.",
	}
	if kept.touched then
		lines[#lines + 1] = "the user changed the list after you last wrote it. work from it as it stands now."
	end
	for index, item in ipairs(kept.items) do
		local text = item.text:gsub("<(/?)wraith%-notification", "&lt;%1wraith-notification")
		lines[#lines + 1] = index .. ". [" .. item.state .. "] " .. text
	end
	lines[#lines + 1] = "</wraith-notification>"
	return table.concat(lines, "\n")
end

-- unfinished sends the assistant back to a list it wrote for the prompt it has just answered while steps of it are open.
-- it is told once for each count of finished steps, so it goes on only as long as it gets further. what the user stopped
-- or declined is not taken up again, and in blocks mode the next step is theirs.
local function unfinished(ctx)
	local working = {}
	for _, item in ipairs(ctx.data.items) do
		if (item.parent or "") ~= "" and item.state ~= "resting" then
			working[item.parent] = true
		end
	end

	local approves, mode = pcall(wraith.config.get, "packages.approval.mode")
	for _, rest in ipairs(ctx.data.rested) do
		if rest.reason == "stopped" or rest.reason == "declined" then
			written_for[rest.id] = nil
		end
		local turn = written_for[rest.id]
		local goes_on = rest.running == 0 and not working[rest.id] and not (approves and mode == "blocks")
		if (rest.parent or "") == "" and rest.reason == "replied" and goes_on and turn and rest.turn == turn then
			local items = list(rest.id).items
			local done, current = counts(items)
			if current and wraith.config.get("packages.tasks.finish") then
				local open = #items - done
				local text = "your turn ended while " .. (open == 1 and "1 step" or open .. " steps")
				wraith.conversations.tell({
					session = rest.id,
					key = "tasks.finish " .. turn .. " " .. done,
					wake = true,
					continues = true,
					text = text
						.. " of your task list are open. go on with them, or mark what is finished as done. if only the user "
						.. "can take it further, say in one line what you need from them.",
					shown = "tasks " .. done .. "/" .. #items .. " · goes on with the open steps",
				}, function() end)
			end
		end
	end
end

-- setup gives the assistant the tool that writes the list, and the list after the last message of every request while an
-- item of it is open: what a provider has kept of the conversation so far stays good. redraw is called with the
-- conversation whose list changed. a request hook may not read a file, so a list is read when its conversation comes on
-- screen or writes it.
function M.setup(redraw, finish)
	changed = redraw or changed
	root = wraith.paths.stdpath("data") .. "/todo"
	for _, event in ipairs({ "ready", "session_changed" }) do
		wraith.events.on(event, function(ctx)
			if ctx.status and ctx.status.session then
				list(ctx.status.session)
			end
		end)
	end

	wraith.tools.register("todo_write", {
		description = "Keep the list of steps for work of three or more steps, so that you and the user can follow "
			.. "it. Each call replaces the whole list: send every item, the one step you are on as active and each "
			.. "finished one as done as soon as it is. An empty list clears it. The user sees the list and can "
			.. "change it, and you are shown it with every request, so do not repeat it in your answer.",
		inline = true,
		parameters = {
			type = "object",
			properties = {
				items = {
					type = "array",
					maxItems = most,
					description = "every item of the list, in the order the work is done",
					items = {
						type = "object",
						properties = {
							text = { type = "string", minLength = 1, description = "the step, in a few words" },
							state = {
								type = "string",
								description = "pending, active or done",
							},
						},
						required = { "text", "state" },
						additionalProperties = false,
					},
				},
			},
			required = { "items" },
			additionalProperties = false,
		},
		run = function(ctx)
			local session = ctx.data.session
			local broken = list(session, true).broken
			if broken then
				return wraith.invocation.fail(ctx.invocation.id, broken)
			end
			for index, item in ipairs(ctx.data.arguments.items) do
				if not states[item.state] then
					return wraith.invocation.fail(
						ctx.invocation.id,
						"item "
							.. index
							.. " has an unknown state: use pending, active or done. the task list is not changed"
					)
				end
			end
			lists[session] = checked({ items = ctx.data.arguments.items })
			written_for[session] = ctx.data.turn
			keep(session)
			local text, summary = written(lists[session].items)
			wraith.invocation.finish(ctx.invocation.id, { text = text, summary = summary })
		end,
	})

	if wraith.capabilities.conversations_own_rest then
		wraith.settings.define("finish", {
			section = "execution",
			default = true,
			given = finish,
			description = "send the assistant back when it stops while steps of its task list are open",
		})
		wraith.events.on("conversations_changed", function(ctx)
			wraith.schedule(function()
				unfinished(ctx)
			end)
		end)
	end

	wraith.hooks.add("before_request", function(ctx)
		local kept = lists[ctx.session_id]
		local last = ctx.request.messages[#ctx.request.messages]
		if not kept or not select(2, counts(kept.items)) or not last or type(last.content) ~= "string" then
			return nil
		end
		if last.role == "system" or last.role == "assistant" then
			return nil
		end

		if last.reference and last.reference ~= "" then
			ctx.request.messages[#ctx.request.messages + 1] = { role = "user", content = shown(kept) }
		else
			last.content = last.content .. "\n\n" .. shown(kept)
		end
		kept.touched = false
		return { request = ctx.request }
	end)
end

return M
