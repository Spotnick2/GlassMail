-- Core/Loot.lua: what Open All takes next, and whether it fits. Pure
-- functions over a Scan snapshot and a bag model; Core/Ops.lua dispatches.
--
-- Measured (FOREVER-PROBE sessions 1, 3, 5): money needs no bag slot; a
-- partial stack of the item is room enough; a specialty bag of a matching
-- family takes its items first and even when the general bags are full; the
-- free-slot reserve ("keep N free") counts general bags only, as Blizzard's
-- own total does. Bags 0-4 only: the reagent bag (5) is unmeasured.

GlassMail = GlassMail or {}
local GM = GlassMail
local Loot = {}
GM.Loot = Loot

Loot.KEEP_FREE = { 0, 2, 5, 10 }
Loot.ORDERS = { "oldest", "newest" }   -- which loaded mail is taken first

-- { general = free general slots, specialty = { { free, family }, ... },
--   stacks = { [itemID] = { stackCount, ... } } } over the unlocked stacks.
function Loot.Bags()
    local bags = { general = 0, specialty = {}, stacks = {} }
    for b = 0, NUM_BAG_SLOTS or 4 do
        local free, family = C_Container.GetContainerNumFreeSlots(b)
        free, family = free or 0, family or 0
        if family == 0 then bags.general = bags.general + free
        elseif free > 0 then bags.specialty[#bags.specialty + 1] = { free = free, family = family } end
        for s = 1, C_Container.GetContainerNumSlots(b) or 0 do
            local info = C_Container.GetContainerItemInfo(b, s)
            -- A locked stack (on the cursor, mid-move) offers no room.
            if info and info.itemID and not info.isLocked then
                local list = bags.stacks[info.itemID] or {}
                list[#list + 1] = info.stackCount or 1
                bags.stacks[info.itemID] = list
            end
        end
    end
    return bags
end

-- An item whose facts aren't cached: asked for once a session, so that a run
-- waiting for them (Core/Ops.lua) has something to wait for.
local asked = {}
local function unknown(itemID)
    if not asked[itemID] then
        asked[itemID] = true
        C_Item.RequestLoadItemDataByID(itemID)
    end
    return nil
end

-- true, false, or nil when it can't be told yet (item facts not cached).
function Loot.Fits(item, bags, keepFree)
    if item.isCurrency then return true end
    local maxStack = C_Item.GetItemMaxStackSizeByID(item.itemID)
    if not maxStack then return unknown(item.itemID) end
    local room = 0
    for _, count in ipairs(bags.stacks[item.itemID] or {}) do
        if count < maxStack then room = room + maxStack - count end
    end
    if item.count <= room then return true end
    if #bags.specialty > 0 then
        local family = C_Item.GetItemFamily(item.itemID)
        if family == nil then return unknown(item.itemID) end
        for _, bag in ipairs(bags.specialty) do
            if bit.band(family, bag.family) ~= 0 then return true end
        end
    end
    return bags.general > (keepFree or 0)
end

-- True when the mail holds one of these items (currency is never one).
local function holds(m, items)
    for _, it in ipairs(m.items) do
        if not it.isCurrency and items[it.itemID] then return true end
    end
    return false
end

-- MAIL_FAILED named it this run (Core/Ops.lua). A currency's ID isn't an item's.
local function failed(it, opts)
    local set = it.isCurrency and opts.failedCurrency or not it.isCurrency and opts.failed
    return set and set[it.itemID] == true
end

-- What this mail offers now, or nil, and why not: "cod", "filtered",
-- "loading", "full", "failed". Money first (it needs no slot), then the
-- occupied slots from the lowest; COD and GM mail are left to the player, as
-- Blizzard's Open All does. With opts.only (the selection, a Core/Picks.lua
-- set; `chosen` is its mails in this scan, by index) only those mails count,
-- and the type filters don't apply: the player chose them.
-- With opts.items (I4: a set of itemIDs) only those items are taken, never
-- money; an unresolved mail is "loading" (its list proves nothing), a
-- resolved one without them counts nowhere.
local function mailAction(m, bags, opts, chosen)
    if chosen and not chosen[m.index] then return nil, nil end
    if not m.resolved then return nil, "loading" end
    local items = opts.items
    if items and not holds(m, items) then return nil, nil end
    if m.cod > 0 then return nil, "cod" end
    if m.isGM then return nil, "gm" end
    if not (opts.only or items) and opts.types and opts.types[m.type] == false then return nil, "filtered" end
    if not items and m.money > 0 then return { mail = m, kind = "money" } end
    local why
    for _, it in ipairs(m.items) do
        if items and (it.isCurrency or not items[it.itemID]) then
            -- not one of the items asked for
        elseif failed(it, opts) then
            why = why or "failed"
        else
            local fits = Loot.Fits(it, bags, opts.keepFree)
            if fits then
                return { mail = m, kind = "item", slot = it.slot, itemID = it.itemID, isCurrency = it.isCurrency }
            end
            why = (fits == nil) and "loading" or (why or "full")
        end
    end
    return nil, why
end

-- The next action, or nil: from the oldest loaded mail (the inbox lists the
-- newest first), or from the newest with opts.order "newest". Oldest by
-- arrival, not by expiry: AH mail lasts 30 days and player mail 31, so a newer
-- AH mail can expire up to a day before an older player mail. Each call walks
-- its own scan, so a mail removed in between shifts nothing.
function Loot.Next(snap, bags, opts)
    local chosen = opts.only and (GM.Picks.Indices(opts.only, snap))
    local first, last, step = #snap.mails, 1, -1
    if opts.order == "newest" then first, last, step = 1, #snap.mails, 1 end
    for i = first, last, step do
        local action = mailAction(snap.mails[i], bags, opts, chosen)
        if action then return action end
    end
end

-- How many mails still offer something, and why the others don't:
-- { left = n, cod = n, full = n, loading = n, failed = n, filtered = n, gm = n }.
-- Read once at the end of a run for the summary, and for "Stop (n)".
function Loot.Tally(snap, bags, opts)
    local t = { left = 0 }
    local chosen = opts.only and (GM.Picks.Indices(opts.only, snap))
    for _, m in ipairs(snap.mails) do
        local action, why = mailAction(m, bags, opts, chosen)
        if action then t.left = t.left + 1
        elseif why then t[why] = (t[why] or 0) + 1 end
    end
    return t
end
