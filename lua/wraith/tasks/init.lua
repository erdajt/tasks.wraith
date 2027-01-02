local keys = require("wraith.tasks.keys")

local M = {}

local modes = { "prompt.insert", "prompt.normal", "chat.normal", "buffer.normal" }

-- settings are the keys the user may change in config.yaml and /settings; empty for none.
local settings = {
	jobs_key = { "alt+j", "opens and closes the page of jobs" },
	list_key = { "alt+t", "opens and closes the task list" },
	follow_key = { "ctrl+t", "follows an output as it is written, or stays where you read" },
	editor_key = { "ctrl+o", "opens an output in your editor" },
	stop_key = { "ctrl+x", "stops the job whose output is open" },
	share_key = { "ctrl+g", "shares the open output with the assistant" },
}

-- the settings whose keys hold in one place, so that no two can be alike, and the keys that mean something there already.
local places = {
	{ "jobs_key", "list_key" },
	{ "follow_key", "editor_key", "stop_key", "share_key", kept = { q = true, r = true, i = true, esc = true } },
}

local known =
	{ strip = true, tools = true, page = true, key = true, list = true, list_key = true, output = true, finish = true }

-- usable writes a key as a mapping names it, false for none, and says what is wrong with one that is no key.
local function usable(name, value)
	if value == "" then
		return false
	end
	local mapping = keys.notation(value)
	if not pcall(wraith.keymap.validate, "buffer.normal", mapping) then
		return nil, ("packages.tasks.%s is a key such as alt+j, and not %s"):format(name, value)
	end
	return mapping
end

