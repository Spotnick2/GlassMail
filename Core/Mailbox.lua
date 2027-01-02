-- Core/Mailbox.lua: GlassMail's Scan, Summary and Names, over the embedded
-- LibMailbox-1.0 (M3, docs/PLAN.md; the library's docs/DESIGN.md is the
-- contract). The names and signatures the rest of the addon calls stay as they
-- were; the logic lives in the library.
--
-- Every call looks the library's function up when it runs (a newer embedded
-- copy, another addon's, replaces them on the same table), and first asks
-- LM.Ready(): a newer copy that failed half-way leaves it false, and then
-- nothing is read. An unreadable scan, an empty count, no summary, no name:
-- the callers already handle each (a secret did the same).

GlassMail = GlassMail or {}
local GM = GlassMail
local API = GM.API
local LM = LibStub and LibStub("LibMailbox-1.0", true)
if not LM then API.Fail("LibMailbox", "LibMailbox-1.0 isn't loaded") end

local Scan, Summary, Names = {}, {}, {}
GM.Scan, GM.Summary, GM.Names = Scan, Summary, Names

local function ready() return LM ~= nil and LM.Ready() end

-- The scan when the library can't be used: unknown, never "empty".
local function unreadable() return { loaded = 0, total = 0, mails = {}, resolved = false, headers = false } end

-- The loaded inbox: { loaded, total, mails, resolved, headers } (LM.ScanInbox),
-- and `time`, when it was read (GetTime). Each mail has `since`: when its
-- daysLeft value was first seen. Whether the client counts it down live or
-- only when it refreshes the inbox isn't measured; either way the value was
-- right at `since`. A value belongs to its mail: it is looked up among the mails
-- with the same header that can be this one. When one of those has a new value
-- below a known one, it can't be a newcomer: they were all refreshed, and the
-- known value is another mail's old one.
local firstSeen = {}   -- [header] = the last scan's mails
local function header(m)
    return table.concat({ tostring(m.sender), tostring(m.subject), tostring(m.cod), tostring(m.wasReturned) }, "\0")
end
-- Whether m can be the mail `old` was: the same money and items, or what takes
-- left of them (slots don't renumber). Yes while either is still loading.
local function canBe(old, m)
    if not old.fp or not m.fp or old.fp == m.fp then return true end
    if m.money ~= 0 and m.money ~= old.money then return false end
    local had = {}
    for _, it in ipairs(old.items) do had[it.slot] = it end
    for _, it in ipairs(m.items) do
        local o = had[it.slot]
        if not o or o.itemID ~= it.itemID or o.count ~= it.count then return false end
    end
    return true
end
function Scan.Inbox()
    if not ready() then return unreadable() end
    local snap = LM.ScanInbox()
    snap.time = GetTime()
    local seen, moved, aged = {}, {}, {}
    for _, m in ipairs(snap.mails) do if m.daysLeft then aged[#aged + 1] = m end end
    table.sort(aged, function(a, b) return a.daysLeft < b.daysLeft end)
    for _, m in ipairs(aged) do
        local key = header(m)
        local known
        for _, old in ipairs(not moved[key] and firstSeen[key] or {}) do
            if old.daysLeft == m.daysLeft and canBe(old, m) then known = math.min(known or old.since, old.since) end
        end
        if not known then moved[key] = true end
        m.since = known or snap.time
        seen[key] = seen[key] or {}
        table.insert(seen[key], m)
    end
    firstSeen = seen
    return snap
end

-- { [fp] = n } over the resolved mails.
function Scan.Count(snap)
    if not ready() then return {} end
    return LM.Count(snap)
end

-- The fingerprint a take should leave, and whether it may empty the mail out.
function Scan.Residual(m, kind, slot)
    if not ready() then return nil, false end
    return LM.Residual(m, kind, slot)
end

function Scan.Fingerprint(m)
    if not ready() then return nil end
    return LM.Fingerprint(m)
end

-- { count, money, soonest } over a snapshot's mails at `now` (Core/Memory.lua
-- saves `expires`: the library's saved shape), or nil when none counts.
function Summary.Of(snapshot, now)
    if type(snapshot) ~= "table" or type(snapshot.mails) ~= "table" then return nil end
    if not ready() then return nil end
    return LM.Summary(snapshot.mails, now)
end

-- The comparison key and the display form of a mail address; nil when secret,
-- not a string, blank, or the library can't be used.
function Names.Key(name)
    if not ready() then return nil end
    return LM.NameKey(name)
end

function Names.Display(name)
    if not ready() then return nil end
    return LM.NameDisplay(name)
end
