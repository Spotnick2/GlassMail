# MailProbe results

Measured on the live client with `Tools/MailProbe`, a ForeverProbe module since session 6
(`pwsh Tools/deploy.ps1 -Probe`, through ForeverProbe's `deploy.ps1 -Module`, which stamps the copy's TOC with `## X-FP-Commit`; then `/fp mail` for the commands and `/fp steps` for the
procedures; sessions 1-5 used its old `/mailprobe` command). Item numbers match the probe
checklist in [PLAN.md](PLAN.md). The probe keeps its log in `MailProbeDB.log`
(`WTF\Account\<account>\SavedVariables\MailProbe.lua`), written on `/reload`.

Build: 1.60.1.70291 (session 1, 2026-10-09, an empty inbox).

| # | Question | Result |
|---|---|---|
| 1 | Lifecycle events, order, duplicates | **`MAIL_CLOSED` never fires**; close = interaction HIDE (17). See session 2. |
| 2 | Inbox identity and capacity | Two identical mails differ only by `daysLeft` (session 2). Slots don't renumber after a take; links carry fields beyond the item ID (session 5). Refill past 100: never seen (no overflow). |
| 3 | Looting limits and failures | Specialty bags take items when general bags are full, and are preferred when both have room; a partial stack is enough; money needs no slot; `MAIL_FAILED(itemID)` + error type 3. Sessions 3 and 5. |
| 4 | Take / Return from a timer | `TakeInboxItem` from timers works (several in a row). One `ReturnInboxItem` from a timer works; several in a row: not measured, so I2 ships one click per return. Sessions 3-5. |
| 5 | Open All ownership (gamepad, OnHide) | Hiding calls `SetOpeningAll(false)`; the button comes back on every mailbox open and on /reload. No gamepad available (owner): untestable. Our engine re-checks its own state each step instead of relying on the stock button staying inert. |
| 6 | Sending, splitting, secure transfer | One `SendMail` per send; the draft is still filled at its post-hook. Success 0.4-0.7 s after it (session 6; 4.3-99 s in sessions 2-3). A stranger's confirmation fires inside `SendMail`; a cancel fires nothing, and `SECURE_TRANSFER_CANCEL` fires on every close and reload. Splitting, timer send: open (see below). |
| 7 | Taint: row controls, picker, combat | No block from our row button (take), our row icons, or our picker followed by Blizzard's Send, **through the stranger confirmation too** (session 6). Combat: not measured, so our controls disable in combat. |
| 8 | Sender formats, secrets, read state | `GetMoney` was **not** secret (out of combat, in town). Players "First Surname"; AH "Horde Auction House" (faction-specific); six `AUCTION_*_MAIL_SUBJECT` templates (session 5). Item count nil without items; uncached items named "". |

## Session 6 findings (2026-10-15, build 70374, M2)

Run as ForeverProbe procedures (`/fp steps mail send|timing|capture|picker|names|release`), on two
accounts: the owner's alts "Kaleid Sumner" (account 12) and "Cowruzo Kashmere" (account 1), each
other's recipients. Strangers' names are left out here. The logs are `MailProbe.lua` and
`ForeverProbe.lua` (`steps.records`) of both accounts.

**Sends (item 6; `send`, `timing`, `picker`).** Every send went through Blizzard's Send button.
- **One `SendMail` call per send**, from the button's click. Its arguments are the recipient,
  subject and body (and `nil`, the reply ID).
- **The draft is still filled at the `SendMail` post-hook** and cleared when `MAIL_SEND_SUCCESS`
  arrives (`to=""`, no items): the post-hook is the capture point Sent needs. Money and COD
  appear only there: the button's `OnClick` sets them (`SetSendMailCOD(0)`, `SetSendMailMoney(0)`,
  then the amount), so a `PreClick` sees 0 (a 1-copper send and a 1-copper COD read correctly at
  the post-hook).
- **Nothing fires inside `SendMail`** for a send that needs no confirmation (10 of 10), and
  `MAIL_FAILED` never did either. Only the stranger confirmation does (below).
- **Results come fast:** `MAIL_SEND_SUCCESS` 0.43-0.68 s after `SendMail` (10 sends), then
  `MAIL_SUCCESS (nil)` in the same frame: `MAIL_SUCCESS` is not inbox-only. (Sessions 2-3 saw
  4.3 s, 15 s and 99 s; the server was slower then.)
- **Blizzard's Send button is disabled at the click** (`SendMailButtonMixin:OnClick`) and comes
  back on `MAIL_FAILED`, on `MAIL_SUCCESS` (which inbox actions fire too) and on any draft change
  (`MAIL_SEND_INFO_UPDATE` runs `SendMailFrame_Update`), MailFrame.lua:150-162, 1455. So an
  overlap through the stock UI is possible (a take, or an edit, while a send is pending), just
  unlikely at these speeds: the timing steps (close right after Send, a take while a send is
  pending, two sends fast) produced none, as each result came before the next action.
