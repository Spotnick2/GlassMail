-- MailProbe, #82: Glass Mail's memory (runs locally only: ForeverProbe is
-- private, CI skips it). Fake memory readings: the sampler logs every 10 s and
-- stops, a bank state read's cost is per call and leaves the collector running,
-- and the procedure is there.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local usage = { GlassMail = 1000, AltStable = 5000 }
local updates, clock = 0, 0
rawset(_G, "UpdateAddOnMemoryUsage", function() updates = updates + 1 end)
rawset(_G, "GetAddOnMemoryUsage", function(name) return usage[name] or 0 end)
rawset(_G, "debugprofilestop", function() clock = clock + 2; return clock end)
local gcCalls, realGC = {}, collectgarbage
rawset(_G, "collectgarbage", function(opt, ...)
    gcCalls[#gcCalls + 1] = opt
    return realGC(opt, ...)
end)
local stateFails = false
rawset(_G, "GlassMail", { BankUI = { State = function()
    if stateFails then error("state broke") end
    usage.GlassMail, usage.AltStable = usage.GlassMail + 30, usage.AltStable + 10
    return "fill", "ready"
end } })

local from = 0
local function mark() from = #MailProbeDB.log end
local function saw(text)
    for i = from + 1, #MailProbeDB.log do if MailProbeDB.log[i]:find(text, 1, true) then return true end end
    return false
end
local function lines(prefix)
    local n = 0
    for i = from + 1, #MailProbeDB.log do if MailProbeDB.log[i]:find(prefix, 1, true) then n = n + 1 end end
    return n
end
local function fp(cmd) SlashCmdList.FOREVERPROBE(cmd) end

local FP = loadForeverProbe()
local NS = {}
assert(loadfile("Tools/MailProbe/MailProbe.lua"))("MailProbe", NS)
WoW.fire("ADDON_LOADED", "MailProbe")
WoW.fire("PLAYER_LOGIN")
local T = NS._test

-- A reading: each addon and the heap, after UpdateAddOnMemoryUsage.
local r = T.memRead()
check(updates == 1 and r.GlassMail == 1000 and r.AltStable == 5000 and type(r.total) == "number",
    "a reading: UpdateAddOnMemoryUsage, then each addon's KB and the heap's")

-- The sampler: every 10 s, with the events counted since it started.
mark()
T.memStart()
WoW.fire("CURSOR_CHANGED")
WoW.fire("CURSOR_CHANGED")
WoW.fire("ITEM_DATA_LOAD_RESULT", 4242, true)
WoW.advance(10)
check(saw("M t+10s: GlassMail 1000 KB, AltStable 5000 KB"), "the sampler logs every 10 s")
check(saw("ITEM_DATA_LOAD_RESULT=1 CURSOR_CHANGED=2 BAG_UPDATE_DELAYED=0"), "  with the events counted")
T.memStop()
mark()
WoW.fire("CURSOR_CHANGED")
WoW.advance(30)
eq(lines("M t+"), 0, "stopped: no more lines")
eq(T.mem.counts.CURSOR_CHANGED, 2, "  and no more counting")
T.memStart()
mark()
WoW.advance(1300)
local n = lines("M t+")
WoW.advance(60)
check(n > 0 and n <= 121 and lines("M t+") == n, "it stops by itself after 20 minutes")
T.memStop()

-- Growth: KB a minute between two readings.
eq(T.growth({ at = 0, GlassMail = 100 }, { at = 120, GlassMail = 300 }), 100, "growth: KB a minute")
eq(T.growth({ at = 0 }, { at = 120, GlassMail = 300 }), nil, "  nil without a reading")

-- One bank state read: per call, the collector stopped during it and running after.
T.memStart()
WoW.fire("CURSOR_CHANGED")
T.memStop()
mark()
gcCalls = {}
local line = T.memBankCost()
check(line:find("GlassMail 30 KB, AltStable 10 KB, 0.10 ms (mode fill: ready", 1, true) ~= nil,
    "a bank state read: each addon's KB per call, and its time")
check(line:find("Times the 1 events counted: GlassMail 30 KB", 1, true) ~= nil, "  times the events counted")
check(saw("M one BankUI.State()"), "  logged")
local function last(opt) for i = #gcCalls, 1, -1 do if gcCalls[i] == "stop" or gcCalls[i] == "restart" then return gcCalls[i] == opt end end end
check(last("restart"), "  the collector runs again after it")
stateFails = true
gcCalls = {}
local ok, err = pcall(T.memBankCost)
check(not ok and tostring(err):find("state broke", 1, true) and last("restart"), "  and after a state that throws")
stateFails = false
rawset(_G, "GlassMail", nil)
check(not pcall(T.memBankCost), "  Glass Mail not loaded: an error, not a reading")

-- The procedure is there.
check(FP.procedures["MailProbe/memory"] ~= nil, "the memory procedure is defined")

done("test_probe_memory")
