-- The issue beside the list: what a row does not carry (its description and its comments, asked of the
-- program when the issue is opened and kept until the lists come again), under the identifier, the
-- title and what the row knew.
-- The text of an issue is written by others: it is shown as text (markdown, drawn by the kit's
-- library), and a link in it opens only where the person presses it.

local markdown = require("@pencere/markdown")
local kit = require("../lib/kit")
local change = require("./change")
local comment = require("./comment")
local attach = require("./attach")
local edit = require("./edit")
local commands = require("./commands")
local icons = require("./icons")
local pull = require("./pull")
local list = require("./list")
local pictures = require("./pictures")
local picker = require("./picker")
local values = require("./values")

local b, u, S, SIZE, act = kit.b, kit.u, kit.S, kit.SIZE, kit.act

local panel = {}

-- The issue open: what the row knew of it when it was opened (`{ id, identifier, title, priority, labels,
-- state }`: all it says where the list has the issue no more and the program has not told yet), and
-- what the program told of it, by id: `{ status = "loading" | "ready" | "failed", issue, error, at }`,
-- `at` being the lists it was asked under (their `updated`). The program lets go of the issues it kept
-- when Linear is asked for the lists again (Refresh, the five minutes, an issue made): an issue told
-- under older lists is asked for again when it is opened, and the issue open as the lists come; what is
-- shown stays until the new words come. `asked` numbers the questions of each issue and `told` is the
-- number of the one whose answer is shown: an answer older than it is not shown. `again` is the id of
-- the issue open while it is asked for again as the lists came from Linear (the line over the page,
-- lit while they were asked for, stays until it has come).
-- `pin` is set while a change of the issue is on its way or has just been made: the issue stays open
-- (it may have left the list) until the cursor is moved by the person (`{ id, moves }`). `near` is
-- the id of an issue the person came to from the one that was open, which the list does not hold.
-- `restoring` is the issue left open that is being asked for, where the list has no line of it
-- (`panel.restore`: `{ n, id, pull }`); it stays where it could not be asked for, for the next time.
-- `wanted` is the pull request left shown, until the issue it was shown for tells it has it (`{ id, pull }`).
-- `serial` numbers the menu of the neighbours (a pick of an older one is not one).
-- `room` is the points the text of an issue has across, as it was drawn last (the pictures of the text
-- are no wider).
-- (`width` is what the person sized what stands beside the list to, or nil: `panel.width`. `pull` is the
-- pull request shown in the place of the issue, or nil: `{ issue, url, number, title, repository,
-- status, data, error, serial }`.)
local P = { open = nil, kept = {}, asked = {}, told = {}, again = nil, pin = nil, near = nil, serial = 0, room = 400, width = nil, pull = nil, linked = 0, restoring = nil, wanted = nil }
panel.state = P

-- The box that scrolls: the description and the comments.
local SCROLL = "panel-scroll"

