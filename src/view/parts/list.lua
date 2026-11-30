-- The list: the groups of the issues as lines, the line the cursor is on, and what moves it and what
-- a press on a line does (a group's line folds it; an issue's is chosen). The program holds the
-- model (what the filter lets through, the groups, the order); the page keeps the cursor and draws
-- the lines that are in view.

local kit = require("../lib/kit")
local virtual = require("../lib/virtual")
local row = require("./row")

local b, u, S, SIZE, act = kit.b, kit.u, kit.S, kit.SIZE, kit.act

local list = {}

local ID = "list"
local HEAD = SIZE.row + SIZE.group_gap

-- The lines as the program last told them: `items` one for each (`{ kind, key, group, row }`),
-- `tops` where each starts (and where the last ends), `at` the place of a key, and the groups that
-- are further along than the first of their kind.
-- `moves` counts the times the person put the cursor somewhere (a key, a press), not the times a new list
-- moved it; `seen` is the scope and the filter the lines were last made for.
local L = { items = {}, tops = { 0 }, at = {}, late = {}, cursor = nil, cursor_group = nil, marks = {}, moves = 0, seen = nil, hold = nil }
list.state = L

-- The height of the line at the end of a list that Linear has more of than the program takes.
local NOTE = 44

-- The room under the last line of the list (what `virtual` is told: `trail`).
local TRAIL = 6

-- Whether the list shown has that line (it is whole: the lines have come and are the 500 that changed last).
local function cut()
	return S.issues ~= nil and S.issues.listing == "ready" and S.issues.counts.shownCut == true
end

local function index_of(key)
	return key ~= nil and L.at[key] or nil
end

-- The line the cursor goes to where its line is gone from a list of the same view (the issue was done,
-- given to someone else; the project went to another state): the next one that is still there, else the
-- one before.
local function neighbour(old_items, old_at, key, at)
	local index = old_at[key]
	if index == nil then
		return nil
	end
	for step = index + 1, #old_items do
		local item = old_items[step]
		if (item.kind == "issue" or item.kind == "project") and at[item.key] ~= nil then
			return item.key
		end
	end
	for step = index - 1, 1, -1 do
		local item = old_items[step]
		if (item.kind == "issue" or item.kind == "project") and at[item.key] ~= nil then
			return item.key
		end
	end
	return nil
end

-- The cursor goes to the line `key` once the list has it (the line the cursor was left on).
function list.hold(key)
	L.hold = key
end

-- The key of the line the cursor is on, or the one it is to go to (where a list has not come to have it),
-- or nil.
function list.cursor_key()
	return L.hold or L.cursor
end

-- The state of the issue of `item`, a line of the list: its own where the line says it (the inbox's
-- groups are not states), else its group's. `{ name, kind }`.
function list.state_of(item)
	if item.row ~= nil and item.row.state ~= nil then
		return item.row.state
	end
	return { name = item.group.name, kind = item.group.kind }
end

