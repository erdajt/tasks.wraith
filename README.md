# tasks

what runs in a wraith conversation, for you and for the assistant: a strip above the prompt that shows it, a page that manages it, the tools the assistant reads and stops a job with, and the task list the assistant keeps of its own work.

## the strip

```
● scan the lab · 12s · ctrl+b to run in background
└ $ nmap -sV 10.0.0.5
○ agent · check other ports · 1m 04s
```

a job is named by the title the assistant gave the command, by a tool call's name and subject, or by the command itself. the command a turn waits on comes first, with the key that hands it to the background; every running agent has one row. the strip takes at most six rows from the conversation, counts the jobs that do not fit, and gives the rows back when nothing runs.

a command that has ended is gone from the strip, and so is one that runs in the background: once it is handed over it is no longer yours to wait for, and the page of jobs is where it is found. the key is named only beside a command a turn still waits on. `hints = false` names no key in the strip or on the page, and `hints = "tips"` names them only while wraith's `tips` setting is on.

## the page of jobs

`alt+j`, or `/jobs`, opens one window in the middle of the screen with every command and agent that runs, in whichever conversation, and the ones that ended last. the same key closes it, and so does opening a shell.

```
● scan the lab  running 12s · the assistant waits for it
○ sweep the range  running 4m 10s · background
○ agent · check other ports  running 1m 04s · background

✓ list the hosts  completed · exit 0
✗ fetch the banner  failed · exit 7
```

the cursor moves as it does in any buffer: `j`, `k`, `gg`, `G`, `/` to search. on the row under it:

| key | what it does |
| --- | --- |
| `enter` | opens the job's output |
| `f` | opens the output and follows it as it is written, until a key moves the cursor |
| `e` | opens the output in your editor |
| `x` | stops the job, and the page stays open |
| `b` | hands the command a turn waits on to the background |
| `r` | reads the list again |
| `q` | closes the page |

```lua
require("shroud").setup({
	{
		"erdajt/tasks.wraith",
		opts = {
			key = "<A-j>", -- the key that opens and closes the page; false for none
			page = {
				width = 88,
				height = 20,
				recent = 8, -- how many ended jobs are listed, 0 to 50
				keys = { output = "<CR>", follow = "f", editor = "e", stop = "x", background = "b", refresh = "r", close = "q" },
				hints = true, -- the row that names the keys; false for none, "tips" to follow wraith's tips setting
			},
		},
	},
})
```

`page = false` keeps wraith's own list under `/jobs`. a key set to `false` in `keys` is left unbound.

## the task list

for work of several steps the assistant writes itself a list and keeps it as it goes: one item being worked on, the finished ones marked done. the list takes one line above the prompt, over the running jobs:

```
▸ build the automaton · 1/3 · alt+t
```

the line names the item being worked on, or the next one that waits, and how many are done of all. it is gone when nothing is left to do. `alt+t`, or `/todo`, opens the whole list in the middle of the screen, and the same key closes it:

```
✓ parse the pattern
● build the automaton
○ match the input
```

| key | what it does |
| --- | --- |
| `a` | adds a task at the end |
| `e` | rewrites the task under the cursor |
| `x` | marks it done, or pending again |
| `s` | marks it as the one being worked on, or pending again |
| `dd` | deletes it |
| `J`, `K` | moves it down or up |
| `C` | removes every finished task |
| `q` | closes the list |

`/todo add <task>` adds a task without opening the list, and `/todo clear` empties it.

the list is yours as much as the assistant's. the assistant is shown the list as it stands with every request while a task on it is open, and is told once when you changed it after it last wrote it, so a task you add, reorder or mark is what it works from. the list is appended to ordinary user text, or follows protected tool evidence as a separate message, not in the instructions at the top of a request, so a change to it does not make a provider read the whole conversation again. a list on which everything is done is not sent. it writes the list with one tool, `todo_write`, which replaces the whole list and is answered in place: no approval, one row in the transcript such as `tasks 1/3 · build the automaton`. nothing makes the assistant go on when it stops with tasks open: whether to continue is its own call.

