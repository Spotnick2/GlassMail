-- Bootstrap: saved settings, /gmail and the options page.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

-- Missing SavedVariables still load.
GlassMailDB = nil
local GM = loadAddon()
eq(type(GlassMailDB), "table", "missing saved variables become a table")
eq(GM.db, GlassMailDB, "the addon keeps the saved table")
eq(type(GlassMailCharDB), "table", "missing per-character saved variables become a table")
check(not chatHas("differs from"), "no build line at login")

-- Only what the player set is saved; the rest follows the shipped defaults.
eq(rawget(GlassMailDB, "skin"), nil, "an untouched setting isn't saved")
eq(GM.db.skin, "clear", "it reads the shipped default")
GM.Settings.SetSkin("smoked")
eq(rawget(GlassMailDB, "skin"), "smoked", "a setting the player changed is saved")
GlassMailDB = { skin = "clear" }
GM._test.ensureDefaults()
eq(rawget(GlassMailDB, "skin"), nil, "a saved value equal to the default is dropped")
GlassMailDB = { skin = "frosted", glass = false }
GM._test.ensureDefaults()
eq(rawget(GlassMailDB, "skin"), nil, "a saved skin this version doesn't know is dropped")
eq(GlassMailDB.skin, "clear", "  and the default applies")
eq(rawget(GlassMailDB, "glass"), nil, "M0's glass switch is dropped")
GM.db = GlassMailDB

-- The options page: registered once at login, and blank-proof (hidden at
-- creation, built on its first OnShow).
eq(#WoW.categories, 1, "one options category")
check(WoW.categories[1].registered, "it is an AddOns category")
local panel = GM.Options._test.panel
check(not panel:IsShown(), "the page is hidden at creation")
panel:Show()
check(GM.Options.built, "the page builds on its first show")

-- /gmail
newChat()
SlashCmdList.GLASSMAIL("")
eq(#newChat(), #GM.HelpLines(), "/gmail prints the help list")
SlashCmdList.GLASSMAIL("failures")
local lines = newChat()
check(lines[1] and lines[1]:find("no failures"), "/gmail failures reports none")
SlashCmdList.GLASSMAIL("version")
lines = newChat()
check(lines[1] and lines[1]:find("client 1.60.1.71037", 1, true), "/gmail version names the client build")
check(lines[1] and not lines[1]:find("measured", 1, true), "  and no measured build (#79)")
check(lines[1] and lines[1]:find("version dev", 1, true), "a deployed copy reports dev")
SlashCmdList.GLASSMAIL("skin smoked")
eq(GM.db.skin, "smoked", "/gmail skin smoked")
SlashCmdList.GLASSMAIL("glass on")
eq(GM.db.skin, "clear", "/gmail glass on")
SlashCmdList.GLASSMAIL("options")
eq(WoW.openedCategory, WoW.categories[1]:GetID(), "/gmail options opens the page")

-- A failure recorded anywhere shows up in /gmail failures.
GM.API.Fail("demo", "boom")
newChat()
SlashCmdList.GLASSMAIL("failures")
lines = newChat()
check(lines[1] and lines[1]:find("demo: boom", 1, true), "/gmail failures lists recorded failures")
GM.failures.demo = nil

-- No build is announced (#79: a new build is a diff, checked centrally): a dev
-- copy logging in on another build prints nothing about it.
local realBuild = GetBuildInfo
GetBuildInfo = function() return "1.60.1", "99999", "Oct 9 2026", 16001 end
newChat()
WoW.fire("PLAYER_ENTERING_WORLD", true, false)
eq(#newChat(), 0, "a dev copy logging in on another build prints nothing")
WoW.addonVersion = "1.2.0"
eq(GM.VersionText(), "1.2.0", "a release shows its version")
WoW.addonVersion = "dev"
GetBuildInfo = realBuild

done("test_boot")