-- What the program told: the lines made again from it, the cursor kept where it still stands (or on
-- the head of its group, where its line is gone with a fold, or on the first issue).
function list.load(snapshot)
	local items, tops, at, late = {}, { 0 }, {}, {}
	local seen_started = false
	local first_issue = nil
	for _, group in snapshot.groups do
		if group.kind == "started" then
			late[group.key] = seen_started
			seen_started = true
		end
		local key = "g:" .. group.key
		items[#items + 1] = { kind = "group", key = key, group = group }
		at[key] = #items
		tops[#items + 1] = tops[#items] + HEAD
		for _, issue in group.rows or {} do
			local issue_key = "i:" .. issue.id
			items[#items + 1] = { kind = "issue", key = issue_key, row = issue, group = group }
			at[issue_key] = #items
			tops[#items + 1] = tops[#items] + SIZE.row
			first_issue = first_issue or issue_key
		end
		-- (The list of projects holds projects in the place of issues: a line of each, the same height.)
		for _, project in group.projects or {} do
			local project_key = "p:" .. project.id
			items[#items + 1] = { kind = "project", key = project_key, row = project, group = group }
			at[project_key] = #items
			tops[#items + 1] = tops[#items] + SIZE.row
			first_issue = first_issue or project_key
		end
	end
	local old_items, old_at = L.items, L.at
	L.items, L.tops, L.at, L.late = items, tops, at, late
	local view = snapshot.scope .. ":" .. (snapshot.listId or "") .. "\n" .. snapshot.filter
	local same_view = L.seen == view
	L.seen = view
	local was = L.cursor
	if L.at[L.cursor] == nil then
		-- Where the cursor's line is gone: on the head of its group where the group is folded; where the
		-- view is the same and the issue left it (a change took it out), on its neighbour; else (a filter
		-- took the issue away) on the first issue.
		local head = L.cursor_group ~= nil and items[at["g:" .. L.cursor_group] or 0] or nil
		local near = nil
		local lined = was ~= nil and (string.sub(was, 1, 2) == "i:" or string.sub(was, 1, 2) == "p:")
		if same_view and lined and not (head ~= nil and head.group.closed) then
			near = neighbour(old_items, old_at, was, at)
		end
		L.cursor = head ~= nil and head.group.closed and head.key or near or first_issue or (head and head.key)
		-- (Not a move of the person's: the issue open is not let go of for it.)
		local index = L.at[L.cursor]
		if index ~= nil then
			virtual.reveal(ID, index, #L.items, SIZE.row, 0, L.tops)
		end
	end
	-- The line the cursor was left on, when the page began anew: where it is in the first list that has come,
	-- else the cursor is where a new list puts it. (Not a move of the person's.)
	if L.hold ~= nil and snapshot.listing ~= "loading" then
		local index = L.at[L.hold]
		if index ~= nil then
			L.cursor = L.hold
			virtual.reveal(ID, index, #L.items, SIZE.row, 0, L.tops)
		end
		L.hold = nil
	end
	local found = L.items[L.at[L.cursor] or 0]
	L.cursor_group = found and found.group.key or nil
	-- What is selected is only what can still be seen: a line a filter or a fold took away is not.
	for key in L.marks do
		if L.at[key] == nil then
			L.marks[key] = nil
		end
	end
end

-- How many issues are selected.
function list.marked()
	local count = 0
	for _ in L.marks do
		count += 1
	end
	return count
end

-- The ids of the issues selected, in the order of the list.
function list.marked_ids()
	-- (The marks are few: their places are sorted, and the lines are not all passed.)
	local places = {}
	for key in L.marks do
		local place = L.at[key]
		if place ~= nil then
			places[#places + 1] = place
		end
	end
	table.sort(places)
	local ids = {}
	for _, place in places do
		local item = L.items[place]
		if item.kind == "issue" then
			ids[#ids + 1] = item.row.id
		end
	end
	return ids
end

-- Selects or lets go of the issue of `key`.
function list.toggle_mark(key)
	local item = L.items[L.at[key] or 0]
	if item == nil or item.kind ~= "issue" then
		return false
	end
	L.marks[key] = (not L.marks[key]) or nil
	return true
end

-- Selects the issue of the cursor's line; returns whether there is one.
function list.mark_current()
	local item = list.current()
	if item ~= nil and item.kind == "issue" then
		L.marks[item.key] = true
		return true
	end
	return false
end

function list.select_all()
	for _, item in L.items do
		if item.kind == "issue" then
			L.marks[item.key] = true
		end
	end
end

function list.clear_marks()
	table.clear(L.marks)
end

-- The line of the issue with Linear's `id`, or nil.
function list.issue(id)
	local item = L.items[L.at["i:" .. id] or 0]
	return item ~= nil and item.row or nil
end

function list.count()
	return #L.items
end

-- The item the cursor is on, or nil.
function list.current()
	return L.items[L.at[L.cursor] or 0]
end

-- How many times the person has put the cursor somewhere.
function list.moves()
	return L.moves
end

-- The line of the issue with Linear's `id` (`{ kind, key, group, row }`), or nil.
function list.item(id)
	local item = L.items[L.at["i:" .. id] or 0]
	return item
end

-- The line of the issue whose identifier is `identifier` (`ACM-412`), or nil.
function list.find_issue(identifier)
	for _, item in L.items do
		if item.kind == "issue" and item.row.identifier == identifier then
			return item
		end
	end
	return nil
end

-- Puts the cursor on `key` and scrolls it into view.
local function put(key)
	local index = index_of(key)
	if index == nil then
		return false
	end
	L.moves += 1
	L.cursor = key
	L.cursor_group = L.items[index].group.key
	virtual.reveal(ID, index, #L.items, SIZE.row, 0, L.tops)
	if index == #L.items and cut() then
		-- The last line is the cursor's: the line that says the list was cut is under it, and is shown.
		local view = virtual.views[ID] or 480
		kit.scroll_to(ID, math.max(L.tops[#L.tops] + NOTE + TRAIL - view, 0))
	end
	return true
end

-- Puts the cursor on the line of `key`, where the list holds it. Whether it does.
function list.go_to(key)
	return put(key)
end

-- The line of `key` (`{ kind, key, group, row }`), or nil.
function list.item_of(key)
	return L.items[L.at[key] or 0]
end

-- Whether the line of `key` is selected.
function list.is_marked(key)
	return L.marks[key] == true
end

-- Puts the cursor on the line of `key` (a right press does, for the menu is of the line it is on).
function list.focus(key)
	return put(key)
end

-- Puts the cursor on the issue with Linear's `id` and scrolls it into view. Its line, or nil where it
-- is not in the list.
function list.reveal_issue(id)
	local key = "i:" .. id
	if not put(key) then
		return nil
	end
	return L.items[L.at[key]]
end

-- Moves the cursor as `name` says ("down", "up", "first", "last", "page_down", "page_up"). Whether it
-- moved.
function list.move(name)
	local count = #L.items
	if count == 0 then
		return false
	end
	local at = index_of(L.cursor)
	local page = math.max(math.floor((virtual.views[ID] or 480) / SIZE.row) - 1, 1)
	local to
	if name == "down" then
		to = at and at + 1 or 1
	elseif name == "up" then
		to = at and at - 1 or count
	elseif name == "first" then
		to = 1
	elseif name == "last" then
		to = count
	elseif name == "page_down" then
		to = at and at + page or 1
	else
		to = at and at - page or count
	end
	to = math.min(math.max(to, 1), count)
	local moved = L.items[to].key ~= L.cursor
	put(L.items[to].key)
	return moved
end

-- Takes the cursor to the issue after (`way` 1) or before (-1) the line it is on, past the heads of
-- the groups: what moves it where the list is not on the page and a head would be nowhere to be
-- seen. Whether it moved.
function list.step_issue(way)
	local at = index_of(L.cursor) or (way > 0 and 0 or #L.items + 1)
	local to = at + way
	while to >= 1 and to <= #L.items do
		local item = L.items[to]
		if item.kind == "issue" or item.kind == "project" then
			return put(item.key)
		end
		to += way
	end
	return false
end

-- Folds (`closed` true) or opens (false) the group of the cursor's line, or turns it over (nil);
-- the program is asked and tells the new list.
function list.fold(closed)
	local item = list.current()
	if item == nil then
		return false
	end
	local group = item.group
	if closed == nil then
		closed = not group.closed
	end
	if closed == (group.closed == true) then
		return false
	end
	-- The cursor goes to the head of the group it folds, where it will be when the lines are gone.
	if closed then
		L.cursor, L.cursor_group = "g:" .. group.key, group.key
		L.moves += 1
	end
	S.closed[group.key] = closed
	act.view({ closed = S.closed })
	return true
end

-- A press on the lines: the one it landed on takes the cursor, and a group's head turns over too (the
-- line opens when the button comes up on it: `list.released`). Whether the press was on a line.
function list.press(event)
	if (event.button or "left") ~= "left" then
		return false
	end
	local hit = b.layout.hit({ x = event.x, y = event.y })
	if hit ~= nil and string.sub(hit, 1, 6) == "agent:" then
		-- The agent's mark: the keyboard goes to its pane, and the cursor stays where it was.
		act.go_to_agent(string.sub(hit, 7))
		return true
	end
	if hit ~= nil and string.sub(hit, 1, 6) == "check:" then
		-- (While the form is open what it is for is let go of by its own boxes, which the keyboard
		-- reaches too: the list's boxes are not a way to add to it, which only the pointer could do.)
		if S.work_open then
			return true
		end
		local box = string.sub(hit, 7)
		put(box)
		list.toggle_mark(box)
		return true
	end
	if hit == nil or string.sub(hit, 1, 4) ~= "row:" then
		return false
	end
	local key = string.sub(hit, 5)
	if index_of(key) == nil then
		return false
	end
	put(key)
	local item = L.items[index_of(key)]
	if item.kind == "group" then
		-- A double press is one press on a head that turned over once.
		if (event.count or 1) < 2 then
			list.fold(nil)
		end
	end
	return true
end

-- The button came up on the line it went down on (`armed`, `over`: the names under the pointer then
-- and now): an issue (or a project) opens beside the list with one click, as Linear opens it. Not where
-- the line was dragged away, out of the page or to another line. Whether it was one.
function list.released(armed, over)
	if armed == nil or armed ~= over or string.sub(armed, 1, 4) ~= "row:" then
		return false
	end
	local item = L.items[index_of(string.sub(armed, 5)) or 0]
	if item == nil or item.kind == "group" then
		return false
	end
	act.open_issue(item)
	return true
end

-- Enter on the cursor's line: a group's head turns over, and an issue opens beside the list.
function list.open()
	local item = list.current()
	if item == nil then
		return false
	end
	if item.kind == "group" then
		return list.fold(nil)
	end
	act.open_issue(item)
	return true
end

-- A key for the cursor. `in_field` is the keyboard being in a field: then only the arrows are the
-- list's, and the words stay in the field. Whether the key was taken.
local NAMES = { up = "up", down = "down", home = "first", ["end"] = "last", page_up = "page_up", page_down = "page_down" }
local LETTERS = { j = "down", k = "up" }

function list.key(event, in_field)
	local mods = event.mods or {}
	if mods.command or mods.control or mods.alt then
		return false
	end
	local name = NAMES[event.key]
	if name == nil and not in_field and not mods.shift then
		name = LETTERS[event.key]
	end
	if name ~= nil then
		if in_field and name ~= "up" and name ~= "down" then
			return false
		end
		if mods.shift and (name == "up" or name == "down") then
			-- Shift and an arrow selects the line it leaves and the one it comes to.
			list.mark_current()
			list.move(name)
			list.mark_current()
			return true
		end
		list.move(name)
		return true
	end
	-- Enter opens the line the cursor is on, and so does `o` (Linear's key for it).
	if (event.key == "enter" or (event.key == "o" and not mods.shift)) and not in_field then
		list.open()
		return true
	end
	return false
end

-- The line at the end of a list of `shown` issues that Linear has more of.
function list.note(shown)
	local words = string.format("The %d issues changed last. Filter them, or go to a list, for the others.", shown)
	if S.scope == "inbox" then
		words = "The latest of your inbox. The rest of it is in Linear."
	elseif S.scope == "projects" then
		words = string.format("The %d projects changed last. The others are in Linear.", shown)
	end
	return b.div():id("list-cut"):h(NOTE):no_shrink():row():items_center():px(19):child(
		b.text(words):text_size(SIZE.small):color("dim"):wrap():min_w(0):grow(1)
	)
end

-- The lines in view, and the room under them.
function list.view(room, panel_open)
	local any = list.marked() > 0
	local o = {
		scope = S.scope,
		labels = not panel_open and room >= SIZE.labels,
		who = not panel_open and room >= SIZE.assignee,
		-- (Where the list is narrow, a line of the inbox says what its notification is about, not whose.)
		noted = room >= SIZE.noted,
	}
	-- A list Linear has more of than the program takes says so at its end, as a line that is not one
	-- of the list's (the cursor does not stop on it): which ones it holds and what to do for the others.
	local tops, count = L.tops, #L.items
	if cut() then
		tops = table.clone(L.tops)
		tops[#tops + 1] = tops[#tops] + NOTE
		count += 1
	end
	return virtual.virtual(ID, count, SIZE.row, function(index)
		if index > #L.items then
			return list.note(S.issues.counts.shown)
		end
		local item = L.items[index]
		local name = row.name(item.key)
		local selected = item.key == L.cursor
		local look = {
			selected = selected,
			hovered = u:hovered(name),
			marked = L.marks[item.key] == true,
			working = item.kind == "issue" and S.issues.working ~= nil and S.issues.working[item.row.id] or nil,
			changing = item.kind == "issue" and act.busy ~= nil and act.busy(item.row.id) or false,
			check = any or selected or u:hovered(name) or u:hovered(row.check_name(item.key)),
		}
		if item.kind == "group" then
			return row.group(item, look, L.late[item.group.key] == true)
		elseif item.kind == "project" then
			return row.project(item, look, o)
		end
		return row.issue(item, look, o)
	end, { tops = tops, px = 0, trail = TRAIL })
end

-- The room the list has to scroll in, as laid out: what `reveal` needs.
function list.settle()
	local extent = b.layout.scroll_extent(ID)
	if extent ~= nil and virtual.views[ID] ~= extent.view then
		virtual.views[ID] = extent.view
		return true
	end
	return false
end

return list
