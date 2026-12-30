-- keys reads and names keys: settings say alt+j, a mapping says <A-j>.
local M = {}

-- notation turns a key as a setting names it into a mapping's notation. one that has it already stays as it is.
function M.notation(key)
	if key == "" or key:match("^<.+>") then
		return key
	end

	local prefix = ""
	while true do
		local name, rest = key:match("^(%a+)%+(.+)$")
		local letter = name and ({ ctrl = "C-", alt = "A-", shift = "S-" })[name]
		if not letter then
			break
		end
		prefix, key = prefix .. letter, rest
	end
	if key == "<" then
		key = "lt"
	end
	if prefix == "" and #key == 1 then
		return key
	end
	return "<" .. prefix .. key .. ">"
end

-- spoken writes a mapping's keys the way a person says them: "<A-e>" is alt+e, "<Esc><Esc>" is esc esc.
function M.spoken(keys)
	local parts, at = {}, 1
	while at <= #keys do
		local inner = keys:match("^<([^>]+)>", at)
		if inner then
			at = at + #inner + 2
			local prefix = ""
			while inner:match("^[CASMcasm]%-.") do
				prefix = prefix .. ({ c = "ctrl+", a = "alt+", m = "alt+", s = "shift+" })[inner:sub(1, 1):lower()]
				inner = inner:sub(3)
			end
			inner = ({ cr = "enter", lt = "<", space = "space" })[inner:lower()]
				or #inner > 1 and inner:lower()
				or inner
			parts[#parts + 1] = prefix .. inner
		else
			parts[#parts + 1] = keys:sub(at, at)
			at = at + 1
		end
	end
	return table.concat(parts, " ")
end

return M
