-- Subject.lua: S2, the subject filled from the gold sent (PLAN.md, "S2: the
-- subject", #59). Items are Blizzard's: the stubs' SendMailFrame_Update is its
-- subject part as since 71091, its own item fill whether COD is on or off (#61).
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local GM = loadAddon()
local Subject = GM.Subject
local box = SendMailSubjectEditBox

local function attach(slot, id, count, name)
    WoW.draft.items = WoW.draft.items or {}
    WoW.draft.items[slot] = { id = id, count = count, name = name }
    SendMailFrame_Update()
end
local function detach(slot)
    WoW.draft.items[slot] = nil
    SendMailFrame_Update()
end
local function clear()
    WoW.draft = {}
    WoW.codEnabled = false
    SendMailRadioButton_OnClick(1)
    WoW.setMoney(0)
    box:SetText("")
    SendMailFrame_Update()
    GM.Settings.SetSubjectFill(true)
end

-- Hooks, never replacements ------------------------------------------------------
eq(WoW.hooked[_G].SendMailFrame_Update, 1, "SendMailFrame_Update is post-hooked")
eq(WoW.hooked[_G].SendMailRadioButton_OnClick, 1, "SendMailRadioButton_OnClick is post-hooked")
local before = WoW.sendUpdates or 0
SendMailFrame_Update()
eq(WoW.sendUpdates, before + 1, "  Blizzard's own update still runs")

-- Items are Blizzard's (COD off, as on Forever) ------------------------------------
clear()
check(Subject.Wanted() == nil, "an empty draft: nothing wanted")
WoW.draft.items = { [1] = { id = 2589, count = 5, name = "Linen Cloth" } }
eq(Subject.Wanted(), "Linen Cloth (5)", "an item alone: Blizzard's title wanted (written only over our own gold, below)")
WoW.draft.items = { [1] = { id = 2589, count = 1, name = WoW.Secret("name") } }
eq(Subject.Wanted(), nil, "  a secret name: nothing")
WoW.draft.items = { [1] = { id = 2589, count = WoW.Secret("count"), name = "Linen Cloth" } }
eq(Subject.Wanted(), nil, "  a secret count: nothing")
WoW.draft.items = { [1] = { id = 2589, count = 1, name = "Odd|cffname" } }
eq(Subject.Wanted(), nil, "  a | in the name: nothing")
WoW.draft = {}
attach(1, 2589, 5, "Linen Cloth")
eq(box:GetText(), "Linen Cloth (5)", "an item: Blizzard's own fill names it, COD off")
eq(Subject._test.Ours(), nil, "  not ours")
detach(1)
eq(box:GetText(), "", "  Blizzard clears its own")

clear()
box:SetText("For the bank")
attach(1, 2589, 5, "Linen Cloth")
eq(box:GetText(), "For the bank", "a typed subject is never touched")
detach(1)
eq(box:GetText(), "For the bank", "  and stays after the item goes")

-- A key typed makes it the player's, even back to our text (Codex, round 1).
local function typeIn(text)
    box._text = text
    box:GetScript("OnTextChanged")(box, true)
end
clear()
WoW.setMoney(30000)
eq(box:GetText(), "3 Gold", "(gold written)")
typeIn("3 Gold!")
typeIn("3 Gold")
WoW.setMoney(0)
eq(box:GetText(), "3 Gold", "typed back to our text: still the player's")
typeIn("")
WoW.setMoney(20000)
eq(box:GetText(), "2 Gold", "  emptied by the player: filled again")

-- The box keeps 64 letters (MailFrame.xml:681): ours is what it kept. A box
-- cut at 4 here, so the gold's title is cut.
clear()
local realSetText = box.SetText
rawset(box, "SetText", function(self, t) realSetText(self, t:sub(1, 4)) end)
WoW.setMoney(30000)
eq(box:GetText(), "3 Go", "a long title, cut by the box")
local writes = 0
local cutSetText = box.SetText
rawset(box, "SetText", function(self, t) writes = writes + 1; cutSetText(self, t) end)
SendMailFrame_Update()
eq(writes, 0, "  the same title again: not rewritten")
WoW.setMoney(0)
eq(box:GetText(), "", "  its gold gone: cleared, still ours")
rawset(box, "SetText", nil)

-- Secrets and escapes: nothing.
clear()
local realCopper = MoneyInputFrame_GetCopper
MoneyInputFrame_GetCopper = function() return WoW.Secret("copper") end
Subject.Refresh()
eq(box:GetText(), "", "a secret amount: nothing")
check(GM.failures.subject == nil, "  it doesn't throw")
MoneyInputFrame_GetCopper = realCopper
local realCoin = C_CurrencyInfo.GetCoinText
C_CurrencyInfo.GetCoinText = function() return "3 |cffffd700Gold|r" end
WoW.setMoney(30000)
eq(box:GetText(), "", "a | in the client's words: nothing")
C_CurrencyInfo.GetCoinText = realCoin

-- Gold -------------------------------------------------------------------------------
clear()
WoW.setMoney(125000)
eq(box:GetText(), "12 Gold, 50 Silver", "gold fills the empty subject, in the client's words")
WoW.setMoney(30000)
eq(box:GetText(), "3 Gold", "  follows the amount")
WoW.setMoney(0)
eq(box:GetText(), "", "  cleared at 0")

clear()
box:SetText("Rent")
WoW.setMoney(30000)
eq(box:GetText(), "Rent", "a typed subject stays with gold")

clear()
SendMailRadioButton_OnClick(2)
WoW.setMoney(30000)
eq(box:GetText(), "", "COD checked: the amount is a price, no subject")
SendMailRadioButton_OnClick(1)
eq(box:GetText(), "3 Gold", "  Send Money again: the gold")
SendMailRadioButton_OnClick(2)
eq(box:GetText(), "", "  COD again: ours cleared")

clear()
WoW.codEnabled = true
WoW.setMoney(30000)
eq(box:GetText(), "3 Gold", "COD enabled: gold still filled")

-- Items and gold: the first to name the mail keeps it --------------------------------
clear()
attach(1, 2589, 5, "Linen Cloth")
WoW.setMoney(30000)
eq(box:GetText(), "Linen Cloth (5)", "an item, then gold: the item's name stays (Blizzard's, not ours)")
detach(1)
eq(box:GetText(), "3 Gold", "  the item gone: Blizzard clears its own, and the gold fills it")
check(Subject._test.Ours() ~= nil, "  ours now")

clear()
WoW.setMoney(30000)
attach(1, 2589, 5, "Linen Cloth")
eq(box:GetText(), "3 Gold", "gold, then an item: the gold stays (Blizzard leaves a subject it didn't write)")
detach(1)
eq(box:GetText(), "3 Gold", "  and the item gone, still the gold")

-- The gold going while an item stays (Codex on #90): the money boxes never
-- reach Blizzard's fill, and an empty subject disables Send.
clear()
WoW.setMoney(30000)
attach(1, 2589, 5, "Linen Cloth")
local updates = WoW.sendUpdates
WoW.setMoney(0)
eq(WoW.sendUpdates, updates, "(the money change runs no SendMailFrame_Update)")
eq(box:GetText(), "Linen Cloth (5)", "gold, an item, the gold set to 0: the item's title, not an empty subject")
check(Subject._test.Ours() ~= nil, "  ours")
SendMailFrame_Update()
eq(box:GetText(), "Linen Cloth (5)", "  an update keeps it")
attach(2, 2592, 1, "Wool Cloth")
detach(1)
eq(box:GetText(), "Wool Cloth", "  the first item gone: the next one's title, Blizzard's rule")
detach(2)
eq(box:GetText(), "", "  every item gone: cleared")
WoW.setMoney(20000)
eq(box:GetText(), "2 Gold", "  gold again: the gold")

-- The send's reset (MailFrame.lua:1422-1428): the subject cleared, the update
-- (which still sees the gold and fills it), then the coin boxes one by one.
clear()
attach(1, 2589, 5, "Linen Cloth")
WoW.setMoney(30000)
WoW.draft = {}
SendMailFrame_Reset()
eq(box:GetText(), "", "after a send's reset: empty")
eq(Subject._test.Ours(), nil, "  nothing remembered")
clear()
WoW.setMoney(125003)
eq(box:GetText(), "12 Gold, 50 Silver, 3 Copper", "every coin box set in turn: the whole amount")
SendMailFrame_Reset()
eq(box:GetText(), "", "a gold-only draft's reset: empty after the coin boxes clear")
eq(Subject._test.Ours(), nil, "  nothing remembered")

-- The setting ---------------------------------------------------------------------------
clear()
GM.Settings.SetSubjectFill(false)
WoW.setMoney(30000)
eq(box:GetText(), "", "off: nothing filled")
GM.Settings.SetSubjectFill(true)
SendMailFrame_Update()
eq(box:GetText(), "3 Gold", "  on again: the next update fills")
GM.Settings.SetSubjectFill(false)
WoW.setMoney(0)
eq(box:GetText(), "3 Gold", "  turned off: what was written stays")

eq(GM.DEFAULTS.subjectFill, true, "subjectFill is on by default")
GlassMailDB.subjectFill = "yes"
GM._test.ensureDefaults()
eq(rawget(GlassMailDB, "subjectFill"), nil, "a non-boolean subjectFill is dropped at load")
SlashCmdList.GLASSMAIL("subject off")
eq(GM.db.subjectFill, false, "/gmail subject off")
SlashCmdList.GLASSMAIL("subject on")
eq(GM.db.subjectFill, true, "/gmail subject on")
check(table.concat(GM.HelpLines(), " "):find("/gmail subject on/off - fill an empty subject with the gold sent", 1, true) ~= nil,
    "  /gmail help lists it, as the gold only")
local O = GM.Options._test
O.panel:Show()
eq(O.subjectFill:GetChecked(), true, "the options page's checkbox shows it on")
O.subjectFill:SetChecked(false)
O.subjectFill:GetScript("OnClick")(O.subjectFill)
eq(GM.db.subjectFill, false, "  a click turns it off")

-- A failure is recorded, not thrown --------------------------------------------------------
clear()
MoneyInputFrame_GetCopper = function() error("boom") end
SendMailFrame_Update()
check(GM.failures.subject ~= nil, "a failing refresh is recorded under 'subject'")
MoneyInputFrame_GetCopper = realCopper

done("test_subject")
