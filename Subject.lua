-- Subject.lua: S2, the subject filled from the gold sent (PLAN.md, "S2: the
-- subject", #59), Postal's "Wire": from the money box, never a COD amount.
-- Only an empty subject or the one written here is ever changed.
--
-- Items are Blizzard's: its own fill names the mail from the first attachment
-- (SendMailFrame_Update, MailFrame.lua:1328-1332). Client 70959 had put that
-- fill under C_Mail.IsCODEnabled() (COD is off on Forever) and Glass Mail stood
-- in for it; 71091 put it back (#61). A subject Blizzard wrote is not ours, so
-- it is left alone: the first of the item and the gold to name the mail keeps it.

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

-- The subject Glass Mail would give the draft now, or nil.
function Subject.Wanted()
    local text = goldTitle()
    if not text or text:find("|", 1, true) then return nil end
    return text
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
