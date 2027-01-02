-- Bank.lua: N1's frames (docs/PLAN.md, "N1: the bank character" and "N1b: a
-- character per rule"): the button on the Send tab's title bar, which opens the
-- drawer: one row per character with something to receive, a click filling an
-- empty draft for them (and, for keep N exactly, preparing the split stacks
-- first); the chat line at the mailbox; the Bank page in the Glass Mail window.
--
-- We never send: the player presses Blizzard's Send. Our code only lifts
-- stacks from the bags onto the draft's attachment slots, as the player's own
-- clicks do, and checks every step (session 7, FOREVER-PROBE.md):
-- - a pickup with something on the cursor swaps it, so the cursor is checked
--   empty before each one;
-- - a split dropped on the draft attaches the whole source stack, so a split
--   goes into an empty bag slot first (Prepare), and the bags show it only
--   when the server answers (session 7b: up to a second, in pieces);
-- - a refused drop stays on the cursor; ClearCursor puts it back.

GlassMail = GlassMail or {}
local GM = GlassMail
local API, Bank, Ops, Registry, Names = GM.API, GM.Bank, GM.Ops, GM.Registry, GM.Names
local Glass, Skin, Address = GM.Glass, GM.Skin, GM.Address
local BankUI = {}
GM.BankUI = BankUI

local ICON = "Interface\\Icons\\INV_Box_02"
local GREY = "|cff9d9d9d"
local PENDING_SEND_S = 60
local PREPARE_S = 5