-- chosen reads the keys the user set. one that is no key or is taken gets its usual one, or none where that is taken too,
-- and is told of. off names the settings of pages that are not there, which take no key.
local function chosen(off)
	local use, wrongs = {}, {}
	for _, place in ipairs(places) do
		local taken = {}
		for key in pairs(place.kept or {}) do
			taken[key] = "the output itself"
		end
		for _, name in ipairs(place) do
			local usual = settings[name][1]
			local key, wrong = false, nil
			if not off[name] then
				key, wrong = usable(name, wraith.config.get("packages.tasks." .. name))
			end
			if key and taken[keys.spoken(key)] then
				wrong = ("packages.tasks.%s is %s, the key of %s"):format(
					name,
					keys.spoken(key),
					taken[keys.spoken(key)]
				)
			end
			if wrong then
				key = not taken[usual] and usable(name, usual)
				wrongs[#wrongs + 1] = wrong .. ": tasks uses " .. (key and usual or "none")
			end
			if key then
				taken[keys.spoken(key)] = name
			end
			use[name] = key
		end
	end
	return use, table.concat(wrongs, " · ")
end

-- given turns an option of setup into the value of a setting: false for a key means none.
local function given(value, name)
	assert(
		value == nil or value == false or type(value) == "string" and #value > 0 and #value <= 128,
		"tasks " .. name .. " is a key or false"
	)
	return value == false and "" or value
end

-- setup draws what runs above the prompt, shows the jobs, their output and the history of commands, gives the
-- assistant the tools that read and stop a job, and keeps the task list of each conversation: the assistant writes
-- it, and the user opens it to change it.
function M.setup(options)
	options = options or {}
	for name in pairs(options) do
		assert(known[name], "unknown tasks option: " .. tostring(name))
	end
	local capabilities = wraith.capabilities
	assert(
		capabilities.job_buffers
			and capabilities.jobs_share
			and capabilities.editor_buffer
			and capabilities.jobs_all
			and capabilities.stop_asked,
		"tasks needs a newer wraith"
	)

	local shown = options.output == nil and {} or options.output
	assert(type(shown) == "table", "tasks output is a table")
	local set = {
		jobs_key = given(options.key, "key"),
		list_key = given(options.list_key, "list_key"),
		follow_key = given(shown.follow, "output follow"),
		editor_key = given(shown.editor, "output editor"),
		stop_key = given(shown.stop, "output stop"),
		share_key = given(shown.share, "output share"),
	}
	-- an older wraith has no sections and lists the settings by package.
	local section = capabilities.settings_sections and "keys" or nil
	for name, about in pairs(settings) do
		wraith.settings.define(
			name,
			{ section = section, default = about[1], given = set[name], description = about[2] }
		)
	end
	local off = { jobs_key = options.page == false, list_key = options.list == false }
	local use, wrong = chosen(off)
	local toggles = {}
	if wrong ~= "" then
		wraith.schedule(function()
			wraith.notify(wrong)
		end)
	end

	-- map gives a page its key wherever the user has not mapped it to something else.
	local function map(name)
		local toggle = toggles[name]
		if not toggle or not use[name] then
			return
		end
		for _, mode in ipairs(modes) do
			wraith.keymap.set(mode, use[name], toggle.run, toggle.about, { default = true })
		end
	end

	local output = require("wraith.tasks.output").new(shown, function(name)
		return use[name]
	end)
	local history = require("wraith.tasks.history").new(output, shown.hints)
	-- heard acts on an event in a callback of its own: an observer that runs out of time loses what it began. each event
	-- tells a whole state, so that callback takes the last one. one that did not come within a second is asked for again.
	local function heard(event, act)
		local last, asked = nil, 0
		wraith.events.on(event, function(ctx)
			local waits = last and os.clock() - asked < 1
			last = ctx
			if waits then
				return
			end
			asked = os.clock()
			wraith.schedule(function()
				local now = last
				last = nil
				if now then
					act(now)
				end
			end)
		end)
	end
	heard("jobs_changed", function(ctx)
		output.jobs(ctx.data.items or {})
		history.jobs(ctx.data.items or {})
	end)
	heard("session_changed", output.close)
	wraith.events.on("tasks.output", function(ctx)
		output.open(ctx.data.id)
	end)
	wraith.commands.create(
		"history",
		history.command,
		"list the commands that were run, or open the output of one",
		{ leader = "r", arguments = "optional", replace = true }
	)

	-- the task list is kept wherever the assistant can write it or the user can open it; the strip draws its line.
	local todo, redraw = nil, {}
	if options.list ~= false then
		todo = require("wraith.tasks.todo")
		todo.setup(function(session)
			for _, draw in ipairs(redraw) do
				draw(session)
			end
		end, options.finish)
		local list = require("wraith.tasks.todo_page").new(todo, options.list ~= true and options.list or nil)
		redraw[#redraw + 1] = list.changed
		wraith.events.on("session_changed", list.follow)
		wraith.commands.create(
			"todo",
			list.command,
			"open the task list, add to it or clear it",
			{ arguments = "optional" }
		)
		toggles.list_key = { run = list.toggle, about = "open or close the task list" }
		map("list_key")
	end
	if options.page ~= false then
		local page = require("wraith.tasks.page").new(options.page ~= true and options.page or nil, output)
		heard("jobs_changed", page.jobs)
		wraith.events.on("conversations_changed", page.conversations)
		wraith.commands.create(
			"jobs",
			page.toggle,
			"open the page of jobs: what runs, its output, stop it",
			{ leader = "j", replace = true }
		)
		toggles.jobs_key = { run = page.toggle, about = "open or close the page of jobs" }
		map("jobs_key")
	end
	if options.strip ~= false then
		local strip = require("wraith.tasks.strip")
		strip.setup(options.strip, todo and todo.summary, function()
			return todo and use.list_key and keys.spoken(use.list_key)
		end, options.page ~= false)
		redraw[#redraw + 1] = strip.redraw
	end
	if options.tools ~= false then
		require("wraith.tasks.tools").setup()
	end

	-- a key holds as soon as it was changed; those of an output from the next one that is opened.
	heard("config_changed", function(ctx)
		if not table.concat(ctx.data.changed, "\n"):find("packages.tasks.", 1, true) then
			return
		end
		local now, taken = chosen(off)
		local changed = {}
		for name, key in pairs(now) do
			if key ~= use[name] then
				changed[#changed + 1] = name
				for _, mode in ipairs(toggles[name] and use[name] and modes or {}) do
					wraith.keymap.release(mode, use[name])
				end
				use[name] = key
			end
		end
		for _, name in ipairs(changed) do
			map(name)
		end
		if taken ~= "" then
			wraith.notify(taken)
		end
	end)
end

return M
