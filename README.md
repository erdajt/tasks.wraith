# tasks

what runs in a wraith conversation, for you and for the assistant: a strip above the prompt that shows it, a page that manages it, the output of every command, the history of commands, the tools the assistant reads and stops a job with, and the task list the assistant keeps of its own work.

## the strip

```
● run the tests · 12s · ctrl+b to run in background
└ $ go test ./...
○ agent · read the other packages · 1m 04s
```

a job is named by the title the assistant gave the command, by a tool call's name and subject, or by the command itself. the command a turn waits on comes first, with the key that hands it to the background; every conversation that works for the one on screen, such as an agent, has one row, which says so when it asks you. the strip takes at most six rows from the conversation, counts the jobs that do not fit, and gives the rows back when nothing runs.

a command that has ended is gone from the strip, and so is one that runs in the background: once it is handed over it is no longer yours to wait for, and the page of jobs is where it is found. the key is named only beside a command a turn still waits on. `hints = false` names no key in the strip or on the page, and `hints = "tips"` names them only while wraith's `tips` setting is on.

## the page of jobs

`alt+j`, or `/jobs`, opens one window in the middle of the screen with every command that runs, in whichever conversation, and the ones that ended last. the same key closes it, and so does opening a shell.

```
● run the tests  running 12s · the assistant waits for it
○ sweep the range  running 4m 10s · background
○ list the packages  running 1m 04s · background · read the other packages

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
| `q` `esc` | closes the page |

```lua
require("shroud").setup({
	{
		"erdajt/tasks.wraith",
		opts = {
			key = "alt+j", -- the key that opens and closes the page; false for none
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

`page = false` leaves the page and `/jobs` out. a key set to `false` in `keys` is left unbound.

## an output

a job's output opens in a window of its own: the command, where it ran and how it stands, and under that what it printed, kept current while the job runs. the cursor moves as in any buffer, and text can be searched, selected and copied. wraith keeps the text itself: the package never reads it.

| key | setting | what it does |
| --- | --- | --- |
| `ctrl+t` | `follow_key` | follows the output as it is written, until the cursor is moved, or stops following |
| `ctrl+o` | `editor_key` | opens everything that is kept of it in your editor |
| `ctrl+x` | `stop_key` | stops the job |
| `ctrl+g` | `share_key` | gives the output of an ended job to the assistant of the conversation on screen |
| `r` | | reads the state of the job again |
| `q`, `i`, `esc` | | closes it |

the window shows the newest 8 MiB. it closes when another conversation comes on screen.

```lua
require("shroud").setup({
	{
		"erdajt/tasks.wraith",
		opts = {
			output = {
				width = 88,
				height = 20,
				follow = "ctrl+t", -- these four are keys; false for none
				editor = "ctrl+o",
				stop = "ctrl+x",
				share = "ctrl+g",
				hints = true, -- names the keys on the frame, on that of the history too; false for none, "tips" to follow wraith's tips setting
			},
		},
	},
})
```

another package shows an output here with `wraith.events.emit("tasks.output", { id = id })`. `rift` and `rune` do so for a command you run yourself when the assistant is not given its output.

## the history

`/history` lists the commands wraith has kept, of every conversation and directory, the newest first and up to 1000. `enter` opens the output of the one under the cursor, `x` stops it, `q` or `esc` closes, and so does `/history` again. `/history <id>` opens an output by the id of its job or by six characters of its start or more; `/history <id> follow` follows it and `/history <id> edit` opens it in your editor.

## the keys

the keys that open the pages and those of an output are settings: `packages.tasks.jobs_key`, `list_key`, `follow_key`, `editor_key`, `stop_key` and `share_key`, in `config.yaml`, in `/settings` or with `/set`, such as `/set packages.tasks.jobs_key alt+u`. an empty one leaves its key out. one that is no key, or that is the key of another of them or of the output already, is named in a notice, and the usual one holds, or none where that is taken too. a changed key holds at once, in an output from the next one you open. an option given to `setup` holds at every start whatever the file says. a key you mapped to something else stays yours.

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
| `q` `esc` | closes the list |

when the assistant ends its turn while steps of a list it wrote for your prompt are open, it is sent back to them, and a row says so. it does the rest, or says what it needs from you. this happens again only when it has finished more steps than the last time. it does not happen after you stopped it or declined a call, in blocks mode, or while a command or an agent it started still runs, and its tool calls count on toward the limit of the turn. when it marks the last step as done it is asked to check the result before it tells you. `/set packages.tasks.finish false` turns the first part off. agents are not sent back: their answer ends their work.

`/todo add <task>` adds a task without opening the list, and `/todo clear` empties it.

the list is yours as much as the assistant's. the assistant is shown the list as it stands with every request while a task on it is open, and is told once when you changed it after it last wrote it, so a task you add, reorder or mark is what it works from. the list is appended to ordinary user text, or follows protected tool evidence as a separate message, not in the instructions at the top of a request, so a change to it does not make a provider read the whole conversation again. a list on which everything is done is not sent. it writes the list with one tool, `todo_write`, which replaces the whole list and is answered in place: no approval, one row in the transcript such as `tasks 1/3 · build the automaton`. nothing makes the assistant go on when it stops with tasks open: whether to continue is its own call.

each conversation has its own list, at most 30 items of 200 characters, a longer text being cut, saved under wraith's data directory in `todo/` so it is there when the conversation is resumed. the list and its page work in every mode. a file that is there but cannot be read, for example after an edit by hand, is left alone: the list stays empty, a change is refused with the path of the file, and it is read again once it is repaired or removed.

```lua
require("shroud").setup({
	{
		"erdajt/tasks.wraith",
		opts = {
			list_key = "alt+t", -- the key that opens and closes the list; false for none
			finish = true, -- send the assistant back to steps it left open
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
| `task_stop` | stops a running job and says how it ended |

each acts only on a job of the conversation that calls it. the id is the one a receipt, a result or a notification gave; the assistant is shown its first eight characters, and six or more are enough. output you chose to withhold from the assistant is never read, though such a job can still be stopped. wraith enforces both rules itself for any tool that is answered in place, and hands the tools output and job names with private values as references, which is also what a search matches against.

a reply names the job, says how it stands, says which lines it holds and the offset to ask for next, and ends with the lines themselves: everything the tool says comes before the output, so no line of output can pass for the tool's words.

the tools are answered in place: no approval, no job of their own, one row in the transcript such as `read run the tests · lines 1-80 of 412`. each call counts toward `execution.tool_calls` for the turn. wraith tells the assistant when a job finishes, so the tools are for reading and stopping, never for waiting.

to leave a part out:

```lua
require("shroud").setup({
	{ "erdajt/tasks.wraith", main = "wraith.tasks", opts = { tools = false } },
})
```

`strip = false` leaves the strip out instead, and `page = false` the page of jobs. `/history` and the outputs stay.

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

requires wraith host api 2 with the capabilities `job_buffers`, `jobs_share`, `editor_buffer`, `jobs_all` and `stop_asked`. an older wraith says that the package needs a newer one.

## development

format lua with [stylua](https://github.com/JohnnyMorganz/StyLua) 2.6.0 using the repository's [configuration](stylua.toml):

```sh
stylua --check --verify lua
```

wraith's integration tests drive the pinned commit of this package through the host: a waited command, its move to the background and its end, the page of jobs, an output that is followed, stopped, shared and edited, the history, reads and searches of finished, running and withheld jobs, and a stop. set `WRAITH_TASKS_SOURCE` to a checkout and run `go test ./internal/ui` in wraith's repository to test that instead of the pinned commit.

licensed under [gnu gpl v3](LICENSE).
