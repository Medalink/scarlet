# Scarlet

Scarlet is a WoW Forever addon that records what your character does, with a timestamp on every line, and keeps
it on your PC. The one thing it sends, unless you turn on more, is the loot window of a corpse or object you open while
grouped, to that group only, so every member's Scarlet knows what dropped. A switch on the Settings page turns that off.
Two more switches, both off, add run tokens, feat unlocks, best times and run totals for your group, and feat unlocks
and best times for your guild.

## What it records

- **Travel:** the path you walk, ride, swim and fly on each map, flight paths, hearthstones, summons and other teleports, zones and
  subzones, the places you discover.
- **Combat:** kills and who got them, deaths with the last three hits and the killing blow, time in combat, crowd
  control taken, damage and healing meters, boss encounters, where in an instance each kill happened, duels and PvP kills.
- **Progress:** experience by source (kills, quests, exploring) and level, levels and time per level, quests from
  accept to turn-in, reputation, skills, talents, achievements and Legacy points.
- **Items and gold:** loot by corpse and by roll, what party members looted, gear changes and the worn gear with its tooltips, crafting, vendor and
  auction house sales, mail, trades, repairs, and every copper earned and spent.
- **People:** groups and how long you played with each person, the players you meet, guild and friends counts.
- **The world:** creatures you see with their level and type, vendor stock, trainer lists, item facts.

- **Other addons:** a gathering node GatherMate2 adds, fish The Fishing Log and Forever Fishing record, the Polestar
  guide and step you are on, Profession Shopping List's tracked recipes, Attune steps, AutoLayer requests. These go
  in their own table, `ScarletAddonsDB`, apart from the main recording, each behind a toggle on the Addons page
  (on by default). Their codes are in [docs/ADDONS.md](docs/ADDONS.md).

- **Scarlet's own errors:** when Scarlet itself fails or the game blocks one of its calls, an `ER` line keeps where in
  Scarlet it happened and the error text, never local values or other addons' errors. The app uploads them in their
  own Errors group so they can be fixed; no page or API shows them to anyone but the site's admin.

Every line code and its fields are in [docs/FORMAT.md](docs/FORMAT.md). Chat text, mail bodies, notes and
account names are never recorded.

## What it shares with your group

When you loot a creature or an object in a group, Scarlet sends the other members' Scarlet what the loot window
held: which creature or object, the items with their quantities, and coin. Their Scarlet records it as an `LW`
line, and the app's drop rates then count the corpses the whole group opened, not only yours. On recordings from
before this, a grouped character had a loot window for 255 of 531 kills.

Kill and loot lines (`K`, `LO` and `LW`) end with a corpse key: 10 hex digits hashed from the GUID of the creature or
object, the same on every client, so a corpse several members saw is counted once. The GUID itself is never stored. Because the key is the same for everyone,
the site can tell that two uploaded characters saw the same corpse, even with the Social group off.
An `ON` line records the name of an object you loot, read from the game's tooltip. The desktop app uploads `LW` lines
with the rest of the Loot group, with each sender's name replaced by a pseudonym, when you turn uploading on.

It goes through the game's addon channel to your party or raid only, and waits for the end of combat, because the
client refuses addon messages in combat. No name, position, chat or other line is sent. "Share with Scarlet users"
on the Settings page set to Off turns sending and receiving off. The message and its limits are in
[docs/FORMAT.md](docs/FORMAT.md), "What is sent to your group".

"Share with Scarlet users" set to "Loot, runs, feats" adds more; it stays at "Loot sources" until you change it. Then, in a
dungeon or raid with a group, your Scarlet and the others agree on one run token, so the website can join the uploads of
one run. It also sends the Legendary and Scarlet feats you unlock and your best clear times to the group, and your
loot coin, interrupts and dispels for the run when you leave. You get the same from the others as one chat line each,
held while you fight, and a short recap of the run 10 seconds after you leave. Nothing from other players is recorded
but the run token. "Plus guild feats" sends the feats and best times to your guild too. All of it stops while the
recording is paused.

## The capture map

