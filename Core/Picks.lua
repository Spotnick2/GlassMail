-- Core/Picks.lua: which mails are ticked, identical ones included (#95). Pure
-- functions over a Scan snapshot, no frames: the inbox's selection, an Open (n)
-- run's targets and a Return's target are all such sets.
--
-- There is no mail ID, and identical mails (twins) share a fingerprint. A tick
-- is a fingerprint and a place among its twins in inbox order, newest first:
--   set[fp] = { size = how many twins, at = { [place] = true }, all = every one,
--               days = { the daysLeft seen at each place, or false },
--               since = when each of those values was first seen }
-- On a later scan of the whole inbox:
-- - every twin ticked means "all of these": kept while each one left can be one
--   of them, by its age. A mail without twins is kept by its fingerprint alone;
-- - some ticked: kept only while the group has the same size and every place
--   aged alike since: daysLeft fell by the same amount, and by no more than the
--   time since those values were first seen (Scan.Inbox). Other mails in the places, newer or older, break that;
-- - anything else unticks the group: a tick is lost, never moved to a mail the
--   player didn't tick.
-- In their last minutes twins can expire on their own, seconds apart, so a tick
-- on some of them isn't kept there.
-- While a mail that could be a twin is still loading, the group shows no tick.
-- What our own action removed is taken out with Acted, which knows the place.

GlassMail = GlassMail or {}
local GM = GlassMail
local Picks = {}
GM.Picks = Picks

Picks.DAYS_SLACK = 0.00002   -- 1.7 s; two sends 20 s apart differed by 0.0002 (session 2)
Picks.LAST_DAYS = 600 / 86400

-- { [fp] = { mail, ... } } in inbox order, over the mails that were read whole.
local function groups(snap)
    local g = {}
    for _, m in ipairs(snap.mails) do
        if m.fp then
            g[m.fp] = g[m.fp] or {}
            table.insert(g[m.fp], m)
        end
    end
    return g
end

local function ticked(p)
    local n = 0
    for _ in pairs(p.at) do n = n + 1 end
    return n
end

-- A mail still loading could be this one's twin (same sender and subject), or a
-- header wasn't read at all.
function Picks.Unsure(snap, m)
    if not snap.headers then return true end
    for _, o in ipairs(snap.mails) do
        if not o.fp and o.sender == m.sender and o.subject == m.subject then
            return true
        end
    end
    return false
end

-- What mails looked like, to know them again: { days = { daysLeft or false },
-- since = { when each value was first seen, or false } }.
function Picks.Ages(mails)
    local out = { days = {}, since = {} }
    for i, m in ipairs(mails) do
        out.days[i], out.since[i] = m.daysLeft or false, m.daysLeft and m.since or false
    end
    return out
end

-- The same without the mail at this place.
local function without(ages, place)
    local out = { days = {}, since = {} }
    for i, d in ipairs(ages.days) do
        if i ~= place then
            table.insert(out.days, d)
            table.insert(out.since, ages.since[i])
        end
    end
    return out
end

-- Whether `mails`, read at time t, can all be among those `ages` were taken
-- from: in the same order, aged alike, each by no more than the time since its
-- value was first seen. nil when an age is missing.
function Picks.Survivors(ages, mails, t)
    if #mails == 0 then return true end
    for _, d in ipairs(ages.days) do if not d then return nil end end
    for _, m in ipairs(mails) do if not m.daysLeft then return nil end end
    local slack = Picks.DAYS_SLACK
    for first = 1, #ages.days - #mails + 1 do
        local change = mails[1].daysLeft - ages.days[first]
        if change <= slack then
            local i = 1
            for k = first, #ages.days do
                if mails[i] and math.abs(mails[i].daysLeft - ages.days[k] - change) <= slack
                    and -change <= (t - ages.since[k]) / 86400 + slack then i = i + 1 end
            end
            if i > #mails then return true end
        end
    end
    return false
end

-- Some of these twins may be in their last minutes: a missing age may be that.
local function dying(ages, t)
    for i, d in ipairs(ages.days) do
        if not d or d - (t - ages.since[i]) / 86400 < Picks.LAST_DAYS then return true end
    end
    return false
end

-- `mails` is one fewer than `ages` was taken from: is the mail at this place
-- the one that left? Not when those left can't be the others. A twin leaves on
-- its own only by expiring, so in their last minutes it must also be the only
-- one that can have left, and so when an age is missing; before that, twins sent
-- together (equal ages) pass.
function Picks.Left(ages, place, mails, t)
    if Picks.Survivors(without(ages, place), mails, t) == false then return false end
    if dying(ages, t) then
        for i = 1, #ages.days do
            if i ~= place and Picks.Survivors(without(ages, i), mails, t) ~= false then return false end
        end
    end
    return true
end

-- A mail with twins, one of them about to expire (or of unknown age): only all of them can be ticked.
function Picks.Expiring(snap, m)
    local mails = groups(snap)[m.fp] or {}
    return #mails > 1 and dying(Picks.Ages(mails), snap.time)
end

-- The places ticked among `mails`, read at time t, or nil when the group's
-- ticks are lost.
local function carry(p, mails, t)
    local n = mails and #mails or 0
    if p.all then
        if n == 0 or n > p.size then return nil end
        if p.size > 1 and Picks.Survivors(p, mails, t) == false then return nil end
        local all = {}
        for i = 1, n do all[i] = true end
        return all
    end
    if n ~= p.size or dying(p, t) or not Picks.Survivors(p, mails, t) then return nil end
    return p.at
end

-- The group's record on this scan, or nil when its ticks are lost.
local function renew(p, mails, t)
    local at = carry(p, mails, t)
    if not at then return nil end
    local ages = Picks.Ages(mails)
    return { size = #mails, at = at, all = p.all, days = ages.days, since = ages.since }
end

-- The ticked mails of this scan, as { [inbox index] = true } and as a list in
-- inbox order. Changes nothing, so it can be asked at any moment.
function Picks.Indices(set, snap)
    local byIndex, list, g = {}, {}, groups(snap)
    for fp, p in pairs(set) do
        local at = g[fp] and not Picks.Unsure(snap, g[fp][1]) and carry(p, g[fp], snap.time)
        for place in pairs(at or {}) do byIndex[g[fp][place].index] = true end
    end
    for _, m in ipairs(snap.mails) do
        if byIndex[m.index] then list[#list + 1] = m end
    end
    return byIndex, list
end

-- Carry the set over to this scan, which must have read every mail: a twin
-- still loading would look gone.
function Picks.Settle(set, snap)
    if not snap.resolved then return end
    local g = groups(snap)
    for fp, p in pairs(set) do set[fp] = renew(p, g[fp], snap.time) end
end

-- A mail's place among its twins, and how many they are.
function Picks.Place(snap, m)
    local mails = groups(snap)[m.fp] or {}
    for i, o in ipairs(mails) do
        if o.index == m.index then return i, #mails end
    end
end

-- Tick (on) or untick mails of this scan, one or a list, unless one could have
-- a twin still loading. A list ticks a whole group at once. The group's older
-- ticks are checked on this scan first: a mail loading elsewhere keeps Settle
-- from doing it.
function Picks.Tick(set, snap, what, on)
    local g, fresh = groups(snap), {}
    for _, m in ipairs(what.index and { what } or what) do
        local place, size = Picks.Place(snap, m)
        if place and not Picks.Unsure(snap, m) then
            local p = fresh[m.fp] or set[m.fp] and renew(set[m.fp], g[m.fp], snap.time)
            if not p then
                p = Picks.Ages(g[m.fp])
                p.size, p.at = size, {}
            end
            fresh[m.fp] = p
            p.at[place] = on or nil
            p.all = ticked(p) == size
            set[m.fp] = next(p.at) and p or nil
        end
    end
end

-- A mail that is the only one with this fingerprint.
function Picks.TickOnly(set, fp) set[fp] = { size = 1, at = { true }, all = true, days = { false }, since = { false } } end

-- Our own action on the twin at this place is confirmed: it is gone (or looks
-- different now), and the later ones move up. Some ticked stays "some", even
-- of one mail: the next scan still checks that it is the ticked one.
function Picks.Acted(set, fp, place)
    local p = set[fp]
    if not p then return end
    local at = {}
    for i in pairs(p.at) do
        if i < place then at[i] = true elseif i > place then at[i - 1] = true end
    end
    local ages = without(p, place)
    set[fp] = next(at) and { size = p.size - 1, at = at, all = p.all, days = ages.days, since = ages.since } or nil
end

function Picks.Copy(set)
    local out = {}
    for fp, p in pairs(set) do
        local c = { size = p.size, at = {}, all = p.all, days = {}, since = {} }
        for i in pairs(p.at) do c.at[i] = true end
        for i, d in ipairs(p.days) do c.days[i], c.since[i] = d, p.since[i] end
        out[fp] = c
    end
    return out
end

-- How many mails are ticked.
function Picks.Size(set)
    local n = 0
    for _, p in pairs(set) do n = n + ticked(p) end
    return n
end
