# GlassMail features

The agreed feature list (2026-10-09), chosen by the owner from Postal 4.3.5, PostalReborn 1.0.04 and
Kerzo Postal Suite 3.2 (`C:\Projects\WoW\References\Addons\Mail\`), then reviewed adversarially (Codex,
3 rounds, consensus). The milestones that deliver them are in [PLAN.md](PLAN.md).

**Those three addons are behaviour references only.** Postal is "All Rights Reserved";
PostalReborn and Kerzo ship no license. Everything here is written independently from the client
APIs and `C:\Projects\WoW\wow-ui-source`. No code is copied.

## UI contract

- Keep Blizzard's `MailFrame`, `InboxFrame`, `SendMailFrame` and `OpenMailFrame`.
- Use only `hooksecurefunc` / `HookScript` and addon-owned frames.
- Never reassign a Blizzard global, never replace a Blizzard method, never write a field onto a
  Blizzard frame.
- Keep the stock click behaviour of the inbox rows: shift-click already auto-loots
  (`InboxFrame_OnModifiedClick`). Extra actions go on our own controls.
- Blizzard's Send button and its secure-transfer confirmation stay in the loop for every send.

## The look

Two glass presets, **clear** and **smoked**, plus Blizzard's own art (owner, 2026-10-09). The
presets are AltStable's (`AltStable/Skin.lua`), so the addons look alike; they change the body and
the reading pane, never the rim. The choice switches live. Under glass the letters are dark with
light text (owner, 2026-10-10); the target for the rest of the look is
[mockups/inbox-and-send.png](mockups/inbox-and-send.png). The faded stock rows are replaced by
guides on the reading pane (owner, 2026-11-12: an empty inbox read as one bare pane): a slot behind
each row's icon, a line between rows, and an empty inbox's envelope with "No mail"; a setting
(`inboxGuides`, `/gmail guides`) turns them off.

With Glass UI installed, Glass Mail follows its suite (owner, 2026-11-12; docs/PLAN.md, "Following
Glass UI's suite"): Glass UI's material, its tint (clear, smoked, class) live, and its accent on our
own gold text; a look chosen in Glass Mail overrides the tint, and Blizzard's own is reported as
Glass Mail's choice. Pearl is Glass Mail's own material too.

## Features

| # | Feature | Notes that shape the design |
|---|---|---|
| I1 | **Open All with filters**: AH / system / player mail, keep N bag slots free, oldest mail first (or newest: `openOrder`, for Open (n) and the grid too), stack-aware, skips COD and GM mail. Refilling past the loaded window waits until an overflow is measured (v0.1.0 says when more mail waits) | One engine at a time (`Core/Ops.lua`). The stock `OpenAllMail` is hidden in mouse mode; in gamepad UI mode Blizzard's own is left alone and ours isn't offered. Pacing: `C_Mail.IsCommandPending` plus a 0.15 s minimum. Taking money never needs a free bag slot. Stops when the mailbox closes, in combat, on any other mail action, after 5 s without a confirmation, or after 10 s of a mail command still pending. |
| I2 | **Select checkboxes**: shift for a range, ctrl for everything from that sender; Open / Return the selection | The checkboxes are our own frames, refreshed from a post-hook on `InboxFrame:Update`. **There is no stable mail ID**: a selection is a handle valid for this session only. Before acting, find the current index again and check it is the same mail. Identical mails are ticked by their place among their twins; when it can't be told which was ticked, drop the tick rather than act on the wrong one (#95). |
| I3 | **Row extras**: a tooltip listing every attachment, a Delete / Return icon per row, a tooltip for long subjects | Our own controls only; no Ctrl-click takeover of the row. Return never falls through to Delete. |
| I4 | **Mail bag grid**: every attachment in the inbox, merged by item; a click takes every copy | Uses the I1 engine with an item filter. |
| S1 | **Address book**: your own characters, recent recipients, friends, guild. No hand-kept contacts list (2026-10-13: upkeep the owner wants gone). **Last recipient** (owner, 2026-11-06, like Postal's "Autofill last person mailed"): an empty To box gets the last name this character mailed. **Completion** (owner, 2026-11-12): typing completes your characters Blizzard doesn't know (another WoW account's) | Friends and guild are read live, never saved; recent recipients expire (`expiryDays` play days, at most `recentMax`). Our own button on the Send tab's title bar (owner, 2026-11-13: by the recipient box it hid "Postage:") opens our panel with a search box over every name (a menu was unusable with a big guild), filling the box with `SetText`. The last recipient is filled the same way, only into an empty box, highlighted so typing replaces it, and only while that name is still a recent recipient; a checkbox setting, on by default. Send stays the player's click. Blizzard's autocomplete is never replaced (no merged provider): where its own source has nothing and its dropdown is hidden, an `OnChar` post-hook completes one of my characters inline, Blizzard's way (PLAN.md, "S1: completing a name as you type"). |
| S2 | **Subject fill** (owner, 2026-11-18, #59): an empty subject gets the gold sent (Postal's "Wire") | Items are Blizzard's own fill (the first attachment's name and count). It stopped on 1.60.1.70959 (under `C_Mail.IsCODEnabled()`, and COD is off) and Glass Mail stood in for it until 71091 put it back (#61). The first of the item and the gold to name the mail keeps it; our gold going while an item stays gives the item's title (an empty subject disables Send). Gold in the client's words (`C_CurrencyInfo.GetCoinText`), never a COD amount. Only an empty subject or one Glass Mail wrote is changed, and ours is cleared when what it named goes. A checkbox setting, on by default (PLAN.md, "S2: the subject"). |
| X1 | **Alt mailbox memory** (the window's **Inbox** folder): a snapshot of each character's inbox, browsable away from the mailbox, with an item search | A snapshot carries when it was taken, the loaded and total counts, and whether it is complete. A scan with an unresolved mail, or from before the visit's first inbox update, never replaces a snapshot; a partial one (over 100 mails) does, shown as "N of M loaded". Its mails go as they expire; the snapshot ends with its character. The UI shows "last seen". The search covers this WoW account's characters. |
| X2 | **Sent and Trash** (owner, 2026-10-13: like Gmail): every send, and every return Glass Mail could identify and confirm ("returned to"), in the window's **Sent** folder; deleted mail in **Trash**, kept until it would have expired | Answers "which character did I send that to?" without a tour of the alts. A sent record captures the draft as plain values when `SendMail` is called; it is *sent* only on a `MAIL_SEND_SUCCESS` that can be attributed to it, else unconfirmed (still shown, marked). Deletes and returns are kept only once the inbox shows the mail gone, and one that can't be attributed is left out; whether Blizzard's own buttons can be captured too is measured first (session 6). The window opens on Sent. Takes by hand aren't recorded. |
| X3 | **Small comforts**: gold collected this visit, trade block while the mailbox is open, a new-mail alert with the senders. No minimap item: Blizzard hides its icon once everything is read (session 5) | The gold total adds up the money the engine confirmed taken, never the change in `GetMoney()` (which can be secret); money taken by hand isn't counted. The trade block uses the client's `blockTrades` CVar and only ever undoes its own block. The alert goes by the latest senders, not by arrival (there is no arrival ID). |
| N1 | **Bank character**: name a bank character and simple rules (an item list or a category, keep N) | On mailbox open: "N items ready for <Bank>". It fills a draft only when the draft is empty, from the bags as they are at the click, and checks the draft after filling; the player reviews it and sends. Each batch needs **one Send click plus any Blizzard confirmation**. Never sends from timers. Owner, 2026-11-13 (PLAN.md, "N1: the bank character"): one bank per faction and ruleset group, a button fills the draft, the rules on a Bank page in the Glass Mail window. Owner, 2027-01-01 (#98, PLAN.md, "N1b: a character per rule"): a rule can name its own character per group, else the bank; the button opens a drawer, one row per character. |
| N2 | **Return assistance for misdirected mail** | From the history (X2), mark a sent mail "recall" (your own characters on this WoW account in v1). When that character opens a mailbox, *possible matches* are highlighted, compared on full sender, subject, money/COD and attachments with counts. Ambiguous matches need you to look. Returning is one deliberate click. Built in M4 (#50; PLAN.md, "N2: recall"): only for mail with items or gold, to a character that has logged in with Glass Mail on this account, same faction and ruleset. |

## Character registry (for S1, X1, N1, N2)

Characters are keyed by GUID, with "First Surname" as the mail address. Each entry also keeps the
realm, ruleset and faction, and a character is offered as a recipient only when those show mail
can reach it from the current character: the same faction and ruleset, any realm of it (a realm is
part of its ruleset on Forever). Two sources:
1. GlassMail's own account-wide record of the characters that have logged in.
2. AltStable, live and read-only, when it is loaded: `AltStable.GetCharacters()` (checked against
   `PUBLIC_API_VERSION`) and `AltStable.RegisterCallback("CharactersChanged", fn)`. AltStable
   already includes its cross-account characters. Nothing from it is saved here.

Recent recipients are separate address-book data, and expire. Friends and guild members are read
live, never saved.

## Later, or out

- **Later:** Drafts and Spam folders (owner, 2026-10-13: "at some point"), cross-account recall over LibAccountSync (needs request IDs, acknowledgement,
  de-duplication and states), shared-settings sync, Forward.
- **Out for now:** QuickAttach, CarbonCopy, Kerzo's full auto-send rules, "empty this
  character", a replacement inbox UI.
