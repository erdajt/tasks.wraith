local M = {}

-- setup draws what runs above the prompt, gives the assistant the tools that read and stop a job, and keeps
-- the task list of each conversation: the assistant writes it, and the user opens it to change it.
-- an older wraith reads and stops jobs itself, under the same tool names: the tools need a wraith that
-- holds what they read to what the assistant may read.
function M.setup(options)
	options = options or {}
	local capabilities = wraith.capabilities
	for name in pairs(options) do
		assert(
			name == "strip"
				or name == "tools"
				or name == "page"
				or name == "key"
				or name == "list"
				or name == "list_key",
			"unknown tasks option: " .. tostring(name)
		)
	end
	local key = options.key == nil and "<A-j>" or options.key
	assert(key == false or type(key) == "string" and #key > 0 and #key <= 128, "tasks key is a key sequence or false")
	local list_key = options.list_key == nil and "<A-t>" or options.list_key
	assert(
		list_key == false or type(list_key) == "string" and #list_key > 0 and #list_key <= 128,
		"tasks list_key is a key sequence or false"
	)

	-- the task list is kept wherever the assistant can write it or the user can open it; the strip draws its line.
	local todo, redraw = nil, {}
	if options.list ~= false and capabilities.filesystem and capabilities.json then
		todo = require("wraith.tasks.todo")
		todo.setup(function(session)
			for _, draw in ipairs(redraw) do
				draw(session)
			end
		end)
		if capabilities.windows and capabilities.status and capabilities.dialogs then
			local list = require("wraith.tasks.todo_page").new(todo, options.list ~= true and options.list or nil)
			redraw[#redraw + 1] = list.changed
			wraith.events.on("session_changed", list.follow)
			wraith.commands.create(
				"todo",
				list.command,
				"open the task list, add to it or clear it",
				{ arguments = "optional" }
			)
			if list_key then
				for _, mode in ipairs({ "prompt.insert", "prompt.normal", "chat.normal", "buffer.normal" }) do
					wraith.keymap.set(mode, list_key, list.toggle, "open or close the task list")
				end
			end
		else
			list_key = false
		end
	end
	if options.page ~= false and capabilities.windows and capabilities.workspace_queries and capabilities.status then
		local page = require("wraith.tasks.page").new(options.page ~= true and options.page or nil)
		wraith.events.on("jobs_changed", page.jobs)
		wraith.commands.create(
			"jobs",
			page.toggle,
			"open the page of jobs: what runs, its output, stop it",
			{ replace = true }
		)
		if key then
			for _, mode in ipairs({ "prompt.insert", "prompt.normal", "chat.normal", "buffer.normal" }) do
				wraith.keymap.set(mode, key, page.toggle, "open or close the page of jobs")
			end
		end
	end
	if options.strip ~= false then
		assert(
			capabilities.activity_region and capabilities.job_event_labels,
			"tasks needs a wraith that offers the activity region and names jobs in its events"
		)
		local strip = require("wraith.tasks.strip")
		strip.setup(options.strip, todo and todo.summary, list_key or nil)
		redraw[#redraw + 1] = strip.redraw
	end
	if
		options.tools ~= false
		and capabilities.tool_inline
		and capabilities.job_stop
		and capabilities.assistant_queries
	then
		require("wraith.tasks.tools").setup()
	end
end

return M
