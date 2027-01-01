-- Core/Picks.lua: which mails are ticked, identical ones included (#95). Pure
-- functions over a Scan snapshot, no frames: the inbox's selection, an Open (n)
-- run's targets and a Return's target are all such sets.
--
-- There is no mail ID, and identical mails (twins) share a fingerprint. A tick
-- is a fingerprint and a place among its twins in inbox order, newest first:
--   set[fp] = { size = how many twins, at = { [place] = true }, all = every one,
--               days = { the daysLeft seen at each place, or false },
--               since = when those values were first seen }
-- On a later scan of the whole inbox:
-- - every twin ticked (a mail without twins too) means "all of these": kept
--   while the group is no larger;
-- - some ticked: kept only while the group has the same size and every place
--   aged alike since: daysLeft fell by the same amount, and by no more than the
--   time that passed (or not at all: whether it counts down live isn't
--   measured). Other mails in the places, newer or older, break that;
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

local function days(mails)
    local out = {}
    for i, m in ipairs(mails) do out[i] = m.daysLeft or false end
    return out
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

-- The places ticked among `mails`, read at time t, or nil when the group's
-- ticks are lost.
local function carry(p, mails, t)
    local n = mails and #mails or 0
    if p.all then
        if n == 0 or n > p.size then return nil end
        local all = {}
        for i = 1, n do all[i] = true end
        return all
    end
    if n ~= p.size then return nil end
    local low, high = math.huge, -math.huge
    for i, m in ipairs(mails) do
        local was = p.days[i]
        if not was or not m.daysLeft or was < Picks.LAST_DAYS then return nil end
        low, high = math.min(low, m.daysLeft - was), math.max(high, m.daysLeft - was)
    end
    local passed = (t - p.since) / 86400
    if high > Picks.DAYS_SLACK or high - low > Picks.DAYS_SLACK or -low > passed + Picks.DAYS_SLACK then return nil end
    return p.at
end

-- The group's record on this scan, or nil when its ticks are lost.
local function renew(p, mails, t)
    local at = carry(p, mails, t)
    if not at then return nil end
    local seen = days(mails)
    return { size = #mails, at = at, all = p.all, days = seen, since = seen[1] == p.days[1] and p.since or t }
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

-- Tick (on) or untick mail m of this scan, unless it could have a twin still
-- loading. The group's older ticks are checked on this scan first: a mail
-- loading elsewhere keeps Settle from doing it.
function Picks.Tick(set, snap, m, on)
    local place, size = Picks.Place(snap, m)
    if not place or Picks.Unsure(snap, m) then return end
    local mails, p = groups(snap)[m.fp], set[m.fp]
    p = p and renew(p, mails, snap.time) or { size = size, at = {}, days = days(mails), since = snap.time }
    p.at[place] = on or nil
    p.all = ticked(p) == size
    set[m.fp] = next(p.at) and p or nil
end

-- A mail that is the only one with this fingerprint.
function Picks.TickOnly(set, fp) set[fp] = { size = 1, at = { true }, all = true, days = { false }, since = 0 } end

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
    table.remove(p.days, place)
    set[fp] = next(at) and { size = p.size - 1, at = at, all = p.all, days = p.days, since = p.since } or nil
end

function Picks.Copy(set)
    local out = {}
    for fp, p in pairs(set) do
        local c = { size = p.size, at = {}, all = p.all, days = {}, since = p.since }
        for i in pairs(p.at) do c.at[i] = true end
        for i, d in ipairs(p.days) do c.days[i] = d end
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