each conversation has its own list, at most 30 items of 200 characters, a longer text being cut, saved under wraith's data directory in `todo/` so it is there when the conversation is resumed. the list and its page work in every mode. in `blocks` mode wraith offers the assistant no tools, so there the list is only yours to keep.

```lua
require("shroud").setup({
	{
		"erdajt/tasks.wraith",
		opts = {
			list_key = "<A-t>", -- the key that opens and closes the list; false for none
			list = {
				width = 72,
				height = 16,
				keys = { add = "a", edit = "e", done = "x", start = "s", delete = "dd", down = "J", up = "K", clear = "C", close = "q" },
				hints = true, -- the row that names the keys; false for none, "tips" to follow wraith's tips setting
			},
		},
	},
})
```

`list = false` leaves the task list out: no tool, no line, no page. `strip = { tasks = false }` keeps the list and its page without the line above the prompt.

## the tools

| tool | what it does |
| --- | --- |
| `task_output` | reads a window of lines from a job's output, running or finished. `offset` is a one-based line number; a negative one counts back from the last line. `limit` is 80 lines unless given, at most 200 |
| `task_search` | returns the lines of a job's output that match a literal or a regular expression, each with its number, with up to 10 lines of context before and after |
| `task_stop` | stops a running job, a command or an agent, and says how it ended |

each acts only on a job of the conversation that calls it. the id is the one a receipt, a result or a notification gave; the assistant is shown its first eight characters, and six or more are enough. the session id an agent's report gives stands for that agent's job. output you chose to withhold from the assistant is never read, though such a job can still be stopped. wraith enforces both rules itself for any tool that is answered in place, and hands the tools output and job names with private values as references, which is also what a search matches against.

a reply names the job, says how it stands, says which lines it holds and the offset to ask for next, and ends with the lines themselves: everything the tool says comes before the output, so no line of output can pass for the tool's words.

the tools are answered in place: no approval, no job of their own, one row in the transcript such as `read scan the lab · lines 1-80 of 412`. each call counts toward `execution.tool_calls` for the turn. wraith tells the assistant when a job finishes, so the tools are for reading and stopping, never for waiting.

to keep only one of the two parts:

```lua
require("shroud").setup({
	{ "erdajt/tasks.wraith", main = "wraith.tasks", opts = { tools = false } },
})
```

`strip = false` leaves the strip out instead, and `page = false` the page.

### where the strip is drawn and what it shows

the strip is drawn whenever a turn waits on a command, an agent works or a task is left to do, with no page to open. by default it takes up to six rows above the prompt. a table says otherwise:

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
				commands = true, -- show the command a turn waits on
				background = false, -- commands in the background: false, "count" for one row that counts them, "rows" for a row each
				agents = true, -- show running agents and forks
				elapsed = true, -- show how long each has run
				hints = true, -- name the key that hands a waited command to the background, and /jobs; false, or "tips"
				tasks = true, -- show the task list's one line over the jobs
				marks = { waiting = "●", running = "○", task = "▸" },
			},
		},
	},
})
```

| position | what it looks like |
| --- | --- |
| `prompt` | rows between the conversation and the prompt; the conversation gets them back when nothing runs |
| `sidebar` | a column at the right edge of the conversation, one job per row |
| `header`, `footer` | one line: the first three jobs side by side, then the count of the rest. the line is one place shared with whatever else draws there, such as the status line: the strip has it while something runs and gives it back after |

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

requires wraith host api 2. the strip needs `wraith.capabilities.activity_region` and `wraith.capabilities.job_event_labels`; the tools need `tool_inline`, `job_stop` and `assistant_queries`, and are left out on a wraith without them. the task list needs `filesystem` and `json`, its tool `tool_inline`, its place in every request `hooks`, and its page `windows`, `status` and `dialogs`.

## development

format lua with [stylua](https://github.com/JohnnyMorganz/StyLua) 2.6.0 using the repository's [configuration](stylua.toml):

```sh
stylua --check --verify lua
```

wraith's integration tests drive the pinned commit of this package through the host: a waited command, its move to the background and its end, the page of jobs, reads and searches of finished, running and withheld jobs, and a stop.

licensed under [gnu gpl v3](LICENSE).
