local M = {}

-- setup draws what runs above the prompt and gives the assistant the tools that read and stop a job.
-- pass { strip = false }, { tools = false } or { page = false } to leave one out, { strip = { ... } } to say
-- where the strip is drawn and what it shows, { page = { ... } } to shape the page of jobs, and
-- { key = "<A-j>" } for the key that opens it (false for none).
function M.setup(options)
	options = options or {}
	local capabilities = wraith.capabilities
	for name in pairs(options) do
		assert(
			name == "strip" or name == "tools" or name == "page" or name == "key",
			"unknown tasks option: " .. tostring(name)
		)
	end
	local key = options.key == nil and "<A-j>" or options.key
	assert(key == false or type(key) == "string" and #key > 0 and #key <= 128, "tasks key is a key sequence or false")
	-- the page of jobs: what runs and what ended, to open, follow, stop or hand to the background.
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
		require("wraith.tasks.strip").setup(options.strip)
	end
	-- an older wraith reads and stops jobs itself, under the same tool names. the tools need a wraith that
	-- holds what they read to what the assistant may read.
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