- **Sends with no result event at all:**
  - a one-word name: only `UI_ERROR_MESSAGE (457, "Please enter a full character name.")`, in the
    same frame as `SendMail`, after its post-hook;
  - a cancelled stranger confirmation: nothing.
- **The other faction:** `MAIL_FAILED (nil)` plus `UI_ERROR_MESSAGE (321, "Target is
  unfriendly.")`, 0.3 s after `SendMail`, not inside it; the Send button comes back on.
- **The other account's character** took mail like an alt: no confirmation, success in 0.6 s.
- **Another ruleset:** not measured (no character there); that step re-sent to the other faction.
- **A stranger:**
  - One stranger got **no** confirmation (sent at once). Blizzard's rule for who is a stranger
    isn't ours to guess: Sent records what was sent, whoever it went to.
  - When the dialog appears, `SECURE_TRANSFER_CONFIRM_SEND_MAIL` fires **inside** `SendMail`.
    `C_SecureTransfer.GetMailInfo` is **missing** to addons: its target and amount can't be read.
  - **Confirmed** (the `picker` run): no second `SendMail` (it goes through
    `C_SecureTransfer.SendMail`); `MAIL_SEND_SUCCESS` reached us 11.4 s later, when the owner
    clicked.
  - **Cancelled**: no event at all; the send never resolves.
- **`SECURE_TRANSFER_CANCEL` fires on every mailbox close and every reload/logout** (one to four
  times), with no dialog open. It never means "cancelled": Sent must not use it.

**Picker (item 7).** Our button's `SetText` into `SendMailNameEditBox`, then Blizzard's Send to a
stranger **through the confirmation**: sent, nothing blocked (the host's baseline logged no
`ADDON_ACTION_BLOCKED` / `_FORBIDDEN`). S1's gate is passed.

