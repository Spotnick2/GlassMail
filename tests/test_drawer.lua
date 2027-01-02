-- #98: a character per rule (docs/PLAN.md, "N1b"): where each rule's items go
-- (Core/Bank.lua), the drawer on the Send tab and the Bank page's "goes to"
-- (Bank.lua), and the stacks a send just took, which the bags still show.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local ORE, HERB, CLOTH, SILK = 2770, 765, 2589, 4306
WoW.itemInfo = { [ORE] = { class = 7, sub = 7 }, [HERB] = { class = 7, sub = 9 }, [CLOTH] = { class = 7, sub = 5 },
    [SILK] = { class = 7, sub = 5 } }
WoW.itemNames = { [ORE] = "Copper Ore", [HERB] = "Silverleaf", [CLOTH] = "Linen Cloth", [SILK] = "Silk Cloth" }
WoW.bags = { [0] = { size = 16, family = 0, items = {} } }
local G = "Horde:Normal"

-- Saved: each character judged alone; older rules have none.
local GM = loadAddon({ db = { bank = { banks = {}, rules = {
    { item = ORE, keep = 0, to = { [G] = { name = "Brom Smith", guid = "P-BROM" }, nogroup = { name = "X" },
        ["Horde:PvP"] = { name = "" }, ["Alliance:Normal"] = { name = "Ally One" } } },
    { class = 7, sub = 9, keep = 0, to = { nogroup = { name = "X" } } },
    { class = 7, sub = 5, keep = 0, to = "junk" },
    { class = 9, keep = 0, to = { [G] = { name = "Scribe" } } },
} } } })
local Bank, UI, Store, Registry = GM.Bank, GM.BankUI, GM.Store, GM.Registry
local T = GM._test.bankui
local ME = "Karuzo Morphisto"
local rules = GlassMailDB.bank.rules
eq(rules[1].to[G].name, "Brom Smith", "load: a rule's character stays")
eq(rules[1].to["Alliance:Normal"].name, "Ally One", "  another group's too, without a GUID")
check(rules[1].to.nogroup == nil and rules[1].to["Horde:PvP"] == nil, "  a bad group or name is dropped alone")
check(rules[2].to == nil and rules[3].to == nil, "  none sound: none, and the rule stays")
eq(#rules, 4, "  every rule kept")
eq(rules[4].to[G].name, "Scribe", "  a category's character too")
Bank.Remove(rules[4])
local oreRule, herbRule, clothRule = rules[1], rules[2], rules[3]

local function char(guid, name, faction, class)
    Store.SetChar(guid, { name = name, realm = "Doomhowl", faction = faction or "Horde", class = class, lastPlayDay = 1 })
end
char("P-BROM", "Brom Smith", nil, "WARRIOR")
char("P-VAULT", "Vault Keeper")
char("P-TILLY", "Tilly Needle")
char("P-ALLY", "Ally One", "Alliance")

local function bags(items) WoW.bags[0].items = items end
local function stock()
    bags({ [1] = { id = ORE, count = 5 }, [2] = { id = HERB, count = 4 }, [3] = { id = CLOTH, count = 3 },
        [4] = { id = SILK, count = 2 } })
end
-- "Name:units" for each plan, by name; "!" for one that can't receive.
local function summary()
    local out = {}
    for i, p in ipairs((Bank.Plans())) do out[i] = p.dest.name .. ":" .. (p.why and "!" or p.units) end
    return table.concat(out, " ")
end

-- Where the items go.
stock()
eq(summary(), "Brom Smith:5", "a rule with a character; the others have no bank yet")
eq(select(2, Bank.Plans()), Bank.WHY_HOMELESS, "  said")
Bank.Set(G, "Vault Keeper", "P-VAULT")
eq(summary(), "Brom Smith:5 Vault Keeper:9", "a bank: it gets what has no character")
eq(select(2, Bank.Plans()), nil, "  nothing homeless")
check(Bank.SetTo(clothRule, G, "Tilly Needle", "P-TILLY"), "SetTo")
eq(summary(), "Brom Smith:5 Tilly Needle:5 Vault Keeper:4", "  the category's items go there, one mail for both kinds")
local kinds = Bank.Plans()[2].kinds
check(#kinds == 1 and kinds[1].units == 5 and kinds[1].rule == clothRule, "  counted by rule")
Bank.SetTo(clothRule, "Horde:PvP", "Other Tailor")
eq(summary(), "Brom Smith:5 Tilly Needle:5 Vault Keeper:4", "another group's character changes nothing here")
Bank.AddItem(SILK, 0)
eq(summary(), "Brom Smith:5 Tilly Needle:3 Vault Keeper:6", "an item's own rule beats its category's character")
Bank.Remove(Bank.Rule(SILK))
Bank.AddCategory(7, 5, 1)
eq(clothRule.to[G].name, "Tilly Needle", "adding the rule again keeps its character")
Bank.SetKeep(clothRule, 0)
Bank.SetTo(herbRule, G, "Brom Smith")
eq(summary(), "Brom Smith:9 Tilly Needle:5", "two rules, one character (by GUID, by name): one mail")
Bank.SetTo(herbRule, G, "Vault Keeper")
Bank.SetTo(clothRule, G)
eq(summary(), "Brom Smith:5 Vault Keeper:9", "  a rule's character who is also the bank: one mail")
Bank.SetTo(herbRule, G)
eq(herbRule.to, nil, "SetTo without a name: the bank again, nothing left saved")
check(not Bank.SetTo(herbRule, G, " "), "an empty name is refused")
check(not Bank.SetTo({ class = 7, sub = 9 }, G, "Brom Smith"), "a rule that isn't in the list is refused")

-- Never the bank instead.
Bank.SetTo(herbRule, G, ME, WoW.playerGUID)
eq(summary(), "Brom Smith:5 Vault Keeper:5", "the rule's character is this one: the herbs stay")
Bank.SetTo(herbRule, G, ME)
eq(summary(), "Brom Smith:5 Vault Keeper:5", "  by name too")
Bank.SetTo(herbRule, G, "Ally One", "P-ALLY")
eq(summary(), "Ally One:! Brom Smith:5 Vault Keeper:5", "it can't receive mail from here: the herbs stay")
check(Bank.Plans()[1].why:find("can't receive mail", 1, true) ~= nil, "  why")
eq(Bank.Destinations({ HERB })[HERB], nil, "  no destination")
Bank.SetTo(herbRule, G, "Old Name", "P-BROM")
eq(summary(), "Brom Smith:9 Vault Keeper:5", "renamed since: found by GUID, under the current name")
Bank.SetTo(herbRule, G, "Long Gone", "P-GONE")
eq(summary(), "Brom Smith:5 Long Gone:4 Vault Keeper:5", "a character no list knows: the saved name")
Bank.SetTo(herbRule, G, "Tilly Needle", "P-GONE")
eq(summary(), "Brom Smith:5 Tilly Needle:! Vault Keeper:5", "its name is another character's now: the herbs stay")
Bank.Set(G, "Tilly Needle", "P-GONE")
eq(Bank.For(), nil, "  the same for the bank")
check(select(2, Bank.For()):find("another character's name", 1, true) ~= nil, "  why")
Bank.Set(G, "Vault Keeper", "P-VAULT")
-- A rule held back never shares a mail with one to the name's owner now,
-- whichever comes first.
Bank.SetTo(herbRule, G, "Brom Smith", "P-BROM")
Bank.SetTo(oreRule, G, "Brom Smith", "P-GONE")
eq(summary(), "Brom Smith:4 Brom Smith:! Vault Keeper:5", "the same name, held back and not: two rows")
eq(#Bank.Plans()[1].attach, 1, "  the herbs alone in the mail")
eq(Bank.Destinations({ ORE })[ORE], nil, "  the ore goes nowhere")
Bank.SetTo(herbRule, G, "Brom Smith", "P-GONE")
Bank.SetTo(oreRule, G, "Brom Smith", "P-BROM")
eq(summary(), "Brom Smith:5 Brom Smith:! Vault Keeper:5", "  the other way round")
Bank.SetTo(herbRule, G)
char("P-SMITHSON", "Brom Smithson")
Bank.SetTo(herbRule, G, "Brom Smithson", "P-SMITHSON")
eq(summary(), "Brom Smith:5 Brom Smithson:4 Vault Keeper:5", "a name that starts like another: by name")
Bank.SetTo(herbRule, G)
Store.Chars()["P-SMITHSON"] = nil
-- A deleted character's record and its name's new owner, both still listed.
char("P-OLDBROM", "Brom Smith")
local function held(what)
    eq(summary(), "Brom Smith:! Vault Keeper:9", what)
    check(Bank.Plans()[1].why:find("two characters", 1, true) ~= nil, "  why")
end
Bank.SetTo(oreRule, G, "Brom Smith", "P-OLDBROM")
held("one name for two listed characters: held back, by the old GUID")
Bank.SetTo(oreRule, G, "Brom Smith", "P-BROM")
held("  by the other")
Bank.SetTo(oreRule, G, "Brom Smith")
held("  by the name alone")
Bank.Set(G, "Brom Smith", "P-OLDBROM")
eq(Bank.For(), nil, "  the bank too")
Bank.Set(G, "Vault Keeper", "P-VAULT")
Store.Chars()["P-OLDBROM"] = nil
Bank.SetTo(oreRule, G, "Brom Smith", "P-BROM")
eq(summary(), "Brom Smith:5 Vault Keeper:9", "  the old record gone: sent again")
Bank.SetTo(herbRule, G)

-- One read of the characters and of the bags for every plan (#82).
do
    local chars, scans, mine, c0, s0, m0 = 0, 0, 0, Registry.Characters, Bank.Scan, Registry.Current
    Registry.Current = function(...) mine = mine + 1; return m0(...) end
    Registry.Characters = function(...) chars = chars + 1; return c0(...) end
    Bank.Scan = function(...) scans = scans + 1; return s0(...) end
    Bank.Plans()
    eq(chars .. "/" .. scans .. "/" .. mine, "1/1/1", "one read of the characters, of the bags, of this character")
    Registry.Characters, Bank.Scan, Registry.Current = c0, s0, m0
end

-- The drawer.
local function open()
    WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
    WoW.fire("MAIL_SHOW")
    MailFrame:Show()
    MailFrameTab_OnClick(nil, 2)
    WoW.advance(0)
end
local function said(part)
    for _, l in ipairs(newChat()) do if type(l) == "string" and l:find(part, 1, true) then return true end end
    return false
end
Bank.SetTo(herbRule, G, "Ally One", "P-ALLY")
newChat()
open()
check(said("10 items ready for 2 characters"), "at the mailbox: how many characters, without the one that can't receive")
Bank.SetTo(herbRule, G)
UI.button._scripts.OnClick(UI.button, "LeftButton")
local panel, ui = T.drawer()
check(panel:IsShown() and panel:GetParent() == SendMailFrame, "the button opens the drawer, on the Send tab")
local function row(name)
    for _, b in ipairs(ui.rows) do if b:IsShown() and b.name:GetText() == name then return b end end
end
local function names()
    local out = {}
    for _, b in ipairs(ui.rows) do if b:IsShown() then out[#out + 1] = b.name:GetText() .. (b:IsEnabled() and "" or "-") end end
    return table.concat(out, ",")
end
local function press(b) b._scripts.OnMouseDown(b, "LeftButton") end
local function release(b) b._scripts.OnClick(b, "LeftButton") end
local function click(name) local b = row(name); press(b); release(b) end
local function attached()
    local out = {}
    for a = 1, 12 do
        local it = WoW.draft.items and WoW.draft.items[a]
        if it then out[#out + 1] = it.id .. "x" .. it.count end
    end
    return table.concat(out, " ")
end
local function clearDraft()
    WoW.draft.items = {}
    for _, it in pairs(WoW.bags[0].items) do it.locked = nil end
    SendMailNameEditBox:SetText("")
    SendMailSubjectEditBox:SetText("")
    UI.Refresh()
end
eq(names(), "Brom Smith,Vault Keeper", "a row per character")
eq(row("Brom Smith").label:GetText(), "5 Copper Ore", "  an item rule by its name")
eq(row("Vault Keeper").label:GetText(), "4 Sub 9, 5 Sub 5", "  categories by theirs, without the page's mark")
row("Vault Keeper")._scripts.OnEnter(row("Vault Keeper"))
check(table.concat(GameTooltip._lines, "|"):find("Fill for Vault Keeper: 9 items in 3 stacks", 1, true) ~= nil,
    "  the tooltip: what a click does")
Bank.SetTo(herbRule, G, "Ally One", "P-ALLY")
eq(names(), "Ally One-,Brom Smith,Vault Keeper", "one that can't receive is listed, off")
release(row("Ally One"))
eq(attached(), "", "  a click on it does nothing")
Bank.SetTo(herbRule, G)

click("Brom Smith")
eq(SendMailNameEditBox:GetText(), "Brom Smith", "a click fills the mail for that character")
eq(attached(), "2770x5", "  with their items only")
eq(names(), "Vault Keeper-", "  the others are off while the draft isn't empty")
check(ui.note:GetText():find("has an attachment", 1, true) ~= nil, "  why, below")
clearDraft()

-- Press and release on two rows.
local b = row("Brom Smith")
press(b); release(b); clearDraft()
Bank.SetTo(herbRule, G, "Aaron First")
release(b)
eq(SendMailNameEditBox:GetText(), "Aaron First", "a press counts for one click")
clearDraft()
Bank.SetTo(herbRule, G)
press(b)
Bank.SetTo(herbRule, G, "Aaron First")
eq(b.name:GetText(), "Aaron First", "(the rows moved under the button)")
release(b)
eq(SendMailNameEditBox:GetText(), "Brom Smith", "the mail is for the character pressed")
clearDraft()
Bank.SetTo(herbRule, G)
b = row("Brom Smith")
press(b)
Bank.SetTo(oreRule, G)
release(b)
eq(attached(), "", "the character pressed has nothing any more: nothing happens")
-- A rule that only has a name follows it: another GUID is another character.
local function swapOwner(new)
    Store.Chars()["P-BROM"], Store.Chars()["P-NEW"] = nil, nil
    char(new, "Brom Smith")
end
Bank.SetTo(oreRule, G, "Brom Smith")
b = row("Brom Smith")
press(b)
swapOwner("P-NEW")
UI.Refresh()
release(b)
eq(attached(), "", "the name changed owner under the press: nothing happens")
swapOwner("P-BROM")
Bank.SetTo(oreRule, G, "Brom Smith", "P-BROM")

-- Prepare is for one character.
bags({ [1] = { id = ORE, count = 5 }, [2] = { id = HERB, count = 4 } })
Bank.SetKeep(oreRule, 2)
UI.Refresh()
check(row("Brom Smith").label:GetText():find("^Split first") ~= nil, "a keep that needs a split: said on the row")
click("Brom Smith")
eq(names(), "Brom Smith-,Vault Keeper-", "preparing: every row is off")
eq(row("Brom Smith").label:GetText(), "Preparing...", "  said on its own row")
check(row("Vault Keeper").label:GetText() ~= "Preparing...", "  only there")
WoW.serveSplits()
eq(names(), "Brom Smith,Vault Keeper", "ready")
click("Vault Keeper")
eq(attached(), "765x4", "another row meanwhile: that character's own mail")
eq(T.prepared(), nil, "  the prepared batch is forgotten")
clearDraft()
local function prepareOre()
    bags({ [1] = { id = ORE, count = 5 }, [2] = { id = HERB, count = 4 } })
    UI.Refresh()
    click("Brom Smith"); WoW.serveSplits()
end
prepareOre()
Bank.SetTo(oreRule, G, "Vault Keeper", "P-VAULT")
Bank.SetTo(herbRule, G, "Brom Smith", "P-BROM")
eq(T.prepared(), nil, "the rule's character changed since Prepare: the batch is dropped")
click("Brom Smith")
eq(attached(), "765x4", "  a click plans anew")
clearDraft()
Bank.SetTo(oreRule, G, "Brom Smith")
Bank.SetTo(herbRule, G)
prepareOre()
swapOwner("P-NEW")
UI.Refresh()
eq(T.prepared(), nil, "the name changed owner since Prepare: the batch is dropped")
swapOwner("P-BROM")
UI.Refresh()
eq(select(3, UI.State()).batch, nil, "  and doesn't come back with the first owner")
prepareOre()
swapOwner("P-NEW")                       -- no refresh: nothing told the drawer
b = row("Brom Smith"); press(b); release(b)
eq(attached() .. tostring(T.prepared()), "nil", "  unseen until the click: dropped there, nothing attached")
-- One of two rules saved the character's old name; the list loses them before
-- the drawer hears of it. The row's own key stays.
swapOwner("P-BROM")
Bank.SetTo(oreRule, G, "Brom Smith", "P-BROM")
Bank.SetTo(herbRule, G, "Old Brom", "P-BROM")
prepareOre()
Store.Chars()["P-BROM"] = nil
b = row("Brom Smith"); press(b); release(b)
check(not attached():find("765", 1, true), "one prepared item goes to another name since: it isn't attached")
check(not T.prepared() or T.prepared().state == "preparing", "  the batch is dropped")
WoW.serveSplits(); clearDraft()
WoW.fire("PLAYER_REGEN_DISABLED"); WoW.fire("PLAYER_REGEN_ENABLED")   -- forgets what that click prepared
char("P-BROM", "Brom Smith")
Bank.SetTo(herbRule, G)
-- Changed while the split is on its way: every row waits for the bags.
bags({ [1] = { id = ORE, count = 5 }, [2] = { id = HERB, count = 4 } })
UI.Refresh()
click("Brom Smith")
eq(T.prepared().state, "preparing", "(a split on its way)")
Bank.SetTo(oreRule, G, "Vault Keeper", "P-VAULT")
check(not names():find("%a,") and not names():find("%a$"), "changed while preparing: every row stays off")
Bank.SetTo(oreRule, G, "Brom Smith", "P-BROM")
WoW.serveSplits()
eq(T.prepared(), nil, "  the bags show the split: the batch is dropped, even changed back")
check(row("Vault Keeper"):IsEnabled(), "  and the rows are back")
-- Changed and changed back with the drawer closed.
prepareOre()
UI.Close()
Bank.SetTo(oreRule, G, "Vault Keeper", "P-VAULT")
Bank.SetTo(oreRule, G, "Brom Smith", "P-BROM")
UI.Toggle()
eq(T.prepared(), nil, "changed with the drawer closed: dropped too")
clearDraft()
swapOwner("P-BROM")
Bank.SetTo(oreRule, G, "Brom Smith", "P-BROM")
prepareOre()
click("Brom Smith")
eq(attached(), "2770x3", "  unchanged: exactly the prepared stack")
clearDraft()

-- A send: its stacks don't count while the bags still show them.
local function send()
    SendMail(SendMailNameEditBox:GetText(), "", "")
    clearDraft()                       -- Blizzard's reset, and the locks gone (session 7)
    WoW.fire("MAIL_SEND_SUCCESS")
end
Bank.SetKeep(oreRule, 5)
local function twoStacks()
    bags({ [1] = { id = ORE, count = 5 }, [2] = { id = ORE, count = 5 } })
    WoW.fire("BAG_UPDATE_DELAYED")
    UI.Refresh()
    click("Brom Smith")
    eq(attached(), "2770x5", "  (two stacks of 5, keep 5: one goes)")
    send()
end
twoStacks()
eq(names(), "", "sent, the bags not updated yet: the 5 to keep aren't offered")
eq(Bank.Totals({ ORE })[ORE], 5, "  nor the 5 sent counted")
WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
MailFrame:Hide()
open()
eq(summary(), "", "  nor after a close and a reopen")
WoW.advance(120)
eq(summary(), "", "  nor two minutes later")
WoW.bags[0].items[1] = nil
WoW.fire("BAG_UPDATE_DELAYED")
eq(next(GM._test.bank.departing), nil, "the bags updated: forgotten")
bags({ [1] = { id = ORE, count = 5 }, [2] = { id = ORE, count = 5 } })
eq(summary(), "Brom Smith:5", "  a new stack in that slot counts")
if not panel:IsShown() then UI.button._scripts.OnClick(UI.button, "LeftButton") end
-- A send that fails takes nothing out.
UI.Refresh(); click("Brom Smith")
SendMail("Brom Smith", "", ""); clearDraft(); WoW.fire("MAIL_FAILED")
eq(summary(), "Brom Smith:5", "a failed send: everything still counts")

-- Which stacks left, and which send an answer is for.
local departing = GM._test.bank.departing
local function slots()
    local out = {}
    for _, s in pairs(departing) do out[#out + 1] = s.slot .. (s.untilT and "?" or "") end
    table.sort(out)
    return table.concat(out, " ")
end
local function fresh(items)
    WoW.advance(310)                     -- no attempt is remembered
    bags({}); WoW.fire("BAG_UPDATE_DELAYED")
    clearDraft()
    bags(items)
end
local function draft(...)                -- attaches these slots, as the client does
    WoW.draft.items = {}
    for i, slot in ipairs({ ... }) do
        local it = WoW.bags[0].items[slot]
        it.locked = true
        WoW.draft.items[i] = { id = it.id, count = it.count, b = 0, s = slot }
    end
end
local function unlock() for _, it in pairs(WoW.bags[0].items) do it.locked = nil end end
local function five(n) local t = {}; for i = 1, n do t[i] = { id = ORE, count = 5 } end; return t end

fresh({ [1] = { id = ORE, count = 5, locked = true }, [2] = { id = HERB, count = 4 } })
draft(); SendMail("Brom Smith", "text only", ""); WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "", "a letter without items: a stack locked for another reason isn't leaving")
draft(2); SendMail("Brom Smith", "", ""); WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "2", "only the stack attached is")
fresh(five(2))
WoW.bags[0].items[2].locked = true
draft(1); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "1? 2?", "two alike locked, one attached: both, for a while")
eq(summary(), "", "  neither is offered")
WoW.advance(9)
eq(summary(), "", "  nor 9 s later")
WoW.advance(1.2)
eq(summary(), "Brom Smith:5", "  then they count again")
eq(names(), "Brom Smith", "  and the drawer shows it by itself")

-- Two sends before the first answer.
fresh(five(4))
draft(1); SendMail("Brom Smith", "", "")
draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}
WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "1? 2?", "two sends, one answer: either may be leaving")
check(UI.State() == "off", "  the rows wait for the other answer")
WoW.fire("MAIL_SEND_SUCCESS")
eq(T.pendingSend(), nil, "  both answered: they're back")
eq(summary(), "Brom Smith:5", "  4 stacks less 2, keep 5: one")
fresh(five(4))
draft(1); SendMail("Brom Smith", "", "")
draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}
WoW.fire("MAIL_FAILED")
check(T.pendingSend() ~= nil, "one failed, we can't tell which: the rows wait")
WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "1? 2?", "  the other left: either of them")
eq(T.pendingSend(), nil, "  nothing waits")
fresh(five(3))
draft(1); SendMail("Brom Smith", "", ""); WoW.fire("MAIL_FAILED")
eq(T.pendingSend(), nil, "a failure alone ends the wait")
unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "1", "  it was another action's, the send left after all: still noticed")
fresh(five(3))
draft(1); SendMail("Brom Smith", "", ""); WoW.fire("MAIL_FAILED")
draft(1); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
eq(slots() .. tostring(T.pendingSend()), "1?nil", "a retry after a failure: its own stack, nothing left waiting")
fresh(five(3))
draft(1); SendMail("Brom Smith", "", ""); WoW.fire("MAIL_FAILED"); unlock()
draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
eq(slots() .. tostring(T.pendingSend()), "1? 2?nil", "  another stack instead: either")
-- No answer at all, then another send: only the new one is waited for.
for what, over in pairs({ ["60 s"] = function() WoW.advance(61) end, ["a close"] = function()
    WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17); WoW.fire("MAIL_SHOW")
end }) do
    fresh(five(3))
    draft(1); SendMail("Brom Smith", "", ""); unlock()
    over()
    draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
    eq(slots() .. tostring(T.pendingSend()), "1? 2?" .. tostring(T.pendingSend()),
        "no answer, then " .. what .. " and another send: a success may be either's")
    check(T.pendingSend() ~= nil, "  so the rows wait for the other")
    WoW.fire("MAIL_SEND_SUCCESS")
    eq(T.pendingSend(), nil, "  it came")
    draft(3); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
    eq(T.pendingSend(), nil, "  the next send waits for its own only")
