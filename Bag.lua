-- Bag.lua: I4, every item in the loaded inbox in one grid beside it (PLAN.md,
-- "I4: mail bag grid", "The grid PR in detail").
--
-- Our "Items" button on the inbox's title bar toggles our panel (a child of
-- InboxFrame, so it goes with the inbox tab and the mailbox), anchored right
-- of MailFrame. Each grid button is one itemID, merged across mails: its icon,
-- the total count, and in a tooltip how many mails hold it (and how many of
-- those are COD, left to the player). A click takes every copy: an Ops run of
-- kind "items" (Core/Ops.lua), stopped by the footer's Stop or by a click on
-- that item again.
-- - The search box under the title keeps the items whose name has every word
--   typed (plain find, any case through the client's UTF-8 case folding).
--   A name not cached yet asks RequestLoadItemDataByID once per item per
--   session, and its load refreshes; until then that item doesn't match.
--   A click acts only on the item it was pressed on (a refresh may rebind
--   the button before the release).

GlassMail = GlassMail or {}
local GM = GlassMail
local API = GM.API
local Glass, Skin, Scan, Ops = GM.Glass, GM.Skin, GM.Scan, GM.Ops
local Bag = {}
GM.Bag = Bag

-- MailFrame is 424 high: the title, the search box, 8 rows and the footer.
local COLS, ROWS, SIZE, GAP = 6, 8, 36, 4
local PAD, TOP = 10, 58
local ICON = "Interface\\Icons\\INV_Misc_Bag_08"
local GLOW = "Interface\\Buttons\\CheckButtonHilight"
local GREY = "|cff9d9d9d"
Bag.COLS, Bag.ROWS = COLS, ROWS

local toggle, panel, ui
local entries, offset = {}, 0   -- what the grid shows (the search's matches); offset in rows
local query = ""                -- the search text, folded (Bag.Fold)
local asked = {}                -- itemID -> true: its data was requested this session
local pending = false           -- a refresh is queued for the next frame

-- Every non-currency attachment in the loaded inbox, merged by itemID, in
-- order of first appearance: { id, count, mails, cod }. cod counts the mails
-- Open All and a click leave alone (COD, GM).
function Bag.Entries(snap)
    local out, byID = {}, {}
    for _, m in ipairs(snap.mails) do
        local inMail = {}
        for _, it in ipairs(m.items) do
            if not it.isCurrency and it.itemID then
                local e = byID[it.itemID]
                if not e then
                    e = { id = it.itemID, count = 0, mails = 0, cod = 0 }
                    byID[it.itemID] = e
                    out[#out + 1] = e
                end
                e.count = e.count + (it.count or 1)
                if not inMail[it.itemID] then
                    inMail[it.itemID] = true
                    e.mails = e.mails + 1
                    if (m.cod or 0) > 0 or m.isGM then e.cod = e.cod + 1 end
                end
            end
        end
    end
    return out
end

local function idle()
    return not (Ops.Running() or Ops.LetterOpen() or API.InCombat() or InputUtil.IsGamepadUIEnabled())
end

local function maxOffset() return math.max(0, math.ceil(#entries / COLS) - ROWS) end

local function itemName(id)
    local name = C_Item.GetItemNameByID(id)
    if API.IsSecret(name) or type(name) ~= "string" or name == "" then return nil end
    return name
end

-- The search's name of an item: a miss asks the client to load it, once.
local function searchName(id)
    local name = itemName(id)
    if not name and not asked[id] then
        asked[id] = true
        C_Item.RequestLoadItemDataByID(id)
    end
    return name
end

-- Text folded for an any-case match: the client's UTF-8 case folding
-- (C_Intl.FoldCase: "É" and "é" alike, where Lua's lower is ASCII only), else
-- lower when it is absent or returns nothing.
function Bag.Fold(s)
    local intl = rawget(_G, "C_Intl")
    local fold = type(intl) == "table" and intl.FoldCase
    if fold then
        local ok, r = pcall(fold, s)
        if ok and not API.IsSecret(r) and type(r) == "string" then return r end
    end
    return s:lower()
end

-- The entries whose item name has every word of the query.
function Bag.Filter(list, text)
    local ws = {}
    for w in Bag.Fold(text or ""):gmatch("%S+") do ws[#ws + 1] = w end
    if #ws == 0 then return list end
    local out = {}
    for _, e in ipairs(list) do
        local name = searchName(e.id)
        local hay, ok = name and Bag.Fold(name), name ~= nil
        for _, w in ipairs(ws) do
            if not ok then break end
            ok = hay:find(w, 1, true) ~= nil
        end
        if ok then out[#out + 1] = e end
    end
    return out
end

-- The tooltip of a button's item: what a click on it takes.
local function showTip(b)
    local e = b.entry
    if not e then return end
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(e.id)
    GameTooltip:AddLine("in " .. e.mails .. (e.mails == 1 and " mail" or " mails"), 1, 1, 1)
    if e.cod > 0 then GameTooltip:AddLine(e.cod .. " COD, left to you", 1, 0.7, 0.3) end
    GameTooltip:Show()
end

-- Every pooled button repainted whole: nothing of its last item stays, its
-- tooltip included (a scroll or an inbox update rebinds a hovered button).
local function paint()
    local active = Ops.Items()
    local free = idle()
    for i, b in ipairs(ui.buttons) do
        local e = entries[offset * COLS + i]
        b.entry = e
        if e then
            b.icon:SetTexture(C_Item.GetItemIconByID(e.id))
            b.count:SetText(e.count > 1 and e.count or "")
            local mine = active ~= nil and active[e.id] == true
            b.glow:SetShown(mine)
            b:SetEnabled(free or mine)
            b.icon:SetDesaturated(not (free or mine))
            b:Show()
        else
            b.icon:SetTexture(nil)
            b.count:SetText("")
            b:Hide()
        end
        if GameTooltip:IsOwned(b) then
            if e then showTip(b) else GameTooltip:Hide() end
        end
    end
    if active then
        local id = next(active)
        ui.footer:SetText("Taking " .. (itemName(id) or "items"))
        ui.stop:Show()
    else
        local text = "Click an item to take every copy"
        if ui.total == 0 then text = "No items in the mailbox"
        elseif #entries == 0 then text = "No item matches the search" end
        ui.footer:SetText(text)
        ui.stop:Hide()
    end
end

function Bag.Refresh()
    if not (panel and panel:IsVisible()) then return end
    local all = Bag.Entries(Scan.Inbox())
    ui.total = #all
    entries = Bag.Filter(all, query)
    offset = math.max(0, math.min(offset, maxOffset()))
    paint()
end

-- Item loads come in bursts: one refresh a frame.
local function schedule()
    if pending or not (panel and panel:IsVisible()) then return end
    pending = true
    C_Timer.After(0, function()
        pending = false
        local ok, err = pcall(Bag.Refresh)
        if not ok then API.Fail("bag refresh", err) end
    end)
end

local function setOffset(n)
    n = math.max(0, math.min(math.floor(n), maxOffset()))
    if n == offset then return end
    offset = n
    paint()
end

local function onStop(r) GM.OpenAll.Summary(r) end

-- The item under the press. A click fires on release, and a refresh in between
-- (an item load, an inbox update) can rebind the button: then the click is
-- dropped rather than taking an item the player never pressed. Only the left
-- button clicks (the default registration), so only its press is kept: a
-- right or middle press while left is held would replace it.
local function press(b, button)
    if button == "LeftButton" then b.pressed = b.entry and b.entry.id end
end

local function click(b)
    local e, pressed = b.entry, b.pressed
    b.pressed = nil
    if not e then return end
    if pressed ~= nil and pressed ~= e.id then return end
    local active = Ops.Items()
    if active then
        if active[e.id] then Ops.Stop("stopped") end
        return
    end
    if not idle() then return end
    Ops.TakeItems({ [e.id] = true }, { keepFree = GM.db.keepFree }, onStop, Bag.Refresh)
end

local function newButton(parent, i)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(SIZE, SIZE)
    local col, row = (i - 1) % COLS, math.floor((i - 1) / COLS)
    b:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD + col * (SIZE + GAP), -(TOP + row * (SIZE + GAP)))
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints(b)
    b.count = Glass.Font(b, 11, "RIGHT")
    b.count:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -2, 2)
    b.glow = b:CreateTexture(nil, "OVERLAY")
    b.glow:SetTexture(GLOW)
    b.glow:SetBlendMode("ADD")
    b.glow:SetAllPoints(b)
    b.glow:Hide()
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b:SetScript("OnMouseDown", press)
    b:SetScript("OnClick", click)
    b:SetScript("OnEnter", showTip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function build()
    local mail, inbox = rawget(_G, "MailFrame"), rawget(_G, "InboxFrame")
    panel = CreateFrame("Frame", nil, inbox)
    panel:SetWidth(PAD * 2 + COLS * SIZE + (COLS - 1) * GAP)
    panel:SetPoint("TOPLEFT", mail, "TOPRIGHT", 2, 0)
    panel:SetPoint("BOTTOMLEFT", mail, "BOTTOMRIGHT", 2, 0)
    panel:EnableMouse(true)
    panel:Hide()
    Skin.AddWindow(panel, true)
    ui = { buttons = {} }
    local content = CreateFrame("Frame", nil, panel)
    content:SetAllPoints(panel)
    content:SetFrameLevel(Glass.ContentLevel(panel))
    local title = Glass.Font(content, 14, "LEFT")
    title:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -8)
    title:SetText("Items in the mailbox")
    local search = CreateFrame("EditBox", nil, content)
    search:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -30)
    search:SetPoint("TOPRIGHT", content, "TOPRIGHT", -PAD, -30)
    search:SetHeight(22)
    search:SetAutoFocus(false)
    search:SetFontObject("ChatFontNormal")
    search:SetTextInsets(8, 8, 0, 0)
    Skin.AddPane(search, "pane")
    local hint = Glass.Font(search, 12, "LEFT")
    hint:SetPoint("LEFT", search, "LEFT", 8, 0)
    hint:SetText(GREY .. "Search items|r")
    search:SetScript("OnTextChanged", function(self)
        local text = self:GetText() or ""
        hint:SetShown(text == "")
        query, offset = Bag.Fold(text), 0
        Bag.Refresh()
    end)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    ui.search = search
    for i = 1, COLS * ROWS do ui.buttons[i] = newButton(content, i) end
    content:EnableMouseWheel(true)
    content:SetScript("OnMouseWheel", function(_, delta) setOffset(offset - delta) end)
    ui.content = content
    ui.footer = Glass.Font(content, 12, "LEFT")
    ui.footer:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", PAD, 12)
    ui.stop = API.Button(content, "Stop", 60, function() if Ops.Items() then Ops.Stop("stopped") end end)
    ui.stop:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -PAD, 8)
    ui.stop:Hide()
    panel:SetScript("OnShow", Bag.Refresh)
end

-- Shown or not stays for the session: the panel is InboxFrame's child, so it
-- hides and comes back with the inbox.
function Bag.Toggle()
    if not panel then build() end
    panel:SetShown(not panel:IsShown())
end

local function safeRefresh()
    local ok, err = pcall(Bag.Refresh)
    if not ok then API.Fail("bag refresh", err) end
end

-- Called at PLAYER_LOGIN (InboxFrame is Blizzard_MailFrame's).
function Bag.Start()
    local inbox = rawget(_G, "InboxFrame")
    if toggle or not (inbox and rawget(_G, "MailFrame")) then return end
    toggle = CreateFrame("Button", nil, inbox)
    toggle:SetSize(20, 20)
    toggle:SetPoint("TOPRIGHT", inbox, "TOPRIGHT", -50, -2)
    toggle:SetNormalTexture(ICON)
    toggle:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    toggle:SetScript("OnClick", Bag.Toggle)
    toggle:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Items in the mailbox")
        GameTooltip:Show()
    end)
    toggle:SetScript("OnLeave", function() GameTooltip:Hide() end)
    Bag.toggle = toggle
    if inbox.Update then hooksecurefunc(inbox, "Update", safeRefresh) end
    Ops.Watch(Bag.Refresh)
    local letter = rawget(_G, "OpenMailFrame")
    if letter then
        letter:HookScript("OnShow", safeRefresh)
        letter:HookScript("OnHide", safeRefresh)
    end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, a1, a2)
    API.NoteCombat(event)
    if event == "ITEM_DATA_LOAD_RESULT" then
        if asked[a1] and a2 == true and query ~= "" then schedule() end
        return
    end
    safeRefresh()
end)
API.RegisterEvents(events, { "MAIL_INBOX_UPDATE", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "INPUT_DEVICE_INTERFACE_TRANSITION", "ITEM_DATA_LOAD_RESULT" })

GM._test = GM._test or {}
GM._test.bag = {
    panel = function() return panel end, ui = function() return ui end,
    entries = function() return entries end, offset = function() return offset end, setOffset = setOffset,
    asked = asked,
}