**Deletes and returns (Trash; `capture`).** Every call had a pre-call point (the letter's
button, the probe's row button):
- **The mail is still at its index in the post-hook** (5 of 5: two letter Deletes, one letter
  Return, two row-button Returns, the inbox size unchanged there).
- **The `MAIL_INBOX_UPDATE` that removes it follows 0.12-0.37 s later**, then `MAIL_SUCCESS`; each
  was confirmed by the plan's rule (its fingerprint one fewer and one mail fewer).
- So **Trash's primary capture rule holds**: capture at the post-hook, confirm on the next update.
- Not measured: an AH mail with items deleted through its confirmation popup (skipped).

**Names (S1; `names`).**
- **Guild members are "First Surname", no realm suffix**, none secret, in town and inside a
  party instance (156 members). `Ambiguate(name, "none")` leaves them unchanged.
- No WoW friends on the character: **friend name formats are not measured.**
- `UnitFullName("player")` is first name and surname, as the porting guide already says; Glass
  Mail's `API.PlayerFullName` uses `UnitName` and isn't affected. The realm is
  `"Classic Beta PvE"` (normalized `"ClassicBetaPvE"`).
- `C_GuildInfo.GuildRoster()` on a roster that's already loaded fired **no**
  `GUILD_ROSTER_UPDATE` within 30 s. The picker reads the roster when it opens, and refreshes on
  the event when it comes.

**The v0.1.0 checks (`release`).** Glass Mail's Open All took a mail's money and an item, and the
gold line was said when the mailbox closed (owner: yes). A row's Delete icon, then a check of the
console: nothing blocked.

**What this changes in the M2 plan:**
- **The overlap rule is too strict for real use.** A send with no result (a mistyped one-word
  name, a cancelled confirmation, a failure) is followed by the next send, which the plan counts as
  an overlap, and every later send of the session would stay unconfirmed. Session 6 shows outcomes
  in under a second, so a send still without a result at the next `SendMail` is almost always one
  that will never get one. The rule needs
  narrowing in the core PR's plan (reviewed with Codex): for example, a send with no result by the
  next `SendMail` is closed as unconfirmed (or dropped, after a same-frame client error) instead of
  poisoning the session.
- **`failed`** stays out: `MAIL_FAILED` never fired inside `SendMail`.
- **`SECURE_TRANSFER_CANCEL`** is dropped from the plan for good.
- **Trash:** the primary rule ships; the open-letter fallback isn't needed for these paths.
- **S1** may ship (the stranger confirmation after our `SetText` passed). Names: no suffix in the
  guild roster; other realms and friends still unmeasured, so the plan's suffix rule stays.

## Session 5 findings (2026-10-10, build 70338, M1)

**Answered without the probe** (the sibling addons' probes, the porting guide and the client
source were searched first):
- **The minimap mail icon** is `MinimapCluster.IndicatorFrame.MailFrame` (Forever loads the
  Mainline minimap: `Blizzard_Minimap.toc`, `[Family]` for camelot). It is shown or hidden on
  `UPDATE_PENDING_MAIL` from `HasNewMail()` alone (`Mainline/Minimap.lua:454-466`).
- **Bag contents** are `C_Container.GetContainerItemInfo` structs with `itemID` and `stackCount`
  (AltStable forever-api-notes; Apotheca: `stackCount` is readable in combat). Bags 0-4 plus the
  reagent bag 5 (`Enum.BagIndex`, porting guide).
- **Return or Delete is one rule in Blizzard's code:** the letter's button deletes when
  `InboxItemCanDelete(i)` and returns otherwise (`OpenMailDeleteMixin:Delete`, MailFrame.lua:1108).
  A returned mail still has `canReply = true` (measured below), so `canReply` alone does not mean
  "returnable"; use Blizzard's rule.
- Found nowhere, so probed: the AH subject strings (the API dump has no string constants, the UI
  source none), item family and max stack on this client. PrimalMailer is a TBC addon (Interface
  20504) and proves nothing here.

**AH subjects (item 8).** Six templates (`strings`):
`AUCTION_EXPIRED_MAIL_SUBJECT` "Auction expired: %s", `AUCTION_INVOICE_MAIL_SUBJECT` "Sale Pending: %s",
`AUCTION_OUTBID_MAIL_SUBJECT` "Outbid on %s" (no final period), `AUCTION_REMOVED_MAIL_SUBJECT`
"Auction canceled: %s", `AUCTION_SOLD_MAIL_SUBJECT` "Auction successful: %s",
`AUCTION_WON_MAIL_SUBJECT` "Auction won: %s". A real subject, "Auction canceled: Scroll of Spirit (3)",
matched `REMOVED`: the `%s` part carries the count suffix. That mail had **no invoice**
(`GetInboxInvoiceInfo` nil), so the subject templates are needed beside the invoice. No Postmaster
or system mail was available.

**Links (identity).** `GetInboxItemLink` gave a link for every attachment seen, cached or not
(no `link=nil` in this session). A link looks like
`|cnIQ1:|Hitem:2675::::::::16:1485:::::::::|h[Crawler Claw]|h|r`: it carries fields beyond the
item ID (`16:1485`, possibly the viewer's level, unverified). So a fingerprint is good for one
session on one character; anything saved (X1, N2) keys items by itemID, not link.

**Taking, step by step (item 3).** Mail 1: 1 copper, 2 Refreshing Spring Water (slot 1), 2 Tough
Jerky (slot 2).
- `TakeInboxMoney(1)`: the mail turned **read at the call**, then money 0 and `MAIL_SUCCESS` 0.13 s
  later.
- `TakeInboxItem(1, 1)`: slot 1 emptied and **the Jerky stayed in slot 2. Slots do not renumber.**
  Take by the slot numbers the mail has now.
- `TakeInboxItem(1, 1)` again, on the empty slot: **nothing at all**, no event and no failure.
  The engine must never dispatch on an empty slot; such an attempt would only end at the 5 s
  "uncertain" stop.
- The last take of a mail: `CLOSE_INBOX_ITEM`, the mail briefly listed with no items, then
  `MAIL_INBOX_UPDATE` without it.

**Fit (item 3).**
- **A partial stack is enough:** 10 Brilliant Smallfish (max stack 20, 3 held) were taken with
  **0** general free slots; `fit` said 17 room in partial stacks.
- **The specialty bag is preferred:** with 1 general slot and 10 quiver slots free, a Sharp Arrow
  went to the quiver (10 → 9 free; general still 1). So an item that fits a specialty bag never
  uses the general reserve while that bag has room.
- `C_Item.GetItemMaxStackSizeByID` and `C_Item.GetItemFamily` work by item ID (20 and 0 for food).

**New mail (X3).** **`HasNewMail()` turns false when the last unread mail is read**, and the minimap
icon hides with it (`UPDATE_PENDING_MAIL hasNewMail=false ... shown=false` the moment Crawler Claw
became read, again later for the next new mail). Opening the mailbox alone doesn't clear it.
Blizzard already hides the icon once everything is read, so X3 drops its minimap item.
`UPDATE_PENDING_MAIL` comes in pairs, about 0.25 s apart, again.

**Returns (item 4).** One more single return, from Blizzard's own button (`ReturnInboxItem(2)`):
again the inbox shrank before `MAIL_SUCCESS`. A returned mail showed `wasReturned = true` with
`canReply = true`.

**Sending (item 6).** `MAIL_SEND_SUCCESS` came **99 s** after `SendMail` this time (4.3 s and 15 s
before). A send can take minutes to confirm.

**Open All (item 5).** The stock button's `OnHide` (with `SetOpeningAll(false)`) also fired right
at most `MAIL_SHOW`s. Our Open All sets `SetOpeningAll(true)` only when its run starts, never at open.

**Not measured, and what M1 does instead** (owner, 2026-10-10: not possible on this account):
- **A unique item, a locked slot:** a failed take reports `MAIL_FAILED(itemID)` (session 3); Loot
  adds the item to the run's skip set whatever the reason. No special case.
- **Combat:** our row controls disable themselves on `PLAYER_REGEN_DISABLED` and a running
  operation stops; they come back on `PLAYER_REGEN_ENABLED`.
- **Several returns in a row:** I2 ships "Return next (n left)", one click per mail. `returnmany`
  can still upgrade it later, with 2-3 test mails from an alt.
- **Overflow past 100 mails:** never `total > loaded`, so v0.1.0 doesn't refill; Open All stops at
  the loaded window and says more mail waits.
- **Postmaster mail:** none came. The filter calls a mail "system" when it isn't AH and
  `canReply` is false, a reasoned rule, to be checked when one arrives.
- **Our row buttons inside InboxFrame** weren't clicked (`rows on` ran, the mailbox closed). Session
  3's UIParent button took an item with no block; PR 4's in-game check clicks the real ones.

```
strings: AUCTION_REMOVED_MAIL_SUBJECT = "Auction canceled: %s"
mail 2: sender="Horde Auction House" subject="Auction canceled: Scroll of Spirit (3)" ... reply=false
   icons package=134937 stationery=134939 textCreated=true AH template="AUCTION_REMOVED_MAIL_SUBJECT"
C TakeInboxItem(1, 1)
W 1: "Cowruzo Kashmere" "Refreshing Spring Water (2)" money=0 ... [2:|cnIQ1:|Hitem:117::...|h[Tough Jerky]|h|rx2]
C TakeInboxItem(1, 1)                        (no event follows)
fit 1 slot 1: id=6290 x10 maxStack=20 family=0 held=3 cached=true room in partial stacks=17 specialty free=0
bag 0: 20 slots, 1 free, family 0 / bag 4: 10 slots, 10 free, family 1
C TakeInboxItem(1, 1)                        (a Sharp Arrow)
bag 0: 20 slots, 1 free, family 0 / bag 4: 10 slots, 9 free, family 1
R UPDATE_PENDING_MAIL hasNewMail=false senders=nil, nil, nil minimap indicator shown=false
```

## Session 4 findings (2026-10-09)

**Batch actions (item 4).** **One `ReturnInboxItem` from a timer worked.** `returntimer 1`
returned a player's mail ("Kaleid Sumner", "Crawler Claw") 1 s after the key press, from a
`C_Timer` callback, with nothing blocked.
- **The order differs from a take:** the inbox shrank (1 mail to 0) **before** `MAIL_SUCCESS`, and
  there was no `CLOSE_INBOX_ITEM`. After a return, the indices have shifted by the time the success
  event arrives.
- A batch Return must find each mail again, by its fingerprint, after every inbox update and
  immediately before each `ReturnInboxItem`. It must never use an index remembered from before the
  last update. Otherwise the next return can send back the wrong mail.
- Several returns in a row were **not** measured. That happens during M1, on test mails, before
  I2's "Return selected" ships.

```
returntimer 1: sender="Kaleid Sumner" subject="Crawler Claw" - returning in 1 s, from a timer
C ReturnInboxItem(1)
I inbox loaded=0 total=0
R MAIL_SUCCESS (nil)
```

**Taint (item 7).** **The picker worked on a send that showed no confirmation.** Our own `@`
button (a `UIParent` child) called `SendMailNameEditBox:SetText("Cowruzo Kashmere")`. Blizzard's
Send then sent the mail normally, with nothing blocked.
- **Blizzard's secure-transfer confirmation is for strangers.** `Blizzard_SecureTransferUI.lua:298-304`
  shows `SEND_ITEMS_TO_STRANGER` / `SEND_MONEY_TO_STRANGER` when `SECURE_TRANSFER_CONFIRM_SEND_MAIL`
  fires. Our two sends (to "Cowruzo Test" and "Cowruzo Kashmere") showed none.
- **Still unmeasured:** whether a name set by our code, followed by a send that does need the
  confirmation (an item or gold to a stranger), still goes through the restricted
  `C_SecureTransfer.SendMail`. The S1 picker is only proven for recipients that need no
  confirmation until then. It must be measured before S1 ships (M2), with the `MenuUtil` menu S1
  will use.

**Sending (item 6).**
- **Send order:** `SEND_MAIL_COD_CHANGED` and `SEND_MAIL_MONEY_CHANGED` fire on the Send click,
  before `SendMail`. That comes from Blizzard's code, `SendMailButtonMixin:OnClick` in
  `MailFrame.lua:1251-1268`, which calls `SetSendMailCOD(0)` and `SetSendMailMoney(0)` before
  `SendMailFrame_SendMail()`. The log can't show it, because the probe's `C` lines are post-hooks
  logged after the call returns. The same two events fire again when the draft resets after success.
- **`MAIL_SEND_SUCCESS` came 4.3 s after `SendMail`** (`GetTime` 610146.39 to 610150.70). In
  session 3 it came about 15 s after, which is wall-clock only (16:51:02 to 16:51:17, 1 s
  resolution). A send queue (N1) must wait for it with a generous timeout. A mailbox close in
  the meantime means "unknown", not "failed".

```
610139.87 picker: recipient set to "Cowruzo Kashmere"; now press Send yourself
610146.39 R SEND_MAIL_COD_CHANGED ()
610146.39 R SEND_MAIL_MONEY_CHANGED ()
610146.39 C SendMail("Cowruzo Kashmere", "Commonplace Herb Seeds", "", nil)
610150.70 R SEND_MAIL_MONEY_CHANGED ()
610150.70 R SEND_MAIL_COD_CHANGED ()
610150.70 R MAIL_SEND_SUCCESS ()
610150.70 R MAIL_SUCCESS (nil)
```

## Session 7 findings (2026-11-13, build 70938, N1: filling a draft from the bags)

`/fp steps mail bank` (MailProbe session 7, first version), at a mailbox on the Send tab.

- **A whole stack attaches by code.** `C_Container.PickupContainerItem(bag, slot)` then
  `ClickSendMailItemButton(n)`: the stack is in the draft at once (`MAIL_SEND_INFO_UPDATE` fires
  inside the drop, twice), from a click, with the drop a frame later, and **from a timer** 1 s
  after the click (no key press behind it). Three stacks picked up and dropped in one frame all
  landed. Nothing was blocked.
- **Attachments stay in the bags**: the bag slot keeps its full count, locked, until the send
  succeeds (`ITEM_LOCK_CHANGED` for each slot just before `MAIL_SEND_SUCCESS`).
- **A split dropped on the draft attaches the whole source stack.**
  `SplitContainerItem(0, 3, 2)` on a stack of 10, then the drop: the draft held all 10
  (`2:1251x10`), and all 10 were sent. A split of 2 off a stack of 3 attached 3. The draft takes
  the bag slot, not the cursor's count. Splitting into an empty bag slot first is measured next
  (session 7b: `splitfree`, `attachplaced`).
- **A soulbound item is refused**: `UI_ERROR_MESSAGE (460, "You can't mail soulbound items.")`,
  the item stays on the cursor, the slot locked; `ClearCursor` puts it back, unlocked.
  `ContainerItemInfo.isBound` and `C_Item.IsBound` agreed on all 22 items (a Hearthstone, a quest
  item, a heirloom: bound; `C_Item.IsBoundToAccountUntilEquip` false everywhere).
- **Blizzard's subject fill**: an empty subject becomes the first attachment's name and count
  ("Windstone (5)"); each attachment shows its count (screenshot). **Gone on 70959**
  (2026-11-17): the fill moved under `C_Mail.IsCODEnabled()` and COD is disabled (the C.O.D.
  button's tooltip, owner's screenshot, 2026-11-18), so the subject stays empty. S2 (#59) fills it;
  reported as Stanzilla/WoWUIBugs#903. S2 checked in game on 70959 (owner, 2026-11-19): it works;
  `C_CurrencyInfo.GetCoinText(11200, ", ")` gave "1 Gold, 12 Silver" (a zero denomination left
  out, no colour codes), sent from the Send Money box (screenshot). **Back on 71091**
  (2026-11-24, read in `wow-ui-source`): the fill is outside the COD check again, only the COD
  button's enabling under it; S2's stand-in for it was removed (#61), keeping only the hand-over
  from our gold subject to the item title (#90).
- **Blizzard's right-click clear by code**, `ClickSendMailItemButton(n, true)`: the attachment
  leaves the draft at once, its bag slot unlocked.
- **A send to the player's own alt**: no confirmation dialog; `MAIL_SEND_SUCCESS` 0.22 s after
  `SendMail`; the draft is reset in the same frame; the bags update 0.26 s later
  (`BAG_UPDATE_DELAYED`), so a bag read in the success handler still shows the sent stacks.
- **Closing the mailbox empties the draft**: after a close and reopen, no attachment, the stack
  back in its slot, unlocked.
- Item classes as `GetItemInfoInstant` gives them: a herb 7.9, a trade good 7.11, potions 0.1,
  bandages 0.7, food 0.5 (ItemSubClass, build 70938).

### Session 7b (2026-11-13, the procedure's rev 4)

- **A split into an empty bag slot works, and that stack attaches alone.**
  `SplitContainerItem(0, 8, 2)` on a stack of 3, then `PickupContainerItem` on an empty slot of a
  general bag: the cursor empties at once, but **the bags change only when the server answers**:
  at once and a frame later the new slot is still empty and the source still x3, locked; about
  0.4 s later the source is x1, unlocked (`ITEM_LOCK_CHANGED`, `BAG_UPDATE_DELAYED` three times),
  and within about a second the new slot holds x2, unlocked. Then `attachplaced` attached exactly
  2 (`4:1205x2`), and the send carried 2. So a split is a step of its own, to wait out before
  attaching.
- **The same-frame split attaches the whole stack again**: "split 2" of a 17 and of a 20 attached
  17 and 20 (confirming session 7).
- **A split put straight back**: `ClearCursor` right after `SplitContainerItem`; the stack is
  whole (x5) and unlocked at once.
- **A close during a delayed attach**: the timer, due 3 s after the click, found the mailbox closed
  and stopped; nothing moved (the source x1, unlocked; the cursor empty; the draft empty after the
  close).
- **A send to Karuzo Macphisto** (one of the owner's characters): no confirmation dialog;
  `MAIL_SEND_SUCCESS` 0.55 s after `SendMail`. The secure-transfer path with a code-filled draft
  stays unmeasured; session 6's picker step measured `SetText` before a confirmed send to a
  stranger.
- `isBound` again agreed with `C_Item.IsBound` on all 30 items, among them a bound Enchanting item
  (7.12), so a category rule meets bound items too.

## Session 8 findings (2026-12-06, build 71309, #82: Glass Mail's memory)

`/fp steps mail memory`, on one of the owner's Horde characters (not the bank), with 87 addons
loaded. Each reading is `UpdateAddOnMemoryUsage()` then `GetAddOnMemoryUsage`, as is and after
`collectgarbage("collect")`; a sampler logged it every 10 s, with how often the events fired that
the bank button refreshed on.

**Before: v1.1.1 (run #921).**
- **Away from the mailbox, Glass Mail grew 8.8 MB a minute and held 0.9 MB**: 893 KB after the
  `/reload` collected, 27 MB 3 minutes later (44 MB at its peak, 110 s in), 925 KB after a full
  collection. It was churn, nothing retained: the 70 MB seen in Glass Panel was garbage not yet
  collected.
- **The cause: Bank.lua's button refreshed on every one of its events, everywhere.** In those 3
  minutes `ITEM_DATA_LOAD_RESULT` fired 1015 times, `ITEM_LOCK_CHANGED` 540, `CURSOR_CHANGED` 124,
  `BAG_UPDATE_DELAYED` 14 (`MAIL_SEND_INFO_UPDATE` 0). One `BankUI.State()` (bank set, nothing to
  send) allocated **57 KB** under Glass Mail and 13 KB under AltStable (`GetCharacters`' copies),
  in 0.89 ms. 1693 events x 57 KB = 96 MB, the growth seen.
- **At the mailbox, about 7 MB a minute on the Send tab**: the button's 0.5 s recheck read the
  whole state each time (2 x 57 KB a second). 12 MB in the 70 s visit; 929 KB held after.
- Memory is charged to the addon whose code allocates: AltStable's copies count under AltStable,
  even when Glass Mail calls `GetCharacters`.

**The fix (#82):** the button refreshes only while it is visible, and once on its `OnShow`; its
recheck reads the state only when a box of the draft (subject, letter, money, C.O.D.) changed.

**After: the fix's dev build (run #924).**
- **Away from the mailbox, Glass Mail stayed at 929 KB** (10 KB a minute; the check passed)
  through 1903 `ITEM_DATA_LOAD_RESULT`, 14 `CURSOR_CHANGED` and 1 `BAG_UPDATE_DELAYED`.
- **At the mailbox, about 0.7 MB for the whole visit** (inbox, then the Send tab for 30 s), against
  12 MB before. The run's 2 MB figure includes the probe's own 20 state reads (1.1 MB, its step 5).
  932 KB held after.
- One state read still costs 57 KB (unchanged); it now runs only on the Send tab, when something
  changed.
- AltStable's own figure swung between 3 and 35 MB in the same minutes with nothing of ours calling
  it: its own churn, AltStable's business.

## Still open, and when it gets measured

M0 and session 5 measured what M1 depends on, session 6 what M2 does. These items stay open; each feature that needs one
ships with a safe fallback until it is measured:

| Item | Open question | Measure in | Blocks |
|---|---|---|---|
| 2 | `CanCheckInbox` refill past the loaded window (needs over 100 mails) | when available | I1 refill (not in v0.1.0) |
| 2 | Index shifts when mail arrives during a run; an inbox update while a confirmation is open | when it happens (`watch on`) | nothing: Ops finds every target again from a fresh scan before each call, and acts only on one exact match |
| 3 | Skipped mail (COD, failed items) filling the loaded window | with over 100 mails | nothing in v0.1.0: without refill, Open All stops at the loaded window anyway |
| 3 | The `keepFree` boundary itself (general slots only, specialty bags first) | PR 3's in-game check | I1 `keepFree`: counts family-0 free slots, as Blizzard's total does (session 1) |
| 3 | The reagent bag (`Enum.BagIndex.ReagentBag` = 5): its family, and whether mail loot goes there | when one is carried | nothing: Open All counts bags 0-4 only, so it may stop early, never overfill |
| 4 | Several `ReturnInboxItem` in a row (`returnmany`) | when convenient | I2 batch Return (v0.1.0: one click each) |
| 7 | Our controls in combat | when convenient | nothing: they disable in combat |
| 8 | Postmaster mail and other system senders; senders on a localized client | when one arrives | I1 filter (a reasoned rule until then) |
| 3 | Taking gold from a stranger's mail: `SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY` and its dialog (70425+), `MAIL_OPEN_ALL_CANCELED` | #66, a MailProbe session | I1 / a selection's Open on a stranger's gold: the run stops as uncertain after 5 s unless the dialog is accepted in time |
| 3 | Auction sale mail after its gold is taken: removed or kept, and when; whether `C_Mail.IsCommandPending` can stay true (#94) | the owner's Open All on several sales of one item, `/gmail debug on` | nothing: Ops confirms a take either way, and bounds the wait |
| 2 | Whether `daysLeft` counts down live while the mailbox is open, or only when the inbox is refreshed (#95) | `/dump (select(7, GetInboxHeaderInfo(1)))` twice, 30 s apart | nothing: `Core/Picks.lua` takes both. If it is refreshed only, a click just after a refresh may need repeating, and a twin expiring within minutes during a Return could pass its tick on |
| 6 | Postage failure; bind/refund prompts; a send to another ruleset | when convenient | nothing: Sent records what `SendMail` was called with, and its result if one comes |
| 8 | Friends' name formats; names from another realm | when a friend or another realm is at hand | S1 keeps a realm suffix in its keys and offers no other-realm character |
| Trash | An AH mail with items deleted through its confirmation popup (no pre-call point) | when convenient | nothing: the post-hook still sees the mail when no update came that frame |
| 6 | A code-filled draft through the secure-transfer confirmation (a stranger or another account's character) | when convenient | nothing: Blizzard's Send and dialog do the sending; session 6 measured `SetText` before a confirmed send |
| 5 | Open All from a gamepad | never (no gamepad) | none: our engine checks its own state at every step |

## Session 3 findings (2026-10-09, same inbox)

**Looting (item 3).**
- **A specialty bag takes its items when the general bags are full.** `take 5` (a Sharp Arrow)
  succeeded with 0 general free slots: the arrow went into bag 4 (family 1). Blizzard's free-slot
  total said 0, so I1 must not stop on that total alone. It should try an item when some bag that
  fits it has room.
- **A failed take:** `MAIL_FAILED (itemID)` (1181) plus `UI_ERROR_MESSAGE (3, "Inventory is
  full.")`. `MAIL_FAILED` is the failure signal. The `UI_ERROR_MESSAGE` only gives
  the reason: type 3 is "inventory full", the only reason measured so far. Never match its text.
- **Taking money needs no bag slot:** `TakeInboxMoney` with 0 free slots succeeded.
- **`MAIL_SUCCESS` carries no itemID** (nil) even for an item take. Success has to be checked from
  the inbox, not from the event.
- **An emptied mail with items is removed:** the last take fires `CLOSE_INBOX_ITEM (index)`,
  `MAIL_SUCCESS` twice, and `MAIL_INBOX_UPDATE` with one mail fewer. The indices shift down.
- **A money-only mail stays after its money is taken** (mail 3, `money=0 items=nil`). There was no
  `CLOSE_INBOX_ITEM`. It still has to be deleted by hand, so Open All leaves such mails behind,
  as Blizzard's does.

**Batch actions (item 4, half).** **`TakeInboxItem` works from a timer.** `taketimer 2` took
slot 3 from the key press, then slots 2 and 1 from `C_Timer` callbacks 0.3-0.5 s apart; all
three succeeded with no block. So looting needs no click per item. `ReturnInboxItem` from a timer
is still unmeasured.

**Read state (item 8).**
- **`GetInboxText` marks a mail read immediately** (`readtest 2`: false before, true right after).
  The X1 snapshot must never call it on an unread mail.
- Mail 1 also turned read after its *failed* take. A take attempt seems to mark mail read even
  when it fails.

**Identity (item 2).** `dupes` found mails 4 and 5 identical, as expected.

**Open All (item 5).** Hidden with `hidestock`, the stock button stays hidden while the mailbox
stays open. **Reopening the mailbox shows it again** (it was visible, and hid itself again, at
the next `hidestock`), and so does `/reload`. Our Open All must hide it on every open.

**Taint (item 7, partial).** **Our own row button** (a UIParent child at HIGH strata, anchored
to `MailItem3`) took that mail's item with `TakeInboxItem`. There was no `ADDON_ACTION_BLOCKED`.

**Sending (item 6, partial).**
- A send from Blizzard's Send button (an item to an own character) logged
  `SendMail("Cowruzo Test", "Coarse Stone", "", nil)`, the fourth argument nil.
- `MAIL_SEND_SUCCESS` and `MAIL_SUCCESS` came **15 s later**.
- **No `SECURE_TRANSFER_CONFIRM_SEND_MAIL` fired.**
- `SEND_MAIL_MONEY_CHANGED` / `SEND_MAIL_COD_CHANGED` fire when the draft resets.

(The gamepad path can't be tested: no gamepad.)

## Session 2 findings (2026-10-09, 5 mails, bags 0-3 full)

**Lifecycle (item 1).**
- **`MAIL_CLOSED` never fired**, in about 10 open/close cycles and a logout at the mailbox. The
  close signal is `PLAYER_INTERACTION_MANAGER_FRAME_HIDE` with type 17.
- **Open:** `MAIL_SHOW` and `PLAYER_INTERACTION_MANAGER_FRAME_SHOW (17)` fire in the same frame, in
  that order. `MAIL_INBOX_UPDATE` follows 0.15-0.3 s later.
- **Close:** in the same frame, Blizzard hides `OpenAllMail` (its `OnHide` calls
  `C_Mail.SetOpeningAll(false)`), then `SECURE_TRANSFER_CANCEL`, then
  `PLAYER_INTERACTION_MANAGER_FRAME_HIDE (17)`.
- **Logout at the mailbox:** `SECURE_TRANSFER_CANCEL` fired 4 times and the HIDE twice, then
  `PLAYER_LEAVING_WORLD`. Handlers must be idempotent.
- `UPDATE_PENDING_MAIL` comes in pairs, about 0.3 s apart, when mail arrives.

**Open All ownership (item 5, partial).** `OpenAllMail:Hide()` from our code calls
`C_Mail.SetOpeningAll(false)` at once (`/mailprobe hidestock`). So an Open All of our own must
hide the stock button *before* it calls `SetOpeningAll(true)`. Every mailbox close also clears
it. The gamepad path has not been tried.

**Data (item 8).**
- **Senders:**
  - Players come with their surname: `"Cowruzo Kashmere"`.
  - The auction house is **faction-specific**: `"Horde Auction House"`. Never match on a sender
    string; classify by the subject templates (`AUCTION_*_MAIL_SUBJECT`) and invoice info.
  - AH mail has `canReply = false`; player mail `true`.
- **`itemCount` is `nil`, not 0, for mail without items** (mail 3: money only).
- **`firstItemLink` is set only for single-item mail.** It was nil for a 3-item mail.
- **Items not in the cache come back as `""` with quality `nil`, not as nil**, from `GetInboxItem`
  (IDs 268415 and 2672). The itemID and count are still right. Test for an attachment by
  itemID, never by name, and refresh names on `GET_ITEM_INFO_RECEIVED`.
- Forever has item IDs far above the Vanilla range (268415).
- `daysLeft` is fractional (29.9997). AH mail starts at 30 days, player mail at 31.

**Inbox identity (item 2, partial).** Mails 4 and 5 are identical in every field the API gives
(same sender, subject, item and count). Only `daysLeft` differs, by 0.0002 days (about 20 s, the
time between the two sends), and that drifts as both age. This confirms there is no stable mail
ID: when two mails look identical, a remembered selection must not pick one.

**Still to run:** `money`, `take`, `readtest`, `taketimer`, `dupes` on a real inbox, the gamepad,
`rows`, `picker`, the send tests.

## Session 1 findings (2026-10-09)

- **`Enum.PlayerInteractionType.MailInfo` = 17.**
- **`UnitName("player")` returned the name split**: `"Kaleid", "Sumner"`. This is the split shape
  `API.PlayerFullName` already joins (AltStable #56). The mail address is "Kaleid Sumner".
- **`C_Container.CalculateTotalNumberOfFreeBagSlots()` counts only general-purpose bags.** It
  returned 0 while bag 4 (family 1, a specialty bag) had 8 free slots. Bags 0-3 (family 0) were
  full. Blizzard's Open All stops on this same total, so "keep N slots free" (I1) must count
  family-0 slots the same way, and items that fit a specialty bag need their own check.

```
state: loaded=0 total=0 canCheck=true wait=0 pending=false
state: hasNewMail=false latest senders=nil, nil, nil
state: freeSlots=0 money secret=false UnitName="Kaleid", "Sumner"
state: mail frame shown=true MailInfo type=17
I inbox loaded=0 total=0
bag 0: 20 slots, 0 free, family 0
bag 1: 6 slots, 0 free, family 0
bag 2: 6 slots, 0 free, family 0
bag 3: 6 slots, 0 free, family 0
bag 4: 10 slots, 8 free, family 1
bags: total free 0
```
