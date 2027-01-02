-- #96: which loaded mail is taken first. The default, the oldest (the inbox
-- lists the newest first), through Open All, Open (n) and the item grid.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local ORE, FOOD = 2770, 6290
WoW.itemInfo = { [ORE] = { maxStack = 20, family = 0 }, [FOOD] = { maxStack = 20, family = 0 } }
WoW.itemNames = { [ORE] = "Copper Ore" }
WoW.bags = { [0] = { size = 16, family = 0, items = {} } }
WoW.now = 100
GlassMailDB = { openOrder = "sideways" }
local GM = loadAddon()
local Ops, Loot = GM.Ops, GM.Loot
local I = GM._test.inbox
local openAll = GM._test.openAll.button()
eq(GM.db.openOrder, "oldest", "a saved order that doesn't exist: the oldest first, the default")
eq(rawget(GlassMailDB, "openOrder"), nil, "  and it isn't kept")

local function mail(who, days, id, count, money)
    return { who = who, daysLeft = days, sender = "S", subject = who, money = money,
        items = id and { [1] = { id = id, count = count or 1 } } or nil }
end
-- D is COD: left alone whatever the order.
local function four()
    local cod = mail("D", 1, ORE); cod.cod = 50
    return { mail("A", 29, ORE, 2), mail("B", 20, FOOD), mail("C", 10, ORE, 3, 70), cod }
end
local function click(b, mouse) b:GetScript("OnClick")(b, mouse or "LeftButton") end
-- Runs to the end, the server answering each call; what was taken, by sender's
-- name for the mail. before(n) runs ahead of the nth answer.
local function takes(before)
    local out = {}
    for n = 1, 20 do
        WoW.tick(1.1)
        if not Ops.Pending() then break end
        local c = WoW.mailCalls[#WoW.mailCalls]
        out[#out + 1] = WoW.inbox[c[2]].who .. (c[1] == "TakeInboxMoney" and "$" or "")
        if before then before(n, c) end
        WoW.serve(c)
        InboxFrame:Update()
    end
    eq(Ops.Running(), false, "  (the run is over)")
    return table.concat(out, ",")
end
local function reset(inbox)
    WoW.inbox, WoW.mailCalls = inbox, {}
    WoW.fire("MAIL_INBOX_UPDATE"); InboxFrame:Update()
    click(I.bar().clear)
end
MailFrame:Show()
WoW.fire("MAIL_SHOW")

-- Open All.
reset(four())
click(openAll)
eq(takes(), "C$,C,B,A", "Open All: the oldest mail first, its gold before its item, the COD left")
-- By arrival, not by expiry: AH mail lasts 30 days, player mail 31.
reset({ mail("AH", 29.5, ORE), mail("Player", 30, FOOD) })
click(openAll)
eq(takes(), "Player,AH", "  the one that arrived first, even if the other expires sooner")
GM.Settings.SetOpenOrder("newest")
reset(four())
click(openAll)
eq(takes(), "A,B,C$,C", "  newest first when chosen")
GM.Settings.SetOpenOrder("oldest")

-- The inbox changes mid-run: each take reads it again.
reset(four())
click(openAll)
eq(takes(function(n) if n == 2 then table.insert(WoW.inbox, 1, mail("new", 30, FOOD, 2)); WoW.mailCalls[2][2] = 4 end end),
    "C$,C,B,A,new", "a mail arriving during the run is taken last")
reset(four())
click(openAll)
WoW.tick(0.2)
WoW.serve(WoW.mailCalls[1]); WoW.tick(0.2)
table.remove(WoW.inbox, 1)
WoW.mailCalls[2][2] = 2
WoW.serve(WoW.mailCalls[2])
eq(takes(), "B", "a newer mail removed during the run: nothing skipped, nothing taken twice")

-- The order is the run's own.
reset(four())
click(openAll)
GM.Settings.SetOpenOrder("newest")
eq(takes(), "C$,C,B,A", "an order changed during a run waits for the next one")
GM.Settings.SetOpenOrder("oldest")

-- Open (n), identical mails included: the oldest ticked one first, and no other.
local function oil(who, days) return { who = who, daysLeft = days, sender = "Alt", subject = "oil", items = { [1] = { id = ORE, count = 5 } } } end
reset({ oil("A", 28.3), oil("B", 28.2), oil("C", 28.1), oil("D", 28) })
for _, i in ipairs({ 1, 2, 4 }) do click(I.rows[i].check) end
click(I.bar().open)
eq(takes(), "D,B,A", "Open (3) of four identical mails: the ticked ones, oldest first")
eq(#WoW.inbox == 1 and WoW.inbox[1].who, "C", "  the one not ticked is left")

-- The item grid.
reset(four())
click(GM.Bag.toggle)
for _, b in ipairs(GM._test.bag.ui().buttons) do if b.entry and b.entry.id == ORE then click(b); break end end
eq(takes(), "C,A", "the item grid: the oldest mail with that item first")

-- The menu.
click(openAll, "RightButton")
local function item(text) for _, it in ipairs(WoW.menu.items) do if it.text == text then return it end end end
check(item("Oldest mail") and item("Newest mail"), "Open All's menu has both orders")
check(item("Oldest mail").isSelected("oldest") and not item("Newest mail").isSelected("newest"), "  the oldest selected")
item("Newest mail").setSelected("newest")
eq(GM.db.openOrder, "newest", "  a click changes it")
check(item("Newest mail").isSelected("newest"), "  shown selected")
check(not GM.Settings.SetOpenOrder("sideways"), "an order that doesn't exist is refused")
eq(GM.db.openOrder, "newest", "  and changes nothing")
eq(#Loot.ORDERS, 2, "two orders")

eq(next(GM.failures), nil, "no failures recorded")
done("test_order")
