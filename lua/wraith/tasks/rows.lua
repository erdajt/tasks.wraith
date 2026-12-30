-- rows measures and shortens what stands on the rows of a page.
local M = {}

-- runes counts the characters of a text: rows and spans are placed by character, not by byte.
function M.runes(text)
	return #text - #text:gsub("[^\128-\191]+", "")
end

-- cut shortens text to a number of characters.
function M.cut(text, limit)
	if #text <= limit or M.runes(text) <= limit then
		return text
	end
	local kept, count = {}, 0
	for character in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		count = count + 1
		if count >= limit then
			break
		end
		kept[#kept + 1] = character
	end
	return table.concat(kept) .. "…"
end

-- plain splits a text into lines a buffer can hold, without what a terminal would act on.
function M.plain(text)
	local lines = {}
	for line in
		(text:gsub("\r\n", "\n"):gsub("[%z\1-\8\11-\31\127]", ""):gsub("\194[\128-\159]", "") .. "\n"):gmatch("(.-)\n")
	do
		lines[#lines + 1] = M.cut(line, 16000)
	end
	return lines
end

-- first is the first line of a text that says something, cut to a number of characters, however long the text is.
function M.first(text, limit)
	text = text:gsub("^%s+", "")
	if #text > 5 * limit then
		text = text:sub(1, 5 * limit):gsub("[\194-\244][\128-\191]*$", "")
	end
	return M.cut(M.plain(text)[1], limit)
end

-- elapsed says how long a job has run the way a person would.
function M.elapsed(seconds)
	if seconds < 60 then
		return seconds .. "s"
	end
	if seconds < 3600 then
		return string.format("%dm %02ds", math.floor(seconds / 60), seconds % 60)
	end
	return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

-- under is the number of the row a cursor stands on, given as characters from the start of the buffer.
function M.under(buffer, cursor)
	local row = 1
	for _, line in ipairs(wraith.buffers.get(buffer).lines) do
		local count = M.runes(line)
		if cursor <= count then
			break
		end
		cursor, row = cursor - count - 1, row + 1
	end
	return row
end

return M
