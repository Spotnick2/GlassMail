-- #94: Open All stalled and had to be stopped by hand. What the server may do
-- around a take (an emptied mail removed late or at once, a link loading, mail
-- arriving), and a bound on every wait. Core/Ops.lua driven directly.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local ORE, FOOD, NEW = 2770, 6290, 4242
WoW.itemInfo = { [ORE] = { maxStack = 20, family = 0 }, [FOOD] = { maxStack = 20, family = 0 } }
WoW.bags = { [0] = { size = 16, family = 0, items = {} } }
WoW.now = 100
local GM = loadAddon()
local Ops = GM.Ops
WoW.fire("MAIL_SHOW")

-- A set (Core/Picks.lua) with this one mail, which has no twin.
local function only(fp) local set = {}; GM.Picks.TickOnly(set, fp); return set end
local stopped, leftover   -- leftover: what a selection's run still followed at its end
local function onStop(r)
    stopped, leftover = r.stopReason, 0
    for _ in pairs(r.opts.only or {}) do leftover = leftover + 1 end
end
local function step(dt) WoW.tick(dt or 0.2) end
local function update() WoW.fire("MAIL_INBOX_UPDATE") end
local function last()
    local c = WoW.mailCalls[#WoW.mailCalls]
    return c and (c[1] .. "(" .. tostring(c[2]) .. (c[3] and (", " .. c[3]) or "") .. ")")
end
local function begin(inbox)
    if Ops.Running() then Ops.Stop() end
    WoW.inbox, WoW.mailCalls, WoW.commandPending = inbox, {}, false
    stopped, leftover = nil, nil
end
local function openAll(inbox)
    begin(inbox)
    check(Ops.OpenAll({ types = {}, keepFree = 0, order = "newest" }, onStop), "  (a run starts)")
    step()
end
local function sale(money)
    return { sender = "Horde Auction House", subject = "Auction successful: Copper Ore", canReply = false, money = money }
end
local function ore(n, subject)
    return { sender = "Alt", subject = subject or "ore", items = { [1] = { id = ORE, count = n or 2 } } }
end

-- Two sales of one item: once emptied they look the same. The first is removed
-- while the second take is pending.
openAll({ sale(10), sale(20) })
WoW.inbox[1].money = 0
update()
eq(Ops.Stats().money, 10, "the first sale's gold confirmed")
step()
eq(last(), "TakeInboxMoney(2)", "  then the second's")
table.remove(WoW.inbox, 1)
update()
eq(Ops.Stats().money, 10, "the first, emptied, removed late: that confirms nothing")
WoW.inbox[1].money = 0
update()
eq(Ops.Stats().money, 30, "  the second sale's gold confirmed all the same")
step()
eq(stopped, "done", "  and the run finishes")

-- The late removal and the answer in one update.
openAll({ sale(10), sale(20) })
WoW.inbox[1].money = 0
update(); step()
table.remove(WoW.inbox, 1)
WoW.inbox[1].money = 0
update()
eq(Ops.Stats().money, 30, "the late removal and the next answer in one update: confirmed")

-- Two sales at the same price: twins before and after.
openAll({ sale(10), sale(10) })
WoW.inbox[1].money = 0
update(); step()
eq(last(), "TakeInboxMoney(2)", "twin sales: the one still holding gold")
table.remove(WoW.inbox, 1)
update()
eq(Ops.Stats().money, 10, "  the emptied one going isn't the second take")
table.remove(WoW.inbox, 1)
update()
eq(Ops.Stats().money, 20, "  the second one is")

-- Gold mail removed at once, never listed empty.
openAll({ sale(10), sale(20) })
table.remove(WoW.inbox, 1)
update()
eq(Ops.Stats().money, 10, "a gold mail removed in the take's own update: confirmed")
step()
eq(last(), "TakeInboxMoney(1)", "  and the next follows")

-- A mail like it arriving is a change, not the take.
openAll({ sale(10) })
table.insert(WoW.inbox, 1, sale(10))
update()
eq(Ops.Stats().money, 0, "a mail like it arrives during the take: nothing confirmed")
check(Ops.Running(), "  still waiting")

-- A mail with the same header but another item arrives with the take (Codex on
-- #99): the header count doesn't move, the fingerprint's does.
local function goldWith(id) return { sender = "Alt", subject = "ore", money = 5, items = { [1] = { id = id, count = 2 } } } end
openAll({ goldWith(ORE) })
WoW.inbox[1].money = 0
table.insert(WoW.inbox, 1, goldWith(FOOD))
update()
eq(Ops.Stats().money, 5, "a same-header mail arrives with the take: confirmed by the fingerprint")
step()
eq(last(), "TakeInboxMoney(1)", "  and the newcomer's gold follows")
-- While a link is missing, a fingerprint's count proves nothing.
openAll({ goldWith(ORE) })
WoW.inbox[1].items[1].link = false
update()
eq(Ops.Stats().money, 0, "its own link gone for a moment: not confirmed")
WoW.inbox[1].items[1].link = nil
update()
eq(Ops.Stats().money, 0, "  nor when it is back")

-- One item of two taken while another mail loads: the header's attachment count
-- alone confirms it.
begin({ ore(), ore(3, "another") })
WoW.inbox[1].items[2] = { id = FOOD, count = 1 }
WoW.inbox[2].items[1].link = false
Ops.OpenAll({ types = {}, keepFree = 0, order = "newest" }, onStop)
step()
WoW.inbox[1].items[1] = nil
update()
eq(Ops.Stats().items, 1, "one item of two taken while another mail loads: confirmed")

-- A twin's link loads during the take.
openAll({ ore(), ore() })
Ops.Stop()
begin({ ore(), ore() })
WoW.inbox[2].items[1].link = false
Ops.OpenAll({ types = {}, keepFree = 0, order = "newest" }, onStop)
step()
eq(last(), "TakeInboxItem(1, 1)", "a twin still loading: the other is taken")
WoW.inbox[2].items[1].link = nil
table.remove(WoW.inbox, 1)
update()
eq(Ops.Stats().items, 1, "  its link loading meanwhile hides nothing: confirmed")

-- Unreadable headers confirm nothing, and a run waits for them, not forever.
openAll({ ore(), ore(3, "more") })
WoW.inbox[2].missing = true
table.remove(WoW.inbox, 1)
update()
eq(Ops.Stats().items, 0, "a header missing after the take: nothing confirmed")
WoW.inbox[1].missing = nil
update()
eq(Ops.Stats().items, 1, "  confirmed once it's back")
openAll({ { sender = WoW.Secret("s"), subject = "x" }, ore() })
eq(#WoW.mailCalls, 0, "a withheld header: no take, it couldn't be confirmed")
step(6)
eq(stopped, "mail still loading", "  and the wait is bounded")

-- A command pending before a take: bounded, and said.
openAll({ sale(10), sale(20) })
WoW.inbox[1].money = 0
WoW.commandPending = true
update()
for _ = 1, 40 do step() end
check(Ops.Running(), "a command pending for 8 s: still waiting")
WoW.commandPending = false
step()
eq(#WoW.mailCalls, 2, "  the take goes as soon as it clears")
WoW.inbox[2].money = 0
WoW.inbox[3] = sale(30)
WoW.commandPending = true
update()
for _ = 1, 40 do step() end
check(Ops.Running(), "  a second wait has its own bound")
for _ = 1, 15 do step() end
eq(stopped, "the mail server isn't answering", "pending for over 10 s: the run stops and says why")
eq(#WoW.mailCalls, 2, "  nothing sent meanwhile")

-- Only mail still loading is left: look again, for a while.
begin({ ore() })
WoW.inbox[1].items[1].link = false
Ops.OpenAll({ types = {}, keepFree = 0, order = "newest" }, onStop)
step(); step(1); step(1)
check(Ops.Running(), "only mail still loading: the run waits")
WoW.inbox[1].items[1].link = nil   -- no MAIL_INBOX_UPDATE comes with it
step(0.3)
eq(last(), "TakeInboxItem(1, 1)", "  and takes it once it's there")
begin({ ore() })
WoW.inbox[1].items[1].link = false
Ops.OpenAll({ types = {}, keepFree = 0, order = "newest" }, onStop)
for _ = 1, 30 do step() end
eq(stopped, "done", "  never loading: it ends after 5 s")
eq(#WoW.mailCalls, 0, "  nothing taken")

-- The same for an item whose facts aren't cached, for a selection too (whose
-- own wait for loading mail must not restart this one).
local function unknownItem() return { sender = "Alt", subject = "new", items = { [1] = { id = NEW, count = 1 } } } end
WoW.itemRequests = {}
begin({ unknownItem() })
local fp = GM.Scan.Inbox().mails[1].fp
Ops.OpenSelected(only(fp), { keepFree = 0, order = "newest" }, onStop)
for _ = 1, 10 do step() end
check(Ops.Running(), "an item not cached: a selection's run waits")
eq(#WoW.itemRequests, 1, "  its data asked for, once")
for _ = 1, 20 do step() end
eq(stopped, "done", "  and ends after 5 s")
Ops.OpenSelected(only(fp), { keepFree = 0, order = "newest" }, onStop)
step()
WoW.itemInfo[NEW] = { maxStack = 5, family = 0 }
step(0.3)
eq(last(), "TakeInboxItem(1, 1)", "  cached in time: taken")

-- A currency that fails is skipped, apart from an item of the same ID.
openAll({ { sender = "A", subject = "token", items = { [1] = { id = ORE, count = 1, currency = true },
    [2] = { id = ORE, count = 1 } } } })
eq(last(), "TakeInboxItem(1, 1)", "a currency")
WoW.fire("MAIL_FAILED", ORE)
step()
eq(last(), "TakeInboxItem(1, 2)", "  failed: skipped, the item with its number isn't")
WoW.fire("MAIL_FAILED", ORE)
step()
eq(stopped, "done", "  both failed: the run ends")
eq(#WoW.mailCalls, 2, "  one try each")

-- A selected mail is followed only to what is surely its own remains.
local function select(inbox, i)
    begin(inbox)
    Ops.OpenSelected(only(GM.Scan.Inbox().mails[i].fp), { keepFree = 0, order = "newest" }, onStop)
    step()
end
local function targets()
    local n = 0
    for _ in pairs(Ops.Targets() or {}) do n = n + 1 end
    return n
end
select({ ore(), { sender = "Alt", subject = "ore" } }, 1)   -- 2: an empty letter like it, never ticked
table.remove(WoW.inbox, 1)
update()
eq(Ops.Stats().items, 1, "a selected mail's last item taken")
eq(targets(), 0, "  an empty letter that looks like its remains isn't picked up")
select({ ore() }, 1)
WoW.inbox[1] = { sender = "Alt", subject = "ore" }   -- it is removed, and such a letter arrives
update()
eq(Ops.Stats().items, 1, "  the same when the letter arrives with the take")
eq(targets(), 0, "  not picked up either")
local function goldOre() local m = ore(); m.money = 5; return m end
select({ goldOre(), ore() }, 1)
WoW.inbox[1].money = 0
update()
eq(targets(), 0, "its remains look like a mail already there: no longer followed")
step(1.1)
eq(#WoW.mailCalls, 1, "  and nothing more is taken")
select({ goldOre(), ore() }, 1)
table.remove(WoW.inbox, 1)
update()
eq(targets(), 0, "  nor when it is gone and only the other is left")
select({ goldOre() }, 1)
WoW.inbox[1].money = 0
table.insert(WoW.inbox, 1, ore())
update()
eq(targets(), 0, "  nor when such a mail arrives with the take")
-- Another mail is still loading when the take is confirmed (Codex on #99): the
-- tick waits for the whole inbox.
local function loading(m) m.items[1].link = false; return m end
select({ goldOre() }, 1)
WoW.inbox[1].money = 0
WoW.inbox[2] = loading(ore(3, "another"))
update()
eq(Ops.Stats().money, 5, "gold confirmed while another mail loads")
eq(targets(), 1, "  the selected mail is still followed")
step(1)
eq(#WoW.mailCalls, 1, "  nothing taken until it has loaded")
WoW.inbox[2].items[1].link = nil
update(); step()
eq(last(), "TakeInboxItem(1, 1)", "  then its item")
select({ goldOre() }, 1)
WoW.inbox[1].money = 0
WoW.inbox[1].items[1].link = false
update()
eq(targets(), 1, "its own link loading: followed too")
WoW.inbox[1].items[1].link = nil
update(); step()
eq(last(), "TakeInboxItem(1, 1)", "  its item taken once it is back")
select({ goldOre() }, 1)
WoW.inbox[1].money = 0
WoW.inbox[2] = loading(ore())   -- the same as its remains, once loaded
update()
WoW.inbox[2].items[1].link = nil
update(); step()
eq(#WoW.mailCalls, 1, "the loading mail turns out to look like its remains: nothing taken")
eq(stopped, "done", "  the run ends")
eq(leftover, 0, "  the tick dropped")
select({ goldOre() }, 1)
WoW.inbox[1] = { sender = "B", subject = "other" }
update()
eq(targets(), 0, "gone altogether, every mail read: not followed")
select({ goldOre() }, 1)
WoW.inbox[1].money = 0
WoW.inbox[2], WoW.inbox[3] = ore(), loading(ore(3, "another"))
update()
eq(targets(), 0, "two mails like its remains while a third loads: dropped at once")
select({ goldOre() }, 1)
WoW.inbox[1].money = 0
update()
eq(targets(), 1, "the only mail like it: followed")
step()
eq(last(), "TakeInboxItem(1, 1)", "  its item taken next")
Ops.Stop()

-- A Return keeps its stricter rule: the mail changing isn't the mail leaving.
begin({ goldOre() })
Ops.Act("return", GM.Scan.Inbox().mails[1].fp, onStop)
step()
eq(last(), "ReturnInboxItem(1)", "a Return")
WoW.inbox[1].money = 0
update()
check(Ops.Running(), "  the mail changed but is still there: not confirmed")
table.remove(WoW.inbox, 1)
update()
eq(stopped, "done", "  gone: confirmed")

-- The trace, only under /gmail debug on.
newChat()
openAll({ sale(10) })
WoW.inbox[1].money = 0
update(); step()
check(not chatHas("debug"), "no trace by default")
GM.API.debug = true
openAll({ sale(10) })
check(chatHas("take money from mail 1 of 1, 1 like it"), "debug on: the take")
WoW.fire("SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY")
check(chatHas("SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY"), "  a stranger's gold prompt (#66)")
update()
check(chatHas("inbox update: 1 like it, was 1; 1 loaded"), "  each update, one that confirms nothing included")
WoW.inbox[1].money = 0
WoW.commandPending = true
update(); step()
check(chatHas("waiting: a mail command is pending"), "  the wait for a command")
WoW.commandPending = false
step()
check(chatHas("no command pending after"), "  its end")
check(chatHas("openall run ended: done"), "  why the run ended")
GM.API.debug = nil

eq(next(GM.failures), nil, "no failures recorded")
done("test_stalls")
