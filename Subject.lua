-- Subject.lua: S2, the subject filled from the gold sent (PLAN.md, "S2: the
-- subject", #59), Postal's "Wire": from the money box, never a COD amount.
-- Only an empty subject or the one written here is ever changed.
--
-- Items are Blizzard's: its own fill names the mail from the first attachment
-- (SendMailFrame_Update, MailFrame.lua:1328-1332). Client 70959 had put that
-- fill under C_Mail.IsCODEnabled() (COD is off on Forever) and Glass Mail stood
-- in for it; 71091 put it back (#61). A subject Blizzard wrote is not ours, so
-- it is left alone: the first of the item and the gold to name the mail keeps it.
--
-- When our gold subject goes and an item is still attached (gold, an item, then
-- the gold set to 0), the subject would be left empty: the money boxes' change
-- reaches only SendMailFrame_CanSend, never Blizzard's fill, and an empty
-- subject disables Send (MailFrame.lua:1443). Calling SendMailFrame_Update from
-- here would have Blizzard's code write SendMailFrame.previousItem from our
-- tainted call, so instead our subject takes Blizzard's item title itself,
-- and stays ours (Codex on #90). Blizzard's fill still names every other mail:
-- an empty subject gets its title before our post-hook runs.

GlassMail = GlassMail or {}
local GM = GlassMail
local API = GM.API
local Subject = {}
GM.Subject = Subject

-- What the box held after our last write (its 64 letters may cut a title), and
-- the title written; both dropped once the subject is the player's.
local ours, oursFor

local function str(v)
    if API.IsSecret(v) or type(v) ~= "string" or v == "" then return nil end
    return v
end

-- The gold to send, in the client's words; never a COD amount.
local function goldTitle()
    local sendMoney, money = rawget(_G, "SendMailSendMoneyButton"), rawget(_G, "SendMailMoney")
    if not (sendMoney and money and sendMoney:GetChecked()) then return nil end
    local copper = MoneyInputFrame_GetCopper(money)
    if API.IsSecret(copper) or type(copper) ~= "number" or copper <= 0 then return nil end
    return str(C_CurrencyInfo.GetCoinText(copper, ", "))
end

-- Blizzard's item title (MailFrame.lua:1301-1308): the first attachment with a
-- name, "Name (count)" when more than one.
local function itemTitle()
    for a = 1, rawget(_G, "ATTACHMENTS_MAX_SEND") or 12 do
        if HasSendMailItem(a) then
            local name, _, _, count = GetSendMailItem(a)
            name = str(name)
            if name then
                if API.IsSecret(count) or type(count) ~= "number" then return nil end
                if count <= 1 then return name end
                return name .. " (" .. count .. ")"
            end
        end
    end
    return nil
end

local function usable(text)
    if not text or text:find("|", 1, true) then return nil end
    return text
end

-- The subject Glass Mail would give the draft now, or nil: the gold, else the
-- item title. Only an empty subject or ours is ever written, and Blizzard
-- fills an empty one with an item first (its update runs before our
-- post-hook), so the item title in practice replaces our own gold.
function Subject.Wanted()
    return usable(goldTitle()) or usable(itemTitle())
end

local function refresh()
    local b = rawget(_G, "SendMailSubjectEditBox")
    if not b then return end
    local current = b:GetText()
    if API.IsSecret(current) then ours, oursFor = nil, nil; return end
    current = current or ""
    if current ~= "" and current ~= ours then ours, oursFor = nil, nil; return end   -- the player's
    if not GM.db.subjectFill then
        if current == "" then ours, oursFor = nil, nil end
        return
    end
    local want = Subject.Wanted()
    if want then
        if current == ours and want == oursFor then return end   -- already written
        b:SetText(want)
        local kept = b:GetText()
        if API.IsSecret(kept) then ours, oursFor = nil, nil; return end
        ours, oursFor = kept, want
    else
        if current ~= "" then b:SetText("") end
        ours, oursFor = nil, nil
    end
end

-- A key typed in the subject makes it the player's, even if it comes back to
-- our text.
local function typed(_, userInput)
    if userInput then ours, oursFor = nil, nil end
end

local function safeRefresh()
    local ok, err = pcall(refresh)
    if not ok then API.Fail("subject", err) end
end
Subject.Refresh = safeRefresh

function Subject.Start()
    hooksecurefunc("SendMailFrame_Update", safeRefresh)
    hooksecurefunc("SendMailRadioButton_OnClick", safeRefresh)
    local subject = rawget(_G, "SendMailSubjectEditBox")
    if subject then subject:HookScript("OnTextChanged", typed) end
    for _, n in ipairs({ "SendMailMoneyGold", "SendMailMoneySilver", "SendMailMoneyCopper" }) do
        local box = rawget(_G, n)
        if box then box:HookScript("OnTextChanged", safeRefresh) end
    end
end

Subject._test = {
    Ours = function() return ours end,
    Reset = function() ours, oursFor = nil, nil end,
}