end
-- A slow send outlives the wait, and succeeds after the next one started.
fresh(five(3))
draft(1); SendMail("Brom Smith", "", ""); unlock()
WoW.advance(61)
draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}
WoW.fire("MAIL_SEND_SUCCESS")
check(UI.State() == "off", "a late success: the rows still wait for the newer send")
WoW.bags[0].items[1] = nil; WoW.fire("BAG_UPDATE_DELAYED")
eq(slots(), "2?", "  whose stack isn't taken as sent for good")
WoW.advance(61)
eq(summary(), "Brom Smith:5", "  it counts again: two stacks, keep 5")
-- A one-word name: only an error, in the SendMail's frame, after it.
fresh(five(3))
draft(1); SendMail("Brom", "", ""); WoW.fire("UI_ERROR_MESSAGE", 3, "another")
check(T.pendingSend() ~= nil, "another error says nothing of the send")
WoW.fire("UI_ERROR_MESSAGE", WoW.Secret("e"), "?")
WoW.fire("UI_ERROR_MESSAGE", 457, "Please enter a full character name.")
eq(T.pendingSend(), nil, "a refused name: nothing to wait for")
unlock()
draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}
WoW.advance(0.5)
WoW.fire("UI_ERROR_MESSAGE", 457, "Please enter a full character name.")
check(T.pendingSend() ~= nil, "  the same error in a later frame isn't this send's")
WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "2", "  and the refused one is no candidate: the next is sure")
-- A late send that never answers stops counting.
fresh(five(3))
draft(1); SendMail("Brom Smith", "", ""); unlock()
WoW.advance(400)
draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
eq(T.pendingSend(), nil, "unanswered for 5 minutes: the next send's answer is its own")
-- Two sends, the second answer long after the first.
fresh(five(4))
draft(1); SendMail("Brom Smith", "", "")
draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}
WoW.fire("MAIL_SEND_SUCCESS"); WoW.advance(30)
eq(summary(), "Brom Smith:15", "two sends, one answer, 30 s: all counted")
WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "1? 2?", "  the second answer: left out again")
-- An inbox take's failure names its item.
fresh(five(2))
draft(1); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}
WoW.fire("MAIL_FAILED", HERB)
check(T.pendingSend() ~= nil, "a take's failure isn't the send's answer")
WoW.fire("MAIL_SEND_SUCCESS")
eq(slots() .. tostring(T.pendingSend()), "1nil", "  the success is")
fresh(five(3))
draft(1); SendMail("Brom Smith", "", ""); unlock()
WoW.advance(301)
draft(2); SendMail("Brom Smith", "", ""); unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
eq(slots(), "2", "after 5 minutes an unanswered send is forgotten")
fresh(five(3))
WoW.confirmNext = true
draft(1); SendMail("Some Stranger", "", ""); unlock(); WoW.draft.items = {}; WoW.fire("MAIL_SEND_SUCCESS")
eq(slots() .. tostring(T.pendingSend()), "1nil", "a stranger's dialog and its send: one attempt")
fresh({})
Bank.SetKeep(oreRule, 0)