[docs/api-map.html](docs/api-map.html) lists every API the WoW Forever client documents, grouped by domain, and
whether Scarlet records it. Every documented data point in a game domain (an event, or a function that reads state
or returns a value) is either recorded or listed with the reason it is left out, whether or not the client's own UI
calls it. The globals the client's UI calls that the docs omit are in their own "Undocumented" domain and follow
the same rule. "Live" is a column that marks the APIs the client's UI calls; it does not change what needs a reason.
[tools/COVERAGE.md](tools/COVERAGE.md) explains how the map is built and grown.

## In game

`/scarlet` opens the window. The rail groups the pages: Play (Session, Feats, Dungeons), Character (Character, Stats),
Account (Characters, Items) and System (Settings). Character has the tabs Overview (this week, closest feats,
level estimates), Class (class and spec feats) and Levelling (your current level so far, who you played with,
where you died). Characters has the tabs Characters, Estimates and Imported, and Items searches every
character's bags and bank. `/scarlet character class` and `/scarlet characters imported` open a page on a tab.
A minimap icon shows that it is recording.

`/scarlet pin` pins the moment: where you stand, your health and your target's. Text after it is kept as a note of up
to 80 bytes, as in `/scarlet pin first Fire Ruby`. A macro with that line on a key makes a pin key. With "Take
screenshots at key moments" on, a pin also takes a screenshot. The desktop app shows pins and their screenshots.

Escape or a right-click hides any card Scarlet shows: the login card, feat toasts and nudges, and the session chip
and logout card. A left-click hides the login card, a nudge and the logout card, and opens the page behind a feat
toast or the session chip. The logout card also has a close mark and goes away when you cancel the logout.

### Loot HUD

The Loot HUD is off until you turn on Show Loot HUD on its page. While it is on and you herb, mine, skin, fish or disenchant, outlined text with no background appears around your character, in
three parts:

- **Left:** zone and subzone, items gathered and nodes opened this session, your lifetime count, what the session's
  items are worth in your bags, time and gold per hour, and your skill in that profession while it is below its cap.
- **Right:** the 7 items gathered most recently, each with its profession's icon, the item's icon, its name and the
  price of one. Older items are summed up in a "+13 more items" line.
- **Below:** the last item gathered, the best one this session (green quality or better), and End Session.

Prices come from Auctionator, then TradeSkillMaster, then the auction prices Scarlet has seen, then the vendor price.
A session survives `/reload` and logging out, and a new one starts after 30 minutes without a gather. The HUD fades
8 seconds after the last gather. Left clicks pass through it to the world; a right-click hides it.

The Loot HUD tab in Scarlet's Settings page has a preview and four tabs: General (on or off, hide after 0 to 60 seconds,
where 0 never hides, and Reset session), Text (size, outline, shadow), Layout (straight, or an arc that bends each side
around your character, and Reset layout) and Professions. While the page is open the HUD is on screen with outlines:
drag a part to move it, Shift-drag to scale all three. `/scarlet gather` does the same from chat, `/scarlet gather
reset` puts the layout back, and `/scarlet gather clear` ends the session.

### Farm mode

