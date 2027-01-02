-- #95: identical mails ticked, opened and returned by their place among their
-- twins (Core/Picks.lua), through the inbox's controls and Core/Ops.lua.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local ORE, FOOD = 2770, 6290
WoW.itemInfo = { [ORE] = { maxStack = 20, family = 0 }, [FOOD] = { maxStack = 20, family = 0 } }
WoW.bags = { [0] = { size = 16, family = 0, items = {} } }
WoW.now = 100

-- An "oil" mail; `who` tells the twins apart for the test only. Newest first,
-- as the inbox is: a later mail has more days left.
local function oil(who, days)
    return { who = who, daysLeft = days, sender = "Drakuza Memphisto", subject = "Lesser Mana Oil",
        items = { [1] = { id = ORE, count = 5 } } }
end
local function other(days) return { who = "other", daysLeft = days or 27, sender = "B", subject = "other" } end

WoW.inbox = { oil("A", 28.3), oil("B", 28.2), oil("C", 28.1) }
local GM = loadAddon()
GM.Settings.SetOpenOrder("newest")   -- the scenarios read top down; the default is test_order.lua's
local I, Sel, Ops = GM._test.inbox, GM.Selection, GM.Ops
local rows, bar = I.rows, I.bar()
WoW.fire("MAIL_SHOW")
local function event() WoW.fire("MAIL_INBOX_UPDATE"); InboxFrame:Update() end
local function step(dt) WoW.tick(dt or 0.2) end
local function click(b) b._scripts.OnClick(b, "LeftButton") end
local function last()
    local c = WoW.mailCalls[#WoW.mailCalls]
    return c and (c[1] .. "(" .. tostring(c[2]) .. (c[3] and (", " .. c[3]) or "") .. ")")
end
-- Who is ticked, by the test's own names: the checkboxes and the public API agree.
local function who()
    local api, boxes, set = {}, {}, Sel.Get()
    for i, m in ipairs(WoW.inbox) do
        if set[i] then api[#api + 1] = m.who end
        if i <= 7 and rows[i].check:IsShown() and rows[i].check:GetChecked() then boxes[#boxes + 1] = m.who end
    end
    api, boxes = table.concat(api, ","), table.concat(boxes, ",")
    if api ~= boxes then return "API " .. api .. " / boxes " .. boxes end
    return api
end
local function reset(...)
    if Ops.Running() then Ops.Stop() end
    WoW.inbox = {}
    event()   -- nothing remembered of the ages before
    WoW.inbox, WoW.mailCalls = { ... }, {}
    event()
    click(bar.clear)
    eq(who(), "", "  (nothing ticked)")
end
local function three() return oil("A", 28.3), oil("B", 28.2), oil("C", 28.1) end
local function shift(d) for _, m in ipairs(WoW.inbox) do m.daysLeft = m.daysLeft - d end end
local function age(d) WoW.now = WoW.now + d * 86400; shift(d) end
-- The server's answer: the mail at i is gone.
local function gone(i) table.remove(WoW.inbox, i); event() end

-- Ticking.
event()
for i = 1, 3 do
    check(rows[i].check:IsEnabled() and rows[i].icon:IsEnabled(), "identical mail " .. i .. ": its checkbox and Return icon work")
end
click(rows[2].check)
eq(who(), "B", "the middle one ticked: that row, no other")
eq(bar.open:GetText(), "Open (1)", "  Open (1)")
eq(bar.ret:GetText(), "Return next (1 left)", "  Return next (1 left)")
click(rows[3].check)
eq(who(), "B,C", "a second one")
eq(bar.open:GetText(), "Open (2)", "  Open (2)")
click(rows[2].check)
eq(who(), "C", "unticked again")
reset(three())
click(rows[1].check)
WoW.shift = true
click(rows[3].check)
WoW.shift = false
eq(who(), "A,B,C", "shift: the range between two twins")
click(bar.clear)
WoW.ctrl = true
click(rows[2].check)
WoW.ctrl = false
eq(who(), "A,B,C", "ctrl: every mail from the sender")

-- What an inbox update does to some of a group.
reset(three())
click(rows[2].check)
event()
eq(who(), "B", "an update that changes nothing: still ticked")
age(0.01); event()
eq(who(), "B", "  and when they have all aged the same")
age(0.5); WoW.inbox[4] = other(); event()
eq(who(), "B", "  or another mail came")
InboxFrame:Update()
eq(who(), "B", "  or the page was repainted")
table.remove(WoW.inbox, 3); table.insert(WoW.inbox, 1, oil("D", 30.9)); event()
eq(who(), "", "one leaves and another arrives, the same number: unticked, never moved")
reset(oil("A", 28.3), oil("B", 28.2), other(27))
click(rows[2].check)
WoW.inbox[2], WoW.inbox[3] = nil, nil
WoW.inbox[2] = oil("older", 27); event()
eq(who(), "", "an older mail that now looks the same takes its place: unticked")
reset(three())
click(rows[1].check)
WoW.inbox[1] = oil("D", 28.3005); event()
eq(who(), "", "the first replaced by one 43 s younger: unticked")
reset(three())
click(rows[2].check)
table.insert(WoW.inbox, 1, oil("D", 30.9)); event()
eq(who(), "", "a fourth arrives: unticked")
reset(three())
click(rows[2].check)
gone(3)
eq(who(), "", "one leaves without us: unticked")
reset(three())
click(rows[2].check)
WoW.inbox[2].daysLeft = false; event()
eq(who(), "", "no age to compare: unticked")

-- The whole group replaced, every place newer by the same amount.
reset(three())
click(rows[2].check)
age(0.5); event()
eq(who(), "B", "aged half a day, seen")
shift(-0.3); event()
eq(who(), "", "  then every place newer by the same amount: unticked")

reset(three())
click(rows[2].check)
shift(0.1); event()
eq(who(), "", "  every place older by the same amount, in no time: unticked")
reset(three())
click(rows[2].check)
WoW.now = WoW.now + 600; event()
eq(who(), "B", "ages that don't move for 10 minutes: still ticked")
shift(600 / 86400); event()
eq(who(), "B", "  nor when they catch up at once")

reset(three())
click(rows[2].check)
age(0.5); event()
shift(0.3); event()
eq(who(), "", "  the time allowed is since the ages last moved, not since the click")
reset(three())
click(rows[2].check)
WoW.now = WoW.now + 86400
WoW.inbox[3].daysLeft = 28.05; event()
eq(who(), "", "one place older than the others, a day later: unticked")

-- Returning one while the ticked one goes: what is left was never ticked.
for _, c in ipairs({ { 2, 1, "A" }, { 1, 2, "B" } }) do
    reset(oil("A", 28.3), oil("B", 28.2))
    click(rows[c[1]].check)
    click(rows[c[2]].icon)
    step()
    gone(c[1])
    eq(who(), "", "the ticked one goes instead of the returned one: " .. c[3] .. " isn't ticked")
end

-- A click on a page painted before the inbox changed.
reset(oil("A", 28.3), oil("B", 28.2))
table.insert(WoW.inbox, 1, oil("D", 30.9))
click(rows[2].icon)
step()
eq(#WoW.mailCalls, 0, "a twin above, not painted yet: the Return icon does nothing")
reset(oil("A", 28.3), oil("B", 28.2))
table.insert(WoW.inbox, 1, oil("D", 30.9))
click(rows[2].check)
eq(who(), "", "  nor does the checkbox")
reset(oil("A", 28.3), oil("B", 28.2))
table.insert(WoW.inbox, 1, other(30))
click(rows[2].check)
eq(who(), "B", "another mail above: the click is for the mail that was painted")

reset(three())
age(10 / 86400)
click(rows[2].check)
eq(who(), "B", "the twins aged since the page was painted: the first click works")
reset(three())
age(10 / 86400)
click(rows[2].icon)
step()
eq(last(), "ReturnInboxItem(2)", "  the Return icon too")

-- A tick already lost doesn't come back with the next click.
reset(oil("A", 28.3), oil("B", 28.2), other())
click(rows[1].check)
WoW.inbox[1] = oil("D", 30.9)
WoW.inbox[3].items = { [1] = { id = FOOD, count = 1, link = false } }; event()
eq(who(), "", "the ticked one replaced while another mail loads: unticked")
click(rows[2].check)
eq(who(), "B", "  then the other ticked: that one only")
WoW.inbox[3].items[1].link = nil; event()
eq(who(), "B", "  and once all is loaded")

-- Seconds from expiry, the wrong one goes.
local function with(m, money, items) m.money, m.items = money, items; return m end
local function same(w, d) local m = oil(w, d); m.subject = "another"; return m end
reset(oil("B", 1208 / 86400), oil("A", 604 / 86400), same("S", 20))
check(rows[1].icon:IsEnabled() and rows[2].check:IsEnabled(), "twins with over 10 minutes left: their controls work")
WoW.now = WoW.now + 600; event()
check(not rows[1].icon:IsEnabled() and not rows[2].check:IsEnabled(), "  10 minutes later, the ages not refreshed: disabled")
rows[2].check._scripts.OnEnter(rows[2].check)
check(table.concat(GameTooltip._lines, "|"):find("about to expire", 1, true) ~= nil, "  says why")
WoW.ctrl = true
click(rows[3].check)
WoW.ctrl = false
eq(who(), "B,A,S", "  ctrl from another mail ticks them all")
reset(oil("B", 1208 / 86400), oil("A", 604 / 86400))
click(rows[2].check)
WoW.now = WoW.now + 600; event()
eq(who(), "", "  one ticked before: unticked then")

-- All ticked, and an uncertain Return: the newcomer isn't.
reset(oil("A", 28.3), oil("B", 28.2))
click(rows[1].check); click(rows[2].check)
eq(who(), "A,B", "both twins ticked")
click(rows[1].icon)
step()
eq(last(), "ReturnInboxItem(1)", "  one returned")
table.remove(WoW.inbox, 1); table.insert(WoW.inbox, 1, oil("C", 30.9)); event()
step(6); event()
eq(Ops.Kind(), nil, "  a twin came in the same update: uncertain")
eq(who(), "", "  the newcomer isn't ticked")
reset(three())
for i = 1, 3 do click(rows[i].check) end
WoW.inbox = { oil("D", 30.9), oil("C", 28.1) }; event()
eq(who(), "", "all ticked, two leave and one comes: unticked")

-- The other twin leaves during our take or Return: that isn't our action.
local function gold(w, d) return { who = w, daysLeft = d, sender = "S", subject = "sold", money = 7 } end
reset(gold("A", 28.3), gold("B", 28.2))
click(rows[1].check); click(rows[2].check)
click(bar.open)
step()
eq(last(), "TakeInboxMoney(1)", "both ticked, the first one's gold asked for")
gone(2)
check(Ops.Pending(), "  the other leaves: the take isn't confirmed")
eq(Ops.Stats().money, 0, "  no gold counted")
step(6)
eq(Ops.Kind(), nil, "  it stops")
reset(oil("A", 28.3), oil("B", 28.2))
click(rows[1].icon)
step(); gone(2)
eq(Ops.Kind(), "return", "the other leaves during a Return: not confirmed")
step(6)

-- Seconds from expiry both could be the one left: the gold isn't credited
-- (Codex on #100). Not a worry before that: twins sent together have one age.
reset(gold("A", 7 / 86400), gold("B", 4 / 86400), same("S", 20))
WoW.ctrl = true
click(rows[3].check)
WoW.ctrl = false
do
    local s, set = GM.Scan.Inbox(), {}
    GM.Picks.Tick(set, s, { s.mails[1], s.mails[2] }, true)
    Ops.OpenSelected(set, { keepFree = 0, order = "newest" }, function() end)
    step()
    eq(last(), "TakeInboxMoney(1)", "twins with 7 and 4 seconds left, the first one's gold asked for")
    WoW.now = WoW.now + 4
    WoW.inbox[1].daysLeft = 3 / 86400
    gone(2)
    check(Ops.Pending(), "  4 s later one with 3 s left: either, so not confirmed")
    eq(Ops.Stats().money, 0, "  no gold counted")
    eq(GM.Picks.Size(Ops.Targets()), 2, "  nothing taken out of the targets")
    step(6)
    eq(Ops.Kind(), nil, "  it stops")
    reset(gold("A", 300 / 86400), gold("B", 200 / 86400))
    s, set = GM.Scan.Inbox(), {}
    GM.Picks.Tick(set, s, { s.mails[1], s.mails[2] }, true)
    Ops.OpenSelected(set, { keepFree = 0, order = "newest" }, function() end)
    step(); gone(1)
    eq(Ops.Stats().money, 7, "minutes left, only the other can be the one left: confirmed")
    Ops.Stop()
end
reset(gold("A", 28.3), gold("B", 28.3))
click(rows[1].check); click(rows[2].check)
click(bar.open)
step(); gone(1)
eq(Ops.Stats().money, 7, "twins of one age, days left: a take is confirmed")
Ops.Stop()

for _, c in ipairs({ { 1200 / 86400, false, "the other's" }, { false, 1200 / 86400, "its own" } }) do
    reset(gold("A", c[1]), gold("B", c[2]), with(same("S", 20), 0, {}))
    WoW.inbox[3].sender = "S"; event()
    check(not rows[1].check:IsEnabled() and not rows[1].icon:IsEnabled(), "twins, one without an age: their controls are disabled")
    WoW.ctrl = true
    click(rows[3].check)
    WoW.ctrl = false
    eq(who(), "A,B,S", "  ticked at once from another mail")
    click(bar.open)
    step(); gone(2)
    check(Ops.Pending(), "  one leaves during a take, " .. c[3] .. " age unknown: not confirmed")
    eq(Ops.Stats().money, 0, "  no gold counted")
    Ops.Stop()
end
reset(gold("A", false))
click(rows[1].check)
click(bar.open)
step(); gone(1)
eq(Ops.Stats().money, 7, "a mail without twins or an age: its take is confirmed")
Ops.Stop()

-- Return next passes over a group about to expire.
reset(oil("A", 28.3), oil("B", 300 / 86400), same("S", 20))
WoW.ctrl = true
click(rows[3].check)
WoW.ctrl = false
eq(who(), "A,B,S", "a group about to expire and another mail, all ticked")
eq(bar.open:GetText(), "Open (3)", "  Open counts them all")
eq(bar.ret:GetText(), "Return next (1 left)", "  Return next only the one it can return")
click(bar.ret)
step()
eq(last(), "ReturnInboxItem(3)", "  and returns that one")
gone(3)
check(not bar.ret:IsEnabled(), "  then it is disabled")

-- A refreshed age that equals another mail's old one (Codex on #100).
for _, c in ipairs({ { "an unrelated mail", function() return same("S", 1150 / 86400) end },
    { "a third twin", function() return oil("C", 1150 / 86400) end } }) do
    reset(oil("A", 1650 / 86400), oil("B", 1400 / 86400), c[2]())
    WoW.now = WoW.now + 500
    for i, d in ipairs({ 1150, 900, 650 }) do WoW.inbox[i].daysLeft = d / 86400 end
    event()
    check(rows[1].check:IsEnabled() and rows[2].check:IsEnabled(), "refreshed to the old age of " .. c[1] .. ": not about to expire")
end
reset(oil("A", 1550 / 86400), oil("B", 1400 / 86400), oil("C", 1050 / 86400))
WoW.now = WoW.now + 500
WoW.inbox[3] = nil
WoW.inbox[1].daysLeft, WoW.inbox[2].daysLeft = 1050 / 86400, 900 / 86400
event()
check(rows[1].check:IsEnabled(), "  nor when that twin has left")
reset(oil("A", 1208 / 86400), oil("B", 604 / 86400))
WoW.now = WoW.now + 600
WoW.inbox[3] = other(0.001); event()
check(not rows[2].check:IsEnabled(), "another sender's mail arriving doesn't renew the ages: about to expire")
-- The same header, another content: not the same mail (Codex on #100).
local function ore(n) return { id = ORE, count = n } end
for _, c in ipairs({
    { "another item", 7, { [1] = { id = FOOD, count = 5 } } },
    { "another variant of the item", 7, { [1] = { id = ORE, count = 5, link = "|Hitem:2770::::::::16:1486|h[item 2770]|h" } } },
    { "another count", 7, { [1] = ore(4) } },
    { "another slot", 7, { [2] = ore(5) } },
    { "other money", 3, { [1] = ore(5) } },
}) do
    reset(with(oil("A", 1650 / 86400), 7, { [1] = ore(5) }), with(oil("B", 1550 / 86400), 7, { [1] = ore(5) }),
        with(oil("C", 1050 / 86400), c[2], c[3]))
    WoW.now = WoW.now + 500
    WoW.inbox[3] = nil
    WoW.inbox[1].daysLeft, WoW.inbox[2].daysLeft = 1150 / 86400, 1050 / 86400
    event()
    check(rows[1].check:IsEnabled() and rows[2].check:IsEnabled(), "refreshed to the old age of a mail with " .. c[1]
        .. ": not about to expire")
end
-- What a take leaves is the same mail, and so is one still loading.
for _, c in ipairs({
    { "its gold taken", function(m) m.money = 0 end },
    { "an item taken", function(m) m.items[1] = nil end },
    { "its items withheld a moment", function(m) m.items[1].link = WoW.Secret("link") end, function(m) m.items[1].link = nil end },
}) do
    reset(with(oil("A", 28), 7, { [1] = ore(5), [2] = ore(3) }), with(oil("B", 1000 / 86400), 7, { [1] = ore(5), [2] = ore(3) }))
    WoW.now = WoW.now + 250
    for _, m in ipairs(WoW.inbox) do c[2](m) end
    event()
    WoW.now = WoW.now + 250
    for _, m in ipairs(WoW.inbox) do if c[3] then c[3](m) end end
    event()
    check(not rows[2].check:IsEnabled(), c[1] .. ", the age not refreshed: its clock goes on, about to expire")
end
-- Each age has its own clock: a newcomer's doesn't renew an older one.
reset(oil("B", 1000 / 86400))
WoW.now = WoW.now + 500
table.insert(WoW.inbox, 1, oil("A", 28.3)); event()
check(not rows[2].check:IsEnabled(), "a twin arrives, the older age seen 500 s ago: about to expire")
reset(oil("B", 1400 / 86400))
WoW.now = WoW.now + 500
table.insert(WoW.inbox, 1, oil("A", 1000 / 86400)); event()
check(rows[1].check:IsEnabled(), "  an older age's clock isn't the newcomer's")
reset(oil("B", 28.2))
WoW.now = WoW.now + 600
table.insert(WoW.inbox, 1, oil("A", 28.3)); event()
click(rows[1].check)
shift(300 / 86400); event()
eq(who(), "", "  nor does it allow the newcomer to age more than it can")

-- The mail under the press, not the one under the release.
local function down(b) b._scripts.OnMouseDown(b, "LeftButton") end
reset(oil("A", 28.3), oil("B", 28.2))
down(rows[2].icon)
table.insert(WoW.inbox, 1, other(30)); event()
click(rows[2].icon)
step()
eq(last(), "ReturnInboxItem(3)", "the rows move while the icon is held: the mail pressed is returned")
reset(oil("A", 28.3), oil("B", 28.2))
down(rows[2].check)
table.insert(WoW.inbox, 1, other(30)); event()
click(rows[2].check)
eq(who(), "B", "  the same for a checkbox")
click(rows[2].check)
eq(who(), "A,B", "  and the press is used once")

reset(oil("A", 28.3), oil("B", 28.2))
down(rows[2].check)
table.insert(WoW.inbox, 1, other(30)); event()
rows[2].check._scripts.OnMouseDown(rows[2].check, "RightButton")
click(rows[2].check)
eq(who(), "B", "  a right press meanwhile doesn't replace it")

-- The first of a whole group goes; and what our own action took out is known.
reset(three())
for i = 1, 3 do click(rows[i].check) end
gone(1)
eq(who(), "B,C", "all ticked, the first leaves: the others stay ticked")
reset(three())
do
    local s, set = GM.Scan.Inbox(), {}
    GM.Picks.Tick(set, s, { s.mails[1], s.mails[3] }, true)
    GM.Picks.Acted(set, s.mails[2].fp, 2)
    table.remove(WoW.inbox, 3)
    eq(#select(2, GM.Picks.Indices(set, GM.Scan.Inbox())), 0, "the mail acted on is still there, another gone: no tick")
end

-- The page repainted with the same ages, then they catch up.
reset(three())
WoW.now = WoW.now + 10; event()
shift(10 / 86400)
click(rows[2].check)
eq(who(), "B", "ages refreshed late: the first click works")

-- A unique ticked mail starts loading again as its twin arrives.
reset(oil("A", 28.3), other())
click(rows[1].check)
table.insert(WoW.inbox, 1, oil("D", 30.9))
WoW.inbox[2].items[1].link = false; event()
eq(who(), "", "the ticked one loading, its new twin read: none shown")
check(not rows[1].check:IsEnabled(), "  the twin's checkbox waits")
check(rows[3].check:IsEnabled(), "  another mail's doesn't")
WoW.inbox[2].items[1].link = nil; event()
eq(who(), "", "  both read: unticked")

-- Ctrl beside a mail whose twin is loading: that one is left out.
reset(oil("A", 28.3), oil("B", 28.2), other())
WoW.inbox[3].sender = "Drakuza Memphisto"
WoW.inbox[2].items[1].link = false; event()
WoW.ctrl = true
click(rows[3].check)
WoW.ctrl = false
eq(bar.open:GetText(), "Open (1)", "ctrl: a mail whose twin is loading isn't ticked")
do
    local s, set = GM.Scan.Inbox(), {}
    GM.Picks.Tick(set, s, s.mails[3], true)
    eq(#select(2, GM.Picks.Indices(set, s)), 1, "  (a tick shows)")
    s.headers = false
    eq(#select(2, GM.Picks.Indices(set, s)), 0, "a header that wasn't read: no tick is sure")
end

-- Blizzard's refresh comes before Ops hears of the update.
reset(three())
click(rows[3].check)
click(rows[2].icon)
step()
table.remove(WoW.inbox, 2); InboxFrame:Update()
event()
eq(Ops.Kind(), nil, "a Return seen first by the page's refresh: confirmed")
eq(who(), "C", "  the ticked one is kept")

-- The shift range's start follows its mail past our own Return.
reset(three())
table.insert(WoW.inbox, other()); table.insert(WoW.inbox, other(26)); event()
click(rows[3].check)
click(rows[1].icon)
step(); gone(1)
WoW.shift = true
click(rows[4].check)
WoW.shift = false
eq(who(), "C,other,other", "shift after a Return: the range starts at the same mail")

-- A row painted for a mail that is no longer there.
reset(three())
WoW.inbox[2] = other()
click(rows[2].check)
eq(who(), "", "a click on a row whose mail changed since it was painted: nothing ticked")

-- A copy is its own.
do
    local s, set = GM.Scan.Inbox(), {}
    GM.Picks.Tick(set, s, s.mails[1], true)
    local copy = GM.Picks.Copy(set)
    GM.Picks.Tick(set, s, s.mails[3], true)
    eq(GM.Picks.Size(copy), 1, "ticking the original leaves the copy alone")
    s = GM.Scan.Inbox()
    eq(#select(2, GM.Picks.Indices(copy, s)), 1, "one of three ticked")
    s.mails[3].daysLeft = nil
    eq(#select(2, GM.Picks.Indices(copy, s)), 0, "  an age missing on the next scan: no tick is sure")
end

-- All of a group.
reset(three())
for i = 1, 3 do click(rows[i].check) end
gone(2)
eq(who(), "A,C", "all ticked, one leaves: the others stay ticked")
table.insert(WoW.inbox, 1, oil("D", 30.9)); event()
eq(who(), "", "  one arrives: unticked (it never was)")

-- While a twin is loading, no place is sure.
reset(three())
click(rows[2].check)
WoW.inbox[1].items[1].link = false; event()
eq(who(), "", "a twin loading: none shown as ticked")
WoW.inbox[1].items[1].link = nil; event()
eq(who(), "B", "  loaded again: the same one is")

-- Return: the row clicked, then the ones ticked, in turn.
reset(three())
click(rows[2].icon)
step()
eq(last(), "ReturnInboxItem(2)", "the middle row's Return icon returns the middle one")
gone(2)
eq(Ops.Kind(), nil, "  confirmed")
reset(three())
click(rows[1].check); click(rows[3].check)
click(rows[2].icon)
step(); gone(2)
eq(who(), "A,C", "returning one that isn't ticked keeps the ticked ones")
reset(three())
click(rows[2].check); click(rows[3].check)
click(bar.ret)
step()
eq(last(), "ReturnInboxItem(2)", "Return next: the first ticked")
event()
eq(Ops.Kind(), "return", "  an update that changes nothing: still waiting")
gone(2)
eq(who(), "C", "  then the other is still the one ticked")
click(bar.ret)
step()
eq(last(), "ReturnInboxItem(2)", "  and the next one returned")
gone(2)
eq(who(), "", "  none left")

-- A mail arriving with our Return (Codex on #95's plan).
reset(three())
click(rows[1].check); click(rows[2].check)
click(rows[2].icon)
step()
table.remove(WoW.inbox, 2); table.insert(WoW.inbox, 1, oil("D", 30.9)); event()
eq(Ops.Kind(), "return", "a twin arrives with the Return: not confirmed")
eq(who(), "", "  the newcomer isn't shown as ticked")
step(6)
InboxFrame:Update()
eq(who(), "", "  nor after the wait")

-- The group changes between the click and the call.
for _, c in ipairs({
    { "a twin arrives", function() table.insert(WoW.inbox, 1, oil("D", 30.9)) end },
    { "one leaves", function() table.remove(WoW.inbox, 1) end },
    { "one leaves and another arrives", function()
        table.remove(WoW.inbox, 3); table.insert(WoW.inbox, 1, oil("D", 30.9)) end },
}) do
    reset(three())
    newChat()
    click(rows[2].icon)
    c[2]()
    step()
    eq(#WoW.mailCalls, 0, c[1] .. " before the call: nothing returned")
    check(chatHas("return stopped: mail changed"), "  said why")
end

-- Open (n): the ticked ones only, one after the other.
reset(three())
click(rows[1].check); click(rows[3].check)
click(bar.open)
step()
eq(last(), "TakeInboxItem(1, 1)", "Open (2): the first ticked")
event()
eq(who(), "A,C", "  an update that changes nothing meanwhile: both still ticked")
gone(1)
eq(who(), "C", "  taken: the other is still the one ticked")
step(1.1)
eq(last(), "TakeInboxItem(2, 1)", "  and is taken next, past the one not ticked")
gone(2)
step(1.1)
eq(Ops.Kind(), nil, "  done")
eq(#WoW.mailCalls, 2, "  two takes")
eq(WoW.inbox[1].who, "B", "  the one not ticked is left")

-- The emptied mail stays a moment, then goes.
reset(three())
click(rows[1].check); click(rows[2].check)
click(bar.open)
step()
WoW.inbox[1].items = {}; event()
eq(who(), "B", "an emptied mail still listed: the other ticked one stays ticked")
gone(1)
step(1.1)
eq(last(), "TakeInboxItem(1, 1)", "  it goes late: the right one is taken next")
eq(WoW.inbox[1].who, "B", "  (the ticked one)")

-- Confirmed while another mail loads.
reset(three())
click(rows[1].check); click(rows[3].check)
click(bar.open)
step()
table.remove(WoW.inbox, 1)
WoW.inbox[3] = other()
WoW.inbox[3].items = { [1] = { id = FOOD, count = 1, link = false } }
event()
eq(Ops.Stats().items, 1, "a take confirmed while another mail loads")
step(1.1)
eq(#WoW.mailCalls, 1, "  nothing more until it has loaded")
WoW.inbox[3].items[1].link = nil; event(); step()
eq(last(), "TakeInboxItem(2, 1)", "  then the other ticked one")

-- Gold and an item in each: every ticked mail followed through both.
local function rich(w, d) local m = oil(w, d); m.money = 7; return m end
reset(rich("A", 28.3), rich("B", 28.2), rich("C", 28.1))
click(rows[1].check); click(rows[2].check)
click(bar.open)
for _ = 1, 6 do
    step(1.1)
    local c = WoW.mailCalls[#WoW.mailCalls]
    if Ops.Pending() then WoW.serve(c); InboxFrame:Update() end
end
eq(Ops.Kind(), nil, "gold and an item in each of two: done")
eq(#WoW.mailCalls, 4, "  two takes from each")
eq(#WoW.inbox .. WoW.inbox[1].who .. WoW.inbox[1].money, "1C7", "  the third untouched")

-- Stop halfway: the rest stays ticked.
reset(three())
for i = 1, 2 do click(rows[i].check) end
click(bar.open)
step(); gone(1)
click(bar.open)
eq(Ops.Kind(), nil, "stopped after the first")
eq(who(), "B", "  the second is still the one ticked")

-- Open All with some ticked: it takes from them all, so none can be followed.
reset(three())
click(rows[2].check)
click(GM._test.openAll.button())
step(); gone(1)
Ops.Stop()
eq(who(), "", "another run took one of them: unticked")

-- Delete stays refused for identical mails: their letters may differ.
local function empty(w, d) return { who = w, daysLeft = d, sender = "S", subject = "sold", canReply = false } end
reset(empty("A", 29), empty("B", 28))
eq(rows[1].action, "delete", "empty identical mails: a Delete icon")
check(not rows[1].icon:IsEnabled(), "  disabled")
rows[1].icon._scripts.OnEnter(rows[1].icon)
check(table.concat(GameTooltip._lines, "|"):find("letters may differ", 1, true) ~= nil, "  says why")
click(rows[1].icon)
eq(Ops.Kind(), nil, "  a click does nothing")
check(rows[1].check:IsEnabled(), "  the checkbox works")
local stopped
local target, snap = {}, GM.Scan.Inbox()
GM.Picks.Tick(target, snap, snap.mails[1], true)
Ops.Act("delete", target, function(r) stopped = r.stopReason end)
step()
eq(stopped, "mail changed", "  Ops refuses it too")
eq(#WoW.mailCalls, 0, "  nothing sent")

-- The caller's set isn't the run's.
reset(three())
snap = GM.Scan.Inbox()
target = {}
GM.Picks.Tick(target, snap, snap.mails[1], true)
GM.Picks.Tick(target, snap, snap.mails[2], true)
Ops.OpenSelected(target, { keepFree = 0, order = "newest" }, function() end)
step(); gone(1)
eq(GM.Picks.Size(target), 2, "a run works on a copy")
Ops.Stop()

eq(next(GM.failures), nil, "no failures recorded")
done("test_picks")
