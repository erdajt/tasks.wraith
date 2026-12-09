local M = {}

-- setup draws what runs above the prompt and gives the assistant the tools that read and stop a job.
-- pass { strip = false } or { tools = false } to leave one of the two out, or { strip = { ... } } to say
-- where the strip is drawn and what it shows.
function M.setup(options)
	options = options or {}
	local capabilities = wraith.capabilities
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
