# tasks

what runs in a wraith conversation, for you and for the assistant: a strip above the prompt that shows it, and the tools the assistant reads and stops a job with.

## the strip

```
● scan the lab · 12s · ctrl+b to run in background
└ $ nmap -sV 10.0.0.5
○ agent · check other ports · 1m 04s
```

a job is named by the title the assistant gave the command, by a tool call's name and subject, or by the command itself. the command a turn waits on comes first, with the key that hands it to the background; every other job has one row. the strip takes at most six rows from the conversation, counts the jobs that do not fit, and gives the rows back when nothing runs. `/jobs` opens the full list with output.

## the tools

| tool | what it does |
| --- | --- |
| `task_output` | reads a window of lines from a job's output, running or finished. `offset` is a one-based line number; a negative one counts back from the last line. `limit` is 80 lines unless given, at most 200 |
| `task_search` | returns the lines of a job's output that match a literal or a regular expression, each with its number, with up to 10 lines of context before and after |
| `task_stop` | stops a running job, a command or an agent, and says how it ended |

each acts only on a job of the conversation that calls it. the id is the one a receipt, a result or a notification gave; the assistant is shown its first eight characters, and six or more are enough. the session id an agent's report gives stands for that agent's job. output you chose to withhold from the assistant is never read, though such a job can still be stopped. wraith enforces both rules itself for any tool that is answered in place, and hands the tools output and job names with private values as references, which is also what a search matches against.

a reply names the job, says how it stands, says which lines it holds and the offset to ask for next, and ends with the lines themselves: everything the tool says comes before the output, so no line of output can pass for the tool's words.

the tools are answered in place: no approval, no job of their own, one row in the transcript such as `read scan the lab · lines 1-80 of 412`. each call counts toward `execution.max_reads` for the turn. wraith tells the assistant when a job finishes, so the tools are for reading and stopping, never for waiting.

to keep only one of the two parts:

```lua
require("shroud").setup({
	{ "erdajt/tasks.wraith", main = "wraith.tasks", opts = { tools = false } },
})
```

`strip = false` leaves the strip out instead.

### where the strip is drawn and what it shows

the strip is drawn whenever something runs, with no page to open. by default it takes up to six rows above the prompt and shows commands and agents alike. a table says otherwise:

```lua
require("shroud").setup({
	{
		"erdajt/tasks.wraith",
		opts = {
			strip = {
				position = "prompt", -- prompt, sidebar, header or footer
				rows = 6, -- the most rows it takes above the prompt, 1 to 6
				width = 36, -- the columns of a sidebar, 20 to 120
				name_width = 64, -- a longer name is cut
				commands = true, -- show running commands
				agents = true, -- show running agents and forks
				elapsed = true, -- show how long each has run
				hint = true, -- name the key that hands a waited command to the background
				marks = { waiting = "●", running = "○" },
			},
		},
	},
})
```

| position | what it looks like |
| --- | --- |
| `prompt` | rows between the conversation and the prompt; the conversation gets them back when nothing runs |
| `sidebar` | a column at the right edge of the conversation, one job per row |
| `header`, `footer` | one line: the first three jobs side by side, then the count of the rest |

an unknown option or a value out of range stops the package from loading, with a message that names it.

## install

wraith ships this package and declares it to [shroud](https://github.com/erdajt/shroud.wraith) by default. to leave it out:

```lua
require("shroud").setup({
	{ "erdajt/tasks.wraith", enabled = false },
})
```

with a wraith that does not ship it:

```lua
require("shroud").setup({
	{ "erdajt/tasks.wraith", main = "wraith.tasks", config = true },
})
```

requires wraith host api 2. the strip needs `wraith.capabilities.activity_region` and `wraith.capabilities.job_event_labels`; the tools need `tool_inline`, `job_stop` and `assistant_queries`, and are left out on a wraith without them.

## development

format lua with [stylua](https://github.com/JohnnyMorganz/StyLua) 2.6.0 using the repository's [configuration](stylua.toml):

```sh
stylua --check --verify lua
```

wraith's integration tests drive the pinned commit of this package through the host: a waited command, its move to the background and its end, reads and searches of finished, running and withheld jobs, and a stop.

licensed under [gnu gpl v3](LICENSE).