-- The most what stands beside the list takes of a page `page` points wide: what leaves the list the
-- room of the fullest head it can have beside the least of it (past the edge between them): the whole
-- head, else the head with New issue, else the head in one row; and never less than the least. (Where
-- the head cannot be whole the issue is not made narrower for it: it would not be whole either way.)
local HEADS = { SIZE.wide, SIZE.roomy, SIZE.named, SIZE.stacked }
-- (A head with the tabs needs the tabs' more for each, and at its narrowest `tabbed_least`.)
local TABBED = {
	SIZE.wide + SIZE.tabs_extra,
	SIZE.roomy + SIZE.tabs_extra,
	SIZE.named + SIZE.tabs_extra,
	SIZE.tabbed_least,
}
function panel.most(page)
	for _, head in page >= SIZE.tabs_from and TABBED or HEADS do
		local most = page - SIZE.edge - head
		if most >= SIZE.side_least then
			return most
		end
	end
	return SIZE.side_least
end

-- The room the issue (or a form) takes beside the list, the page this wide, points: as wide as the
-- person left it (its edge dragged, or the keys), or until they do a part of the page up to
-- `SIZE.side_most`; held between the least (the three buttons over an issue are whole) and what leaves
-- the list its whole head. A pane too narrow for both gives it the whole of it.
function panel.width(page)
	if page < SIZE.beside then
		return page
	end
	local want = P.width or math.min(SIZE.side_most, page * SIZE.side_share)
	return math.floor(math.min(math.max(want, SIZE.side_least), panel.most(page)) + 0.5)
end

-- Keeps the width the person sized it to (the page's width holds it between its bounds).
function panel.keep(width)
	P.width = width
end
-- (The width the person left it at before, which `boot` tells.)
act.keep_width = panel.keep

function panel.is_open()
	return P.open ~= nil
end

-- The id of the issue open, or nil.
function panel.id()
	return P.open and P.open.id or nil
end

-- What the program told of the open issue, when it has.
function panel.detail()
	local entry = P.open and P.kept[P.open.id]
	return entry ~= nil and entry.status == "ready" and entry.issue or nil
end

-- The lists the program told last (when they came): what is asked now is asked under them.
local function lists_at()
	return S.issues ~= nil and S.issues.updated or nil
end

-- A new question of the issue `id`: its number.
local function question(id)
	local n = (P.asked[id] or 0) + 1
	P.asked[id] = n
	return n
end

-- Whether the answer to the question `n` of the issue `id` is newer than what is shown of it: it is
-- then what is shown.
local function newer(id, n)
	if n <= (P.told[id] or 0) then
		return false
	end
	P.told[id] = n
	return true
end

-- Shows what the program told of the issue `id`.
local function keep(id, issue, at)
	P.kept[id] = { status = "ready", issue = issue, at = at }
	if P.open ~= nil and P.open.id == id then
		pictures.track(id, issue)
	end
end

local function ask(id)
	local n, at = question(id), lists_at()
	P.kept[id] = { status = "loading", at = at }
	kit.call("issue", { id = id }, function(result, err)
		if not newer(id, n) then
			return true
		end
		if err then
			P.kept[id] = { status = "failed", error = err.message or err.code, at = at }
		else
			keep(id, result, at)
		end
		return true
	end)
end

-- Asks again for the issue open, without a loading: what is shown stays until it comes (and where it
-- does not come). `done` is called when it has. Whether it asked (it does not where the issue is not
-- the one open).
function panel.reask(id, done)
	if P.open == nil or P.open.id ~= id then
		return false
	end
	local n, at = question(id), lists_at()
	kit.call("issue", { id = id }, function(result, err)
		if not err and newer(id, n) then
			keep(id, result, at)
		end
		done()
		return true
	end)
	return true
end

-- The lists came (`lit`: while the line over the page said Linear was asked for them). The issue open,
-- told under older lists, is asked for again, and the line stays until it has come where it was lit.
-- Where it does not come, what is shown stays, and the next lists ask again.
function panel.listed(lit)
	local id = P.open and P.open.id or nil
	local entry = id ~= nil and P.kept[id] or nil
	if entry == nil or entry.status == "loading" or entry.at == lists_at() then
		return
	end
	if entry.status == "failed" then
		ask(id)
		return
	end
	entry.at = lists_at()
	if lit then
		P.again = id
	end
	panel.reask(id, function()
		if P.again == id then
			P.again = nil
		end
	end)
end

-- Whether the issue open is asked for again as the lists came from Linear (the line over the page
-- stays).
function panel.again()
	return P.again ~= nil and P.open ~= nil and P.open.id == P.again
end

-- Asks the program for the issue `id`, just opened, unless what it told is of the lists that came last:
-- told under older lists, it is shown as it was told until it comes again.
local function bring(id)
	local entry = P.kept[id]
	if entry == nil or entry.status == "failed" then
		ask(id)
	elseif entry.status == "ready" and entry.at ~= lists_at() then
		entry.at = lists_at()
		panel.reask(id, function() end)
	end
end

-- Lets go of the pull request shown, and of the asking of GitHub for it where that is on its way
-- (`gh` is stopped).
local function let_go_of_pull()
	if P.pull ~= nil and P.pull.calling ~= nil and P.pull.status == "loading" then
		b.cancel(P.pull.calling)
	end
	P.pull = nil
end

-- What the page began again with of the issue left open (it, and the pull request left shown) is the
-- person's to go on from once they open an issue or put one away.
local function moved_on()
	P.restoring = nil
	P.wanted = nil
end

-- Opens the issue of the list's line `item` beside the list (and asks the program for it, unless it
-- has it).
function panel.show(item)
	if item == nil or item.kind ~= "issue" then
		return false
	end
	local row = item.row
	P.pin = nil
	P.near = nil
	if P.open == nil or P.open.id ~= row.id then
		moved_on()
	end
	if P.open ~= nil and P.open.id ~= row.id then
		-- (A pull request shown is the issue's: going to another issue leaves it.)
		let_go_of_pull()
		-- Another issue is read from its top, not from where the one before was left.
		kit.scroll_to(SCROLL, 0)
	end
	P.open = {
		id = row.id,
		identifier = row.identifier,
		title = row.title,
		priority = row.priority,
		labels = row.labels,
		state = list.state_of(item),
		late = false,
	}
	bring(row.id)
	return true
end

function panel.close()
	if P.open ~= nil then
		moved_on()
	end
	P.open = nil
	P.pin = nil
	P.near = nil
	let_go_of_pull()
end

-- --- Staying on an issue the person changed ----------------------------------------------------------

-- A change of the issues `ids` is on its way: where the issue open is one of them, it stays open
-- (the change may take it out of the list, and the cursor goes to its neighbour) until the cursor is
-- moved by the person.
function panel.hold(ids)
	if P.open == nil then
		return
	end
	for _, id in ids do
		if id == P.open.id then
			P.pin = { id = id, moves = list.moves() }
		end
	end
end

-- The id of the issue open where the person came to it from another and the list does not hold it, and
-- the cursor has not been moved since: the keys are its then, as its buttons are, and not those of the
-- line the cursor was left on. Else nil.
function panel.foreign()
	if P.open ~= nil and P.near == P.open.id and panel.held() then
		return P.open.id
	end
	return nil
end

-- Whether the issue open is held: it is what the person changed and the cursor has not been moved since.
function panel.held()
	local pin = P.pin
	if pin == nil then
		return false
	end
	if P.open == nil or P.open.id ~= pin.id or list.moves() ~= pin.moves then
		P.pin = nil
		return false
	end
	return true
end

-- Forgets what the program told of the issue: it has been changed, and is asked again when it is opened
-- (an answer on its way is of before).
function panel.forget(id)
	if P.open == nil or P.open.id ~= id then
		P.kept[id] = nil
		P.told[id] = question(id)
	end
end

-- The title of the issue open is made a field. The reply that gives it the keyboard.
function panel.rename()
	if P.open == nil then
		return true
	end
	return change.rename(P.open.id, panel.info().title)
end

-- The title of the issue `id` is made a field; its issue is opened beside the list first where it is
-- not, and the cursor goes to it. The reply that gives the field the keyboard.
function panel.rename_issue(id)
	-- The issue open follows the cursor: the cursor goes to the issue first, where it is another (one
	-- selected is the target, not the one under the cursor). An issue the list does not hold, that was
	-- come to from another, is read where it is.
	local current = list.current()
	if panel.foreign() ~= id and (current == nil or current.kind ~= "issue" or current.row.id ~= id) then
		if list.reveal_issue(id) == nil then
			return true
		end
	end
	if P.open == nil or P.open.id ~= id then
		panel.show(list.item(id))
	end
	return panel.rename()
end

-- The title of the issue the command `r` is for (the one issue the keys of one issue are for) is made
-- a field.
function panel.rename_target()
	local id = change.single()
	if id == nil then
		return true
	end
	return panel.rename_issue(id)
end

-- Whether the title of the issue open is being written, or a comment, or an edit of its words.
function panel.editing()
	return change.editing() or comment.typing() or edit.typing()
end

-- The keyboard goes to the field of the comment, at the end of the issue open, which is brought into
-- view. The reply.
function panel.write_comment()
	local detail = panel.detail()
	if detail == nil then
		return true
	end
	panel.scroll_by(nil, "end")
	return comment.focus(detail.id)
end

-- Begins the edit of the words of the issue open: its description (`kind` "description"), or the last
-- comment the person wrote on it ("comment"). The place is brought into view. The reply.
function panel.edit_words(kind)
	local detail = panel.detail()
	if detail == nil then
		return true
	end
	if kind == "description" then
		kit.scroll_to(SCROLL, 0, true)
		return edit.begin(detail.id, "description")
	end
	local last = edit.last_mine(detail)
	if last == nil then
		return true
	end
	return edit.begin(detail.id, last.id)
end

-- What the change part and the comment part ask of the issue open (they do not require this part).
act.panel_id = panel.id
-- How far the issue is read to (nil asks), or reads it to there: a picture put away leaves the issue where it was.
act.panel_scroll = function(y)
	if y == nil then
		return kit.offset(SCROLL)
	end
	kit.scroll_to(SCROLL, y)
end
-- The room the issue is read in, as laid out (nil where it is not).
act.panel_view = function()
	return b.layout.bounds(SCROLL)
end
act.panel_end = function()
	-- (Past the end is the end, as the next frame is laid out.)
	kit.scroll_to(SCROLL, 1e9, true)
end
act.panel_foreign = panel.foreign
act.panel_hold = panel.hold
act.panel_reask = panel.reask
act.panel_forget = panel.forget
-- What the program told of the issue `id` after it was changed, kept as it is told: no frame shows the
-- words of before.
act.panel_put = function(id, issue)
	P.told[id] = question(id)
	keep(id, issue, lists_at())
end
act.panel_listed = panel.listed
act.panel_team = function()
	return P.open ~= nil and panel.info().teamId or nil
end
-- The line of the issue open where it is no more in the list, as the lists say a line.
act.panel_row = function(id)
	if P.open ~= nil and P.open.id == id then
		return panel.detail()
	end
	return nil
end

-- Scrolls what is said of the issue by most of what its room shows, down (1) or up (-1): the way
-- the keyboard reads an issue longer than the room.
function panel.scroll(way)
	if P.open == nil then
		return false
	end
	local extent = b.layout.scroll_extent(SCROLL)
	local room = extent ~= nil and extent.view or 0
	kit.scroll_to(SCROLL, (kit.offset(SCROLL) or 0) + way * math.max(room - 48, 48), true)
	return true
end

-- Scrolls it by `points` (the arrows, where the issue has the pane), or to its top (`to` "top") or
-- its end ("end").
function panel.scroll_by(points, to)
	if P.open == nil then
		return false
	end
	local extent = b.layout.scroll_extent(SCROLL)
	local last = extent ~= nil and extent.max_offset or 0
	local y = (kit.offset(SCROLL) or 0) + (points or 0)
	if to == "top" then
		y = 0
	elseif to == "end" then
		y = last
	end
	kit.scroll_to(SCROLL, math.min(math.max(y, 0), math.max(last, 0)), true)
	return true
end

-- Asks the program for the open issue again (where it could not tell).
function panel.retry()
	if P.open ~= nil then
		ask(P.open.id)
	end
end

-- Opens the issue in Linear, in the person's browser. The reply that does it, or nil.
function panel.link()
	local detail = panel.detail()
	if detail == nil or detail.url == nil then
		return nil
	end
	return { link = detail.url }
end

-- The issue open as it is now: from the list's line where the list has it, else from what the program
-- told of it (the issue left the list: done, given to someone else), else as it was when opened.
-- Its values and the ids of what they are (`teamId`, `stateId`, `assigneeId`, `projectId`, `cycleId`,
-- and the `estimate` and the `dueDate`).
function panel.info()
	local id = P.open.id
	local item = list.item(id)
	if item ~= nil then
		local row = item.row
		return {
			id = id,
			identifier = row.identifier,
			title = row.title,
			priority = row.priority,
			labels = row.labels,
			state = { id = row.stateId, name = list.state_of(item).name, kind = list.state_of(item).kind },
			teamId = row.teamId,
			assigneeId = row.assigneeId,
			projectId = row.projectId,
			cycleId = row.cycleId,
			estimate = row.estimate,
			dueDate = row.dueDate,
		}
	end
	local detail = panel.detail()
	if detail ~= nil then
		return {
			id = id,
			identifier = detail.identifier,
			title = detail.title,
			priority = detail.priority,
			labels = detail.labels,
			state = { id = detail.stateId, name = detail.state.name, kind = detail.state.kind },
			teamId = detail.teamId,
			assigneeId = detail.assigneeId,
			projectId = detail.projectId,
			cycleId = detail.cycleId,
			estimate = detail.estimate,
			dueDate = detail.dueDate,
		}
	end
	return {
		id = id,
		identifier = P.open.identifier,
		title = P.open.title,
		priority = P.open.priority,
		labels = P.open.labels,
		state = P.open.state,
	}
end

-- What the chips say of the issue: the names of who and what it has, from the team's choices where
-- they are here, else from what the program told of the issue.
local function shown_of(info, detail, data)
	local assignee = nil
	if info.assigneeId ~= nil then
		local member = data ~= nil and values.find(data.members, info.assigneeId) or nil
		if member ~= nil then
			assignee = { id = member.id, name = member.me and "Me" or member.name }
		elseif detail ~= nil and detail.assigneeId == info.assigneeId and detail.assignee ~= nil then
			assignee = { id = info.assigneeId, name = detail.assignee == "you" and "Me" or detail.assignee }
		else
			assignee = { id = info.assigneeId, name = "Someone" }
		end
	end
	local project = nil
	if info.projectId ~= nil then
		local known = data ~= nil and values.find(data.projects, info.projectId) or nil
		if known ~= nil then
			project = known
		elseif detail ~= nil and detail.projectId == info.projectId and detail.project ~= nil then
			project = { id = info.projectId, name = detail.project }
		else
			project = { id = info.projectId, name = "Project" }
		end
	end
	local cycle = nil
	if info.cycleId ~= nil then
		local known = data ~= nil and values.find(data.cycles, info.cycleId) or nil
		if known ~= nil then
			cycle = { id = known.id, label = known.label }
		elseif detail ~= nil and detail.cycleId == info.cycleId and detail.cycle ~= nil then
			cycle = { id = info.cycleId, label = detail.cycle }
		else
			cycle = { id = info.cycleId, label = "Cycle" }
		end
	end
	-- The points are told in the words of the team's scale (a t-shirt size), else as the number.
	local estimate = nil
	if info.estimate ~= nil then
		estimate = { label = tostring(info.estimate) }
		for _, known in data ~= nil and data.estimates or {} do
			if known.value == info.estimate then
				estimate.label = known.label
			end
		end
	end
	return {
		state = info.state,
		priority = info.priority,
		assignee = assignee,
		labels = picker.steady("panel-value:labels", info.labels),
		project = project,
		cycle = cycle,
		estimate = estimate,
		due = info.dueDate,
	}
end

-- Whether nothing of the issue is on its way and its title is not being written: the priority needs no
-- choices of the team, and is pressable then (as its key is).
local function idle(info)
	return not change.busy(info.id) and not change.editing()
end

-- Whether the other controls can be pressed too: the choices of the team are here.
local function pressable(info)
	return change.ready(info.teamId) and idle(info)
end

local function controls(info, detail)
	local data = change.options(info.teamId)
	return values.chips(shown_of(info, detail, data), {
		prefix = "panel-value:",
		disabled = not pressable(info),
		priority_disabled = not idle(info),
		busy = change.busy(info.id),
		labels = data == nil or #data.labels > 0 or #info.labels > 0,
		projects = data == nil or #data.projects > 0 or info.projectId ~= nil,
		-- (A team with no cycles, or that does not estimate, has no such chip, whatever the issue
		-- carries: the choices tell.)
		cycles = data == nil or data.cyclesEnabled == true,
		estimates = data == nil or #data.estimates > 0,
		due = true,
	})
end

-- Markdown written by someone else, drawn as text. A part that is not valid is shown as it came.
local function words(text, id)
	local tree = pictures.tree(text)
	if tree == nil then
		return b.text(text):wrap()
	end
	-- The pictures in it are drawn where they are (`pictures.lua`), as wide as the room and no wider.
	return markdown.render(tree, { id = id, gap = 8, image = pictures.drawer(P.open.id, P.room) })
end

-- The comments of the issue, the oldest first: who and when (and whether it was edited), then the words.
-- A comment of the person's has Edit comment at the end of its line, and while it is edited its words are
-- a field with Save and Cancel under it.
local function comments(detail)
	local box = b.div():id("panel-comments"):col():gap(0):mt(20)
	box:child(
		b.div():row():items_center():gap(8):mb(4):child(
			b.text("COMMENTS"):text_size(SIZE.tiny):color("dim")
		):child(b.text(tostring(#detail.comments)):text_size(SIZE.tiny):color("dim"))
	)
	local last = edit.last_mine(detail)
	for index, comment in detail.comments do
		local line = b.div():row():items_center():gap(8):mt(10):h(SIZE.small_control):no_shrink():child(
			b.text(comment.author):text_size(SIZE.small):weight(700):no_shrink()
		):child(b.text(comment.at):text_size(SIZE.tiny):color("dim"):no_shrink())
		if comment.edited then
			line:child(b.text("edited"):text_size(SIZE.tiny):color("dim"):no_shrink())
		end
		local mine = comment.mine and comment.id ~= nil and comment.id ~= ""
		if mine then
			line:child(b.spacer()):child(edit.comment_button(detail.id, comment, comment == last))
		end
		local field = mine and edit.field(detail.id, comment.id, P.room) or nil
		if field ~= nil then
			line:id("edit-top")
		end
		box:child(line)
		if field ~= nil then
			box:child(b.div():col():gap(8):mt(4):no_shrink():child(field):child(edit.actions(detail.id)))
		else
			box:child(b.div():mt(2):text_size(13.5):child(words(comment.body, "comment/" .. index)))
			local failed = mine and edit.failure(detail.id, comment.id) or nil
			if failed ~= nil then
				box:child(failed)
			end
		end
	end
	if #detail.comments == 0 then
		box:child(b.text("No comments"):text_size(SIZE.small):color("dim"))
	end
	return box
end

-- The issues round the open one, each with how it is tied: the parent, the parts, then what blocks it,
-- what it blocks and so on. A way is said once, on the first line of its run (`label`); `way` is the
-- way of the line, said by the menu of the neighbours where each line is alone.
local function near_of(detail)
	local out = {}
	if detail.parent ~= nil then
		out[#out + 1] = { label = "Parent", way = "Parent", issue = detail.parent }
	end
	for index, child in detail.children or {} do
		out[#out + 1] = { label = index == 1 and "Sub-issues" or "", way = "Sub-issue", issue = child, part = true }
	end
	local last = nil
	for _, tie in detail.ties or {} do
		out[#out + 1] = { label = tie.label ~= last and tie.label or "", way = tie.label, issue = tie.issue }
		last = tie.label
	end
	return out
end

-- One of them: its way, its identifier and its title, which a press opens. A part of the issue has the
-- picture of its state before its identifier; where there are parts, every line has the place for it, so
-- that the identifiers stand under one another.
local function near_row(entry, slot, ids)
	local t = u.theme
	local issue = entry.issue
	local name = "near:" .. issue.id
	kit.buttons[name] = true
	local over = u:hovered(name)
	local row = b.div()
		:row()
		:items_center()
		:gap(10)
		:h(24)
		:no_shrink()
		:rounded(t.radius.control)
		:bg(over and t.control_hover or t.clear)
		:border(1, u:focus_visible(name) and t.ring or t.clear)
		:press(name)
		:focusable()
		:role("button")
		:label(entry.label .. " " .. issue.identifier .. ", " .. issue.title)
		:child(b.div():w(84):no_shrink():child(b.text(entry.label):text_size(SIZE.small):color("dim"):truncate()))
	if slot then
		row:child(b.div():w(14):no_shrink():child(entry.part and icons.state(issue.state.kind) or b.div()))
	end
	return row
		:child(b.text(issue.identifier):text_size(SIZE.small):color("dim"):no_shrink():min_w(ids or 0))
		:child(b.text(issue.title):text_size(13):grow(1):min_w(0):truncate())
end

-- The room the identifiers and the numbers of the lines round an issue take, the widest of them (the
-- page's letters are of one width), so that the titles stand under one another.
local ADVANCE = 0.62
local function ids_width(near, pulls)
	local most = 0
	for _, entry in near do
		most = math.max(most, utf8.len(entry.issue.identifier) or 0)
	end
	for _, pull in pulls do
		most = math.max(most, #tostring(pull.number) + 1)
	end
	return math.ceil(most * SIZE.small * ADVANCE)
end

-- A pull request of the issue open, the `index`th: its picture in the place of the state of a part,
-- its number (read from its address) where an identifier is, and its title. A press opens it in the
-- browser; what Linear says under it, and where it is, are in the tip.
local function pull_row(pull, index, first, several, ids)
	local t = u.theme
	local name = "pull:" .. index
	kit.buttons[name] = true
	local over = u:hovered(name)
	local repository = string.match(pull.url, "^https://github%.com/([^/]+/[^/]+)/pull/") or "GitHub"
	local where = repository .. "#" .. tostring(pull.number)
	local here = S.boot ~= nil and S.boot.github == true
	local tip = here and ("Show " .. where .. " here") or ("Open " .. where .. " in your browser")
	if pull.subtitle ~= nil and pull.subtitle ~= "" then
		tip = pull.subtitle .. ". " .. tip
	end
	return b.div()
		:row()
		:items_center()
		:gap(10)
		:h(24)
		:no_shrink()
		:rounded(t.radius.control)
		:bg(over and t.control_hover or t.clear)
		:border(1, u:focus_visible(name) and t.ring or t.clear)
		:motion({ seconds = t.motion, color = true })
		:press(name)
		:focusable()
		:role(here and "button" or "link")
		:label("Pull request " .. where .. ", " .. pull.title)
		-- (With several, the key opens the menu of them, not this one: the tip does not say it.)
		:tip(tip, not several and commands.label("pull_request") or nil)
		:child(b.div():w(84):no_shrink():child(
			-- ("Pull request" is wider than the column the ways of the issues round it share.)
			b.text(first and "PR" or ""):text_size(SIZE.small):color("dim"):truncate()
		))
		:child(b.div():w(14):no_shrink():child(icons.pull_request()))
		:child(b.text("#" .. tostring(pull.number)):text_size(SIZE.small):color("dim"):no_shrink():min_w(ids or 0))
		:child(b.text(pull.title ~= "" and pull.title or where):text_size(13):grow(1):min_w(0):truncate())
end

-- The pull requests of the issue open.
local function pulls_of(detail)
	return detail ~= nil and detail.pullRequests or {}
end

function panel.pulls()
	return #pulls_of(panel.detail())
end

local PULLS = "pulls-menu"

-- Whether a pull request is shown in the place of the issue.
function panel.pull_open()
	return P.pull ~= nil and P.open ~= nil and P.pull.issue == P.open.id
end

-- Puts the pull request shown away: the issue is there again.
function panel.close_pull()
	let_go_of_pull()
	return true
end

-- The pull request shown, opened in the browser. The reply.
function panel.pull_on_github()
	if not panel.pull_open() then
		return true
	end
	return { link = P.pull.url }
end

-- Asks GitHub (`pull`) for the pull request shown; an answer for one that is no longer shown is let go.
local function ask_pull()
	P.serial += 1
	local serial = P.serial
	if P.pull.calling ~= nil and P.pull.status == "loading" then
		b.cancel(P.pull.calling)
	end
	P.pull.serial, P.pull.status, P.pull.error = serial, "loading", nil
	P.pull.calling = kit.call("pull", { url = P.pull.url }, function(found, err)
		if P.pull == nil or P.pull.serial ~= serial then
			return true
		end
		if err then
			P.pull.status = "failed"
			P.pull.error = err.message or err.code
		else
			P.pull.status, P.pull.data = "ready", found
		end
		return true
	end)
end

-- Whether the pull request shown is one GitHub did not tell.
function panel.pull_failed()
	return P.pull ~= nil and P.pull.status == "failed"
end

-- Asks again for the pull request shown, where GitHub did not tell it. The reply.
function panel.retry_pull()
	if panel.pull_open() then
		ask_pull()
	end
	return true
end

-- Shows the pull request `found` (one of the issue open: `{ url, number, title }`) in the place of the issue,
-- and asks GitHub for it. Where Linear gives it no title the line says where it is.
local function show_pull(found)
	local repository = string.match(found.url, "^https://github%.com/([^/]+/[^/]+)/pull/") or "GitHub"
	local title = found.title
	P.pull = {
		issue = P.open.id,
		url = found.url,
		number = found.number,
		title = (title ~= nil and title ~= "") and title or (repository .. "#" .. tostring(found.number)),
		repository = repository,
	}
	ask_pull()
end

-- Opens the `index`th pull request of the issue open: in the place of the issue where `gh` is there to
-- read it with, else in the browser (as a link). The reply.
function panel.open_pull(index)
	local found = pulls_of(panel.detail())[index]
	if found == nil then
		return true
	end
	if S.boot == nil or S.boot.github ~= true then
		return { link = found.url }
	end
	P.wanted = nil
	show_pull(found)
	kit.scroll_to("panel-scroll", 0)
	return true
end

-- The issue `id` that the open one is tied to, or nil.
local function near_issue(detail, id)
	for _, entry in near_of(detail) do
		if entry.issue.id == id then
			return entry.issue
		end
	end
	return nil
end

-- Opens the issue `id` that the open one is tied to. Where the list holds it the cursor goes to it and
-- the issue open follows the cursor; else it is read as it is beside the list, and stays until the
-- cursor is moved by the person. The reply.
function panel.open_near(id)
	local detail = panel.detail()
	local found = detail ~= nil and near_issue(detail, id) or nil
	if found == nil then
		return true
	end
	if list.reveal_issue(id) ~= nil then
		return true
	end
	kit.scroll_to(SCROLL, 0)
	moved_on()
	P.open = {
		id = id,
		identifier = found.identifier,
		title = found.title,
		priority = "none",
		labels = {},
		state = { name = found.state.name, kind = found.state.kind },
		late = false,
	}
	bring(id)
	P.pin = { id = id, moves = list.moves() }
	P.near = id
	return true
end

-- Shows `result`, the issue as `issue` tells it, beside the list where the list has no line of it: it
-- stays until the cursor is moved by the person, as the issue of a neighbour does.
local function open_apart(result, at)
	if P.open ~= nil and P.open.id ~= result.id then
		let_go_of_pull()
	end
	kit.scroll_to(SCROLL, 0)
	moved_on()
	P.open = {
		id = result.id,
		identifier = result.identifier,
		title = result.title,
		priority = "none",
		labels = {},
		state = { name = result.state.name, kind = result.state.kind },
		late = false,
	}
	keep(result.id, result, at)
	P.pin = { id = result.id, moves = list.moves() }
	P.near = result.id
end

-- Opens the issue a link is of, by its identifier (`ACM-412`). Where a line of the list holds it, the
-- cursor goes to it and the issue opens as a press on the line opens it; else Linear is asked for it, and
-- it is read beside the list until the cursor is moved by the person, as a neighbour is. Where the person
-- went to another line while it was asked, it is not put over that; one Linear does not give is said for
-- a moment. `opening` is called just before it opens, and not where it does not. The reply.
function panel.open_link(identifier, opening)
	local item = list.find_issue(identifier)
	if item ~= nil then
		opening()
		list.reveal_issue(item.row.id)
		panel.show(item)
		return true
	end
	P.linked += 1
	local n, moves, at = P.linked, list.moves(), lists_at()
	kit.call("issue", { id = identifier }, function(result, err)
		if n ~= P.linked then
			return true
		end
		if err then
			kit.toast(err.message or ("Linear did not give " .. identifier), "warn")
			return true
		end
		if list.moves() ~= moves then
			keep(result.id, result, at)
			return true
		end
		opening()
		local line = list.item(result.id)
		if line ~= nil then
			keep(result.id, result, at)
			list.reveal_issue(result.id)
			panel.show(line)
			return true
		end
		open_apart(result, at)
		return true
	end)
	return true
end

-- What the page leaves of the issue open when the terminal starts it again: its id (and where it is
-- shown in the place of the issue, the pull request that is: `{ url, number }`), or nil. Not what Linear
-- told of it.
function panel.where()
	if P.open == nil then
		-- (An issue that was left open and could not be asked for yet is still the one left.)
		local asking = P.restoring
		return asking ~= nil and { id = asking.id, pull = asking.pull } or nil
	end
	local pull = nil
	if panel.pull_open() then
		pull = { url = P.pull.url, number = P.pull.number }
	elseif P.wanted ~= nil and P.wanted.id == P.open.id then
		pull = P.wanted.pull
	end
	return { id = P.open.id, pull = pull }
end

-- The pull request `where` (`{ url, number }`) is to be shown in the place of the issue `id` as it was
-- left, where `gh` is there to read it with: it is shown once the issue says it is one of its pull
-- requests (`panel.settle_pull`). Nothing is sent anywhere.
local function put_pull(id, where)
	if where == nil or S.boot == nil or S.boot.github ~= true then
		return
	end
	if string.match(where.url, "^https://github%.com/([^/]+/[^/]+)/pull/") == nil or P.open == nil or P.open.id ~= id then
		return
	end
	P.wanted = { id = id, pull = { url = where.url, number = where.number } }
end

-- Told as every way into the page is done (`memory.lua`): the pull request left shown is shown when the
-- issue open tells it has it among its pull requests, and is let go where it has not (or the issue
-- open is another one now).
function panel.settle_pull()
	local want = P.wanted
	if want == nil then
		return
	end
	if P.open == nil or P.open.id ~= want.id then
		P.wanted = nil
		return
	end
	local entry = P.kept[want.id]
	if entry == nil or entry.status ~= "ready" then
		return
	end
	P.wanted = nil
	for _, found in pulls_of(entry.issue) do
		if found.url == want.pull.url and found.number == want.pull.number then
			show_pull(found)
			return
		end
	end
end

-- Whether the program said, to the question for the issue left open, that Linear has no such issue (or the
-- question was not one): the place is let go. Any other answer (the network, a key, a time) says nothing
-- of whether there is one.
local function is_gone(err)
	if err.code == "bad-params" then
		return true
	end
	local why = string.lower(err.message or "")
	return err.code == "failed"
		and (string.find(why, "no such issue", 1, true) ~= nil or string.find(why, "entity not found: issue", 1, true) ~= nil)
end

-- Opens again the issue `id` that was open when the page began anew, with the pull request that was shown
-- in its place. Where a line of the list holds it, it opens as a press on the line opens it, and stays open
-- if the cursor is elsewhere; else Linear is asked for it, and it is read beside the list until the cursor
-- is moved by the person. Where there is no such issue (it is gone) nothing opens and nothing is said;
-- where it could not be asked for, nothing opens either and the place stays as it was left.
function panel.restore(id, where)
	local item = list.item(id)
	if item ~= nil then
		panel.show(item)
		local at = list.current()
		if at == nil or at.key ~= item.key then
			P.pin = { id = id, moves = list.moves() }
		end
		put_pull(id, where)
		return
	end
	P.linked += 1
	local n, moves, at = P.linked, list.moves(), lists_at()
	P.restoring = { n = n, id = id, pull = where }
	kit.call("issue", { id = id }, function(result, err)
		local mine = P.restoring ~= nil and P.restoring.n == n
		if mine and err and n == P.linked and not is_gone(err) then
			return true
		end
		if mine then
			P.restoring = nil
		end
		if n ~= P.linked or err or type(result) ~= "table" or result.id ~= id then
			return true
		end
		-- (Where the person went to another line, or opened an issue, while it was asked: not over that.)
		if P.open ~= nil or list.moves() ~= moves then
			return true
		end
		open_apart(result, at)
		put_pull(id, where)
		return true
	end)
end

-- The issues the open one has as parts and as ties, in the order it tells them: its neighbours but the
-- parent, which has its own key.
local function others(detail)
	local out = {}
	for _, entry in near_of(detail) do
		if entry.way ~= "Parent" then
			out[#out + 1] = entry
		end
	end
	return out
end

-- Whether the issue open has a parent, and how many other neighbours it has.
function panel.has_parent()
	local detail = panel.detail()
	return detail ~= nil and detail.parent ~= nil
end

function panel.neighbours()
	local detail = panel.detail()
	return detail ~= nil and #others(detail) or 0
end

-- Opens the parent of the issue open, as a press on its line does. The reply.
function panel.open_parent()
	local detail = panel.detail()
	if detail == nil or detail.parent == nil then
		return true
	end
	return panel.open_near(detail.parent.id)
end

local NEIGHBOURS = "neighbours-menu"
local TITLE_MOST = 45

-- A title as a line of a menu has room for it: cut, with the mark, where it is long.
local function short(title)
	local length = utf8.len(title)
	if length == nil or length <= TITLE_MOST then
		return title
	end
	local cut = string.sub(title, 1, utf8.offset(title, TITLE_MOST + 1) - 1)
	return string.gsub(cut, "%s+$", "") .. "\u{2026}"
end

-- Opens the pull request of the issue open, where it has one; where it has several, the host's menu of
-- them. The reply.
function panel.open_pulls()
	local pulls = pulls_of(panel.detail())
	if #pulls == 0 then
		return true
	elseif #pulls == 1 then
		return panel.open_pull(1)
	end
	P.serial += 1
	local items = {}
	for index, pull in pulls do
		items[#items + 1] = { key = P.serial .. "|" .. index, title = "#" .. tostring(pull.number) .. "  " .. short(pull.title) }
	end
	local where = { at = { x = S.width / 2 - 100, y = S.height / 3 } }
	if b.layout.bounds("pull:1") ~= nil then
		where = { near = "pull:1" }
	end
	return u:menu(PULLS, items, where) or true
end

-- Opens the neighbours of the issue open, but the parent: the one there is where there is one, else
-- the host's menu of them, each with its way (`ACM-389  Cache the pricing table  · Blocked by`). The
-- reply.
function panel.open_neighbours()
	local detail = panel.detail()
	local entries = detail ~= nil and others(detail) or {}
	if #entries == 0 then
		return true
	elseif #entries == 1 then
		return panel.open_near(entries[1].issue.id)
	end
	P.serial += 1
	local items = {}
	for _, entry in entries do
		local issue = entry.issue
		items[#items + 1] = {
			key = P.serial .. "|" .. issue.id,
			title = issue.identifier .. "  " .. short(issue.title) .. "  \u{b7} " .. entry.way,
		}
	end
	local where = { at = { x = S.width / 2 - 100, y = S.height / 3 } }
	if b.layout.bounds("panel-value:state") ~= nil then
		where = { near = "panel-value:state" }
	end
	return u:menu(NEIGHBOURS, items, where) or true
end

-- What a pick of that menu chose. The reply, or nil where it was not the menu's.
function panel.action(action)
	if action.from == PULLS and action.kind == "menu" then
		local serial, index = string.match(action.entry, "^(%d+)|(%d+)$")
		if serial == nil or tonumber(serial) ~= P.serial then
			return true
		end
		return panel.open_pull(tonumber(index))
	end
	if action.from ~= NEIGHBOURS or action.kind ~= "menu" then
		return nil
	end
	local serial, id = string.match(action.entry, "^(%d+)|(.+)$")
	if serial == nil or tonumber(serial) ~= P.serial then
		return true
	end
	return panel.open_near(id)
end

-- What stands under the facts: the description and the comments, or why they are not there.
local function body(entry)
	if entry == nil or entry.status == "loading" then
		return b.div():row():items_center():gap(8):mt(16):child(kit.spinner(13, "dim")):child(
			b.text("Loading"):text_size(SIZE.small):color("dim")
		)
	elseif entry.status == "failed" then
		return b.div():col():gap(10):mt(16):items_start():child(
			b.text(entry.error):color("dim"):wrap():text_size(SIZE.small)
		):child(kit.button("issue-retry", "Try again", { suffix = commands.label("refresh") }))
	end
	local detail = entry.issue
	local box = b.div():col():text_size(13.5)
	-- The issues round it, then its pull requests, their identifiers and numbers under one another.
	local near = near_of(detail)
	local pulls = pulls_of(detail)
	if #near > 0 or #pulls > 0 then
		local rows = b.div():col():gap(2):mb(16)
		local slot = (detail.children ~= nil and #detail.children > 0) or #pulls > 0
		local ids = ids_width(near, pulls)
		for _, one in near do
			rows:child(near_row(one, slot, ids))
		end
		for index, pull in pulls do
			rows:child(pull_row(pull, index, index == 1, #pulls > 1, ids))
		end
		box:child(rows)
	end
	-- The description, or, while it is edited, the field that holds it whole; under it Attach file and Edit
	-- description.
	local about = edit.field(detail.id, "description", P.room)
	local editing = about ~= nil
	if about == nil and detail.description ~= nil and detail.description ~= "" then
		about = words(detail.description, "description")
	elseif about == nil then
		about = b.text("No description"):text_size(SIZE.small):color("dim")
	end
	box:child(attach.zone(detail.id, about, {
		edit = edit.description_button(detail.id),
		actions = editing and edit.actions(detail.id) or nil,
		failure = not editing and edit.failure(detail.id, "description") or nil,
	}))
	box:child(comments(detail))
	box:child(comment.view(detail.id))
	if detail.more then
		box:child(
			b.text("There is more in Linear."):text_size(SIZE.small):color("dim"):mt(12):mb(4)
		)
	end
	return box
end

-- The panel, `width` points wide: its head (the buttons, the identifier and Share), the title and the
-- facts, then what scrolls.
function panel.view(width)
	local info = P.open
	if panel.pull_open() then
		return pull.view(width, P.pull)
	end
	P.room = math.max(width - 2 * SIZE.pad - 2, 120)
	local entry = P.kept[info.id]
	local detail = entry ~= nil and entry.status == "ready" and entry.issue or nil
	local top = b.div():col():no_shrink():pt(SIZE.head_top):px(SIZE.pad):pb(14)
	-- What is done with the issue, over what it is: to work on it at the start of the line (Work on is
	-- the issue's own, here and nowhere else), to leave it at the end.
	local buttons = b.div():row():items_center():gap(8):no_shrink()
	buttons:child(kit.button("work", "Work on issue", {
		primary = true,
		suffix = commands.label("work"),
		tip = "Start an agent on it, in a pane beside this one",
	}))
	-- Esc is written on the one place it does something: Close, unless the keyboard is in the comment or in
	-- an edit (the line of keys says Esc leaves) or files wait for the description or an edit is open
	-- (Cancel says it). Close is as wide as it is
	-- with the key, so that nothing beside it moves when the key goes.
	local at = b.layout.bounds("panel-close")
	if at ~= nil and P.close_keyed then
		P.close_width = at.w
	end
	P.close_keyed = not comment.typing() and not edit.typing() and not attach.cancelable() and not edit.cancelable()
	buttons:child(b.spacer()):child(kit.button("open-linear", "Open in Linear", {
		suffix = commands.label("link"),
		disabled = detail == nil,
		tip = detail == nil and "Linear has not told where it is" or "Open the issue in your browser",
	})):child(kit.button("panel-close", "Close", { suffix = P.close_keyed and "Esc" or nil }):min_w(P.close_width or 0))
	top:child(buttons)
	-- What the issue is, and at the end of its line Share: the identifier, the title and the link on the
	-- pasteboard, one line to paste where the issue is shared. Dim where Linear has not told the link.
	local shared = change.row(info.id)
	local linked = shared ~= nil and shared.url ~= nil and shared.url ~= ""
	top:child(
		b.div():row():items_center():gap(8):mt(9):no_shrink()
			:child(b.text(info.identifier):text_size(SIZE.small):color("dim"):truncate():min_w(0))
			:child(b.spacer())
			:child(kit.button("panel-share", "Share", {
				small = true,
				suffix = commands.label("share"),
				disabled = not linked,
				tip = linked and "Copy its identifier, title and link, to paste where you share it"
					or "Linear has not told where it is",
			}))
	)
	local now = panel.info()
	-- The title is the words, which a press turns into a field; a press while it is a field is its own.
	local title = b.text(now.title):text_size(16):weight(700):wrap():no_shrink()
	kit.buttons["panel-title-edit"] = true
	local edit = b.div()
		:press("panel-title-edit")
		:focusable()
		:role("button")
		-- Named by the title, which it shows; what a press does is its tip.
		:label(now.title)
		:tip("Edit the title")
		:mt(3)
		:mb(10)
		:no_shrink()
		:child(title)
	top:child(change.title(now.id, edit))
	top:child(controls(now, detail))
	local why = change.error_for(now.id)
	if why ~= nil then
		top:child(
			b.div():row():items_start():gap(8):no_shrink():mt(10):child(
				b.div():size(7, 7):rounded(4):bg("warning"):no_shrink():mt(6)
			):child(b.text(why):text_size(SIZE.small):color("warning"):wrap():min_w(0):grow(1))
		)
	end
	local content = b.div():col():grow(1):min_w(0):min_h(0):child(top)
	content:child(b.div():h(1):bg(b.alpha("foreground", 0.18)):no_shrink())
	content:child(
		b.div():id(SCROLL):grow(1):min_h(0):scroll():col():pt(14):px(SIZE.pad):pb(SIZE.pad):child(body(entry))
	)
	-- (Beside the list, the edge between them is the page's: `page.lua`.)
	return b.div():row():w(width):no_shrink():min_h(0):child(content)
end

return panel
