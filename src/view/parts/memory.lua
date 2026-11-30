-- What the page leaves with its program for when the terminal starts it again (it was updated, or the pane
-- moved to another computer): the page begins with nothing then, and the program's library gives back the
-- one value the page left (`lib/kept.lua`). The value is one package of what only the page holds and a
-- person would miss: the issue open (and the pull request shown in its place), the line the cursor is on,
-- the project open beside the projects, the list a search was made from, the project whose issues were gone
-- to from the projects, and the words written and not sent (a comment, a new issue, the edit of a
-- description or a comment, the words for an agent). What the program holds itself (the list shown, the
-- words of the filter, the groups folded) comes from the program as it always did, and is not in it, and
-- neither are the lines of the list, which are the program's answer. Putting the package back only reads:
-- nothing is sent again, and what asks a person (the palette, a question, a card, a form) is not put back;
-- the forms are not opened, they have the words when the person opens them.
--
-- It is left after every way into the page (`kit.at_end`), as the state stands, and the words written when
-- they stand still (a place that loses its words, which are sent, is left at once: what Linear has must
-- not come back). After the page failed and the program showed it again, the words are put back and the
-- places are not, and are left empty: they may be what failed.
--
-- The words are as the forms hold them (one that is longer than it can be sent is kept, and the form says
-- so as it did), but all of them together are held to a size the program takes in one message: a package
-- that is too long is refused, and the program then holds the one it took before, which may hold words
-- that were sent since. What does not fit is not left, whole.

local kept = require("../lib/kept")
local kit = require("../lib/kit")
local comment = require("./comment")
local edit = require("./edit")
local head = require("./head")
local list = require("./list")
local new = require("./new")
local panel = require("./panel")
local project = require("./project")
local work = require("./work")

local S = kit.S

local memory = {}

-- How long the words written stand still before they are left, seconds: they change with every key.
local QUIET = 0.5

-- What is bound, so that a package made of anything is a package of a size: the bytes of all the words
-- together (a message of the wire is a megabyte at most, and a byte of words may be six of JSON), the
-- places of words, the characters of a name or an address.
local BUDGET = 150000
local MOST_PLACES = 32
local MOST_NAME = 400
local MOST_NUMBER = 1000000000

-- The kinds of list a search can be gone to from (`lists.lua`): the page names the list it is to go back to
-- by one of them.
local LISTS = {
	mine = true,
	all = true,
	created = true,
	subscribed = true,
	inbox = true,
	projects = true,
	team = true,
	cycle = true,
	view = true,
	project = true,
	label = true,
}

-- `pending` is what is still to be put back once the first list has come (the lines are not there before,
-- nor which list is shown): `{ open, project, before, back }`, or nil. `stood` is the words as they stood
-- at the last way into the page; `value` is what was left then (`known` from the first).
local M = { pending = nil, stood = {}, known = false, value = nil }

-- The words without the white space at both ends (a pass of each way: a pattern for it takes a long run
-- of white space in the middle of words as long as the words are).
local function trimmed(words)
	local first = string.find(words, "%S")
	if first == nil then
		return ""
	end
	local last = #words
	while last > first do
		local byte = string.byte(words, last)
		if byte == 32 or (byte >= 9 and byte <= 13) then
			last -= 1
		else
			break
		end
	end
	return string.sub(words, first, last)
end

-- Whether two values of what is left (tables of tables, strings, numbers) are the same.
local function same(a, c)
	if a == c then
		return true
	end
	if type(a) ~= "table" or type(c) ~= "table" then
		return false
	end
	for key, value in a do
		if not same(value, c[key]) then
			return false
		end
	end
	for key in c do
		if a[key] == nil then
			return false
		end
	end
	return true
end

-- --- What is left ---------------------------------------------------------------------------------

