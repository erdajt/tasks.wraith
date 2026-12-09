local M = {}

-- setup draws what runs above the prompt and gives the assistant the tools that read and stop a job.
-- pass { strip = false } or { tools = false } to leave one of the two out.
function M.setup(options)
	options = options or {}
	local capabilities = wraith.capabilities
	if options.strip ~= false then
		assert(
			capabilities.activity_region and capabilities.job_event_labels,
			"tasks needs a wraith that offers the activity region and names jobs in its events"
		)
		require("wraith.tasks.strip").setup()
	end
	-- an older wraith reads and stops jobs itself, under the same tool names.
	if options.tools ~= false and capabilities.tool_inline and capabilities.job_stop then
		require("wraith.tasks.tools").setup()
	end
end

return M
