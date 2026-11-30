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

-- What is bound, so that a package made of anything is a package of a size: the words of a place (what each
-- of the places takes, as the program does), the places, the characters of a name or an address.
local MOST_COMMENT = 10000
local MOST_NEW = 100000
local MOST_EDIT = 100000
local MOST_PROMPT = 4000
local MOST_PLACES = 32
local MOST_NAME = 400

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

-- What is still to be put back once the first list has come (the lines are not there before, nor which list
-- is shown): `{ open, project, before, back }`, or nil.
local M = { pending = nil, stood = {} }

local function trimmed(words)
	return string.match(words, "^%s*(.-)%s*$") or ""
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

local function text(value, most)
	return type(value) == "string" and utf8.len(value) ~= nil and utf8.len(value) <= most and value or nil
end

local function whole(value)
	return type(value) == "number" and value >= 1 and value == math.floor(value) and value or nil
end

local function put_comments(told)
	if type(told) ~= "table" then
		return
	end
	local taken = 0
	for _, each in told do
		if type(each) == "table" and taken < MOST_PLACES then
			local id, words = text(each[1], MOST_NAME), text(each[2], MOST_COMMENT)
			if id ~= nil and words ~= nil and trimmed(words) ~= "" then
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
	-- (Each is taken or let go by itself: a title that is too long does not take the description with it.)
	local title, about = text(told.title, MOST_NAME) or "", text(told.about, MOST_NEW) or ""
	if trimmed(title) ~= "" or trimmed(about) ~= "" then
		new.put(title, about)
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
			local base, words = text(each.base, MOST_EDIT), text(each.words, MOST_EDIT)
			if id ~= nil and target ~= nil and base ~= nil and words ~= nil and words ~= base then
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
	local issue, words = text(told.issue, MOST_NAME), text(told.words, MOST_PROMPT)
	if issue ~= nil and words ~= nil and trimmed(words) ~= "" then
		work.put(issue, words)
	end
end

-- The issue that was open, and the pull request shown in its place: `{ id, pull = { url, number, title } }`.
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
			pull = { url = url, number = number, title = text(told.pull.title, MOST_NAME) or "" }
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
	if type(was) == "table" then
		put_comments(was.comments)
		put_new(was.new)
		put_edits(was.edits)
		put_prompt(was.prompt)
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
	M.stood = stood_of(texts())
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
-- left to be put back and leaves the package as the state stands now. The reply, or nil.
function memory.leave()
	if not S.remembered then
		return nil
	end
	local reply = settle()
	local now = texts()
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
	kept.keep(package(now), writing and QUIET or nil)
	return reply
end

return memory
