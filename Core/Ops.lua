-- Core/Ops.lua: the one owner of every mail action this addon takes.
--
-- One run at a time (PR 3: Open All), one attempt at a time. Each attempt
-- is confirmed only from the inbox (MAIL_SUCCESS carries no itemID, session 3):
-- - a take: the headers like the acted-on mail's (sender, subject, money, COD,
--   returned, number of attachments) are exactly one fewer. Nothing else is
--   asked (#94): two emptied sales of the same item look alike, the server
--   removes an emptied mail late or at once, and links load when they like.
--   Or its fingerprint is one fewer, every mail read before and after: a mail
--   with the same header but another item may arrive with the take;
-- - a Return or Delete: its fingerprint and the loaded count, each one fewer.
-- Anything else is still pending; 5 s without a confirmation stops the run as
-- uncertain, never a blind retry. Every other wait has a bound too.
--
-- Open All has no remembered target: each dispatch takes the mail that a
-- fresh scan finds eligible now, so identical mails (twins) are fine here.
-- Remembered targets (the selection, a Return or Delete) are Core/Picks.lua
-- sets: a mail and its place among identical ones, checked on a fresh scan in
-- the frame of the call. That a take is confirmed doesn't
-- say which mail is which: a selected mail is followed to what the take left
-- of it only when nothing looked like that before and one mail does after.
--
-- Nothing is dispatched while a letter is open: Blizzard keeps the open
-- letter as a bare inbox index (InboxFrame.openMailID), re-read on every
-- MAIL_INBOX_UPDATE, and closing it may delete the mail at that index
-- (MailFrame.lua:146, 581). A mail removed above it would shift it. A letter
-- opened mid-run stops the run; the one action already sent can't be
-- recalled, the same window Blizzard's own Open All and shift-click leave.

GlassMail = GlassMail or {}
local GM = GlassMail
local API = GM.API
local Scan, Loot, Picks = GM.Scan, GM.Loot, GM.Picks
local Ops = {}
GM.Ops = Ops

Ops.MIN_DELAY = 0.15   -- between commands, as Blizzard's Open All (OPEN_ALL_MAIL_MIN_DELAY)
Ops.TIMEOUT = 5        -- an attempt not confirmed by then: uncertain
Ops.PENDING_TIMEOUT = 10   -- a mail command still pending after that: stop (a send's answer took 15 s once)
Ops.RESCAN = 0.25      -- between two looks at mail still loading, when nothing else is left
Ops.BAG_WAIT = 1       -- after an item, wait for the bags to update, at most this long
local MAILBOX = 17     -- Enum.PlayerInteractionType.MailInfo (session 1)

local run              -- the active run, or nil
local visitMoney = 0   -- money confirmed taken since the last TakeVisitMoney (X3)
local ours = false     -- true only around our own mail call
local driver = CreateFrame("Frame")
driver:Hide()

function Ops.Running() return run ~= nil end

-- "openall", "selected", "items", "return", "delete", or nil.
function Ops.Kind() return run and run.kind end

-- The runs that take (Open All's kind): wrapped in C_Mail.SetOpeningAll, and
-- tallied at the end.
local TAKING = { openall = true, selected = true, items = true }

-- An items run's set of itemIDs (I4), else nil.
function Ops.Items() return run and run.kind == "items" and run.opts.items or nil end

-- A selected run's live targets: the selection, moved to each residual.
function Ops.Targets() return run and run.opts.only end

-- An action is sent and not confirmed yet: the inbox may show its effect
-- before Ops has accounted for it.
function Ops.Pending() return run ~= nil and run.attempt ~= nil end

-- A letter open in OpenMailFrame (see the header).
function Ops.LetterOpen()
    local f = rawget(_G, "OpenMailFrame")
    return f ~= nil and f:IsShown() == true
end

-- The active run's counters, for the UI: { money, items (takes), units (the
-- stacks' counts), failed }.
function Ops.Stats() return run and run.stats end

-- The money confirmed taken, any run, since the last call; zeroes it.
function Ops.TakeVisitMoney()
    local c = visitMoney
    visitMoney = 0
    return c
end

local function now() return GetTime() end

-- Called with no arguments whenever a run starts or stops, so every control
-- can enable or disable itself (Open All, the selection bar, the rows).
local watchers = {}
function Ops.Watch(fn) watchers[#watchers + 1] = fn end
local function notify()
    for _, fn in ipairs(watchers) do
        local ok, err = pcall(fn)
        if not ok then API.Fail("ops watcher", err) end
    end
end

local function finish(reason)
    if not run then return end
    local r = run
    if API.debug then API.Debug(r.kind .. " run ended: " .. tostring(reason)) end
    run = nil
    driver:Hide()
    if TAKING[r.kind] then
        C_Mail.SetOpeningAll(false)
        local ok, tally = pcall(function() return Loot.Tally(Scan.Inbox(), Loot.Bags(), r.opts) end)
        r.tally = ok and tally or {}
        if not ok then API.Fail("ops tally", tally) end
    end
    r.stopReason = reason
    local loaded, total = GetInboxNumItems()
    r.more = (total or 0) > (loaded or 0)
    if r.onStop then
        local okStop, err = pcall(r.onStop, r)
        if not okStop then API.Fail("ops onStop", err) end
    end
    notify()
end

-- Stop the run, with why. Idempotent: the mailbox close can fire twice.
function Ops.Stop(reason) finish(reason or "stopped") end

local function start(kind, opts, onStop, onChange)
    if run or InputUtil.IsGamepadUIEnabled() or Ops.LetterOpen() then return false end
    run = { kind = kind, opts = opts, stats = { money = 0, items = 0, units = 0, failed = 0 },
        lastDispatch = -math.huge, onStop = onStop, onChange = onChange }
    if opts.failed then opts.failedCurrency = {} end
    if TAKING[kind] then C_Mail.SetOpeningAll(true) end
    driver:Show()
    notify()
    return true
end

-- Start an Open All run. opts: { types = { ah, system, player }, keepFree,
-- order } (order: Core/Loot.lua, the same for every run that takes);
-- onStop(run) gets { stats, stopReason, tally, more }; onChange() after each
-- confirmed step. False if a run is already active, a letter is open, or in
-- gamepad UI mode.
function Ops.OpenAll(opts, onStop, onChange)
    return start("openall", { types = opts.types, keepFree = opts.keepFree, order = opts.order, failed = {} }, onStop, onChange)
end

-- Take from the selected mails only (a Core/Picks.lua set, copied): no type
-- filter, COD and GM still left, keepFree kept. Each confirmed take moves its
-- target to what it left, onChange(from, to) (to nil: emptied, or it can't be
-- told from another mail);
-- onStop's run.opts.only is what is left of the selection.
function Ops.OpenSelected(set, opts, onStop, onChange)
    return start("selected", { only = Picks.Copy(set), keepFree = opts.keepFree, order = opts.order, failed = {} }, onStop, onChange)
end

-- I4: take every copy of these items (a set of itemIDs, copied) across the
-- loaded inbox; no money, no other item, COD and GM left, keepFree kept. No
-- remembered target: twins are fine, as for Open All.
function Ops.TakeItems(ids, opts, onStop, onChange)
    local items = {}
    for id in pairs(ids) do items[id] = true end
    return start("items", { items = items, keepFree = opts.keepFree, order = opts.order, failed = {} }, onStop, onChange)
end

-- Return or delete one mail: a set with that one tick, or the fingerprint of a
-- mail that must have no twin. Kind "return" (only when Blizzard would return
-- it: not InboxItemCanDelete) or "delete" (only an empty mail it lets us
-- delete, and never one of several identical: their letters may differ).
-- onStop(run): stopReason "done" once the mail left the inbox; run.acted is
-- then its { fp, place }.
function Ops.Act(kind, target, onStop)
    if kind ~= "return" and kind ~= "delete" then return false end
    local set = {}
    if type(target) == "string" then Picks.TickOnly(set, target) else set = Picks.Copy(target) end
    return start(kind, { target = set }, onStop)
end

-- A scanned mail's row action: "return", "delete" (empty mail only) or nil.
-- Return never falls through to Delete.
function Ops.RowAction(m)
    if InboxItemCanDelete(m.index) then
        if m.money == 0 and m.cod == 0 and #m.items == 0 then return "delete" end
        return nil
    end
    return "return"
end

local function call(fn, ...)
    ours = true
    local ok, err = pcall(_G[fn], ...)
    ours = false
    if not ok then API.Fail("ops " .. fn, err) end
    return ok
end

-- The scan's mails with this one's header: what a take changes
-- (the money, or the number of attachments), and no link, which may load at
-- any time. Only for a scan whose headers were all read.
local function sameHeader(snap, m)
    local list = {}
    for _, o in ipairs(snap.mails) do
        if o.sender == m.sender and o.subject == m.subject and o.money == m.money and o.cod == m.cod
            and o.wasReturned == m.wasReturned and (o.itemCount or 0) == (m.itemCount or 0) then list[#list + 1] = o end
    end
    return list
end

local function sameFingerprint(snap, fp)
    local list = {}
    for _, o in ipairs(snap.mails) do if o.fp == fp then list[#list + 1] = o end end
    return list
end

-- The mail acted on among those like it: their ages and its place.
local function among(list, m)
    for i, o in ipairs(list) do if o == m then return { ages = Picks.Ages(list), place = i } end end
end

-- One fewer than before, and by their ages the one acted on is the one gone: a
-- twin that left on its own isn't our action.
local function oneFewer(list, before, twins, snap)
    return #list == before - 1 and (not twins or Picks.Left(twins.ages, twins.place, list, snap.time))
end

-- A Return or Delete: the ticked mail as it is now, its rule checked again.
local function dispatchAct(t, snap)
    local _, list = Picks.Indices(run.opts.target, snap)
    local m = list[1]
    if #list ~= 1 or Ops.RowAction(m) ~= run.kind then return finish("mail changed") end
    local place, size = Picks.Place(snap, m)
    if run.kind == "delete" and size > 1 then return finish("mail changed") end
    run.attempt = { fp = m.fp, place = place, kind = run.kind, before = size, loaded = snap.loaded,
        twins = among(sameFingerprint(snap, m.fp), m), deadline = t + Ops.TIMEOUT }
    run.lastDispatch = t
    if API.debug then API.Debug(run.kind .. " mail " .. m.index .. " of " .. snap.loaded) end
    if not call(run.kind == "return" and "ReturnInboxItem" or "DeleteInboxItem", m.index) then finish("error") end
end

local function dispatch(t)
    if InputUtil.IsGamepadUIEnabled() then return finish("input mode changed") end
    if Ops.LetterOpen() then return finish("a letter was opened") end
    if C_Mail.IsCommandPending() then
        if not run.pending then
            run.pending = t
            API.Debug("waiting: a mail command is pending")
        elseif t - run.pending > Ops.PENDING_TIMEOUT then
            finish("the mail server isn't answering")
        end
        return
    end
    if run.pending then
        if API.debug then API.Debug(("no command pending after %.1f s"):format(t - run.pending)) end
        run.pending = nil
    end
    if t - run.lastDispatch < Ops.MIN_DELAY then return end
    if run.bagWait and not run.bagSeen and t - run.bagWait < Ops.BAG_WAIT then return end
    run.bagWait = nil
    if run.nextScan and t < run.nextScan then return end
    run.nextScan = nil
    local snap, bags = Scan.Inbox(), Loot.Bags()
    local only = run.opts.only
    -- A remembered target waits for the whole inbox: a mail still loading may
    -- be its twin. Any take waits for every header: they confirm it. Bounded.
    local readable = snap.headers
    if run.opts.target or only then readable = snap.resolved end
    if not readable then
        run.loading = run.loading or t
        if t - run.loading > Ops.TIMEOUT then return finish("mail still loading") end
        return
    end
    run.loading = nil
    if run.opts.target then return dispatchAct(t, snap) end
    -- A target that is gone, or can't be told from its twins, leaves the selection.
    if only then Picks.Settle(only, snap) end
    local action = Loot.Next(snap, bags, run.opts)
    if not action then
        -- Only mail (or an item's facts) still loading is left: look again for
        -- a while. Its own clock: run.loading restarts at every readable scan.
        run.idle = run.idle or t
        if t - run.idle > Ops.TIMEOUT or (Loot.Tally(snap, bags, run.opts).loading or 0) == 0 then
            return finish("done")
        end
        run.nextScan = t + Ops.RESCAN
        return
    end
    run.idle = nil
    local m = action.mail
    local count
    for _, it in ipairs(m.items) do
        if action.kind == "item" and it.slot == action.slot then count = it.count end
    end
    local like = sameHeader(snap, m)
    run.attempt = { mail = m, fp = m.fp, kind = action.kind, itemID = action.itemID, isCurrency = action.isCurrency,
        count = count, money = m.money, before = #like, deadline = t + Ops.TIMEOUT }
    if snap.resolved then run.attempt.fpBefore = Scan.Count(snap)[m.fp] end
    if only then
        -- What the take should leave, to follow the target: not for its last
        -- loot (an empty letter like it may be another mail), nor when a mail
        -- already looks like that.
        local last = (action.kind == "money") and #m.items == 0 or (action.kind == "item" and #m.items == 1 and m.money == 0)
        local residual = not last and Scan.Residual(m, action.kind, action.slot) or nil
        if residual and not Scan.Count(snap)[residual] then run.attempt.residual = residual end
        run.attempt.place = Picks.Place(snap, m)
        -- Only for a selection: Open All may credit a twin, it remembers none.
        run.attempt.twins = among(like, m)
        run.attempt.fpTwins = among(sameFingerprint(snap, m.fp), m)
    end
    run.bagSeen = false
    run.lastDispatch = t
    if API.debug then
        API.Debug(("take %s from mail %d of %d%s, %d like it"):format(action.kind, m.index, snap.loaded,
            action.slot and (", slot " .. action.slot) or "", run.attempt.before))
    end
    local ok
    if action.kind == "money" then ok = call("TakeInboxMoney", m.index)
    else ok = call("TakeInboxItem", m.index, action.slot) end
    if not ok then finish("error") end
end

-- Confirm the attempt from the inbox, or leave it pending.
local function resolve()
    local a = run and run.attempt
    if not a then return end
    local snap = Scan.Inbox()
    if a.kind == "return" or a.kind == "delete" then
        if not snap.resolved then return end   -- a mail still loading confirms nothing
        if not oneFewer(sameFingerprint(snap, a.fp), a.before, a.twins, snap) or snap.loaded ~= a.loaded - 1 then return end
        run.attempt = nil
        run.acted = { fp = a.fp, place = a.place }
        return finish("done")
    end
    local like = snap.headers and sameHeader(snap, a.mail)
    if API.debug then
        API.Debug(("inbox update: %s like it, was %d; %d loaded"):format(tostring(like and #like or "unreadable"), a.before,
            snap.loaded))
    end
    local counts = Scan.Count(snap)
    local exact = a.fpBefore and snap.resolved and oneFewer(sameFingerprint(snap, a.fp), a.fpBefore, a.fpTwins, snap)
    if not (like and oneFewer(like, a.before, a.twins, snap)) and not exact then return end
    run.attempt = nil
    local only, left = run.opts.only, nil
    if only then
        Picks.Acted(only, a.fp, a.place)
        -- One mail like its remains: followed. None yet while mail is loading:
        -- kept, and the next dispatch, on a whole inbox, drops it unless there
        -- is exactly one.
        local n = a.residual and (counts[a.residual] or 0)
        if n == 1 or (n == 0 and not snap.resolved) then left = a.residual end
        if left then Picks.TickOnly(only, left) end
    end
    if a.kind == "money" then
        run.stats.money = run.stats.money + a.money
        visitMoney = visitMoney + a.money
    else
        run.stats.items = run.stats.items + 1
        run.stats.units = run.stats.units + (a.count or 0)
        run.bagWait = now()
    end
    if run.onChange then
        local ok, err = pcall(run.onChange, a.fp, left)
        if not ok then API.Fail("ops onChange", err) end
    end
end

driver:SetScript("OnUpdate", function()
    if not run then return driver:Hide() end
    local t = now()
    local a = run.attempt
    if a then
        if t > a.deadline then finish("uncertain") end
        return
    end
    local ok, err = pcall(dispatch, t)
    if not ok then
        API.Fail("ops dispatch", err)
        finish("error")
    end
end)

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, arg1)
    if not run then return end
    if event == "MAIL_INBOX_UPDATE" then
        run.nextScan = nil
        local ok, err = pcall(resolve)
        if not ok then API.Fail("ops resolve", err); finish("error") end
    elseif event == "MAIL_FAILED" then
        local a = run.attempt
        if not a then return end
        run.attempt = nil
        if a.kind == "item" and arg1 ~= nil then
            -- What was tried is skipped for the rest of the run, as Blizzard's
            -- Open All does; a currency's ID isn't an item's.
            run.opts[a.isCurrency and "failedCurrency" or "failed"][a.itemID] = true
            run.stats.failed = run.stats.failed + 1
        elseif a.kind == "item" then
            finish("uncertain")
        else
            finish(a.kind .. " failed")
        end
    elseif event == "BAG_UPDATE_DELAYED" then
        run.bagSeen = true
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        if arg1 == MAILBOX then finish("mailbox closed") end
    elseif event == "PLAYER_REGEN_DISABLED" then
        finish("combat")
    elseif event == "INPUT_DEVICE_INTERFACE_TRANSITION" then
        finish("input mode changed")
    else
        API.Debug(event)   -- a stranger's gold (#66): traced, not handled yet
    end
end)
API.RegisterEvents(events, { "MAIL_INBOX_UPDATE", "MAIL_FAILED", "BAG_UPDATE_DELAYED",
    "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "PLAYER_REGEN_DISABLED", "INPUT_DEVICE_INTERFACE_TRANSITION",
    "SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY", "MAIL_OPEN_ALL_CANCELED" })

-- Any mail action that isn't ours, while a run is active, ends the run: the
-- player, Blizzard's own Open All, or another addon now owns the inbox. A
-- send too (M2): one mail action at a time.
for _, fn in ipairs({ "TakeInboxItem", "TakeInboxMoney", "AutoLootMailItem", "ReturnInboxItem", "DeleteInboxItem",
    "SendMail" }) do
    if type(rawget(_G, fn)) == "function" then
        hooksecurefunc(fn, function()
            if run and not ours then finish("another mail action ran") end
        end)
    end
end

-- A letter the player opens mid-run stops the run before its next dispatch.
-- Called at PLAYER_LOGIN (OpenMailFrame is Blizzard_MailFrame's).
local hooked = false
function Ops.Start()
    local f = rawget(_G, "OpenMailFrame")
    if not f or hooked then return end
    hooked = true
    f:HookScript("OnShow", function() if run then finish("a letter was opened") end end)
end

GM._test = GM._test or {}
GM._test.ops = { run = function() return run end, driver = driver }
