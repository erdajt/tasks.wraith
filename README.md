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

each acts only on a job of the conversation that calls it. the id is the one a receipt, a result or a notification gave; its first six characters or more are enough, and the id of a conversation an agent tool started stands for that agent's job. output you chose to withhold from the assistant is never read, though such a job can still be stopped. a reply names the job, says how it stands, holds the lines the conversation has room for and gives the offset to ask for next.

the tools are answered in place: no approval, no job of their own, one row in the transcript such as `read scan the lab · lines 1-80 of 412`. each call counts toward `execution.max_reads` for the turn. wraith tells the assistant when a job finishes, so the tools are for reading and stopping, never for waiting.

to keep only one of the two parts:

```lua
require("shroud").setup({
	{ "erdajt/tasks.wraith", main = "wraith.tasks", opts = { tools = false } },
})
```

`strip = false` leaves the strip out instead.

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

requires wraith host api 2. the strip needs `wraith.capabilities.activity_region` and `wraith.capabilities.job_event_labels`; the tools need `tool_inline` and `job_stop`, and are left out on a wraith without them, which reads and stops jobs itself.

## development

format lua with [stylua](https://github.com/JohnnyMorganz/StyLua) 2.6.0 using the repository's [configuration](stylua.toml):

```sh
stylua --check --verify lua
```

wraith's integration tests drive the pinned commit of this package through the host: a waited command, its move to the background and its end, and each tool against running, finished and withheld jobs.

licensed under [gnu gpl v3](LICENSE).