-- The words written, as the page holds them now: by the issue (the comments, the words for an agent), the
-- issue and what is edited (the edits), and the draft of a new issue.
local function texts()
	local comments = {}
	for id, words in comment.words() do
		comments[#comments + 1] = { id, words }
	end
	table.sort(comments, function(a, c)
		return a[1] < c[1]
	end)
	local edits = edit.words()
	return {
		comments = #comments > 0 and comments or nil,
		new = new.words(),
		edits = #edits > 0 and edits or nil,
		prompt = work.words(),
	}
end

-- The bytes of words the package has room for yet (`BUDGET` less what is taken by `spend`).
local spent = 0

local function spend(size)
	if spent + size > BUDGET then
		return false
	end
	spent += size
	return true
end

-- The words that go in the package: all that fit in `BUDGET`, each place whole or not at all (words cut
-- short would be put back as the person's, and an edit saved from them would write the cut words).
local function fit(now)
	spent = 0
	local out = {}
	local comments = {}
	for _, each in now.comments or {} do
		if #comments < MOST_PLACES and spend(#each[1] + #each[2]) then
			comments[#comments + 1] = each
		end
	end
	out.comments = #comments > 0 and comments or nil
	if now.new ~= nil and spend(#now.new.title + #now.new.about) then
		out.new = now.new
	end
	if now.prompt ~= nil and spend(#now.prompt.issue + #now.prompt.words) then
		out.prompt = now.prompt
	end
	local edits = {}
	for _, each in now.edits or {} do
		if #edits < MOST_PLACES and spend(#each.issue + #each.target + #each.base + #each.words) then
			edits[#edits + 1] = each
		end
	end
	out.edits = #edits > 0 and edits or nil
	return out
end

-- The words that stand in each place, by place.
local function stood_of(now)
	local out = {}
	for _, each in now.comments or {} do
		out["comment:" .. each[1]] = each[2]
	end
	if now.new ~= nil then
		out["new:title"] = now.new.title
		out["new:about"] = now.new.about
	end
	for _, each in now.edits or {} do
		out["edit:" .. each.issue .. ":" .. each.target] = each.words
	end
	if now.prompt ~= nil then
		out["prompt:" .. now.prompt.issue] = now.prompt.words
	end
	return out
end

-- The package, as the page holds its state now (nil where it holds none).
local function package(now)
	local value = now
	local pending = M.pending
	if pending ~= nil then
		-- (The places wait for the first list: what was left is what is left.)
		value.open, value.project, value.before, value.back = pending.open, pending.project, pending.before, pending.back
	else
		value.open = panel.where()
		value.project = project.id()
		local before = S.scope == "search" and head.before() or nil
		value.before = before ~= nil and { kind = before.kind, id = before.id } or nil
		local back = project.can_go_back() and project.back() or nil
		value.back = back ~= nil and { id = back.id, name = back.name, words = back.words } or nil
	end
	-- (Where the cursor is to go, until the list has come that has it.)
	value.cursor = list.cursor_key()
	if next(value) == nil then
		return nil
	end
	return value
end

-- --- What is put back -----------------------------------------------------------------------------

-- A name or an address: a string of valid UTF-8 of at most `most` characters.
local function text(value, most)
	return type(value) == "string" and utf8.len(value) ~= nil and utf8.len(value) <= most and value or nil
end

-- Words: a string of valid UTF-8 that is no longer than the package can be.
local function words_of(value)
	return type(value) == "string" and #value <= BUDGET and utf8.len(value) ~= nil and value or nil
end

local function whole(value)
	return type(value) == "number" and value >= 1 and value <= MOST_NUMBER and value == math.floor(value) and value or nil
end

-- The id of a draft (a UUID, as the program makes it).
local function uuid(value)
	if type(value) == "string" and string.match(value, "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil then
		return value
	end
	return nil
end

local function put_comments(told)
	if type(told) ~= "table" then
		return
	end
	local taken = 0
	for _, each in told do
		if type(each) == "table" and taken < MOST_PLACES then
			local id, words = text(each[1], MOST_NAME), words_of(each[2])
			if id ~= nil and words ~= nil and trimmed(words) ~= "" and spend(#id + #words) then
				taken += 1
				comment.put(id, words)
			end
		end
	end
end

local function put_new(told)
	if type(told) ~= "table" then
		return
	end
	-- (Each is taken or let go by itself: a title that is not words does not take the description with it.)
	local title, about = words_of(told.title) or "", words_of(told.about) or ""
	if (trimmed(title) ~= "" or trimmed(about) ~= "") and spend(#title + #about) then
		new.put(title, about, uuid(told.draft))
	end
end

local function put_edits(told)
	if type(told) ~= "table" then
		return
	end
	local taken = 0
	for _, each in told do
		if type(each) == "table" and taken < MOST_PLACES then
			local id, target = text(each.issue, MOST_NAME), text(each.target, MOST_NAME)
			local base, words = words_of(each.base), words_of(each.words)
			if
				id ~= nil
				and target ~= nil
				and base ~= nil
				and words ~= nil
				and words ~= base
				and spend(#id + #target + #base + #words)
			then
				taken += 1
				edit.put(id, target, base, words)
			end
		end
	end
end

local function put_prompt(told)
	if type(told) ~= "table" then
		return
	end
	local issue, words = text(told.issue, MOST_NAME), words_of(told.words)
	if issue ~= nil and words ~= nil and trimmed(words) ~= "" and spend(#issue + #words) then
		work.put(issue, words)
	end
end

-- The issue that was open, and the pull request shown in its place: `{ id, pull = { url, number } }`.
local function open_of(told)
	if type(told) ~= "table" then
		return nil
	end
	local id = text(told.id, MOST_NAME)
	if id == nil then
		return nil
	end
	local pull = nil
	if type(told.pull) == "table" then
		local url, number = text(told.pull.url, MOST_NAME), whole(told.pull.number)
		if url ~= nil and number ~= nil and string.match(url, "^https://github%.com/[^/]+/[^/]+/pull/") ~= nil then
			pull = { url = url, number = number }
		end
	end
	return { id = id, pull = pull }
end

local function before_of(told)
	if type(told) ~= "table" or type(told.kind) ~= "string" or LISTS[told.kind] ~= true then
		return nil
	end
	local id = told.id ~= nil and text(told.id, MOST_NAME) or nil
	if told.id ~= nil and id == nil then
		return nil
	end
	return { kind = told.kind, id = id }
end

local function back_of(told)
	if type(told) ~= "table" then
		return nil
	end
	local id, words = text(told.id, MOST_NAME), text(told.words or "", MOST_NAME)
	local name = text(told.name or "", MOST_NAME)
	if id == nil or words == nil or name == nil then
		return nil
	end
	return { id = id, name = name, words = words }
end

-- What the page was left, put back, before the first list is told (`data.lua`). `failed`: the page failed and
-- was shown again. The reply, or nil.
function memory.restore(was, failed)
	M.pending = nil
	M.known, M.value = false, nil
	spent = 0
	if type(was) == "table" then
		put_comments(was.comments)
		put_new(was.new)
		put_prompt(was.prompt)
		put_edits(was.edits)
		if not failed then
			local cursor = text(was.cursor, MOST_NAME)
			if cursor ~= nil and string.match(cursor, "^[igp]:") ~= nil then
				list.hold(cursor)
			end
			local pending = {
				open = open_of(was.open),
				project = text(was.project, MOST_NAME),
				before = before_of(was.before),
				back = back_of(was.back),
			}
			if next(pending) ~= nil then
				M.pending = pending
			end
		end
	end
	M.stood = stood_of(fit(texts()))
	return true
end

-- --- Putting back what has to wait for the list ---------------------------------------------------------

-- The first list has come: what was left of the places that are of the list shown is put back where the list
-- is the one they were left in. The issue open is opened as a press on its line opens it, or asked for where
-- the list has no line of it. The reply, or nil.
local function settle()
	local want = M.pending
	if want == nil or S.issues == nil or S.issues.listing == "loading" then
		return nil
	end
	M.pending = nil
	if want.before ~= nil and S.scope == "search" then
		head.put_before(want.before)
	end
	if want.back ~= nil and S.scope == "project" and S.list_id == want.back.id then
		project.put_back(want.back)
	end
	if want.project ~= nil and S.scope == "projects" then
		local item = list.item_of("p:" .. want.project)
		if item ~= nil then
			project.show(item)
		end
	end
	if want.open ~= nil then
		panel.restore(want.open.id, want.open.pull)
	end
	return true
end

-- --- Leaving it -----------------------------------------------------------------------------------

-- Told as every way into the page is done (an event, an answer, a message of a topic): puts back what is
-- left to be put back and leaves the package as the state stands now, where it is not what was left last
-- (the places at once, the words when they stand still). The reply, or nil.
function memory.leave()
	if not S.remembered then
		return nil
	end
	local reply = settle()
	panel.settle_pull()
	local now = fit(texts())
	local stood = stood_of(now)
	-- (Words are being written where a place has others than it had; one that has lost its words is not.)
	local writing = false
	for place, words in stood do
		if M.stood[place] ~= words then
			writing = true
			break
		end
	end
	M.stood = stood
	local value = package(now)
	if M.known and same(value, M.value) then
		return reply
	end
	M.known, M.value = true, value
	kept.keep(value, writing and QUIET or nil)
	return reply
end

return memory