local function say(msg) API.Print(msg) end
local function safely(key, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then API.Fail(key, err) end
    end
end

local button, panel, ui   -- the title bar's button, and the drawer
local visit = 0           -- bumped at each mailbox open
local pendingSend         -- { token, n, at } while n sends wait for their answers
local late, lateAt = 0, 0 -- sends whose wait ended without an answer, which may still come
local REFUSED = 457       -- "Please enter a full character name.": the only answer (session 6)
local sendToken = 0
local prepared            -- { token, state = "preparing" | "ready", splits, batch, dest }
local prepToken = 0
local lockedSend = false  -- Blizzard's refund confirmation is up (MAIL_LOCK_SEND_ITEMS)

--------------------------------------------------------------------------------
-- The cursor, the draft, the bags
--------------------------------------------------------------------------------

-- What the cursor holds: nil (nothing), an itemID, or "other".
local function cursorItem()
    local ok, kind, id = pcall(GetCursorInfo)
    if not ok then return "other" end
    if API.IsSecret(kind) or API.IsSecret(id) then return "other" end
    if kind == nil then return nil end
    if kind == "item" and type(id) == "number" then return id end
    return "other"
end
local function cursorHas() return cursorItem() ~= nil end

local function slotInfo(bag, slot)
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if type(info) ~= "table" then return nil end
    local id, count, locked = info.itemID, info.stackCount, info.isLocked
    if API.IsSecret(id) or API.IsSecret(count) or API.IsSecret(locked) then return { unreadable = true } end
    return { itemID = id, count = count, locked = locked }
end

-- The slot holds exactly that stack, unlocked.
local function holds(s, count)
    local i = slotInfo(s.bag, s.slot)
    return i ~= nil and i.itemID == s.itemID and i.count == (count or s.count) and i.locked == false
end

local function freeAttachment()
    for a = 1, Bank.MaxAttach() do
        if not HasSendMailItem(a) then return a end
    end
end

local function itemName(id)
    local n = C_Item.GetItemNameByID(id)
    if type(n) == "string" and n ~= "" and not API.IsSecret(n) then return n end
    return "item " .. tostring(id)
end

-- True for an empty draft, else false and why. Money is read from the
-- widget: GetSendMailMoney() stays 0 until the Send click copies it (session 6).
local function draftEmpty()
    local subj, body = rawget(_G, "SendMailSubjectEditBox"), rawget(_G, "SendMailBodyEditBox")
    local money, cod = rawget(_G, "SendMailMoney"), rawget(_G, "SendMailCODButton")
    local copper = rawget(_G, "MoneyInputFrame_GetCopper")
    if not (subj and body and money and cod and copper) then return false, "The draft can't be read." end
    for a = 1, Bank.MaxAttach() do
        if HasSendMailItem(a) then return false, "Fill works on an empty draft: this one has an attachment." end
    end
    local s, b = subj:GetText(), body:GetText()
    if API.IsSecret(s) or API.IsSecret(b) then return false, "The draft can't be read." end
    if (s or "") ~= "" then return false, "Fill works on an empty draft: this one has a subject." end
    if (b or "") ~= "" then return false, "Fill works on an empty draft: this one has a letter." end
    local ok, c = pcall(copper, money)
    if not ok or API.IsSecret(c) or type(c) ~= "number" then return false, "The draft can't be read." end
    if c ~= 0 then return false, "Fill works on an empty draft: this one has money in it." end
    if cod:GetChecked() then return false, "Fill works on an empty draft: C.O.D. is on." end
    return true
end

-- The draft's boxes (subject, letter, money, C.O.D.) as values to compare,
-- built from nothing new; an unreadable one is UNREADABLE. The rest of the
-- state follows events.
local UNREADABLE = {}
local function boxValue(v)
    if v == nil then return UNREADABLE end
    if API.IsSecret(v) then return UNREADABLE end
    return v
end
local function draftBoxes()
    local subj, body = rawget(_G, "SendMailSubjectEditBox"), rawget(_G, "SendMailBodyEditBox")
    local money, cod = rawget(_G, "SendMailMoney"), rawget(_G, "SendMailCODButton")
    local copper = rawget(_G, "MoneyInputFrame_GetCopper")
    local c = UNREADABLE
    if copper and money then
        local ok, v = pcall(copper, money)
        if ok then c = boxValue(v) end
    end
    return boxValue(subj and subj:GetText()), boxValue(body and body:GetText()), c,
        boxValue(cod and cod:GetChecked())
end

--------------------------------------------------------------------------------
-- The state: what a click would do, or why not
--------------------------------------------------------------------------------

-- "1 item", "3 items".
local function count(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end
BankUI.Count = count

local function sum(list)
    local n = 0
    for _, s in ipairs(list) do n = n + (s.count or s.n) end
    return n
end

local GENERIC = "Interface\\Icons\\INV_Misc_Bag_10"
local ruleText   -- a rule's item or category name, below

-- Why no row can be clicked now, or nil.
local function offWhy()
    if API.InCombat() then return "Not in combat." end
    if prepared and prepared.state == "preparing" then
        return "Preparing: waiting for the bags to show the split stacks.", true
    end
    if Ops.Running() then return "Busy: wait for the current mail action." end
    if pendingSend then return "Waiting for the last send to go through." end
    if cursorHas() then return "Put down what the cursor holds first." end
    local empty, why = draftEmpty()
    if not empty then return why end
end

-- "34 Herb, 12 Copper Ore": what goes there in all, by rule.
local function kindsText(kinds)
    local parts = {}
    for i, k in ipairs(kinds) do parts[i] = k.units .. " " .. ruleText(k.rule) end
    return table.concat(parts, ", ")
end

-- The drawer's rows, by name: { key, name, class, label, mode, text, plan,
-- batch }. mode: "fill", "prepare", "preparing" or "off"; text: what a click
-- does, or why not. Then why every row is off (nil when they aren't), and why
-- some items go nowhere.
function BankUI.Rows()
    local off, preparing = offWhy()
    local plans, homeless = Bank.Plans()
    local rows = {}
    for i, plan in ipairs(plans) do
        local name = plan.dest.name
        local row = { key = plan.dest.key, name = name, class = plan.dest.class, label = kindsText(plan.kinds), plan = plan }
        rows[i] = row
        if plan.why then
            row.mode, row.text = "off", plan.why
        elseif off then
            row.mode, row.text = preparing and prepared.dest.key == row.key and "preparing" or "off", off
        elseif prepared and prepared.dest.key == row.key then
            row.mode, row.batch = "fill", prepared.batch
            row.text = "Fill for " .. name .. ": " .. count(sum(prepared.batch), "item")
                .. ", prepared. Then check the draft and press Send."
        elseif #plan.splits > 0 then
            row.mode = "prepare"
            row.text = "Prepare for " .. name .. ": split " .. count(#plan.splits, "stack") .. " into empty bag slots, so "
                .. "the rest stays as you set it. Then click again to fill."
        else
            row.mode = "fill"
            row.text = "Fill for " .. name .. ": " .. count(plan.units, "item") .. " in " .. count(#plan.attach, "stack")
                .. (plan.left > 0 and (", " .. plan.left .. " more after this mail") or "")
                .. ". Then check the draft and press Send."
        end
    end
    -- While its stacks are split they are locked, and may leave its plan empty.
    if preparing then
        local there = false
        for _, row in ipairs(rows) do there = there or row.key == prepared.dest.key end
        if not there then
            rows[#rows + 1] = { key = prepared.dest.key, name = prepared.dest.name, class = prepared.dest.class,
                label = count(sum(prepared.batch), "item"), mode = "preparing", text = off }
            table.sort(rows, function(a, b) return a.name < b.name end)
        end
    end
    return rows, off, homeless
end

-- One row's mode and text, by its key (the first row without one); "off" and
-- why when there is none.
function BankUI.State(key)
    local rows, off, homeless = BankUI.Rows()
    for _, row in ipairs(rows) do
        if key == nil or row.key == key then return row.mode, row.text, row end
    end
    return "off", off or homeless or "Nothing to send in your bags."
end

--------------------------------------------------------------------------------
-- The drawer
--------------------------------------------------------------------------------

-- A prepared batch whose items go to someone else now is dropped, not kept for
-- the day they come back. One still splitting goes once the bags show it: its
-- empty slots aren't free until then (session 7b).
local function dropMoved()
    if not prepared then return end
    local ids = {}
    for i, b in ipairs(prepared.batch) do ids[i] = b.itemID end
    local goes = Bank.Destinations(ids)
    for _, id in ipairs(ids) do
        if goes[id] ~= prepared.dest.key then
            if prepared.state == "preparing" then prepared.moved = true else prepared = nil end
            return
        end
    end
end

local DRAWER_ROWS, DRAWER_ROW_H, DRAWER_W = 8, 38, 260
local rows, first = {}, 0

local function showTip(b)
    local row = b.row
    if not row then return end
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    GameTooltip:SetText(row.name)
    GameTooltip:AddLine(row.label, 1, 1, 1, true)
    GameTooltip:AddLine(row.text, 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

-- Only while the drawer can be seen (#82): its events (item data loads, the
-- cursor, the bags) fire all session long, and each read takes every character
-- and the bags. Its OnShow catches up. Each read keeps the draft's boxes as it
-- saw them, for the OnUpdate's recheck to compare with.
local seenBoxes = {}
local function refresh()
    dropMoved()   -- hidden or not: its rule may change on the Bank page
    if not (panel and panel:IsVisible()) then return end
    seenBoxes[1], seenBoxes[2], seenBoxes[3], seenBoxes[4] = draftBoxes()
    local off, homeless
    rows, off, homeless = BankUI.Rows()
    first = math.max(0, math.min(first, #rows - DRAWER_ROWS))
    for i, b in ipairs(ui.rows) do
        local row = rows[first + i]
        b.row = row
        b:SetShown(row ~= nil)
        if row then
            local on = row.mode == "fill" or row.mode == "prepare"
            b:SetEnabled(on)
            b:SetAlpha(on and 1 or 0.5)
            local r, g, bl = Address.ClassColor(row.class)
            b.name:SetText(row.name)
            b.name:SetTextColor(r or 1, g or 1, bl or 1)
            b.label:SetText(row.mode == "prepare" and ("Split first: " .. row.label)
                or row.mode == "preparing" and "Preparing..." or row.label)
            if GameTooltip:IsOwned(b) then showTip(b) end
        end
    end
    ui.empty:SetText(#rows == 0 and "Nothing to send in your bags" or "")
    ui.note:SetText(GREY .. (#rows > 0 and off or homeless or (#rows > 0 and "Click a name to fill a mail, then press Send."
        or "What goes where: the Bank page.")) .. "|r")
end
BankUI.Refresh = refresh

function BankUI.Close() if panel then panel:Hide() end end

--------------------------------------------------------------------------------
-- Fill and Prepare (inside the click: nothing is scheduled)
--------------------------------------------------------------------------------

local function forget(why)
    if prepared and why then say(why) end
    prepared = nil
end

-- One stack onto the next free attachment slot; nil, or why it stopped.
local function attachOne(s)
    if cursorHas() then return "the cursor holds something" end
    if not holds(s) then return "a stack moved since the plan" end
    local a = freeAttachment()
    if not a then return "the draft is full" end
    C_Container.PickupContainerItem(s.bag, s.slot)
    local held = cursorItem()
    if held ~= s.itemID then
        if held ~= nil then ClearCursor() end   -- whatever came from that slot goes back to it
        return "the pickup didn't give " .. itemName(s.itemID)
    end
    ClickSendMailItemButton(a)
    if cursorItem() == s.itemID then
        ClearCursor()
        Bank.Refuse(s.itemID)
        if cursorHas() then return "the game refused " .. itemName(s.itemID) .. ", still on the cursor: put it back" end
        return "the game refused " .. itemName(s.itemID) .. " (back in its bag; skipped from now on)"
    end
    if cursorHas() then return "the cursor holds something else now; left alone" end
    if lockedSend then return "Blizzard asks you to confirm an item: answer it, then Fill again" end
    local _, id, _, count = GetSendMailItem(a)
    if id ~= s.itemID or count ~= s.count then return "an attachment isn't what was planned" end
end

-- The draft against the list (each { itemID, count } once): true when they agree.
local function verify(list)
    local want = {}
    for _, s in ipairs(list) do
        local k = s.itemID .. "x" .. s.count
        want[k] = (want[k] or 0) + 1
    end
    for a = 1, Bank.MaxAttach() do
        if HasSendMailItem(a) then
            local _, id, _, count = GetSendMailItem(a)
            local k = tostring(id) .. "x" .. tostring(count)
            if not want[k] then return false end
            want[k] = want[k] - 1
            if want[k] == 0 then want[k] = nil end
        end
    end
    return next(want) == nil
end

-- After Prepare: every remembered stack still there, and each item's units
-- outside the batch still meet its keep (Codex's round 5).
local function stillPrepared(batch)
    local ids, sent = {}, {}
    for _, s in ipairs(batch) do
        if not holds(s) then return false end
        if not sent[s.itemID] then ids[#ids + 1] = s.itemID end
        sent[s.itemID] = (sent[s.itemID] or 0) + s.count
    end
    local totals = Bank.Totals(ids)
    for _, id in ipairs(ids) do
        local rule = Bank.Rule(id)
        if not (rule and totals[id] and totals[id] - sent[id] >= rule.keep) then return false end
    end
    return true
end

local function fill(dest, list, fromPrepare)
    if fromPrepare then
        local ok = stillPrepared(list)
        prepared = nil
        if not ok then return say("Your bags changed since Prepare: click again to plan anew.") end
    end
    rawget(_G, "SendMailNameEditBox"):SetText(dest.name)
    local done = {}
    for _, s in ipairs(list) do
        local why = attachOne(s)
        if why then
            say("Stopped filling for " .. dest.name .. ": " .. why .. ".")
            break
        end
        done[#done + 1] = s
    end
    if not verify(done) then say("The draft isn't what Glass Mail planned: check it before you send.") end
end

local function prepare(plan)
    prepared = nil   -- another character's batch: its stacks stay in the bags
    local list = {}
    for _, sp in ipairs(plan.splits) do
        local src, dest = sp.source, sp.dest
        local why
        if cursorHas() then
            why = "the cursor holds something"
        elseif not holds(src, src.before) then
            why = "a stack moved since the plan"
        elseif C_Container.GetContainerItemInfo(dest.bag, dest.slot) ~= nil then
            why = "the empty bag slot isn't empty"
        else
            C_Container.SplitContainerItem(src.bag, src.slot, sp.n)
            local held = cursorItem()
            if held ~= src.itemID then
                if held ~= nil then ClearCursor() end
                why = "the split didn't happen"
            else
                C_Container.PickupContainerItem(dest.bag, dest.slot)
                if cursorHas() then
                    if cursorItem() == src.itemID then ClearCursor() end
                    why = "the split couldn't go in an empty bag slot"
                end
            end
        end
        if why then
            say("Stopped preparing: " .. why .. ".")
            break
        end
        list[#list + 1] = sp
    end
    if #list == 0 then return end
    local batch = {}
    for _, s in ipairs(plan.attach) do batch[#batch + 1] = s end
    for _, sp in ipairs(list) do
        batch[#batch + 1] = { bag = sp.dest.bag, slot = sp.dest.slot, itemID = sp.source.itemID, count = sp.n }
    end
    prepToken = prepToken + 1
    local token = prepToken
    prepared = { token = token, state = "preparing", splits = list, batch = batch, dest = plan.dest }
    C_Timer.After(PREPARE_S, function()
        if prepared and prepared.token == token and prepared.state == "preparing" then
            forget("The split stacks didn't show in your bags in time. Nothing was lost: click again.")
            refresh()
        end
    end)
end

-- On each bag update while preparing: every source and destination in an
-- expected state (the old count or the new one; empty or the new stack);
-- ready when all show their new counts, unlocked. Anything else forgets it.
local function advance()
    if not (prepared and prepared.state == "preparing") then return end
    local all = true
    for _, sp in ipairs(prepared.splits) do
        local src, dest = sp.source, sp.dest
        local s, d = slotInfo(src.bag, src.slot), slotInfo(dest.bag, dest.slot)
        local srcOk = s and s.itemID == src.itemID and (s.count == src.before or s.count == src.after)
        local destOk = d == nil or (d.itemID == src.itemID and d.count == sp.n)
        if not (srcOk and destOk) then
            return forget("Your bags changed while preparing. Nothing was lost: click again.")
        end
        if not (s.count == src.after and s.locked == false and d and d.locked == false) then all = false end
    end
    if all and prepared.moved then return forget() end
    if all then prepared.state = "ready" end
end
BankUI._advance = advance

-- A click on a character's row, planned anew from the bags as they are now.
local function act(key)
    dropMoved()   -- AltStable's list changes a frame before it says so
    local mode, _, row = BankUI.State(key)
    if mode == "fill" then
        if not row.batch then prepared = nil end
        fill(row.plan.dest, row.batch or row.plan.attach, row.batch ~= nil)
    elseif mode == "prepare" then
        prepare(row.plan)
    end
    refresh()
end

local function newDrawerRow(parent, i)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(DRAWER_ROW_H - 2)
    b:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(i - 1) * DRAWER_ROW_H)
    b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -(i - 1) * DRAWER_ROW_H)
    b.name = Glass.Font(b, 13, "LEFT")
    b.name:SetPoint("TOPLEFT", b, "TOPLEFT", 6, -3)
    b.label = Glass.Font(b, 11, "LEFT")
    b.label:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -2)
    b.label:SetPoint("RIGHT", b, "RIGHT", -6, 0)
    b.label:SetWordWrap(false)
    b:SetHighlightTexture("Interface\\Buttons\\UI-Listbox-Highlight2", "ADD")
    b:SetMotionScriptsWhileDisabled(true)
    -- The click is for the character under the press: a refresh in between may
    -- give the row another one (as in Bag.lua).
    b:SetScript("OnMouseDown", function(_, mouse) if mouse == "LeftButton" then b.pressed = b.row and b.row.key end end)
    b:SetScript("OnClick", safely("bank fill", function()
        local key = b.pressed or b.row and b.row.key
        b.pressed = nil
        if key then act(key) end
    end))
    b:SetScript("OnEnter", showTip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

-- Beside the mail window, where the address book opens: one closes the other.
local function build()
    local frame, mail = rawget(_G, "SendMailFrame"), rawget(_G, "MailFrame")
    panel = CreateFrame("Frame", nil, frame)
    panel:SetWidth(DRAWER_W)
    panel:SetPoint("TOPLEFT", mail, "TOPRIGHT", 2, 0)
    panel:SetPoint("BOTTOMLEFT", mail, "BOTTOMRIGHT", 2, 0)
    panel:EnableMouse(true)
    panel:Hide()
    Skin.AddWindow(panel, true)
    ui = { rows = {} }
    local content = CreateFrame("Frame", nil, panel)
    content:SetAllPoints(panel)
    content:SetFrameLevel(Glass.ContentLevel(panel))
    local title = Glass.Font(content, 14, "LEFT")
    title:SetPoint("TOPLEFT", content, "TOPLEFT", 10, -8)
    title:SetText("Send to your characters")
    local x = CreateFrame("Button", nil, content, "UIPanelCloseButton")
    x:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, 0)
    x:SetScript("OnClick", BankUI.Close)
    local list = CreateFrame("Frame", nil, content)
    list:SetPoint("TOPLEFT", content, "TOPLEFT", 6, -34)
    list:SetPoint("TOPRIGHT", content, "TOPRIGHT", -6, -34)
    list:SetHeight(DRAWER_ROWS * DRAWER_ROW_H)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta) first = first - delta; refresh() end)
    for i = 1, DRAWER_ROWS do ui.rows[i] = newDrawerRow(list, i) end
    ui.list = list
    ui.empty = Glass.Font(list, 12, "CENTER")
    ui.empty:SetPoint("TOP", list, "TOP", 0, -20)
    ui.rules = API.Button(content, "Bank page", 90, function() GM.Window.ShowBank() end)
    ui.rules:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -10, 8)
    ui.note = Glass.Font(content, 11, "LEFT")
    ui.note:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", 10, 36)
    ui.note:SetPoint("RIGHT", content, "RIGHT", -10, 0)
    ui.note:SetWordWrap(true)
    panel:SetScript("OnShow", safely("bank show", refresh))
    -- The draft's text and money boxes change without an event: a light
    -- recheck while the drawer shows, which reads the state only when a box
    -- changed since the last read, whatever made it (#82: a state read was
    -- 57 KB, twice a second 7 MB a minute).
    local since = 0
    panel:SetScript("OnUpdate", function(_, elapsed)
        since = since + elapsed
        if since < 0.5 then return end
        since = 0
        local s, b, c, d = draftBoxes()
        if s ~= seenBoxes[1] or b ~= seenBoxes[2] or c ~= seenBoxes[3] or d ~= seenBoxes[4] then refresh() end
    end)
    -- The Send tab or the mailbox going closes it, not just hides it.
    frame:HookScript("OnHide", BankUI.Close)
end

function BankUI.Toggle()
    if not panel then build() end
    if panel:IsShown() then return BankUI.Close() end
    Address.Close()
    first = 0
    panel:Show()
end

--------------------------------------------------------------------------------
-- The chat line at the mailbox
--------------------------------------------------------------------------------

-- Once per visit: it runs only from MAIL_SHOW.
local function notice()
    if not GM.db.bankNotice then return end
    local units, names = 0, {}
    for _, plan in ipairs((Bank.Plans())) do
        if not plan.why then
            units = units + plan.units + plan.left
            names[#names + 1] = plan.dest.name
        end
    end
    if units == 0 then return end
    say(count(units, "item") .. " ready for " .. (#names == 1 and names[1] or (#names .. " characters"))
        .. " (the bank button on the Send tab).")
end

--------------------------------------------------------------------------------
-- The Bank page in the Glass Mail window
--------------------------------------------------------------------------------

local page, pui
local ROWS, ROW_H = 7, 30
local offset = 0
local asked = {}

local function categoryName(c)
    if c.sub then
        local ok, n = pcall(C_Item.GetItemSubClassInfo, c.class, c.sub)
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    local ok, n = pcall(C_Item.GetItemClassInfo, c.class)
    if ok and type(n) == "string" and n ~= "" then return n end
    return "category " .. c.class .. (c.sub and ("." .. c.sub) or "")
end
BankUI.CategoryName = categoryName

-- grey: with the category mark, on the Bank page.
function ruleText(r, grey)
    if r.item then
        local n = C_Item.GetItemNameByID(r.item)
        if type(n) == "string" and n ~= "" then return n end
        if not asked[r.item] then
            asked[r.item] = true
            C_Item.RequestLoadItemDataByID(r.item)
        end
        return "item " .. r.item
    end
    return categoryName(r) .. (grey and (GREY .. " (category)|r") or "")
end

local function menu(owner, gen)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
    local ok, err = pcall(MenuUtil.CreateContextMenu, owner, gen)
    if not ok then API.Fail("bank menu", err) end
end

-- Your characters of the current group, by name: the banks you can pick.
function BankUI.Candidates(group)
    local out = {}
    for _, c in ipairs(Registry.Characters()) do
        if not c.hidden and Bank.Group(c) == group then out[#out + 1] = c end
    end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
end

local function chooseBank(owner)
    local group = Bank.CurrentGroup()
    if not group then return say(Bank.WHY_GROUP) end
    menu(owner, function(_, root)
        root:CreateTitle("Bank for " .. Bank.GroupLabel(group))
        for _, c in ipairs(BankUI.Candidates(group)) do
            root:CreateButton(c.name, function() Bank.Set(group, c.name, c.guid) end)
        end
        if Bank.Get(group) then root:CreateButton("No bank", function() Bank.Clear(group) end) end
    end)
end

local function addCategory(owner)
    menu(owner, function(_, root)
        root:CreateTitle("Add a category")
        for _, c in ipairs(Bank.CATEGORIES) do
            root:CreateButton(categoryName(c), function() Bank.AddCategory(c.class, c.sub, 0) end)
        end
    end)
end

-- Where one rule's items go, for the group shown when the menu opened: a
-- scroll under the menu gives the row another rule, so both are kept here.
local function chooseTo(owner, rule)
    local group = Bank.CurrentGroup()
    if not (group and rule) then return end
    menu(owner, function(_, root)
        root:CreateTitle(ruleText(rule) .. " goes to")
        root:CreateButton("The bank", function() Bank.SetTo(rule, group) end)
        for _, c in ipairs(BankUI.Candidates(group)) do
            root:CreateButton(c.name, function() Bank.SetTo(rule, group, c.name, c.guid) end)
        end
    end)
end

-- The cursor's item becomes a rule (keep 0); the item goes back to its bag.
local function dropItem()
    local id = cursorItem()
    if type(id) ~= "number" then return end
    Bank.AddItem(id, 0)
    ClearCursor()
end
BankUI.DropItem = dropItem

local function newRow(parent, i)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_H - 2)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(i - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -(i - 1) * ROW_H)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(22, 22)
    row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.name = Glass.Font(row, 12, "LEFT")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
    row.name:SetPoint("RIGHT", row, "RIGHT", -270, 0)
    row.name:SetWordWrap(false)
    row.remove = CreateFrame("Button", nil, row)
    row.remove:SetSize(16, 16)
    row.remove:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    row.remove:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
    row.remove:SetScript("OnClick", function() if row.rule then Bank.Remove(row.rule) end end)
    -- Blizzard's input box art: a glass pane here is the page's own shade
    -- and the box vanished (owner's screenshot, 2026-11-13).
    row.keep = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    row.keep:SetSize(46, 20)
    row.keep:SetPoint("RIGHT", row.remove, "LEFT", -12, 0)
    row.keep:SetAutoFocus(false)
    row.keep:SetNumeric(true)
    row.keep:SetMaxLetters(4)
    -- An edit belongs to the rule the box showed when it took focus
    -- (row.editing), not to whatever the recycled row shows after a scroll
    -- (PR #53's review: a scroll mid-edit saved one rule's keep onto another).
    local function commit(self)
        local r = row.editing
        row.editing = nil
        if r then Bank.SetKeep(r, tonumber(self:GetText()) or 0) end
    end
    row.keep:SetScript("OnEditFocusGained", function() row.editing = row.rule end)
    row.keep:SetScript("OnEnterPressed", function(self) commit(self); self:ClearFocus() end)
    row.keep:SetScript("OnEditFocusLost", commit)
    row.keep:SetScript("OnEscapePressed", function(self)   -- cancel: back to the saved keep
        local r = row.editing
        row.editing = nil
        if r then self:SetText(tostring(r.keep)) end
        self:ClearFocus()
    end)
    local label = Glass.Font(row, 11, "RIGHT")
    label:SetPoint("RIGHT", row.keep, "LEFT", -10, 0)
    label:SetText(GREY .. "keep|r")
    row.to = API.Button(row, "", 130, safely("bank to", function(self) chooseTo(self, row.rule) end))
    row.to:SetPoint("RIGHT", row, "RIGHT", -130, 0)
    return row
end

function BankUI.RefreshPage()
    if not (page and page:IsShown()) then return end
    local group = Bank.CurrentGroup()
    pui.title:SetText(group and ("Bank for " .. Bank.GroupLabel(group)) or "Bank")
    local who = Bank.People()
    local r = Bank.Resolve(Bank.Get(group), who)
    pui.choose:SetText(r and r.name or "Choose a character")
    pui.choose:SetEnabled(group ~= nil and not API.InCombat())
    local _, why = Bank.For(who)
    if r and not r.char and not r.taken then
        why = r.name .. " isn't one of the characters Glass Mail or AltStable knows; mail still goes to that name."
    end
    pui.why:SetText(why and r and (GREY .. why .. "|r") or (group and "" or Bank.WHY_GROUP))
    -- The other groups' banks.
    local others = {}
    for g, ob in pairs(Bank.Banks()) do
        if g ~= group then others[#others + 1] = { group = g, name = ob.name } end
    end
    table.sort(others, function(x, y) return x.group < y.group end)
    for i, line in ipairs(pui.others) do
        local o = others[i]
        line.group = o and o.group
        line.text:SetText(o and (GREY .. Bank.GroupLabel(o.group) .. ":|r " .. o.name) or "")
        line.clear:SetShown(o ~= nil)
    end
    -- The rules.
    local rules = Bank.Rules()
    offset = math.max(0, math.min(offset, #rules - ROWS))
    -- A row about to show another rule commits its edit to the rule it was
    -- for first, then lets the box go (after the loop: SetKeep refreshes again).
    local pending = {}
    for i, row in ipairs(pui.rows) do
        if row.editing and row.editing ~= rules[offset + i] then
            pending[#pending + 1] = { rule = row.editing, keep = tonumber(row.keep:GetText()) or 0 }
            row.editing = nil
            row.keep:ClearFocus()
        end
    end
    for i, row in ipairs(pui.rows) do
        local rule = rules[offset + i]
        row.rule = rule
        row:SetShown(rule ~= nil)
        if rule then
            row.icon:SetTexture(rule.item and C_Item.GetItemIconByID(rule.item) or GENERIC)
            row.name:SetText(ruleText(rule, true))
            local to = Bank.Resolve(rule.to and rule.to[group], who)
            row.to:SetText(to and to.name or "The bank")
            row.to:SetEnabled(group ~= nil and not API.InCombat())
            if not (row.editing == rule and row.keep:HasFocus()) then row.keep:SetText(tostring(rule.keep)) end
        end
    end
    for _, p in ipairs(pending) do Bank.SetKeep(p.rule, p.keep) end
    pui.empty:SetText(#rules == 0 and "No rules yet: drop an item on the slot, or add a category." or "")
end

function BankUI.BuildPage(parent)
    if page then return page end
    page = CreateFrame("Frame", nil, parent)
    page:SetAllPoints(parent)
    pui = { rows = {}, others = {} }
    pui.title = Glass.Font(page, 14, "LEFT")
    pui.title:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -10)
    pui.choose = API.Button(page, "Choose a character", 200, safely("bank choose", function(self) chooseBank(self) end))
    pui.choose:SetPoint("TOPLEFT", pui.title, "BOTTOMLEFT", 0, -8)
    pui.why = Glass.Font(page, 11, "LEFT")
    pui.why:SetPoint("TOPLEFT", pui.choose, "BOTTOMLEFT", 2, -6)
    pui.why:SetPoint("RIGHT", page, "RIGHT", -10, 0)
    for i = 1, 3 do
        local line = CreateFrame("Frame", nil, page)
        line:SetSize(300, 16)
        line:SetPoint("TOPLEFT", pui.choose, "TOPRIGHT", 16, -(i - 1) * 16 + 4)
        line.text = Glass.Font(line, 11, "LEFT")
        line.text:SetPoint("LEFT", line, "LEFT", 18, 0)
        line.clear = CreateFrame("Button", nil, line)
        line.clear:SetSize(14, 14)
        line.clear:SetPoint("LEFT", line, "LEFT", 0, 0)
        line.clear:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
        line.clear:SetScript("OnClick", function() if line.group then Bank.Clear(line.group) end end)
        pui.others[i] = line
    end

    local rulesTitle = Glass.Font(page, 13, "LEFT")
    rulesTitle:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -96)
    rulesTitle:SetText("What goes where (what is above each keep)")
    pui.slot = CreateFrame("Button", nil, page)
    pui.slot:SetSize(30, 30)
    pui.slot:SetPoint("TOPLEFT", rulesTitle, "BOTTOMLEFT", 0, -8)
    pui.slot:SetNormalTexture("Interface\\Buttons\\UI-EmptySlot-White")
    pui.slot:SetScript("OnReceiveDrag", safely("bank drop", dropItem))
    pui.slot:SetScript("OnClick", safely("bank drop", dropItem))
    local slotHint = Glass.Font(page, 11, "LEFT")
    slotHint:SetPoint("LEFT", pui.slot, "RIGHT", 8, 0)
    slotHint:SetText(GREY .. "Drop an item here, or|r")
    pui.add = API.Button(page, "Add a category", 130, safely("bank category", function(self) addCategory(self) end))
    pui.add:SetPoint("LEFT", slotHint, "RIGHT", 8, 0)

    local list = CreateFrame("Frame", nil, page)
    list:SetPoint("TOPLEFT", pui.slot, "BOTTOMLEFT", 0, -10)
    list:SetPoint("RIGHT", page, "RIGHT", -10, 0)
    list:SetHeight(ROWS * ROW_H)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        offset = math.max(0, offset - delta)
        BankUI.RefreshPage()
    end)
    for i = 1, ROWS do pui.rows[i] = newRow(list, i) end
    pui.empty = Glass.Font(list, 12, "CENTER")
    pui.empty:SetPoint("TOP", list, "TOP", 0, -20)
    local foot = Glass.Font(page, 11, "LEFT")
    foot:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 10, 8)
    foot:SetPoint("RIGHT", page, "RIGHT", -10, 0)
    foot:SetWordWrap(true)
    foot:SetText(GREY .. "The bank button on the Send tab's title bar lists who can receive what is above each "
        .. "keep: click one to fill a mail, then press Send. Soulbound items stay.|r")
    page:SetScript("OnShow", BankUI.RefreshPage)
    page:Hide()
    return page
end

--------------------------------------------------------------------------------
-- Events and start
--------------------------------------------------------------------------------

-- The wait ended (60 s, the mailbox closed): the answers may still come.
local function lapse()
    if pendingSend and pendingSend.n > 0 then late, lateAt = late + pendingSend.n, pendingSend.at end
    pendingSend = nil
end

-- One answer. It may be a late send's, so that one takes it: the rows then
-- wait for a newer send's own answer, or for its 60 s.
local function answered()
    if late > 0 and GetTime() - lateAt > Bank.ATTEMPT_S then late = 0 end
    if late > 0 then
        late = late - 1
    elseif pendingSend then
        pendingSend.n = pendingSend.n - 1
    end
    if pendingSend and pendingSend.n <= 0 then pendingSend = nil end
end

local function sendStarted()
    sendToken = sendToken + 1
    local token = sendToken
    pendingSend = { token = token, n = pendingSend and pendingSend.n or 0 }
    forget()
    C_Timer.After(PENDING_SEND_S, function()
        if pendingSend and pendingSend.token == token then lapse(); refresh() end
    end)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", safely("bank events", function(_, event, a1)
    API.NoteCombat(event)
    if event == "MAIL_SHOW" then
        visit = visit + 1
        prepared, lockedSend = nil, false
        lapse()
        C_Timer.After(0, safely("bank notice", notice))
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if a1 == (Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.MailInfo or 17) then
            prepared, lockedSend = nil, false
            lapse()
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        forget()
    elseif event == "SECURE_TRANSFER_CONFIRM_SEND_MAIL" then
        sendStarted()   -- the SendMail's own hook counts it, once
    elseif event == "MAIL_FAILED" and a1 ~= nil then
        -- a take's failure: a send's has no itemID (session 6)
    elseif event == "UI_ERROR_MESSAGE" then
        -- After the SendMail, in its frame.
        if API.IsSecret(a1) or a1 ~= REFUSED or not pendingSend or pendingSend.at ~= GetTime() then return end
        Bank.Refused()
        pendingSend.n = pendingSend.n - 1
        if pendingSend.n <= 0 then pendingSend = nil end
    elseif event == "MAIL_SEND_SUCCESS" or event == "MAIL_FAILED" then
        if event == "MAIL_SEND_SUCCESS" then
            Bank.Sent()
            forget()
            C_Timer.After(Bank.MAYBE_S + 0.1, refresh)
        end
        answered()   -- several sends at once: the rows wait for every one
    elseif event == "MAIL_LOCK_SEND_ITEMS" then
        lockedSend = true
    elseif event == "MAIL_UNLOCK_SEND_ITEMS" then
        lockedSend = false
    elseif event == "ITEM_LOCK_CHANGED" or event == "BAG_UPDATE_DELAYED" then
        if event == "BAG_UPDATE_DELAYED" then Bank.SettleSent() end
        advance()
    elseif event == "ITEM_DATA_LOAD_RESULT" then
        if not asked[a1] then return end
        BankUI.RefreshPage()
    end
    refresh()
end))

-- Called at PLAYER_LOGIN.
function BankUI.Start()
    local frame, mail = rawget(_G, "SendMailFrame"), rawget(_G, "MailFrame")
    API.RegisterEvents(events, { "MAIL_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "PLAYER_REGEN_DISABLED",
        "PLAYER_REGEN_ENABLED", "SECURE_TRANSFER_CONFIRM_SEND_MAIL", "MAIL_SEND_SUCCESS",
        "MAIL_FAILED", "UI_ERROR_MESSAGE", "MAIL_LOCK_SEND_ITEMS", "MAIL_UNLOCK_SEND_ITEMS", "ITEM_LOCK_CHANGED", "BAG_UPDATE_DELAYED",
        "MAIL_SEND_INFO_UPDATE", "CURSOR_CHANGED", "ITEM_DATA_LOAD_RESULT" })
    Bank.OnChange(function() refresh(); BankUI.RefreshPage() end)
    Ops.Watch(refresh)
    if rawget(_G, "SendMail") then
        hooksecurefunc("SendMail", safely("bank send", function()
            sendStarted()
            pendingSend.n, pendingSend.at = pendingSend.n + 1, GetTime()
            Bank.Sending()
        end))
    end
    if not (frame and mail) or button then return end
    -- On the title bar, left of the address book's (Address.lua).
    button = CreateFrame("Button", nil, frame)
    button:SetSize(20, 20)
    button:SetPoint("TOPRIGHT", mail, "TOPRIGHT", -72, -2)
    button:SetNormalTexture(ICON)
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    button:SetScript("OnClick", safely("bank drawer", BankUI.Toggle))
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Glass Mail: send to your characters")
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- AltStable's list can change while the drawer shows (a sync filling in
    -- the bank's ruleset): no event of ours says so.
    -- So can our own saved characters (an expiry prunes the record that gave
    -- the bank its ruleset). The page follows only while it can be seen: it
    -- stays "shown" in a closed window, and reads it all again when it opens.
    Registry.OnAltStableChange(safely("bank characters", function()
        refresh()
        if page and page:IsVisible() then BankUI.RefreshPage() end
    end))
    GM.Store.OnChange(refresh)
    BankUI.button = button
end

GM._test = GM._test or {}
GM._test.bankui = {
    prepared = function() return prepared end, pendingSend = function() return pendingSend end,
    page = function() return page, pui end, visit = function() return visit end,
    drawer = function() return panel, ui end,
}