Farm mode is off until `/scarlet farm` or "Show the farm HUD" on the Settings page turns it on. It shows one small pill
you can drag: gold an hour since the run started (coin looted plus the value of the items you loot and gather, from the
website's prices when the companion app has written them), the total and the time, your kills and gathers, and a streak
when you kill or gather again within 60 seconds of the last one. Items with no price are counted as "unpriced", not as
0. Reset on the pill restarts the run, like `/scarlet farm reset`; x turns farm mode off.

`/scarlet farm watch` followed by an item link or an item ID pins one item (shift-click the item into the chat box after
`watch`). The pill then shows the kills since it last dropped, the longest dry run and the chance you should have seen it
by now, `1 - (1 - p)^kills`. p is the drops over corpses looted that your own lines record for the creature you killed;
a creature with no record adds nothing and says "rate unknown". `/scarlet farm watch` alone clears it.

### Full bags

When your bags are full or have 2 slots free, a small chip appears beside the recording icon ("Bags are full"). It waits
for the end of combat, boss fights and cinematics, shows once, and shows again after you have had 5 slots free or when an
item does not fit. Click it, or type `/scarlet bags`, for a list of what is in your bags, worth least first. Each row
has the item, how many, the vendor price and the market price of one, and a tag:

- **vendor:** a vendor pays at least the market price, the item is grey, or the website records
  no sales of it. An item with no sales figure is never tagged vendor on that account.
- **auction:** a market price at least 1.5 times the vendor price, 1 or more sales a day, and not soulbound.
- **keep:** a reagent of a recipe the website lists, an item ID above 270000, a quest item, or soulbound gear with no
  value. Keep rows come last.

An item with no known price has no tag. The list never sells, deletes or moves anything. At a mailbox or the auction
house the same list appears as "Worth auctioning in your bags", with only the auction-tagged items, worth most first. Market
prices are the companion app's, or auction prices Scarlet saw, and the list names the price source's credit when
the app wrote one. "Offer to sort full bags" on the Settings page turns the chip and the list off.

### XP bar

The XP bar is off until you turn on Show XP bar on its Settings tab. While you can still gain XP it shows a bar at
the top of the screen with your level, your XP and how much is left, XP an hour, the time to the next level, the next
multiple of 10 and the level cap, and the rested XP you have. XP waiting in quests you have completed but not
turned in shows in orange, on the bar after your XP and as a number on the bottom line. The lighter end of the fill is your last 10 gains,
and each new gain lights up there with its amount. Click it (or hover over it, if you set Open details on to
Hover) for the details: XP an hour over 5, 15 and 60 minutes, this session, this level and every level Scarlet has
recorded, a chart of the last hour, where the session's XP came from, and the levels and sessions so far. Times use
the pace you pick: the last 15 minutes, the last hour or the session. A rate shows once 30 seconds of play are
behind it. Drag the bar to move it; the position is saved.

The XP bar tab has a preview and four tabs: General (show, lock position, open details on click or hover, pace),
Text (font, size, outline, shadow), Layout (width, bar height, scale, background opacity, ticks) and Lines (the pace line and
the session line under the bar). Below them, Show on screen puts the bar on screen with an outline, even when it is off, until you press Done
or leave the tab, and Reset position puts it back at the top. `/scarlet xp` turns the bar on or off, `/scarlet xp lock` locks or
unlocks it and `/scarlet xp reset` does the same as Reset position.

## On the world map

Scarlet draws one thing on the world map: the trail this character walked in the last 20 minutes, in red, with
older segments fading out. Flights, deaths, gathering, quests, areas and camps stay in the recording and show in the
desktop app, not on the in-game map.

With the OpenMap addon installed (its code is MIT; its map art is Blizzard's), Scarlet adds a "Trail walked" switch
under "Scarlet" in OpenMap's menu (the Show tab), on by default, and draws the trail on OpenMap's stitched map above
its art. Scarlet uses only OpenMap's public `OpenMapAPI` and needs a version with API major 1, version 2 or later;
OpenMap is an optional dependency and Scarlet works without it.

Without OpenMap, or while it shows the game's own map, the trail is drawn on the game's world map for the map being
shown (a continent shows the trail in its zones). A small "Scarlet" switch in the top left of the map turns it on,
off by default.

The trail is read from the same path lines in SavedVariables that the companion reads: nothing extra is recorded,
and nothing is drawn or read until the map is open with the trail on. The history is decoded a few milliseconds per
frame and kept in memory only. The switches are saved as `ScarletDB.opt.map`. "Draw on the world map" on the
Settings page of Scarlet's window turns the trail off and back on without changing the other switches.

## Install

Copy `addon/Scarlet` into `World of Warcraft\_forever_\Interface\AddOns\`. Recordings are saved with your
SavedVariables at each logout and `/reload`.

Listing text, logos and screenshots for CurseForge and Wago are in [listing/](listing/README.md); `.pkgmeta` packages `addon/Scarlet` as `Scarlet`.

The desktop app that turns recordings into an overview, timeline, maps and charts is
[scarlet-app](https://github.com/Medalink/scarlet-app).

## License

GPL-3.0. See `LICENSE`.
