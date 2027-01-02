-- Bank.lua with AltStable loaded (PR #83's review): the bank is resolved
-- through AltStable's list, which can change while the Send tab shows (a sync
-- filling in the bank's ruleset). Its CharactersChanged refreshes the button;
-- away from the Send tab it reads nothing.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local ORE = 2770
local BANK_GUID = "Player-1-BNK"
WoW.itemInfo = { [ORE] = { class = 7, sub = 7 } }
WoW.itemNames = { [ORE] = "Copper Ore" }
WoW.bags = { [0] = { size = 16, family = 0, items = { [1] = { id = ORE, count = 20 } } } }

local bankRuleset           -- nil: AltStable doesn't know the bank's ruleset yet
local callbacks, events = {}, {}
rawset(_G, "AltStable", { PUBLIC_API_VERSION = 1, PUBLIC_API_FEATURES = { provenance = true, ruleset = true },
    GetCharacters = function()
        return {
            { guid = BANK_GUID, name = "Cowruzo Banks", faction = "Horde", ruleset = bankRuleset,
                provenance = "own-account" },
            { guid = WoW.playerGUID, name = "Karuzo Morphisto", faction = "Horde", ruleset = "Normal",
                provenance = "self" },
        }
    end,
    RegisterCallback = function(event, fn)
        events[#events + 1] = event
        callbacks[#callbacks + 1] = fn
    end,
})
local function changed(event)
    for _, fn in ipairs(callbacks) do fn(event) end
end

local GM = loadAddon()
local Bank, UI = GM.Bank, GM.BankUI
Bank.Set("Horde:Normal", "Cowruzo Banks", BANK_GUID)
Bank.AddItem(ORE, 0)

local joined = table.concat(events, " ")
check(joined:find("CharactersChanged", 1, true) and joined:find("ProvenanceChanged", 1, true),
    "the button listens to AltStable's CharactersChanged and ProvenanceChanged")

WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
WoW.fire("MAIL_SHOW")
MailFrameTab_OnClick(nil, 2)
WoW.advance(0)
local button = UI.button
button._scripts.OnClick(button, "LeftButton")
local panel, ui = GM._test.bankui.drawer()
local function on() return ui.rows[1]:IsShown() and ui.rows[1]:IsEnabled() end
check(panel:IsVisible() and ui.rows[1]:IsShown() and not on(), "the bank's ruleset unknown: its row is off")
eq(select(2, UI.State()), "Cowruzo Banks " .. Bank.WHY_NO_MAIL, "  (not reachable)")

-- A sync fills it in, the draft untouched: the recheck alone wouldn't read.
bankRuleset = "Normal"
for _ = 1, 4 do panel._scripts.OnUpdate(panel, 0.5) end
check(not on(), "(an unchanged draft: the recheck reads nothing)")
changed("CharactersChanged")
check(on(), "AltStable's CharactersChanged: the drawer reads the bank again, on")

-- Away from the Send tab, a change reads nothing.
WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
MailFrame:Hide()
local reads, bankFor, plans = 0, Bank.For, Bank.Plans
Bank.For = function(...) reads = reads + 1; return bankFor(...) end
Bank.Plans = function(...) reads = reads + 1; return plans(...) end
changed("CharactersChanged")
changed("ProvenanceChanged")
eq(reads, 0, "the mailbox closed: AltStable's changes read nothing")
Bank.For = bankFor

-- The Bank page in a closed window (PR #83's second review): it stays "shown"
-- with its window hidden; AltStable's changes read nothing for it.
GM.Window.ShowBank()
check(GM.Window.IsShown(), "(the window on its Bank page)")
GM.Window.Toggle()
check(not GM.Window.IsShown(), "(the window closed)")
reads = 0
Bank.For = function(...) reads = reads + 1; return bankFor(...) end
changed("CharactersChanged")
eq(reads, 0, "the Bank page in a closed window: AltStable's changes read nothing")
Bank.For = bankFor

-- Our own record gives the bank its ruleset when AltStable lacks it (#75), and
-- an expiry can prune that record while the Send tab shows: Fill follows.
local Store = GM.Store
bankRuleset = nil
Store.SetChar(BANK_GUID, { name = "Cowruzo Banks", ruleset = "Normal", faction = "Horde",
    lastPlayDay = Store.PlayDay() - 1 })
WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
WoW.fire("MAIL_SHOW")
MailFrameTab_OnClick(nil, 2)
WoW.advance(0)
button._scripts.OnClick(button, "LeftButton")
check(panel:IsVisible() and on(), "AltStable without the bank's ruleset, our record with it: on")
local expiry = GM.db.expiryDays
GM.db.expiryDays = 1
Store.Prune()
GM.db.expiryDays = expiry
eq(Store.Chars()[BANK_GUID], nil, "(the expiry pruned our record)")
check(not on(), "  pruned while the Send tab shows: off at once")
WoW.fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
MailFrame:Hide()

-- Without AltStable's callbacks: nothing registered, no error.
rawset(_G, "AltStable", nil)
eq(GM.Registry.OnAltStableChange(function() end), false, "OnAltStableChange: false without AltStable")
rawset(_G, "AltStable", { PUBLIC_API_VERSION = 1, PUBLIC_API_FEATURES = { provenance = true },
    GetCharacters = function() return {} end,
    RegisterCallback = function() error("unknown event") end })
eq(GM.Registry.OnAltStableChange(function() end), false, "  false when AltStable refuses")
check(type(GM.failures["altstable callback"]) == "string", "  the refusal recorded, not thrown")

done("test_bankui_altstable")