-- The two panels share a place.
GM.Address.Toggle()
check(not panel:IsShown(), "the address book opens: the drawer closes")
UI.Toggle()
check(panel:IsShown() and not GM._test.address.panel():IsShown(), "  and the other way round")
UI.button._scripts.OnClick(UI.button, "LeftButton")
check(not panel:IsShown(), "a second click on the button closes it")
UI.Toggle()
SendMailFrame:Hide()
check(not panel:IsShown(), "leaving the Send tab closes it")
MailFrameTab_OnClick(nil, 2)
check(not panel:IsShown(), "  and it stays closed")

-- More characters than rows.
UI.Toggle()
local many = {}
for i = 1, 10 do
    WoW.itemInfo[9000 + i] = { class = 15, sub = 0 }
    Bank.AddItem(9000 + i, 0)
    Bank.SetTo(Bank.Rule(9000 + i), G, ("Alt%02d Name"):format(i))
    many[i] = { id = 9000 + i, count = 1 }
end
bags(many)
UI.Refresh()
eq(#ui.rows, 8, "eight rows")
eq(ui.rows[1].name:GetText(), "Alt01 Name", "  the first ten characters' first")
for _ = 1, 5 do ui.list._scripts.OnMouseWheel(ui.list, -1) end
eq(ui.rows[1].name:GetText() .. "/" .. ui.rows[8].name:GetText(), "Alt03 Name/Alt10 Name", "  the wheel stops at the last")
for _ = 1, 5 do ui.list._scripts.OnMouseWheel(ui.list, 1) end
check(ui.rows[1]:IsShown() and ui.rows[1].name:GetText() == "Alt01 Name", "  and back, no further than the first")
bags({})
UI.Refresh()
eq(names(), "", "empty bags: no row")
eq(ui.empty:GetText(), "Nothing to send in your bags", "  said")
for i = 1, 10 do Bank.Remove(Bank.Rule(9000 + i)) end

-- The Bank page.
SlashCmdList.GLASSMAIL("bank")
local _, pui = T.page()
local function pageRow(rule) for _, r in ipairs(pui.rows) do if r:IsShown() and r.rule == rule then return r end end end
eq(pageRow(oreRule).to:GetText(), "Brom Smith", "a rule's row names its character")
eq(pageRow(herbRule).to:GetText(), "The bank", "  or the bank")
check(pageRow(herbRule).name:GetText():find("(category)", 1, true) ~= nil, "  a category is marked there")
local function choose(text) for _, it in ipairs(WoW.menu.items) do if it.text == text then return it.callback() end end error("no " .. text) end
local function has(text) for _, it in ipairs(WoW.menu.items) do if it.text == text then return true end end return false end
local toButton = pageRow(herbRule).to
toButton._scripts.OnClick(toButton)
check(has(ME) and has("Brom Smith") and has("The bank"), "its menu: your characters, this one too, and the bank")
check(not has("Ally One"), "  none of the other faction")
choose("Tilly Needle")
eq(herbRule.to[G].guid, "P-TILLY", "  a pick is saved with its GUID")
eq(pageRow(herbRule).to:GetText(), "Tilly Needle", "  and shown")
toButton = pageRow(herbRule).to
toButton._scripts.OnClick(toButton)
choose("The bank")
eq(herbRule.to, nil, "  The bank clears it")
-- The menu is for the rule it was opened on.
for id = 3001, 3009 do Bank.AddItem(id, 0) end
UI.RefreshPage()
local r1 = pui.rows[1]
local opened = r1.rule
r1.to._scripts.OnClick(r1.to)
local list = r1:GetParent()
list._scripts.OnMouseWheel(list, -1)
local now = r1.rule
check(now ~= opened, "(the row shows another rule)")
choose("Tilly Needle")
eq(opened.to[G].name, "Tilly Needle", "a pick after a scroll is for the rule the menu opened on")
check(not (now.to and now.to[G]), "  not the one in its row now")
r1.to._scripts.OnClick(r1.to)
local removed = r1.rule
Bank.Remove(removed)
choose("Brom Smith")
check(not (removed.to and removed.to[G]), "a rule removed under its menu is left alone")

eq(next(GM.failures), nil, "no failures recorded")
done("test_drawer")
