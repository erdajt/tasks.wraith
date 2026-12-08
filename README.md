# tasks

a strip above the prompt of wraith that shows what is running in the conversation on screen: the command the assistant is waiting on, and the commands and agents that work in the background.

```
● scan the lab · 12s · ctrl+b to run in background
└ $ nmap -sV 10.0.0.5
○ agent · check other ports · 1m 04s
```

a job is named by the title the assistant gave the command, by a tool call's name and subject, or by the command itself. the command a turn waits on comes first, with the key that hands it to the background; every other job has one row. the strip takes at most six rows from the conversation, counts the jobs that do not fit, and gives the rows back when nothing runs. `/jobs` opens the full list with output.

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

requires wraith host api 2 with `wraith.capabilities.activity_region` and `wraith.capabilities.job_event_labels`.

## development

format lua with [stylua](https://github.com/JohnnyMorganz/StyLua) 2.6.0 using the repository's [configuration](stylua.toml):

```sh
stylua --check --verify lua
```

wraith's integration tests drive the pinned commit of this package through the host: a waited command, its move to the background and its end.

licensed under [gnu gpl v3](LICENSE).
