-- Core/Bank.lua: N1, the bank character (docs/PLAN.md, "N1: the bank
-- character"), and a character per rule (#98, "N1b"). No frames: the saved
-- banks and rules, the groups, and what one mail to each character should
-- carry, read fresh from the bags every time.
--
-- Saved in GlassMailDB.bank, checked here on load (a small loader of its own,
-- not Store's): { banks = { [group] = { name, guid? } }, rules = { ... } }.
-- A group is "faction:ruleset"; a rule is { item = id, keep = n } or
-- { class = c, sub = s?, keep = n }, with an optional to = { [group] = { name,
-- guid? } }: the character it goes to, instead of the group's bank. Not
-- expired: the owner sets them.

GlassMail = GlassMail or {}
local GM = GlassMail
local API, Registry, Names = GM.API, GM.Registry, GM.Names
local Bank = {}
GM.Bank = Bank

Bank.MAX_KEEP = 9999
local FIRST_BAG, LAST_BAG = 0, 4

-- The categories offered (ItemSubClass, build 70938, References\Forever\db):
-- Trade Goods' subclasses, then Recipes as a whole class (sub nil).
Bank.CATEGORIES = {
    { class = 7, sub = 5 }, { class = 7, sub = 6 }, { class = 7, sub = 7 }, { class = 7, sub = 8 },
    { class = 7, sub = 9 }, { class = 7, sub = 10 }, { class = 7, sub = 12 }, { class = 7, sub = 1 },
    { class = 7, sub = 11 }, { class = 9 },
}

Bank.WHY_NONE = "No bank set for this character's faction and ruleset: choose one on the Bank page (/gmail bank)."
Bank.WHY_GROUP = "This character's faction or ruleset isn't known yet."
Bank.WHY_SELF = "This character is the bank."
Bank.WHY_REACH = "The bank can't receive mail from this character (another faction or ruleset)."
Bank.WHY_NO_MAIL = "can't receive mail from this character (another faction or ruleset)."
Bank.WHY_TAKEN = "is another character's name now: choose again on the Bank page (/gmail bank)."
Bank.WHY_TWICE = "is recorded for two characters, so Glass Mail can't tell which one it is now."
Bank.WHY_HOMELESS = "Some items have no character and no bank: choose one on the Bank page (/gmail bank)."

local data          -- the checked GlassMailDB.bank
local watchers = {}
local refused = {}  -- itemID -> true: a drop the client refused this session
local attempts = {} -- each SendMail since the last settled one: { at, stacks = { { bag, slot, itemID, count,
                    -- maybe } }, over = true once it waits for no answer }
local answered = 0  -- answers received while several waited
local departing = {}   -- "bag:slot" -> a sent stack { .., untilT? }, until its slot changes

local function maxAttach() return rawget(_G, "ATTACHMENTS_MAX_SEND") or 12 end
Bank.MaxAttach = maxAttach

--------------------------------------------------------------------------------
-- Loading and checking
--------------------------------------------------------------------------------

local function plain(v)   -- v, or nil when it is secret (false stays false)
    if API.IsSecret(v) then return nil end
    return v
end
local function posInt(v) return type(v) == "number" and v > 0 and v % 1 == 0 and v < 2 ^ 31 end
local function keepOk(v) return type(v) == "number" and v >= 0 and v <= Bank.MAX_KEEP and v % 1 == 0 end

-- The offered category { class, sub } matches, or nil.
function Bank.Category(class, sub)
    for _, c in ipairs(Bank.CATEGORIES) do
        if c.class == class and c.sub == sub then return c end
    end
end

local function cleanBank(group, b)
    if type(group) ~= "string" or not group:match("^[^:]+:[^:]+$") or type(b) ~= "table" then return nil end
    local name, guid = rawget(b, "name"), rawget(b, "guid")
    if API.IsSecret(name) or type(name) ~= "string" or not name:find("%S") then return nil end
    if guid ~= nil and (API.IsSecret(guid) or type(guid) ~= "string") then guid = nil end
    return { name = name, guid = guid }
end

-- A rule's characters, each judged alone; nil when none is sound.
local function cleanTo(to)
    if type(to) ~= "table" then return nil end
    local out = {}
    for group, b in pairs(to) do out[group] = cleanBank(group, b) end
    return next(out) and out or nil
end

local function cleanRule(r)
    if type(r) ~= "table" or not keepOk(rawget(r, "keep")) then return nil end
    local item, class, sub = rawget(r, "item"), rawget(r, "class"), rawget(r, "sub")
    if item ~= nil then
        if class ~= nil or sub ~= nil or not posInt(item) then return nil end
        return { item = item, keep = r.keep, to = cleanTo(rawget(r, "to")) }
    end
    if not (type(class) == "number" and Bank.Category(class, sub)) then return nil end
    return { class = class, sub = sub, keep = r.keep, to = cleanTo(rawget(r, "to")) }
end

local function ruleKey(r) return r.item and ("i" .. r.item) or ("c" .. r.class .. "." .. tostring(r.sub)) end

-- Read GlassMailDB.bank, keep what is sound (each entry on its own), write
-- the clean copy back.
function Bank.Load()
    local db = type(GlassMailDB) == "table" and GlassMailDB or nil
    local raw = db and rawget(db, "bank")
    local clean = { banks = {}, rules = {} }
    if type(raw) == "table" then
        local banks, rules = rawget(raw, "banks"), rawget(raw, "rules")
        if type(banks) == "table" then
            for group, b in pairs(banks) do clean.banks[group] = cleanBank(group, b) end
        end
        if type(rules) == "table" then
            local seen = {}
            for i = 1, #rules do
                local r = cleanRule(rules[i])
                if r and not seen[ruleKey(r)] then
                    seen[ruleKey(r)] = true
                    clean.rules[#clean.rules + 1] = r
                end
            end
        end
    end
    data = clean
    if db then rawset(db, "bank", clean) end
    return true
end

function Bank.Loaded() return data ~= nil end

local function changed()
    for _, fn in ipairs(watchers) do
        local ok, err = pcall(fn)
        if not ok then API.Fail("bank watcher", err) end
    end
end
function Bank.OnChange(fn) watchers[#watchers + 1] = fn end

--------------------------------------------------------------------------------
-- Groups and banks
--------------------------------------------------------------------------------

-- A character's group ("Horde:Normal"), or nil when its faction or ruleset
-- isn't known.
function Bank.Group(c)
    local faction = c and plain(c.faction)
    local ruleset = c and Registry.RulesetOf(c)
    if type(faction) ~= "string" or faction == "" or ruleset == "Unknown" then return nil end
    return faction .. ":" .. ruleset
end

function Bank.CurrentGroup() return Bank.Group(Registry.Current()) end

-- "Horde, Normal" for a group key.
function Bank.GroupLabel(group)
    local f, r = tostring(group or ""):match("^([^:]+):(.+)$")
    return f and (f .. ", " .. r) or tostring(group)
end

function Bank.Banks() return data and data.banks or {} end
function Bank.Get(group) return group and data and data.banks[group] or nil end

function Bank.Set(group, name, guid)
    local b = data and cleanBank(group, { name = name, guid = guid })
    if not b then return false end
    data.banks[group] = b
    changed()
    return true
end

function Bank.Clear(group)
    if not (data and group and data.banks[group]) then return false end
    data.banks[group] = nil
    changed()
    return true
end

-- The characters, read once for a whole pass (#82: a read is costly).
local function people()
    local who = { me = Registry.Current(), list = Registry.Characters(), byGuid = {}, byName = {}, twice = {} }
    for _, c in ipairs(who.list) do
        who.byGuid[c.guid] = c
        local key = Names.Key(c.name)
        if key then
            local other = who.byName[key]
            if other and other.guid ~= c.guid then who.twice[key] = true end
            who.byName[key] = c
        end
    end
    return who
end
Bank.People = people

-- A saved { name, guid? } as it is now: its GUID looked up in
-- Registry.Characters() (AltStable's list included), or the name when it has
-- none, else the saved name. { name, guid, char?, taken? }; taken: why the
-- name may be someone else's: the list gives it to another GUID, or to two (a
-- deleted character's record stays until it expires, and its name can be used
-- again).
function Bank.Resolve(b, who)
    if not b then return nil end
    who = who or people()
    local named = who.byName[Names.Key(b.name) or ""]
    local c
    if b.guid then c = who.byGuid[b.guid] else c = named end
    if c then
        return { name = c.name, guid = c.guid, char = c, taken = who.twice[Names.Key(c.name) or ""] and Bank.WHY_TWICE }
    end
    return { name = b.name, guid = b.guid, taken = named and Bank.WHY_TAKEN or nil }
end

local function isMe(r, me)
    return (r.guid and r.guid == me.guid) or (Names.Key(r.name) and Names.Key(r.name) == Names.Key(me.name)) or false
end

-- The current character's bank { name, guid, char? }, or nil and why.
function Bank.For(who)
    who = who or people()
    local group = Bank.Group(who.me)
    if not group then return nil, Bank.WHY_GROUP end
    local r = Bank.Resolve(Bank.Get(group), who)
    if not r then return nil, Bank.WHY_NONE end
    if isMe(r, who.me) then return nil, Bank.WHY_SELF end
    if r.taken then return nil, r.name .. " " .. r.taken end
    if r.char and not Registry.Reachable(r.char, who.me) then return nil, Bank.WHY_REACH end
    return r
end

-- Where a rule's items go from the current character: its own character, else
-- the bank. { key, name, guid, class, me? } (key: the mail address and the
-- GUID, so two rules naming one character make one mail, a rule held back never
-- shares a mail with one that isn't, and a row or batch kept by its key is
-- dropped once the name is another character's; me: this character, they stay),
-- and why it can't receive them; or nil and why there is none. A rule that
-- names a character never falls back to the bank.
local function destination(rule, who)
    local group = Bank.Group(who.me)
    if not group then return nil, Bank.WHY_GROUP end
    local r = Bank.Resolve(rule.to and rule.to[group] or Bank.Get(group), who)
    if not r then return nil, Bank.WHY_HOMELESS end
    local dest = { key = (Names.Key(r.name) or r.name) .. "|" .. (r.guid or ""), name = r.name, guid = r.guid, class = r.char and r.char.class,
        me = isMe(r, who.me) or nil }
    if dest.me then return dest end
    if r.taken then return dest, r.name .. " " .. r.taken end
    if r.char and not Registry.Reachable(r.char, who.me) then return dest, r.name .. " " .. Bank.WHY_NO_MAIL end
    return dest
end

--------------------------------------------------------------------------------
-- Rules
--------------------------------------------------------------------------------

function Bank.Rules() return data and data.rules or {} end

local function find(key)
    for i, r in ipairs(Bank.Rules()) do
        if ruleKey(r) == key then return r, i end
    end
end

-- Add a rule, or update the keep of the one that exists. True when saved.
function Bank.AddItem(itemID, keep)
    local r = data and cleanRule({ item = itemID, keep = keep or 0 })
    if not r then return false end
    local old = find(ruleKey(r))
    if old then old.keep = r.keep else data.rules[#data.rules + 1] = r end
    changed()
    return true
end

function Bank.AddCategory(class, sub, keep)
    local r = data and cleanRule({ class = class, sub = sub, keep = keep or 0 })
    if not r then return false end
    local old = find(ruleKey(r))
    if old then old.keep = r.keep else data.rules[#data.rules + 1] = r end
    changed()
    return true
end

function Bank.SetKeep(rule, keep)
    if not keepOk(keep) then return false end
    local r = rule and find(ruleKey(rule))
    if not r then return false end
    r.keep = keep
    changed()
    return true
end

-- The character this rule's items go to in a group; no name: the bank again.
-- Only a rule still in the list, the same one: one removed since is left alone.
function Bank.SetTo(rule, group, name, guid)
    local listed = false
    for _, r in ipairs(Bank.Rules()) do if r == rule then listed = true end end
    if not listed then return false end
    local entry = cleanBank(group, { name = name, guid = guid })
    if name ~= nil and not entry then return false end
    local to = rule.to or {}
    to[group] = entry
    rule.to = next(to) and to or nil
    changed()
    return true
end

function Bank.Remove(rule)
    if not rule then return false end
    local r, i = find(ruleKey(rule))
    if not r then return false end
    table.remove(data.rules, i)
    changed()
    return true
end

-- The rule for an item: its item rule, else its category's (class and
-- subclass from GetItemInfoInstant, no cache needed), else nil.
function Bank.Rule(itemID)
    if not posInt(itemID) then return nil end
    local r = find("i" .. itemID)
    if r then return r end
    local ok, _, _, _, _, _, class, sub = pcall(C_Item.GetItemInfoInstant, itemID)
    if not ok or type(class) ~= "number" then return nil end
    return find("c" .. class .. "." .. tostring(sub)) or find("c" .. class .. ".nil")
end

-- A refused drop (the client kept it on the cursor): skipped this session.
function Bank.Refuse(itemID) if itemID then refused[itemID] = true; changed() end end

--------------------------------------------------------------------------------
-- The bags and the plan
--------------------------------------------------------------------------------

-- The bags lag a send: MAIL_SEND_SUCCESS comes about 0.26 s before they lose
-- the sent stacks, unlocked by then (session 7). Counted as what is kept, they
-- would let the units that should stay go too. So the stacks locked at the
-- SendMail (the draft is still filled then) are left out from its success on,
-- while their slots still show the same item and count. No time limit when
-- it's sure, and a mailbox close keeps them.
--
-- Blizzard can enable Send again before the first answer, and no answer says
-- whose it is. So each SendMail is an attempt, and a stack whose own send
-- can't be told apart is left out for a few seconds only (MAYBE_S, far past
-- the lag): long enough to protect the keep, and nothing unsent stays hidden.
Bank.MAYBE_S = 10

local function attached()
    local need = {}
    for i = 1, maxAttach() do
        local _, id, _, n = GetSendMailItem(i)
        if API.IsSecret(id) or API.IsSecret(n) then return nil end
        if id ~= nil then
            local key = id .. "x" .. (n or 1)
            need[key] = (need[key] or 0) + 1
        end
    end
    return need
end

-- At the SendMail: the locked stacks that match the draft's attachments, by
-- item and count (something else may be locked too). More of them than
-- attached, or a draft that can't be read: each is only `maybe` the one.
function Bank.Sending()
    local need, found, now = attached(), {}, GetTime()
    local stacks = {}
    for bag = FIRST_BAG, LAST_BAG do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if type(info) == "table" and plain(info.isLocked) == true then
                local id, n = plain(info.itemID), plain(info.stackCount)
                local key = tostring(id) .. "x" .. tostring(n)
                if not need or need[key] then
                    found[key] = (found[key] or 0) + 1
                    stacks[#stacks + 1] = { bag = bag, slot = slot, itemID = id, count = n, key = key }
                end
            end
        end
    end
    for _, s in ipairs(stacks) do s.maybe = not need or found[s.key] > need[s.key] end
    for i = #attempts, 1, -1 do
        if attempts[i].over and now - attempts[i].at > 120 then table.remove(attempts, i) end
    end
    attempts[#attempts + 1] = { at = now, stacks = stacks }
end

-- How many sends still wait for their answer.
function Bank.SendsWaiting()
    local n = -answered
    for _, a in ipairs(attempts) do if not a.over then n = n + 1 end end
    return math.max(0, n)
end

local function settle()
    if Bank.SendsWaiting() == 0 then attempts, answered = {}, 0 end
end

-- A send succeeded. One waiting: it's that one, and its stacks are leaving.
-- Else any of them may be: every attempt's stacks, for a few seconds.
function Bank.Sent()
    local only = Bank.SendsWaiting() == 1 and answered == 0
    local untilT = GetTime() + Bank.MAYBE_S
    for _, a in ipairs(attempts) do
        for _, s in ipairs(a.stacks) do
            local key = s.bag .. ":" .. s.slot
            local sure = only and not a.over and not s.maybe
            if sure or not departing[key] or departing[key].untilT then
                departing[key] = { bag = s.bag, slot = s.slot, itemID = s.itemID, count = s.count,
                    untilT = not sure and untilT or nil }
            end
        end
    end
    answered = answered + 1
    settle()
end

-- A failure or a cancelled dialog, which may not be the send's own: the attempt
-- waits no more, but a success may still prove it left. all: the mailbox
-- closed, or the wait ran out.
function Bank.SendFailed(all)
    if not all and Bank.SendsWaiting() > 1 then
        answered = answered + 1
        return
    end
    for _, a in ipairs(attempts) do a.over = true end
    answered = 0
end

local function leaving(bag, slot, info)
    local key = bag .. ":" .. slot
    local s = departing[key]
    if not s then return false end
    if type(info) == "table" and plain(info.itemID) == s.itemID and plain(info.stackCount) == s.count
        and not (s.untilT and GetTime() >= s.untilT) then
        return true
    end
    departing[key] = nil
    return false
end

-- On each bag update: forget the slots that changed.
function Bank.SettleSent()
    for _, s in pairs(departing) do
        leaving(s.bag, s.slot, C_Container.GetContainerItemInfo(s.bag, s.slot))
    end
end

-- Every item with a rule in bags 0-4: { [itemID] = { rule, total, stacks =
-- { bag, slot, itemID, count } (movable: unbound, unlocked, not refused),
-- unreadable } }, and the empty general slots { bag, slot }. Sent stacks the
-- bags still show are in neither.
function Bank.Scan()
    local items, empty = {}, {}
    for bag = FIRST_BAG, LAST_BAG do
        local n = C_Container.GetContainerNumSlots(bag) or 0
        local _, family = C_Container.GetContainerNumFreeSlots(bag)
        for slot = 1, n do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if leaving(bag, slot, info) then
                -- sent, on its way out
            elseif info == nil then
                if family == 0 then empty[#empty + 1] = { bag = bag, slot = slot } end
            elseif type(info) == "table" then
                local id = plain(info.itemID)
                local rule = id and Bank.Rule(id)
                if rule then
                    local e = items[id] or { rule = rule, total = 0, stacks = {} }
                    items[id] = e
                    local count, bound, locked = plain(info.stackCount), plain(info.isBound), plain(info.isLocked)
                    if type(count) ~= "number" or type(bound) ~= "boolean" or type(locked) ~= "boolean" then
                        e.unreadable = true
                    else
                        e.total = e.total + count
                        if not bound and not locked and not refused[id] then
                            e.stacks[#e.stacks + 1] = { bag = bag, slot = slot, itemID = id, count = count }
                        end
                    end
                end
            end
        end
    end
    return items, empty
end

local function ids(items)
    local out = {}
    for id in pairs(items) do out[#out + 1] = id end
    table.sort(out)
    return out
end

-- One item's share: whole stacks smallest first while each fits in what is
-- left of the excess, then the split the rest needs (from the smallest stack
-- larger than it, not taken). { whole = {...}, split = { stack, n } | nil }.
local function share(e)
    local excess = e.total - e.rule.keep
    local out = { whole = {} }
    if e.unreadable or excess <= 0 then return out end
    local stacks = {}
    for _, s in ipairs(e.stacks) do stacks[#stacks + 1] = s end
    table.sort(stacks, function(a, b)
        if a.count ~= b.count then return a.count < b.count end
        if a.bag ~= b.bag then return a.bag < b.bag end
        return a.slot < b.slot
    end)
    local taken = {}
    for i, s in ipairs(stacks) do
        if s.count <= excess then
            out.whole[#out.whole + 1] = s
            taken[i] = true
            excess = excess - s.count
        end
    end
    if excess > 0 then
        for i, s in ipairs(stacks) do
            if not taken[i] and s.count > excess then
                out.split = { stack = s, n = excess }
                break
            end
        end
    end
    return out
end

-- One item's share added to its destination's plan: whole stacks, then the
-- split, while the mail has room; a split needs an empty general slot.
local function add(plan, id, e, sh, empty, limit)
    local units = 0
    for _, s in ipairs(sh.whole) do
        if plan.used < limit then
            plan.attach[#plan.attach + 1] = s
            plan.units, plan.used = plan.units + s.count, plan.used + 1
        else
            plan.left = plan.left + s.count
        end
        units = units + s.count
    end
    local dest = sh.split and empty[#plan.splits + 1]
    if dest then
        if plan.used < limit then
            local s = sh.split.stack
            plan.splits[#plan.splits + 1] = {
                source = { bag = s.bag, slot = s.slot, itemID = id, before = s.count, after = s.count - sh.split.n },
                dest = dest, n = sh.split.n,
            }
            plan.units, plan.used = plan.units + sh.split.n, plan.used + 1
        else
            plan.left = plan.left + sh.split.n
        end
        units = units + sh.split.n
    end
    if units == 0 then return end
    for _, k in ipairs(plan.kinds) do
        if k.rule == e.rule then k.units = k.units + units; return end
    end
    plan.kinds[#plan.kinds + 1] = { rule = e.rule, units = units }
end

-- One mail for each character with something to receive, from the bags as they
-- are now, by name: { dest = { key, name, guid, class }, attach = { { bag,
-- slot, itemID, count } }, splits = { { source = { bag, slot, itemID, before,
-- after }, dest = { bag, slot }, n } }, units, left, kinds = { { rule, units } } },
-- or { dest, why, kinds } for one that can't receive mail from this character.
-- `attach` and the splits' new stacks together fit one mail. `left`: units
-- movable after this batch; `kinds`: units in all, by rule. An item has one rule, so
-- two mails never want the same stack; they may want the same empty slot, and
-- only one is prepared at a time.
-- Second return: nil, or why some items go nowhere (no character, no bank).
function Bank.Plans()
    local items, empty = Bank.Scan()
    local who, limit = people(), maxAttach()
    local plans, byKey, homeless = {}, {}, nil
    for _, id in ipairs(ids(items)) do
        local e = items[id]
        local sh = share(e)
        if #sh.whole > 0 or sh.split then
            local dest, why = destination(e.rule, who)
            if not dest then
                homeless = homeless or why
            elseif not dest.me then
                local plan = byKey[dest.key]
                if not plan then
                    plan = { dest = dest, why = why, attach = {}, splits = {}, units = 0, left = 0, used = 0, kinds = {} }
                    byKey[dest.key] = plan
                end
                add(plan, id, e, sh, empty, limit)
                if not plan.listed and #plan.kinds > 0 then
                    plan.listed = true
                    plans[#plans + 1] = plan
                end
            end
        end
    end
    table.sort(plans, function(a, b) return a.dest.key < b.dest.key end)
    return plans, homeless
end

-- Where each of these items goes now: { [itemID] = a destination's key }, none
-- for an item that stays.
function Bank.Destinations(itemIDs)
    local who, out = people(), {}
    for _, id in ipairs(itemIDs) do
        local rule = Bank.Rule(id)
        local dest, why = nil, nil
        if rule then dest, why = destination(rule, who) end
        if dest and not why and not dest.me then out[id] = dest.key end
    end
    return out
end

-- Units of each itemID in bags 0-4, bound and locked ones included (for
-- the keep check after Prepare), not the sent ones. nil for an item whose count can't be read.
function Bank.Totals(itemIDs)
    local want, out = {}, {}
    for _, id in ipairs(itemIDs) do want[id], out[id] = true, 0 end
    for bag = FIRST_BAG, LAST_BAG do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local id = type(info) == "table" and plain(info.itemID)
            if id and want[id] and out[id] and not leaving(bag, slot, info) then
                local n = plain(info.stackCount)
                out[id] = type(n) == "number" and out[id] + n or nil
            end
        end
    end
    return out
end

GM._test = GM._test or {}
GM._test.bank = { data = function() return data end, refused = refused, share = share, departing = departing }
