# Scarlet data format, version 1

The addon writes events into compressed chunks in SavedVariables. The
companion reads them, writes a readable `.txt`, and packs a small payload for
upload. Both sides follow this file. Change it before changing either side.

## SavedVariables

File: `<WoW>/_forever_/WTF/Account/<account>/SavedVariables/Scarlet.lua`.
There can be several account folders; read every one. WoW rewrites this file
only on `/reload`, logout, or disconnect.

```lua
ScarletDB = {
  ["v"] = 1,                    -- format version
  ["seq"] = 42,                 -- last chunk number issued in this file
  ["chunks"] = {                -- oldest first
    {
      ["q"] = 41,               -- chunk number, unique and increasing per file
      ["c"] = "Name-Surname",   -- the player's own character (Forever has no realms)
      ["s"] = 1763600000,       -- session id: epoch seconds when the session began
      ["t"] = 1763600123,       -- epoch seconds at the chunk's time base
      ["n"] = 512,              -- number of lines
      ["e"] = "d64",            -- encoding, see below
      ["z"] = "...",            -- payload
      ["r"] = 1,                -- present when the chunk was recovered from a saved buffer
    },
  },
  ["buf"] = { "...", ... },     -- lines not yet sealed into a chunk
  ["bufT"] = 1763600123,        -- time base of buf; bufC and bufS hold its character and session
  ["gaps"] = { { from = 3, to = 9, at = 1763600999 } },  -- chunk numbers dropped for space
  ["chars"] = { ... },          -- lifetime counters for the in-game window, by character; chars[key].guid is that character's player GUID (Player-6794-003BE8DF), held by one key at a time, and a renamed character's table moves to its new key with its chunks' c; chars[key].was lists the keys that table held before, oldest first, appended on each move without duplicates and never holding the key itself (a character renamed back drops it); the companion reads only guid and was; chars[key].dg[instanceMapID] is the character's record of one dungeon or raid for the Dungeons page (runs, seconds inside, fastest full run, bosses, creatures, loot, deaths, the last 8 runs), kept up to 80 instances and ignored by the companion
  ["resume"] = { ... },         -- the live session the last logout left for a /reload to carry on, deleted when the next load reads it; the companion ignores it
  ["opt"] = { ... },            -- settings; the companion ignores it
  ["prices"] = { [2447] = 85 }, -- last auction unit price in copper per item ID (at most 2000), for the Loot HUD; the companion ignores it
}
```

Encodings:

- `d64`: `C_EncodingUtil.CompressString(text, Enum.CompressionMethod.Deflate)`
  then `EncodeBase64` (RFC 4648 standard alphabet, padded). Decoders try raw
  DEFLATE first and fall back to zlib.
- `txt`: the text itself, used when compression failed.

The addon drops the oldest chunks once the file passes its size budget (8 MB
of payload; it warns in chat at 6 MB), so the companion must keep its own
record of which chunks it has exported. The key is the SavedVariables file
path plus `q`. Each drop is recorded in `gaps`; a drop that starts at the chunk
after the last entry's `to` extends that entry (`to` and `at` move) instead of
adding one, so a full store keeps one entry however many saves it drops on.

Lines not yet in a chunk live in `buf`, inside SavedVariables, so a reload,
logout or disconnect saves them whichever addon's logout handler runs last.
At the next load the addon seals a leftover `buf` into a chunk with `r = 1`,
using `bufT`, `bufC` and `bufS`, before writing anything new. A client crash
writes no SavedVariables at all; lines since the last save are then lost.

## Chunk text

Lines are separated by `\n`. Fields are separated by `\t`. No field contains
a tab or newline; the addon strips them.

```
<dt>\t<code>\t<field>\t<field>...
```

`dt` is the time since the previous line in centiseconds, as a decimal
integer. For the first line it counts from the chunk's time base `t`. A
line's absolute time is `t + (sum of dt up to and including that line) / 100`.

A field the client marked secret is written as `?`. Missing values are empty.

## Codes

| Code | Fields | Meaning |
| --- | --- | --- |
| `S` | build, classFile, raceFile, level, faction, addonVersion, serverID, serverName, region, toc, xp, xpMax, money, levelCap | Session started (login or reload). region is the client's region id, toc its interface number, xp and xpMax the experience bar at login (empty when the client hides them, and at the level cap or with experience turned off, where the addon reads no bar), money the copper you carry (`GetMoney`), levelCap the max level the client reports for the character (`GameRulesUtil.GetEffectiveMaxLevelForPlayer`, else the lower of `GetMaxLevelForPlayerExpansion` and `GetMaxPlayerLevel`; empty when the client does not say). serverID and serverName are the client's realm ID and name; Forever has no realms and reports `0` and empty. Lines from before 2026-11-20 14:00 end at addonVersion or have one empty field after it; lines from before money was added end at xpMax; lines from before levelCap was added end at money |
| `ES` | | Session ended (logout or reload) |
| `Z` | uiMapID, instanceMapID, instanceType, difficultyID, zone, subzone | Area changed. instanceType is `none`, `party`, `raid`, `pvp`, `arena` or `scenario`. The first `Z` inside an instance is written while it loads: zone can still be the zone outside (`Searing Gorge` for Blackrock Depths) and difficultyID 0, and the next line can name a part of it. Name an instance by the zone most of its lines carry, not by the first. The first `Z` after leaving can still carry the instance's zone |
| `P` | uiMapID, x, y, facing | Path point while moving. x and y are map coordinates times 10000, as integers. facing is the way you face as one of 16 directions (0 is north, counting counter-clockwise like the client's radians), empty when the client gives none. Older lines have no facing |
| `SZ` | uiMapID, subzone, x, y | The first time this character entered a subzone, one line per subzone per character (the set is kept in the character's SavedVariables up to 2000 subzones; past that a subzone is written once a session). subzone is the name from `GetSubZoneText`, the same one the `Z` line carries; x and y are where the player stood on the map, map coordinates times 10000 as in `P` |
| `W` | mode, yards, seconds, jumps, jumpAt, peakSpeed, fallSecs, falls, snaredSecs, stealthSecs, submergedSecs, indoorSecs | A stretch of movement ended. jumpAt is the seconds from the start of the stretch to each jump, comma-separated, at most 20. peakSpeed is the fastest yards per second the client reported during the stretch (empty when it never moved). fallSecs is the seconds spent falling and falls how many separate falls began; snaredSecs is the seconds on foot in combat under 6.8 yd/s (slower than a run; backpedalling and walking in combat count too); stealthSecs, submergedSecs and indoorSecs are the seconds stealthed, under water and indoors. Each of those is empty when 0. Lines before these fields existed stop at jumpAt. mode: `f` running, `w` walking (on foot under 4 yd/s), `m` mounted or a form that moves like one (druid Travel Form, shaman Ghost Wolf; the client's IsMounted is false for them), `s` swimming, `a` flying |
| `T` | 1, uiMapID, x, y | Flight path started |
| `T` | 0, uiMapID, x, y, seconds | Flight path ended |
| `C` | spellID, castSeconds | You cast a spell (succeeded). castSeconds is empty for instant casts |
| `CH` | spellID, seconds | A channel you started ended (fishing, some crafts) |
| `CI` | spellID, seconds | Your cast was interrupted |
| `SN` | spellID, name | Spell name, written once per session the first time the spell appears. A spell a session uses and never names gets its `SN` from the companion at upload, with the name the client's `DBCache.bin` holds |
| `IN` | itemID, name | Item name, written once per session the first time the item appears. An item a session uses and never names gets its `IN` from the companion at upload, with the name the client's `DBCache.bin` holds |
| `K` | npcID, by, key | A mob died to your group. by: `1` you or your pet, `0` a party member, `2` a mob you or your pet had on its threat list died without the client reporting the killing blow (pet, DoT or other). key is the corpse key of the creature (see "Corpse key"), empty for a player. Lines before 2026-11-22 have no key |
| `KP` | npcID, instanceMapID, x, y, z | Where a creature died inside an instance, right after its `K` line. instanceMapID is the last `Z`'s. x, y and z are world yards times 10, rounded to integers; z is empty when there is no height. A `K` line has one `KP` at most, and the companion is its only writer: it reads the place from the game's combat log file, which holds it only with advanced combat logging on (`LG`), and writes it to a `K` inside an instance (the last `Z` has an instanceType other than `none`) when the log holds the death of a creature with that instanceMapID in its GUID within 5 seconds of the `K`, nearest first, each death used once. Inside an instance the Forever client hides the creature, so the `K` there is `K ? ?` and any creature's death matches it; a `K` that names its npcID takes only a death of that npcID. The line's npcID is the one in the log's GUID, so the `KP` names a creature its `K` could not. The place is the creature's last position in the log before it died, z is empty since the log has no height, and the line's time is the `K`'s plus 1 ms. `KP` never reads a player's position (`FD` does). The companion keeps these lines in a derived file of its own beside the exported history and never changes an exported line. Sharing group `combat` |
| `FT` | fight, kind, encounterIDs, difficultyID, groupSize, success, seconds, instanceKey, events, name | A fight read from the combat log, one line per fight, written first. See "Combat log fights". fight is the fight's number in the session, from 1; it is never part of any key. kind is `e` for a boss encounter and `t` for any other fight. An encounter fight carries encounterIDs (comma-joined when encounters overlap), difficultyID and groupSize from `ENCOUNTER_START`, success `1` or `0` (`1` only when every encounter in it succeeded) and name (the encounters' names joined by ` + `); a `t` fight leaves those six empty. seconds is the fight's length, one decimal: the log's own fight time for an encounter, else from the first to the last event of the fight. instanceKey names the dungeon run or open-world shard the creatures belong to (see "Fight identity"), empty when no creature appears. events counts the damage, healing, miss, absorb and death events the fight's totals were built from. The line's time is the fight's start, UTC, to the millisecond. Written by the companion only. Sharing group `combatlog` |
| `FP` | fight, p, playerGUID, Name-Surname, classFile, specID, level, activeSeconds, logger | A combatant of fight `fight`: a player with at least one damage, healing (done or received), absorb, damage-taken, interrupt, dispel, resurrect or death event in it. p is the player's number in this fight, from 1, in order of first appearance, and is what every other `F` line uses to name the player. playerGUID is the log's GUID, `Player-<server>-<8 hex>`. Name-Surname is the log's name with its suffix cut off (see "Combatants"). classFile is the class token from this session's `DP` or `DX` line for that name, else empty; the log gives none. specID is the number `COMBATANT_INFO` gives (encounter fights only, else empty), level the player's level as the log's advanced block first shows it inside the fight (empty when the fight shows none), activeSeconds the seconds from the player's first to last damage or healing event, one decimal (empty when it did neither). logger is `1` on the one player whose client wrote the log (the session's own character), else empty. Sharing group `combatlog` |
| `FZ` | fight, p, stats, talents, gear, auras | The player's `COMBATANT_INFO` at the start of an encounter fight, one line per player, only in encounter fights. stats is the 22 numbers that follow the first (which is dropped) in the log's order, comma-joined, a `0` written empty; the last is armor. talents is `nodeID:entryID:rank` triples, comma-joined, in the log's order. gear is one `slot:itemID:enchant:gems:bonus` per equipped slot, comma-joined, slot being the log's position from 1 (an empty slot is left out): enchant is the first enchant ID (empty for none), gems the gem item IDs joined by `+`, bonus the bonus IDs joined by `+`; trailing empty subfields are left off. auras is the auras on the player at the pull, as `spellID` or `spellID:stacks` (stacks above 1), comma-joined; the caster is dropped. Sharing group `combatlog` |
| `FS` | fight, kind, p, by, spellID, amount, over, count, crits, misses, absorbed | A per-spell total of one player in the fight. kind: `d` damage done, `h` healing done, `a` absorbs (damage a shield the player cast soaked, spellID the shield), `t` damage taken, `c` casts. amount is damage as the log gives it (`d`, `t`), healing without overheal (`h`), the absorbed amount (`a`); a row with no hit of that kind (a spell that only missed) has an empty amount. over is overkill (`d`, `t`) or overheal (`h`), empty for `0`. count is the number of hits, heals, absorbs or casts. crits counts the critical hits and heals, misses the events the log reports as a miss, dodge, parry, block, resist, immune, absorb, deflect, evade or reflect, absorbed the damage a shield took off the hits of a `d` or `t` row. by is empty for the player's own spell and the npcID of the pet that cast it (`d`, `h`, `a`) or of the creature that hit the player (`t`). spellID is a number and `0` is a melee swing. Environmental damage (falling, lava and the like) has no `FS` row, since the log names its type with a word and not a spell; `FD` keeps it in `hits`. A `c` row is written only for a spell the player has no `d`, `h` or `a` row for, so utility casts show and attack casts do not double count. Pets, guardians and totems count for their owner: the log names the owner in the advanced block and in `SPELL_SUMMON`. Zero fields are empty. Sharing group `combatlog` |
| `FE` | fight, npcID, seen, died, damage | A creature kind the group fought in the fight. seen counts the distinct creatures of that npcID, died how many of them died in it, damage the damage players did to them (overkill left out). Written for creatures that took damage from a player or died in the fight, never for a creature the group owns (a pet, guardian or totem). Sharing group `combatlog` |
| `FI` | fight, kind, p, spellID, extraSpellID, count | Interrupts, dispels and resurrections by a player in the fight. kind: `i` interrupt (extraSpellID the spell interrupted), `x` dispel (the aura removed), `s` steal (the aura taken), `r` resurrect (extraSpellID empty). spellID is the player's spell, count how many times. Sharing group `combatlog` |
| `FD` | fight, p, seconds, x, y, uiMapID, hits | A player died in the fight. seconds is from the fight's start, one decimal. x and y are the player's last position in the log, within 30 seconds before the death, world yards times 10, rounded (as `KP`); empty when none. uiMapID is the log's map id for that position, not an instance id. hits is the last up to 5 hits the player took in the 10 seconds before dying, newest first, comma-joined `spellID:amount:overkill:by` with trailing empty subfields left off. by is the npcID of the creature, or `p` and the number of a group player (`p3`), else empty. A hit by the environment has its type (`Falling`, `Lava`, and so on) where the spellID goes. Sharing group `combatlog` |
| `FA` | fight, p, type, spellID, seconds, applies, maxStacks | Aura uptime of a player in the fight: `seconds` the aura was on the player inside the fight, one decimal. type is `b` buff or `d` debuff. applies counts the `SPELL_AURA_APPLIED` events inside the fight, maxStacks the highest stack count a dose event showed (empty for none). Only auras with at least one apply in the fight, at least 5 seconds of uptime and at least 20 % of the fight's length are written, the 20 longest per player. See "Combat log fights". Sharing group `combatlog` |
| `N` | npcID, name | Name for an npcID, written once per session the first time it is seen, killed or looted (before its `NS`, `K` or `LO` line), when the client gives the name. A creature a session refers to and never names, such as one only a `KP` names, gets its `N` from the companion at upload, with the name the client's own creature cache holds; the exported history is not changed |
| `NS` | npcID, level, classification, creatureType, typeID, family, familyID, reaction, uiMapID, cellX, cellY | A creature you saw on your target, mouseover or a nameplate, or, when the client hides unit tokens (dungeons), listed by the damage meter or read from its tooltip out of combat (where typeID, family, familyID and reaction are empty, and uiMapID/cellX/cellY record where you stood when the fight ended or tooltip was read). level is `-1` when the client hides it (`??`) or empty when unknown on a meter/tooltip sighting; classification the client's (`normal`, `elite`, `rare`, `rareelite`, `worldboss`, `trivial`, `minus`); creatureType and family are the client's names with their ids (empty when it has none); reaction is the client's 1 to 8 toward you. Pets, guardians, totems and other player-controlled units are skipped. uiMapID, cellX and cellY are where YOU stood when you saw it, not where the creature was: cells are 0.015 of the map (`x * 10000 / 150`, rounded down). Written once per npc per character and again when a new level is seen for it (the character keeps up to 6000 npcs; past that an npc is written once a session; a full unit sighting still supersedes a meter/tooltip one), at most 1200 creatures a session. The creature's `N` line is written first. The companion also writes one `NS` at upload, once for a character, for a creature none of the character's `NS` lines gives a creatureType: level, reaction, uiMapID, cellX and cellY empty, classification, creatureType, typeID, family and familyID from the client's creature cache (family only for the ids Scarlet has verified). It goes in front of the first line, of a group that is sent, that shows you were with the creature: an `NS`, a `K` by you (by `1` or `2`), `X`, `LO`, `NP`, `NI`, `NW`, `GS`, `GO`, `QD`, `VB`, `VS`, `TB`, `TC`, `I`, `PN`, `DR` or a `DM e` that lists it; never a `VG`, an `LW`, a `KP` or a party member's `K`. The exported history is not changed |
| `D` | | You died. A second death event within 3 seconds of the last one is the same death and writes nothing (lines before 2026-11-22 could hold such a death twice, with its `DL` and `DR` lines) |
| `R` | | You released your spirit |
| `U` | | You came back to life |
| `F` | 1 | Combat started |
| `F` | 0, seconds | Combat ended |
| `E` | 1, encounterID, difficultyID, groupSize, name | Boss encounter started |
| `E` | 0, encounterID, success, seconds, units | Boss encounter ended. success is `1` or `0`. units is the client's list of the encounter's creatures with the health each had left, `creatureID:healthPercent` joined by commas (percent to 1 decimal with trailing `.0` dropped, `0` for a dead one, e.g. `9196:0` or `9196:14.2`; at most 8 creatures); omitted when the client gives none (lines then stop after seconds); each creature's `N` line comes first |
| `B` | encounterID, name | Boss killed |
| `L` | level | You reached a new level |
| `X` | amount, xp, xpMax, source, id | Experience gained. Not written once the character is at the level cap (the S line's levelCap) or has experience turned off; the addon unregisters the experience events then, and the last line of the final level is still written. xp and xpMax are the experience bar after the gain (a level up shows the new level's bar). source: `k` a kill (id the npcID), `q` a quest turn-in (id the questID), `e` an area discovery, `o` none found. The source is the nearest one noted within 1.5 s of the gain, used once, with a quest or discovery winning over a kill; the line is written 0.8 s after the client reports the gain (or at logout, whichever is first) so a source that arrives just after it is still found, such as a `K` with by `2`. A kill that gives no experience near a gain can be taken for its source. Older lines have the amount only |
| `M` | copper, transfer, balance | Money changed, signed. transfer is the part mailed or traded to (negative) or taken or received from (positive) one of your own characters, on any of your game accounts (the addon's own characters and every one in the companion's digest); it is neither earned nor spent. Empty for other changes and on older lines. balance is the copper you carry after the change (`GetMoney`); the transfer field is written empty when a balance follows. Older lines have one or two fields |
| `O` | itemID, count, suffixID, bonusIDs, upgrade | You received an item from a loot or push message, created items included (`LT`, the others' receipts, has no created items). suffixID is the link's random suffix (empty for none), bonusIDs its bonus IDs comma-joined, upgrade the client's upgrade level for the link (`C_Item.GetItemUpgradeInfo`, only asked for links with bonus IDs). The link's unique ID is not kept. Older lines stop after count |
| `Q` | 1, questID | Quest accepted |
| `Q` | 2, questID, xp, copper, timeLeft | Quest turned in. timeLeft is the seconds left on the quest's timer when it was handed in, empty for a quest without a timer |
| `G` | slot, itemID, suffixID, bonusIDs, upgrade, enchantID, gems | Equipment slot changed, or the session's first reading of a slot: 6 seconds after login the addon writes one line for every slot (1 to 19) that holds an item and that no `G` line of the session has named yet. itemID 0 means emptied. suffixID, bonusIDs and upgrade read the equipped item's link the way `O` does. enchantID and gems read it the way `EN` does (enchantID `0` for none, gems are itemIDs joined by commas). Older lines stop after upgrade and have no login reading. Slots: 1 head, 2 neck, 3 shoulder, 4 shirt, 5 chest, 6 waist, 7 legs, 8 feet, 9 wrist, 10 hands, 11 and 12 fingers, 13 and 14 trinkets, 15 back, 16 main hand, 17 off hand, 18 ranged, 19 tabard |
| `II` | itemID, classID, subclassID, equipLoc, itemLevel, reqLevel, sellPrice, bindType, stack | What the client says an item is, from `C_Item.GetItemInfo`: item class and subclass, equip slot (`INVTYPE_...`), base item level, required level, vendor sell price in copper, bind type (`0` none, `1` on pickup, `2` on equip, `3` on use, `4` quest), stack size. Written once per item per character, the first time the item is named (any `IN` source: bags, loot, gear, vendors, quests). The seen set is kept in the character's SavedVariables up to 8000 items; past it an item is written once a session. An item the client has not loaded is asked for once and written when `GET_ITEM_INFO_RECEIVED` answers (at most 100 waiting) |
| `IT` | itemID, text | The item's tooltip text for items above id 270000 (Forever's own items): up to 14 lines and 700 characters, left and right text joined by ` \| `, colour and texture codes removed. Written right after the item's `II` |
| `SK` | skill, rank | A skill went up |
| `RP` | faction, amount | Reputation changed, signed |
| `AC` | achievementID | Achievement earned |
| `LG` | 0 or 1 | Combat logging to WoWCombatLog.txt turned off or on. With the option on, the addon also sets the client's `advancedCombatLogging` to 1 when it is 0, so the log holds where a creature stood (`KP`), and sets it back to 0 at logout |
| `A` | 1, spellID, helpful, duration, by, initial, points | You gained an aura. helpful `1` buff, `0` debuff. by `1` from you or your pet, `0` from someone else, empty if unknown. initial `s` when it was already on at session start. points is the aura's first effect value (`points[1]` of the client's aura data), rounded to one decimal, empty when the client did not give a plain number. Eating XP food gives one of the XP Well Fed auras: 1248406 (Stamina), 1248421 (Intellect), 1248422 (Strength), 1248420 (Agility), 1249519 (Attack Power), 1249520 (Spell Damage), 1249521 (Fishing), 1249926 (Spirit), 1249927 (Healing), 1249523 (Crit), 1248688 (speed), 1249907 (Herbalism), 1319310 (Armor), Forever build 1.60.1.71139. These are the Well Fed spells whose tooltip carries the kill XP line of Well Fed XP Boost (spell 1243969, effect 0, aura 200); 1243969 itself has not been seen as an aura on the player. On these auras points is the stat bonus, not the XP bonus; the XP line's value depends on a world-state condition, so never assume it. Lines written before this field existed end after initial |
| `A` | 0, spellID, seconds | An aura ended, with how long it lasted |
| `CP` | 1, spellID, continued | Camp visit started: the first camp aura (Forever camp spells, or any aura named "Camp...") appeared. Camp Benefits (1229741), Warmth (1289378) and Cozy Fire (1232234) stay on the character after it leaves the camp and never open or hold a visit. continued `1` after a reload at the same camp |
| `CP` | 0, seconds | Camp visit ended: the last camp aura went away, or the session ended |
| `RS` | 0 or 1 | Resting state (inn, city, camp) changed |
| `RX` | 1, xp or 0 | Rested XP started or ran out. Not written at the level cap or with experience off |
| `RO` | restedXP, xpMax, resting | The rested XP, the XP the current level needs and whether you were resting (`1` or `0`), written at logout just before `ES`. Not written at the level cap or with experience off, nor when the client gave no values |
| `QT` | count, xp | Quests in the log that are complete, ready to turn in and reward XP, and that XP summed; a complete quest with no XP reward is not counted. Written when either value changes (the XP panel's debounced quest scan, `XPData.lua` `ScanReadyQuests`), and once after login. Not written at the level cap or with experience off. Both lines `QT` and `XO` are written after the login's `S` line, never before it, so readers file them under the new session |
| `XO` | bar, pace, ticks, summary, danger, tooltips, applied, food, camp, campWhen | The addon's leveling options: bar `1` or `0` (`xpbar.enabled`), pace `quarter`, `hour` or `session`, ticks `0`, `4` or `10`, summary, danger and tooltips `1` or `0` (`opt.summary`, `opt.danger`, `opt.tooltips`), and applied, the `made` stamp of the last `ScarletData` Options.lua the addon applied (`0` for none). food and camp are `1` or `0` (`opt.remindFood`, `opt.remindCamp`): the reminders that no XP food buff is on (none of the XP Well Fed auras listed under `A`, nor Well Fed XP Boost 1243969; shown 5 seconds after the buff is found missing, at login or when it ends, then every 10 minutes while it stays missing, never while away) and that the Camp Tent's rested top-up is ready (the lockout Boosted Rest, spell 1229451, is gone and rested XP is under 5% of the level, since the top-up adds nothing above that; Camp Tent, spell 1307230, item 279978; Forever build 1.60.1.71139). campWhen is when the camp reminder shows: `gone` whenever Boosted Rest is off, `near` only at a camp visit or beside a campfire (Campfire Nearby, spell 1283391), `tent` only while the bags hold a Camp Tent that is off cooldown (`opt.campWhen`). Both reminders default off and campWhen to `gone`. The `made` stamp's Options.lua (`ScarletOptions`, `v` 1) may carry top-level `remindFood` and `remindCamp` (booleans) and `campWhen` (`"gone"`, `"near"` or `"tent"`) next to its other leveling options; the addon applies only the fields present. Written once after login and whenever one of them changes (settings page or Options.lua). Lines written before food, camp and campWhen existed end after applied. Written at the level cap too |
| `AFK` | 0 or 1 | You went AFK or came back |
| `I` | itemID, delta, where, npcID, sellPrice | Bag contents changed, the reagent bag included. where: `v` vendor, `b` bank, `m` mail, `t` trade, `l` loot, `a` auction house, `c` profession window, `g` guild bank, `s` stock, empty otherwise. `s` is written once a session, at the first count after login while recording is on, for the Soul Shard (6265) only: delta is how far the bags moved from the count saved at the last session, and the first time it is the whole stock, so that adding up I lines gives what the bags hold. It is an opening balance, not something made, bought or used, and a reader counting what happened in a session leaves it out. At a vendor (`v`) npcID is the vendor and, for items that left the bags, sellPrice is the item's vendor sell price per unit in copper (empty when the client had no price); both fields are not written for other places |
| `BC` | where, itemID:count,... | What your character holds, for the app's and the game's item search. where `b` is the bags (backpack, the four bag slots and the reagent bag), written at logout or reload just before `RO` and `ES`; `k` is the character bank, written when the bank window closes, only when its list changed since the last one this session. Tabs come from `C_Bank.FetchPurchasedBankTabData(Enum.BankType.Character)`, each tab's `ID` read with `C_Container.GetContainerNumSlots` and `GetContainerItemInfo`, the way Forever's own bank window (Camelot `BankFrame.lua`) reads them. `w` is the warband bank, read the same way from `Enum.BankType.Account` and written with `k`. `g` is the guild bank: the tabs you looked at while its window was open this time, written when the guild bank closes and the list changed. `m` is the mail still in your inbox (attached items), written when the mailbox closes and the list changed. `a` is what you have up for auction (`C_AuctionHouse.GetOwnedAuctions`; an auction that sold and waits to be collected is left out), written when the auction house closes and the list changed. Counts add up stacks of one item. At most 150 items a line, sorted by itemID; a list longer than that is several `BC` lines in a row with the same where and nothing between them, and a reader starts a new list at the first `BC` line of a where that follows any other line. An empty list is a line with no items. Never uploaded: the code is in no sharing group |
| `GP` | 1, size or 0, size | You joined a group or went solo |
| `GM` | 1, Name-Surname | A player was in your group (joined, or already there at session start) |
| `GM` | 0, Name-Surname, seconds | A player left your group, with time grouped together |
| `WD` | word, count | You said a tracked word (`lol`, `rip`). Only the word and count are kept |
| `EM` | token | You used an emote (`LOL`, `WAVE`, ...). An emote the client's own UI holds while a frame is open, such as the `READ` the world map plays, is not one |
| `DM` | meter, total, perSecond, seconds, segmentName, enemies | Your total from the client damage meter after a fight. seconds is the fight as the addon timed it, from entering combat to leaving it, and perSecond is total over those seconds; when the addon saw no start (a reload in combat), both are the meter's own. segmentName is the client's name for the fight (the encounter or the enemy), written on the first meter line of a fight only. meter: `d` damage, `h` healing, `t` damage taken, `a` absorbs, `i` interrupts, `x` dispels, `v` avoidable damage taken, `e` damage the enemies took (total is everyone's, and enemies lists up to 15 of them as `npcID:amount`, or `<classFile>:amount` / `p:amount` when the client gives no creature id, joined by commas). Lines before segmentName and enemies existed stop at seconds |
| `DS` | meter, spellID, amount, overkill, flags, petName, targetName, targetKind, targetClass | One of your top 5 spells for that meter (every meter but `e`). overkill is the damage past the kill, empty when 0. flags are letters: `a` the client marks the spell avoidable, `d` deadly. petName is the creature name the client attaches to the spell (a pet or guardian on damage/healing, or the attacker on damage taken, spaces written as `-`), empty when none. targetName, targetKind (`p` a player, `c` a creature, empty when the client names none) and targetClass (a player's class file) describe the unit the spell hit or came from when the client reports one, with spaces in the name written as `-`. Lines before these fields existed stop at amount |
| `DP` | meter, Name-Surname, classFile, total | A group member's total for that meter, up to 10 per fight |
| `DX` | Name-Surname, classFile, deathSeconds, spellID, amount, overkill, source, flags | A group member's death in a fight, from the client damage meter and its death recap, up to 10 per fight. deathSeconds is the second of the fight they died in. spellID, amount, overkill, source and flags describe the killing blow in the shape of `DR` (source is a name, flags the `DR` letters `a d h c r g o`), empty when the client had no recap. A recap already written is not written again. Your own death stays in `DR` |
| `CF` | kind, fields | What happened to you in a fight, written once when you leave combat, as counts the client's combat events give (never an amount). Kinds: `a` you, `p` your pet, `s` swings, `c` casting, `i` input. `a`: dodge, parry, block, miss, resist, immune, absorb, reflect, evade, critIn, crushIn, glanceIn, healCritIn, schools; the first 13 are how many attacks or heals ended each way (critIn, crushIn and glanceIn are hits taken that were critical, crushing or glancing, healCritIn critical heals received) and schools lists the schools you were wounded by as `mask:count` joined by commas. `p`: dodge, parry, block, miss, resist, critIn, hits, the same for your pet, `hits` being the wounds it took. `s`: mhSwings, ohSwings, rangedSwings, avgMhSecs, avgOhSecs, avgRangedSecs, inRangeSecs, outRangeSecs, weaponSwaps; the swings you made, the average seconds each swing took, the seconds your target was in and out of range of the weapon you swing and the weapon changes in the fight; written only when you swung or swapped. `c`: pushbacks, failedCasts, interruptedCasts, avgLatencyMs, maxLatencyMs, ammoUsed, spellProcs; pushbacks are casts delayed by damage, failedCasts casts the client refused, interruptedCasts casts interrupted by movement, escape or an enemy, the latencies the milliseconds between a cast being sent and starting, ammoUsed the ammunition spent and spellProcs the spell activation prompts. `i`: leftClicks, rightClicks, otherClicks, modPresses; the mouse buttons and modifier keys you pressed in the fight (counts only, never which keys). A kind with nothing in it is not written |
| `IX` | | You reset your instances (the client's reset call), so the run after it is a new run even when you re-enter the same dungeon within minutes. No fields. Part of the `combat` sharing group |
| `DL` | uiMapID, x, y | Where you died (map coordinates times 10000) |
| `RZ` | name | Someone offered you a resurrection |
| `SH` | | You took the spirit healer's resurrection |
| `DU` | name | Someone asked you to duel |
| `DW` | 1 or 0, opponent | You won or lost a duel |
| `EX` | area, xp | You discovered an area |
| `XR` | amount | Rested bonus XP on a kill. Not written at the level cap or with experience off |
| `MT` | 1, timer or 0, timer, seconds | Breath, fatigue or feign death timer started or ended (`BREATH`, `EXHAUSTION`, `FEIGNDEATH`) |
| `DB` | averagePct, lowestPct, broken | Gear durability moved 5 points or an item broke |
| `RE` | copper | You repaired at a vendor |
| `NI` | kind, npcID, name, faction, canRepair | You opened an NPC window. kind: `g` gossip, `v` vendor, `f` flight master, `t` trainer, `b` bank, `a` auction, `q` quest giver. faction is the NPC's side as the client names it (`Horde`, `Alliance` or `Neutral`; empty when the client gives none); canRepair is `1` or `0` for a vendor and empty otherwise. Older lines stop after name |
| `QN` | questID, title | Quest name, when accepted |
| `Q` | 3, questID | A quest left your log without a turn-in (abandoned or failed) |
| `LS` | spellID | You learned a spell |
| `LR` | recipeID | You learned a recipe |
| `TL` | change | Talent points changed |
| `HB` | place, why | Hearthstone bound. why `s` is the bind found at login when it differs from the last one this character wrote, so a bind set while the addon was off or before it existed still has a line. Empty when you bound it |
| `HK` | lifetime, gained, dishonorableKills, highestRank | Honorable kills, dishonorable kills or the highest PvP rank changed, from the client's lifetime PvP numbers. gained is how many honorable kills were added since the last line, `0` on the baseline written at login when any of the numbers is above 0. Lines before dishonorableKills and highestRank existed stop at gained and are written for a rise in honorable kills only |
| `PRK` | rank, points, threshold, weekMax, prevWeekMax, seasonMax, totalRep, season, seasonSecsLeft, why | Your PvP renown: the rank, its points and the points the next rank needs, the highest rank reached this week, last week and this season, the total reputation for the rank, the PvP season number and the seconds left in it. why: `s` the baseline 5 seconds after login, `c` a change. Written when the rank, the points or the weekly or seasonal caps change; the seconds left changing alone does not write a line |
| `DLN` | isDay, why | Day or night in the world's day and night cycle: `1` day, `0` night. why: `s` at login, `c` the cycle changed. Written only when the state changes |
| `SHD` | state | A shard transfer between servers: `i` imminent, `t` it happened, `x` it was cancelled |
| `FW` | 1, Name-Surname | You started following a player. The seconds and the yards come with the end |
| `FW` | 0, Name-Surname, seconds, yards | You stopped following a player (also at logout): how long the follow lasted and how many yards the world position moved |
| `DND` | 1 or 0 | The do-not-disturb flag turned on or off |
| `HN` | amount, victim, rank | Honor gained. victim and rank (the victim's rank title) come from the honorable kill message when the client's format strings match it and are empty otherwise |
| `PK` | name, classFile, raceFile, level, by, faction | A player died to your group (the `K` line has npcID `p`). name is Name-Surname; level and faction are read from the unit when the client still has a token for it. by as in `K`, `1` you or your pet, `0` a party member |
| `PV` | 1 or 0 | PvP flag on or off |
| `PT` | name, family | Your pet changed (empty name when dismissed). While the client still gives the pet as "Unknown" or with no family, which it does at login and just after a summon, it is read again each second for up to 5 seconds and on the pet's name update, and written once it has both; older lines can name "Unknown" with no family, or a pet with no family |
| `SS` | file, trigger, moment | You took a screenshot. file is the name the client gives it, `WoWScrnShot_MMDDYY_HHMMSS.<screenshotFormat>`, rebuilt from the time (the event does not give it) so it can be a second off. trigger `c` when a Screenshot() call was seen in the 10 seconds before (a key, macro or another addon), empty when none was. moment is why Scarlet took it, and is empty for any other screenshot: `lv` a level up, `de` a death, `bk` a boss kill, `ep` an epic or better item received, `nc` a new collectible (`NC`), `dw` a duel won, `pk` a PvP kill by you or your pet, `pn` a pinned moment (`PN`). Scarlet takes screenshots only when "Take screenshots at key moments" is on in its Settings page (`opt.shots`, off by default), at most one in 5 seconds, by calling the client's own Screenshot(); it hides nothing and never reads a picture. Older lines have fewer fields |
| `PN` | uiMapID, x, y, health, npcID, targetHealth, note | You pinned this moment with `/scarlet pin [note]`. uiMapID, x and y are where you stood, as in `P` (empty when the client gives no position). health is your health in percent, 0 to 100. npcID is your target's when it is a creature (its `N` line comes first), `p` when it is a player (never named), empty for any other target (a pet) or none; targetHealth is its health in percent, empty with no target. note is the text you typed after `pin`, at most 80 bytes (cut before a split character), with the client's escape sequences (links, colours) removed; empty when you typed none. When "Take screenshots at key moments" is on, the pin also takes a screenshot, whose `SS` line has moment `pn` |
| `TP` | totalSeconds, levelSeconds | Time played, whenever the client reports it (`/played`). Scarlet asks for it 4 seconds after login unless another addon's request already answered, 1.5 seconds after each level up and when the logout countdown starts. The answers stay out of the chat frames from load until 15 seconds after the loading screen, for 8 seconds after a level up and for 5 seconds after each Scarlet request; typing `/played` shows it again at once. The counter is the lifetime figure: the sessions' recorded time is checked against it to find play Scarlet did not record (docs/OVERVIEW.md, "Lifetime and observed numbers") |
| `RL` | rollType, itemID | You rolled on loot: `0` pass, `1` need, `2` greed |
| `ST` | level, copper, str, agi, sta, int, spi, armor, maxHealth, maxPower, itemLevel, trivialRange | Character snapshot at login and each level. trivialRange is `UnitQuestTrivialLevelRange("player")`, how many levels below you a creature or quest stays green before the client colours it gray (`GetRelativeDifficultyColor` in Blizzard's `DifficultyUtil.lua`); empty when the client does not give it, and on lines from before it was recorded |
| `GR` | preset, hardcore | Forever experience preset and hardcore flag at login |
| `DR` | spellID, amount, source, environmental, pos, overkill, hp, maxHP, before, school, killerKind, killerLevel, killerClass, killerRace, killerGuild, hits, event, environmentalType, absorbed, resisted, blocked, flags, killerNpcID, killerKey | One hit before you died, from the client death recap: every hit the recap holds, 20 at most (lines before 2026-11-22 hold the last 3 only and stop at school or at hits). pos `1` is the killing blow, `2` the hit before it and so on (lines written before pos existed read the oldest 3 and carry no pos). environmental is `1` when the hit came from the world and not from a unit (lines before 2026-11-22 wrote `0` for these); environmentalType then says which: `Falling`, `Drowning`, `Fatigue`, `Fire`, `Lava` or `Slime`, as the client names it. event is the hit's combat event name (`SWING_DAMAGE`, `RANGE_DAMAGE`, `SPELL_DAMAGE`, `SPELL_PERIODIC_DAMAGE`, `ENVIRONMENTAL_DAMAGE`). absorbed, resisted and blocked are the parts of the hit that did not land. flags are letters: `a` the client marks the hit avoidable, `d` deadly, `h` the client hides who cast it. killerNpcID is the creature id of the killing blow's source when it was in sight, or taken from the hit's source id when it was not; killerKind is then `c` for a creature or `p` for a player. killerKey is the corpse key (see below) of a creature or vehicle source, empty for a player or the world. The killer fields, hits, killerNpcID and killerKey are filled on pos `1` only. The flags also carry `c` a critical hit, `r` a crushing blow, `g` a glancing blow and `o` an off-hand hit. A recap the addon already wrote (a death event that fired twice) is not written again. overkill is damage past zero health, hp your health when the hit landed, maxHP your max health, before the seconds between this hit and the killing blow, school the spell school mask. killerKind is `p` when the source was a player you could see and `c` for a creature, empty when the source was not on your target, focus, mouseover, a nameplate or a party or raid member's target when you died (or its name did not match); killerLevel is its level (empty when the client hides it); killerClass is the player's class file or the creature's classification (`normal`, `elite`, `rare`, `rareelite`, `worldboss`, `trivial`, `minus`); killerRace and killerGuild are the player's race file and guild name, empty for a creature or a player in no guild; hits is how many hits the client's recap holds in all, of which the first 20 are written (3 in lines before 2026-11-22). Lines before the killer fields existed have none of them |
| `CU` | currencyID, change, quantity, gainSource, destroyReason | A currency changed, with the client's reason codes |
| `CN` | currencyID, name | Currency name, once per session |
| `CR` | itemID, quantity, crit, multicraft | You crafted an item |
| `CC` | locType, spellID, seconds, priority, displayType | You lost control: stun, fear, root, silence, and so on. Forever hides locType, spellID and seconds while control is restricted (nearly always); they are `?` then. priority and displayType are the client's and never hidden: displayType `2` shows the large loss-of-control banner, `1` an alert, `0` nothing. Older lines stop after seconds |
| `NC` | kind, id, name | New collectible: `mount`, `toy`, `pet`, `companion` or `title` |
| `TS` | 1, professionID, name, skill, maxSkill, modifier, parentProfessionID | A profession window opened. Fields after `1` are empty when the client had no details |
| `TS` | 0 | The profession window closed |
| `CB` | recipeSpellID | A craft started |
| `CS` | scrapping | A craft, or a queue of crafts, stopped. scrapping `1` for salvage |
| `CR` | itemID, quantity, crit, multicraft, recipeSpellID, quality, bonusCraft, concentrationSpent, ingenuity, firstCraft, resourcesReturned, enchant | You crafted an item. Older lines stop after multicraft. resourcesReturned counts reagent stacks given back |
| `CW` | currencyID, quantity, firstCraft, recipeSpellID | A craft paid a currency |
| `SC` | reason, key, value | A character stat changed. reason: `s` session baseline, `g` gear, `l` level, `t` talents, `a` auras (buffs, food, camps), `o` other. Keys below |
| `SL` | skillID, rank, max, modifier, baseline | A skill line (weapon, defense, profession, language) changed. baseline `s` on the session's first scan |
| `KN` | skillID, name, categoryID | Skill line name, once per session |
| `SV` | name, collapsed, categoryIDs | A header row of the skills list, written with the session's `SL` baseline, one line per header. collapsed `1` when the header was collapsed or the client did not say, `0` when it was expanded. categoryIDs are the `KN` categories of the skill rows under it, comma-joined and sorted: empty for a collapsed header (the API lists no rows under it) and for an expanded header with none. An expanded header hides nothing, so a category with no rows and no collapsed header that could hold it was empty in that baseline. Not written after the baseline |
| `WS` | statisticID, value | A statistic from the client's Statistics panel changed. value is the client's text: a number, or money with coin icon escapes. All values are rewritten once a day |
| `WN` | statisticID, name, categoryID | Statistic name, once per session |
| `AP` | points, completed, total | Achievement (Legacy Challenge) totals at login and after each one earned |
| `AN` | achievementID, name, points | Name of an achievement you earned |
| `AE` | achievementID, description | You completed one criterion of an achievement |
| `LV` | level | Legacy reward track renown level, at login and when it changes |
| `LB` | earned, available, spent, seasonalCap, maxAvailable, spentProfessions, spentAdventure, spentProgression, why | Legacy points balance. earned is the Legacy reward track level (the number on the shield, one per point earned). available is what you can still spend, spent what you have spent across the three Legacy trees (they share one currency), seasonalCap the client's cap for the currency and maxAvailable the most you can earn in total (`earned / max` in the challenge window). The last three are spent in the Professions, Adventure and Progression trees. Counts committed purchases only: nothing is written while picks are staged in a tree window, and the apply writes the new balance. why: `s` the first read of a session, `c` a number changed. Written when any field differs from the last `LB` of the session, a few seconds after a challenge, a purchase or a refund |
| `LA` | achievementID, points | A Legacy Challenge you just completed paid this many Legacy points. Skipped when the client re-announces an old earn, and for an achievement that pays nothing. `AD` and `AN` carry the same achievementID |
| `LN` | treeID, nodeID, entryID, rank, oldRank, ranksPurchased, maxRanks, spellID, why, name | A node of a Legacy tree changed its committed rank (a purchase, a refund or a reset), or, with why `s`, a baseline of every node that has a rank at login (oldRank empty). treeID: `1187` Professions, `1188` Adventure, `1189` Progression. rank is the node's `activeRank`, the value the tree UI reads for a purchased node; ranksPurchased counts the purchases behind it. entryID is the active entry (the first entry on a node with no rank). spellID is the entry's spell, named by `SN`; name is the definition's own name, filled only when it has no spell. Ranks you have staged in the tree window but not applied are not written; the apply writes them |
| `LE` | treeID, nodeID, entryID, spellID, rank, maxRanks, text | What a Legacy talent does at one rank, as the tree's tooltip words it (`C_Traits.GetTraitDescription`), at most 300 characters: one line per rank of every entry of every node in the three Legacy trees, bought or not. Luremaster (node `110293`) says a 25% chance to catch an extra fish at rank 1 and 50% at rank 2. A tree's lines are written once per session, a few seconds after its first `LN` baseline. spellID is named by `SN`. `SD` is not a rank's text: Luremaster's `SD` says 50% while it is at rank 1 |
| `LO` | kind, id, slots, items, again, key | A loot window's source: `c` creature (npcID), `g` object such as a herb, vein, chest or bobber (objectID), `i` an item opened from your bags (its itemID, empty when the client didn't say which item; a fished clam reads `LO g 35591`, `O 7973`, then `LO i 7973` and the pearl's `O` line), `o` other. One line per source. items is what that source put in the window, comma-joined: `itemIDxquantity`, `m` coin (`mxN`, N the client's quantity), `c<currencyID>xquantity`, read from the loot window itself. again is `1` when the same corpse or object was read in the last 5 minutes (skinning it, opening it a second time, or a group member's Scarlet reported it first in an `LW` line), `0` for a first read, empty for an item. Lines before 2026-11-20 15:00 have no items. key is the corpse key of the creature or object (see "Corpse key"), written for kinds `c` and `g` and empty for the others. Lines before 2026-11-22 have no key |
| `PR` | name, present | Once per client build and day: whether an API Scarlet uses exists (`1`) or not (`0`). The loot code also probes the client's loot message format strings (`LOOT_ITEM`, `LOOT_ROLL_WON`, ...). A name that starts with `?` is a content probe for something the capture map could only judge from the client's files: `?e:<EVENT>` is written the first time that event fires in a session (present `1`), and `?f:<function>` once per build and day, with present `1` when the call returned something (true, a number above 0 or a table that is not empty) and a third field, detail, holding the number or the table's size. `?k:<Structure>` is written once per build and day when the addon first reads a client table whose fields the client does not document: detail is the table's field names joined by commas (`?k:DeathRecapEventInfo` for one hit of the death recap; `?k:TooltipData` and `?k:TooltipDataLine` for the tooltip under the mouse cursor and its first line, read when an object is looted). With present `0` the detail says why: `missing` when the client has no such function, `error` when the call failed, `noarg` when Scarlet had nothing to pass it, empty when it returned nothing |
| `TW` | slot, spellID, seconds | A totem entered one of your totem slots, with its duration. spellID 0 when the slot emptied |
| `IL` | 1, seconds, name, complete, total | You are in (or entering) an instance you are saved to: the lock's time left and bosses completed of total |
| `IL` | 0 | You left the saved instance (the lock popup closed) |
| `SKN` | hasFreeRepop | Your corpse was skinned by someone. hasFreeRepop `1` when a free repop was available |
| `SR` | optionType, id | A self-resurrect option was available while you were dead: `0` a spell, `1` an item. Once per death |
| `RD` | recipeSpellID, difficulty, skillUps, canSkillUp, recraft, salvage, enchant, firstCraft, qualities | A craft began (`CB`) and the recipe's values differ from its last `RD`. difficulty: `0` optimal, `1` medium, `2` easy, `3` trivial, empty when the client gives none. skillUps is the skill points one craft can give. The other fields are `1` or `0` |
| `RT` | recipeID, tracked, baseline, recraft | You tracked (`1`) or untracked (`0`) a recipe for its reagents. baseline `s` on the tracked list read 5 seconds into the session. recraft `1` only on the baseline list of recrafts |
| `PG` | slot, itemID, profession, skillLineID | A profession tool or accessory slot changed. itemID 0 means emptied. profession is the client's Profession enum (`0` first aid, `1` blacksmithing, `2` leatherworking, `3` alchemy, `4` herbalism, `5` cooking, `6` mining, `7` tailoring, `8` engineering, `9` enchanting, `10` fishing, `11` skinning, `12` jewelcrafting, `13` inscription, `14` archaeology). skillLineID is empty when emptied or unknown. `G` records the same change without the profession |
| `PS` | skillLineID, unspent | Specialization points available for a profession line changed. The knowledge currency itself changes in a `CU` line |
| `PU` | skillLineID, tradeSkillID | Specializations unlocked for a profession line |
| `PO` | profession, count, name | Personal crafting orders waiting for you, per profession. count `0` when that profession's orders are gone. Customers are not recorded |
| `CO` | orderType, item, quantity, tip | You fulfilled a crafting order. orderType and item are the client's text, tip is copper. The customer's name is not recorded |
| `QI` | questID, level, frequency, classification, tagID, suggestedGroup, campaignID, timeAllowed, baseline | A quest's kind, when accepted or found in the log 5 seconds into the session (baseline `s`). frequency: `0` once, `1` daily, `2` weekly. classification is the client's QuestClassification (`0` important, `2` campaign, `3` calling, `5` recurring, `7` normal, `10` world quest). timeAllowed is seconds for a timed quest. Quests under collapsed log headers are not found at baseline |
| `QP` | questID, index, fulfilled, required, type, text | A quest objective's count changed. type is the client's objective type (`monster`, `item`, `object`, `event`, ...), or `criteria` with index the criteria tree id. text only on the first line for that objective in a session, without its trailing count |
| `QS` | questID, state | `c` the quest became complete, `u` it stopped being complete, `f` it failed, `a` it can be turned in anywhere (auto-complete) |
| `QA` | questID, name | Another player shared a quest with you. name is the player, without realm |
| `QD` | stage, questID, npcID | A quest dialog opened: `g` greeting (questID empty), `p` progress, `c` reward window |
| `QR` | questID, choice, itemID, choices, offered | The reward you took when the quest offered a choice. offered lists every itemID offered, joined by commas |
| `QW` | questID, added | A quest was added (`1`) to or removed (`0`) from the tracker |
| `QY` | state | Quest session (party sync): `c` created, `d` destroyed, `j` joined, `l` left |
| `QK` | campaignID, name, state, chapterID | A campaign was seen, or its state or current chapter changed. state is the client's CampaignState (`1` complete, `2` in progress, `3` stalled) |
| `NW` | 1, type, npcID | An NPC or object window opened. type is the client's PlayerInteractionType (`3` gossip, `4` quest giver, `5` merchant, `6` flight master, `7` trainer, `8` banker, `20` binder, `21` auctioneer, `22` stable master, ...). npcID is empty for windows without an NPC |
| `NW` | 0, type, seconds | That window closed, with how long it was open |
| `GS` | npcID, available, active, options, icons | What a gossip window offered, each a comma list: questIDs the NPC can give, questIDs of yours it can take (`*` after an id when complete), gossip option ids. icons is `optionID:iconFileID` for each option that has an icon. Written again for the same NPC only when a list or an icon changes. The gossip text is not recorded |
| `GO` | npcID, optionID, icon, status, confirmed | The gossip option you picked. status is the client's GossipOptionStatus (`0` available). Text typed into a code prompt is not recorded |
| `GN` | optionID, name | Gossip option label, written once per session the first time the option is seen |
| `GC` | 1, gossipID, copper | A gossip confirmation with a cost appeared |
| `GC` | 0 | The confirmation was cancelled |
| `PC` | 1, choiceID, options | A player choice popup was offered |
| `PC` | 2, choiceID, responseID | You answered a player choice |
| `PC` | 0, choiceID, seconds | The player choice closed |
| `IR` | title | You opened an item or object text (a book, letter or plaque). Only its title is kept |
| `CK` | type, id, tracked, baseline | Content tracking changed. type is the client's ContentTrackingType (`0` appearance, `1` mount, `2` achievement, `3` decor). tracked `1` or `0`. baseline `s` on the tracked list read 5 seconds into the session |
| `VB` | kind, itemID, count, copper, npcID, extended | You bought from a vendor (kind `b`) or bought back (`r`). copper is the whole price. extended `1` when the item also cost currency or items (`CU` and `I` show which). Selling is an `I` line with where `v` |
| `VS` | npcID, count, items | Everything a vendor lists, read 0.7 s after the window opens and again (debounced) when the list refreshes. items are `itemID:price:stack:limit:cost` joined by commas: price in copper, stack the units one purchase gives, limit how many are left at the time of the read (`-1` unlimited), cost the extra price as `i<itemID>x<n>` or `c<currencyID>x<n>` joined by `+` (empty when there is none). Written once per vendor per character and again when an item, its price, stack, cost or whether it is limited changes; a limited item selling down is not a change. Up to 150 items a line and 600 vendors in the character's seen set (a checksum each), past which a vendor is written once a session. Vendors with no npcID are skipped |
| `AU` | kind, auctionID, itemID, count, copper, copper2, duration, commodity | Auction house. kind `p` you posted (copper bid, copper2 buyout; for a commodity, copper2 is the unit price and commodity `1`), `b` you bid (copper), `y` you bought (copper paid; for a commodity, copper2 is the unit price), `x` you cancelled, `s` one of yours sold, `e` expired, `o` you were outbid, `r` one of yours was removed. auctionID is empty for commodity purchases. itemID and count are empty when the addon had not seen the auction. What a sale paid is in the mail you take (`ML`, `M`). Notification text is not recorded |
| `AV` | invoiceType, itemName, count, bid, buyout, deposit, cut, why | An auction house invoice in your inbox, with the client's numbers: invoiceType `seller` (something of yours sold), `buyer`, or `seller_temp_invoice` (a sale still pending). bid is what it sold or was bought for, buyout the buyout price, deposit the deposit you paid, cut the house's consignment, all copper. why: `i` read when the inbox was shown or changed (every mail in it, up to 50, after 0.7 seconds), `o` read when you opened the mail, `t` read when you took money or items from it. An invoice is written once however it is read first: it is told apart by its numbers and the time its mail expires, kept per character (400 of them), so a mail that moves down the list when others are taken, or an inbox shown again, writes nothing new. The client may give an invoice only for a mail it has loaded, so one can first appear on `o` or `t`. The other party's name, the mail subject and the mail text are never read; Scarlet does not call GetInboxText (it would mark the mail read) and only sees the client's own calls to it. Lines written before the why field read as taken (`t`) and end at cut |
| `ML` | kind, who, copper, cod, items, postage | Mail. kind `s` you sent (who is the recipient, copper the money, cod the cash on delivery, postage the copper the post office charged, 0 or empty when not read), `m` you took money (who is the sender), `i` you took attachments (cod is what the mail asked you to pay), `r` you returned a mail. items is `itemID:count` joined by commas. A take is written when you ask for it; `M` and `I` show what arrived. Subjects and bodies are never read |
| `TR` | 1, who | A trade window opened with that player |
| `TR` | 0, who, done, gaveCopper, gotCopper, gave, got | It closed, half a second later. done `1` when the client said the trade was complete, `2` when both sides accepted but no completion message came (it can still have failed), `0` when it was cancelled (the rest is then empty). gave and got are `itemID:count` lists joined by commas |
| `BK` | kind, bankType, value | Bank money. kind `d` you deposited and `w` you withdrew (value copper), `t` tabs bought (value is the tab count), `a` a balance: the money the bank holds (value copper), written for the warband bank (`C_Bank.FetchDepositedMoney`) at the first read of a session and when `ACCOUNT_MONEY` moves it, and for the guild bank (`GetGuildBankMoney`) when its window shows a new amount. bankType is the client's BankType: `0` character, `1` guild, `2` warband. Items moved in and out are `I` lines |
| `BG` | free, total, why | Free and total bag slots. why: `s` first reading of the session, `t` the total changed (a bag was equipped or removed), `f` bags became full, `o` they were no longer full, `w` the client said an item did not fit |
| `EN` | slot, itemID, enchantID, gems, wasEnchantID, wasGems | The same item in an equipment slot got a new enchant or new gems. gems are itemIDs joined by commas. Swapping the item is a `G` line. Read from item links 6 seconds after login and on each inventory change |
| `GT` | slot, itemID, text | The tooltip of the item worn in an equipment slot, as the client shows it for that slot (`C_TooltipInfo.GetInventoryItem`): random-suffix stats, enchant and sockets included, the durability line left out. Up to 24 lines and 1200 characters, left and right text joined by ` \| `, colour and texture codes removed, as `IT`. Written after the slot's `G` (login reading or change) and again when the slot's item link changes (a new enchant or gem, which `EN` also records, sometimes half a second later). Not repeated while the slot holds the same link. Part of the `build` sharing group |
| `WE` | slot, enchantID, charges, seconds | A temporary weapon enchant (oil, poison, imbue) on slot `0` main hand, `1` off hand, `2` ranged. enchantID `0` when it ended |
| `IU` | itemID, level, maxLevel, upgrades, itemLevel | You upgraded an item. The levels are from before the upgrade. The currency spent is a `CU` line |
| `RW` | kind, itemID, rollType, roll, extra | A loot roll. rollType is the client's LootRollType (`0` pass, `1` need, `2` greed, `3` disenchant, `4` transmog). kind `o` a roll was offered to you (extra: milliseconds to decide), `w` you won (roll is your number, extra the count), `l` someone else won an item you rolled on (roll is your number, extra the winner's). Who won is in the `LD` lines. What you chose is `RL` |
| `BR` | type, id, count, specID | A bonus roll paid out. type is the client's identifier (`item`, `money`, `currency`); id is the itemID or currencyID |
| `TK` | kind, value | WoW Token. kind `p` the market price changed (copper), `b` and `s` the client's result code for a buy or a sell, `a` your token sold (value empty) |
| `LP` | specID | Loot specialization changed. `0` follows your current spec |
| `DI` | itemID, count | You destroyed an item with the delete command. The item is the last one you picked up from your bags and still held |
| `YG` | source, copper | Imported history: a gold balance another addon logged (`source` is `TSM` or `Mastercraft`). Written by the companion into `imports/payloads/import.scl`, never by the addon. Group `imports` |
| `YS` | source, via, itemID, count, copper | Imported history: a sale another addon booked. via is `auction`, `vendor`, `trade` or `other`; copper is the whole amount received after the house's cut. No buyer is named. Group `imports` |
| `YB` | source, via, itemID, count, copper | Imported history: a purchase another addon booked, as `YS`. Group `imports` |
| `YM` | source, kind, copper | Imported history: other income or expense another addon booked (`money-transfer`, `repair-bill`, `postage`), copper signed. Group `imports` |
| `YU` | source, kind, itemID, count, stack | Imported history: an auction that came back, which another addon booked when the item was taken from the mail (`source` is `TSM`). kind is `e` expired or `x` cancelled, as in `AU`; the time is the mail's arrival, which is the auction's end; count is the items of that stack size taken together. Group `imports` |
| `YC` | origin, store, scope, window, kind, from, to, dims, amounts | Addon count: one additive statement another addon's saved variables make (casts and catches in a fishing session, a lifetime total, a kill). Written by the companion into `counts/payloads/counts.scl`, never by the addon. Group `counts` |
| `JP` | xp, season, seasonXP, value, specimenItemID, specimenWeight, specimenWater, specimenAt | The Fishing Log: the character's angler profile. xp is its total experience, season the season number (months since year 0, UTC) and seasonXP the experience in it, value the copper its catches were worth; the four specimen fields are the latest specimen (item, pounds, water, epoch seconds). The line's time is when the profile last changed. Written by the companion into `fishing/payloads/fishing.scl`, never by the addon, like every `J` line. Group `fishing` |
| `JR` | spotKey, itemID, weight, specimen | The Fishing Log: the character's heaviest fish of one species at one spot, in pounds, at the time it was caught. specimen `1` or `0`. Group `fishing` |
| `JJ` | itemID, count, best, bestSpecimen, firstSpotKey, firstWater, uiMapID, x, y | The Fishing Log: one species in the character's journal: how many were caught, the heaviest and the heaviest specimen (pounds, `0` for none), and where the first was caught (x and y times 10000). The line's time is the first catch, or the profile's time when the addon kept none. Group `fishing` |
| `JZ` | itemID, zone, count, best, bestSpecimen, spotKey | The Fishing Log: one species in one zone: count, heaviest and heaviest specimen in pounds, and the spot of the heaviest. The line's time is the profile's. Group `fishing` |
| `JH` | zone, subzone, seconds, count, weight, biggest, biggestItemID, biggestName, specimens, value, solo, casts, landed, escaped, early, cancelled, unknown, recordsAll, recordsSeason | The Fishing Log: one fishing session of the character, timed at its end. weight is the pounds landed in all, biggest the heaviest fish (its item when the name is known), value copper, solo `1` or `0`; casts to unknown count the casts by outcome; recordsAll and recordsSeason the spot records it set. Group `fishing` |
| `JW` | water, seconds, count, weight, biggest, biggestItemID, biggestName, junk, specimens, value | The Fishing Log: one water of the `JH` session with the same time, as `JH`. Group `fishing` |
| `JB` | period, index, score, specimen, species, top | The Fishing Log: the character's progress in one bounty. period `day`, `week` or `month`; index counts those periods from 1970 (`day` 86400 s, `week` 604800 s, `month` 2419200 s), and the line's time is the period's start. specimen `1`, `0` or empty; species the itemIDs counted, comma-separated; top the weights of the best three fish, comma-separated. Group `fishing` |
| `JX` | period, index, place, score, xp, entrants | The Fishing Log: the result of a bounty the character entered, timed when it was paid: its place among entrants and the experience it paid. Group `fishing` |
| `JY` | period, index, rank, player, weight | The Fishing Log: one row of the standings of the `JX` result with the same period and index. player is another angler's `First-Last`, a pseudonym in uploads. Group `fishing` |
| `JF` | itemID, name, count, water | The Fishing Log: a container or other find fished up, how many in all and the water of the latest, timed at the latest. Group `fishing` |
| `JQ` | uiMapID, x, y, count | The Fishing Log: a feeding frenzy the character fished, x and y times 10000, count the fish it landed there. Group `fishing` |
| `JG` | runs, best, cleared, mode, bestWeight | The Fishing Log: the character's Higher or Lower game. The line's time is the profile's. Group `fishing` |
| `JK` | spotKey, scope, seasonID, itemID, weight, holder | The Fishing Log: a spot record as the addon's shared record book holds it: the heaviest fish of one species at one spot, timed when it was caught. scope `a` all time, `s` the season seasonID. holder is the angler's `First-Last`, a pseudonym in uploads unless it is the character. The record book is kept per game account, so every character of the account carries the same lines. Group `fishing` |
| `JN` | spotKey, water, uiMapID, x, y, mine | The Fishing Log: a spot and where it is, x and y times 10000; mine `1` when you stood there. spotKey is the addon's: `a` and an area ID, `n` a map and a hash of a water's name, or a map and a grid cell. The line's time is when the account's data was last saved, as every `J` line of the account's own tables with no time of its own. Group `fishing` |
| `JI` | itemID, name | The Fishing Log: a fish's name. Group `fishing` |
| `JO` | period, format, index, player, score, specimen | The Fishing Log: one angler's entry on a bounty board the addon heard, timed at the period's start. format is the contest (`heaviest`, `top3`, `species`, `specimens`, `total`, `zone`, `count`, `specimenSpecies`), empty for the oldest boards. player as `JY`. Group `fishing` |
| `JT` | period, index, itemID, zone | The Fishing Log: the fish a bounty named, timed at the period's start. period is the addon's (`dayH` the daily heaviest, `week`, `month`). Group `fishing` |
| `JA` | player, guild, xp, version, xpAt | The Fishing Log: another angler the addon met, with their guild, their angler experience as of xpAt and their addon version, timed when last seen. player and guild are pseudonyms in uploads. Group `fishing` |
| `JE` | player, faction | The Fishing Log: an angler's faction, `A` or `H`, for the players other `J` lines name. Group `fishing` |
| `JD` | frenzyKey, uiMapID, x, y, player, count, mine | The Fishing Log: an angler who reported a feeding frenzy, where they stood and how many fish they landed there, timed when they reported it. player as `JY`; mine `1` for yours. Group `fishing` |
| `JU` | name, uiMapID, x, y, mine, seenBy | The Fishing Log: a fish school seen, timed when it was seen. mine `1` when you saw it, seenBy how many anglers reported it. Group `fishing` |
| `JV` | zone, uiMapID, total, itemID, name, count, skillLow, skillHigh, junk, pool | The Fishing Log: one item of the addon's zone survey: how many came up of the zone's total, the fishing skill range they came up at, junk and pool `1` or `0`. Group `fishing` |
| `JC` | zone, water, count | The Fishing Log: the casts of the zone survey made in one water. Group `fishing` |
| `JM` | zone, itemID, count | The Fishing Log: catches in a zone the addon's fish data does not cover. Group `fishing` |
| `JS` | uiMapID, kind, band, landed, escaped | The Fishing Log: casts in one zone at one fishing skill band (band times 25 to that plus 24, lures and gear included). kind `o` open water, `p` a pool. Group `fishing` |
| `JL` | uiMapID, source, skillLow, skillHigh, count | The Fishing Log: the fishing skill range at which skill-ups came in one zone. source is empty for your own, else who reported them, a pseudonym in uploads (`~older versions` is the addon's own label). Group `fishing` |
| `JCH` | player, until | The Fishing Log: an angler the noticeboard named champion until the epoch second until. player as `JY`. Group `fishing` |
| `RF` | factionID, reaction, standing, floor, ceiling, atWar, accountWide, why | A faction's standing differs from the last `RF` line for it. reaction is the client's tier (`1` hated, `2` hostile, `3` unfriendly, `4` neutral, `5` friendly, `6` honored, `7` revered, `8` exalted). standing is the client's number; floor and ceiling bound the tier. atWar and accountWide are `1` or `0`. why `s` on the first read of the session. Written from a scan 3 seconds after the client reports a change, with the standing, so a gain shows here once and `RP` keeps the amount by name. Each day starts with every faction again. Factions the player has never had expanded in the reputation list are found only after they change |
| `FN` | factionID, name | Faction name, once per session, before the first `RF` or `RV` line for it |
| `RG` | factionID, value, threshold, rewardPending, level, why | A paragon track (a faction at exalted) changed its reward-pending flag or its level. value and threshold are the progress toward the next reward. why `s` on the first read of the session |
| `RV` | kind, factionID, level, oldOrMax, earned, threshold | Major faction renown. kind `b` baseline at 8 seconds into the session for each unlocked major faction (level, max level, renown earned toward the next level, what the next level needs), `l` a level change (level, old level; empty earned and threshold; the Legacy reward track's level change is `LV`), `u` a major faction unlocked (only the faction) |
| `RR` | factionID, level, itemID, spellID, mountID, transmogSetID, titleMaskID | One reward of a renown level you reached. Fields the reward does not have are empty |
| `AD` | achievementID, alreadyEarned, guild, categoryID, rewardText | The client's details for an achievement it reported newly earned, once per achievement per character. A re-announced old earn writes no `AD`, so alreadyEarned is always `0` (kept for older logs). guild `1` for a guild achievement. rewardText is the client's reward line (a title, a mount) |
| `AT` | achievementID, criteriaID, quantity, required, done, text, duration | A tracked achievement's criterion changed its numbers. text is the criterion's own description, only on the first line for it in a session. duration is seconds for a timed criterion. Tracking and untracking an achievement is `CK` type `2` |
| `BQ` | state, index, map, teamSize, rated, queueType, role, seconds, from, baseline | A battleground queue slot changed. state: `q` you queued, `c` the match is ready, `a` you entered it, `x` the queue ended. seconds is how long the slot spent in its last state, from that last state (`q`, `c` or `a`) on `x`: `q` then `x` is leaving the queue, `c` then `x` is declining or missing the invite. rated is `1` or `0`. queueType and role are the client's text. baseline `s` for a queue already there at session start. Written once per change of status or map, read from the client's queue status; the map is the battleground's name |
| `BM` | 1, instanceMapID, zone, instanceType, matchState, baseline, rated, factional, arena, team | You are in a PvP match (a battleground or arena). matchState is the client's PvPMatchState (`0` inactive, `1` waiting, `2` start-up, `3` engaged, `4` post-round, `5` complete). team is your side, `0` Horde or `1` Alliance. baseline `s` when the match was already running at session start. rated, factional and arena are `1` or `0` |
| `BM` | 2, instanceMapID | The match started (gates open) |
| `BM` | 0, instanceMapID, winner, duration, team, result, affectsRating, arena | The match ended. winner is the client's side (`0` Horde, `1` Alliance; in an arena (arena `1`) a team index; any other value is a draw). result is `w` you won, `l` you lost, `d` a draw, empty when your side is unknown. duration is the client's number. affectsRating is `1` or `0` |
| `BM` | 3, instanceMapID, seconds | You left the match, with the time you were inside |
| `BS` | killingBlows, honorableKills, deaths, honorGained, damageDone, healingDone, rating, ratingChange, mmrChange, honorLevel, spec, role, teamSize, enemySize, stats | Your own scoreboard row, once per match, after it ends. stats are the mode's objective numbers as `id:value` joined by commas (`BN` names the ids). The client keeps the scoreboard secret while a match runs and Scarlet reads the row by GUID only afterwards, so a value can still be `?`, and a line with only `?` means the client gave no row at all. Not yet seen in game. Other players' rows are `BO` |
| `BN` | statID, name | Scoreboard stat name, once per session |
| `HL` | level, higher | Your honor level changed. higher is `1` for a gain |
| `PB` | honorLevel, warModeDesired, warModeActive, why | PvP baseline: honor level and war mode, `1` or `0` (empty when the client has none). why `s` at login, `w` when the client reported a war mode change. Written only when a value differs from the last `PB` |
| `ZP` | pvpType, subzonePvP, faction | The zone's PvP kind changed. pvpType is the client's (`sanctuary`, `friendly`, `contested`, `hostile`, `arena`, `combat`) or empty; subzonePvP `1` when the subzone has its own rule; faction is the controlling faction's name when the client names one |
| `LM` | method, threshold, master, size, why | The loot rule changed. method is `solo` when you are not in a group, else the client's loot method in lower case (`group`, `needbeforegreed`, `masterlooter`, `freeforall`, `roundrobin`, `personal`). threshold is the item quality the rule applies from (`2` uncommon, `3` rare, ...), empty when the client gives none. master is the master looter's Name-Surname when the method is `masterlooter`, else empty. size is the group size (`1` solo). why: `s` the baseline 5 seconds into the session, `c` a change. Written only when a value differs from the last `LM` line, from `PARTY_LOOT_METHOD_CHANGED`, `GROUP_ROSTER_UPDATE` and `PLAYER_ENTERING_WORLD` |
| `LT` | kind, who, itemID, quantity | Another group member received an item. who is their Name-Surname. kind: `l` looted (by the rule, a roll win or a master looter's pick), `p` the client pushed the item to them. Your own receipts are `O`. Read from the client's loot messages through its format strings; the message text is not stored |
| `LU` | kind, ... | Loot toasts and rolls. `LU h`, encounterID, lootListKey: the client rolled the 100 tier for an item in the encounter's loot history. `LU u`, itemID, baseQuality, quantity: an item you hold was upgraded to a higher quality in a loot toast; the item name goes in `IN` |
| `LD` | kind, who, itemID, rollType, roll, src | A group roll on an item, for another player. kind: `r` rolled (roll is their number), `s` chose without a number yet, `p` passed, `w` won, `a` everyone passed (who empty). rollType is the client's LootRollType (`0` pass, `1` need, `2` greed, `3` disenchant, `4` transmog), empty when the message does not say. src: `c` the chat roll messages, `h` the client's roll history. One roll can arrive from both sources. Your own rolls are `RL` and `RW` |
| `IQ` | itemID, quality | An item's quality (`0` poor, `1` common, `2` uncommon, `3` rare, `4` epic, `5` legendary), once per session per item, for the items in `LT` and `LD` lines, in your own loot messages and in `G` lines. `O` carries no quality; the companion joins it by itemID. It is not a name line |
| `LW` | who, kind, id, slots, items, again, late, key | A loot window that a group member's Scarlet read and sent to the group (see "What is sent to your group"). who is their Name-Surname as `GM` names them. kind, id, slots and items are as in `LO`, with kind only `c` or `g`; kind and id are read from the creature or object GUID in the message, never taken from the sender's word, and the GUID itself is never stored: key is its corpse key (see "Corpse key"), computed here from the GUID in the message. again is `1` when the sender had read that corpse or object before, or when you or another member read it in the last 5 minutes, so one corpse has one line with again `0` across `LO` and `LW`. late is the seconds between their read and the send (a send waits for the end of combat). A member can add at most 20 lines a minute, and a session holds at most 1500. Written only while `shareLoot` is on ("Share with Scarlet users" on the Settings page is not Off). The app uploads the line in the `loot` sharing group, with who replaced by a pseudonym. Lines before 2026-11-22 have no key |
| `RJ` | runID, instanceMapID, from | The run token you share with your group for the dungeon or raid you are in (see "What is sent to your group"). runID is 10 characters from `a`-`z` and `2`-`7`. from: `s` you made the token, `p` you took a group member's. Written when you make or take a token and again when you take a lower one, so the last `RJ` of a visit holds the token the whole group converged on, and a reader joins the uploads that end in one runID into one run. Written only inside an instance of type `party` or `raid`, while grouped, while `shareSquad` is on ("Share with Scarlet users" is "Loot, runs, feats" or "Plus guild feats"). Sharing group `combat` |
| `ON` | objectID, name | The name of an object that was looted, in group `names`. Read when an `LO` line of kind `g` is written, from the tooltip under the mouse cursor (`C_TooltipInfo.GetWorldCursor`), and written only when that tooltip's GUID is the looted object's (or, when it carries none, its id is the objectID), with colour codes removed. Once per objectID per session, 500 at most; an object the tooltip did not name is tried again at its next loot read. Creatures are named by `N`. An object a session loots and never names gets its `ON` from the companion at upload, with the name the client's `gameobjectcache.wdb` holds. Not yet seen in game |
| `TN` | nodeID, name, state, slot | A flight point seen on a flight master's map, once per session (a name line). state: `0` you are here, `1` reachable, `2` unreachable (not discovered, or no route from here). slot is the client's index on that map |
| `TF` | toNodeID, fromNodeID, copper | You picked a flight. fromNodeID is the flight point you stood at, empty when the client named none; copper is the price, empty when it gave none or the stop was not reachable. The flight itself is the `T 1` and `T 0` lines after it, and a mount you had on ends here |
| `MO` | 1, spellID, mountID, flyable, baseline | You mounted. spellID and mountID come from the client's mount journal and are empty when it named none. flyable is `1` when the area allows flying. baseline `s` for a mount already on when the session started |
| `MO` | 0, spellID, mountID, seconds | You dismounted, with how long you were on it. No line while you are on a taxi, and a mount still on when you log out has no end line: the session end closes it |
| `WP` | 1, uiMapID, x, y, baseline | The map waypoint you set (x and y are map coordinates times 10000). baseline `s` for one already set at login |
| `WP` | 0 | The waypoint was cleared |
| `SM` | `o`, reason, area, seconds, skipsStart | A summon was offered. reason is the client's summon reason, area the name of the place, seconds how long you have to answer, skipsStart `1` when it skips the start experience. The summoner is not recorded |
| `SM` | `a` or `x` | You accepted the summon (`a`), or you declined it, the summoner cancelled it or it ran out (`x`) |
| `TM` | 1, type, seconds, total, id | A countdown the client started. type: `pvp` the battleground gate timer, `challenge` a challenge start countdown, `countdown` a group pull timer, `plunder` Plunderstorm, `world` a world state timer (id is its timerID, seconds and total empty). The player who started a pull timer is not recorded. Breath and fatigue are `MT` |
| `TM` | 0, type, , , id | The countdown ended or was cancelled |
| `IB` | 1, seconds | The countdown that removes you from an instance started, with the seconds left |
| `IB` | 0 | That countdown stopped |
| `DF` | dungeon, raid, legacyRaid, why | The difficulty ids you have picked for dungeons, raids and older raids (`1` normal, `2` heroic, `14` normal, `15` heroic, `16` mythic). why `s` at login, `c` a change. Written only when a value differs from the last `DF` line |
| `VG` | kind, vignetteID, type, npcID, uiMapID, x, y, name | A vignette (a rare, a treasure, an event pin) came into range (kind `s`), or the first time it was seen dead (`d`). type is the client's VignetteType (`0` normal, `1` PvP bounty, `3` treasure). npcID is the creature behind it, empty for an object. x and y are map coordinates times 10000. Each vignette is written once per session, and the client reports a vignette only while it is on your map |
| `AI` | poiID, uiMapID, seconds, current, name | An event point of interest on your map or a map above it that you had not seen this session. seconds is what its timer has left, empty when it has none. current is `1` for the event running now |
| `MP` | types, why | The minimap tracking types switched on, comma-joined: a spellID, or the name when the type has none. why `s` at login, `c` a change. Written only when the set differs from the last `MP` line; empty types mean tracking is off |
| `SE` | `s`, scenarioID, stage, numStages, name, area | A scenario started or reached a new stage |
| `SE` | `l`, scenarioID | You left the scenario |
| `SE` | `c`, scenarioID, xp, copper | The scenario was completed |
| `SE` | `p`, scenarioID, criteriaID, quantity, total, done, text | A scenario criterion changed. text only on the first line for that criterion in a session |
| `TG` | why, group, groups, specID, spec, treeID, tabs, classPoints, specPoints, configID, loadout | The active talent group, spec and points per talent tab. Forever's talent frame (Camelot files) keeps one class tree per spec group, a trait config like the Legacy trees, with the talent tabs as node groups; it has no PvP talents, hero talents or loadout list. group is `1` or `2`, groups how many exist (`2` once dual spec is unlocked). specID and spec (its name) are empty where the client shows no spec. tabs is `groupID:spent:available` per talent tab, comma-joined (`TY` names the ids), from the client's group currency. classPoints and specPoints are the unspent counts from `HasUnspentTalentPoints`. why: `s` the first read of the session, `w` the active group changed, `r` the client reset or changed it, `c` anything else. Written when a value differs from the last `TG` of the session, a few seconds after the client reports a change. loadout is the client's loadout export string for the group's config (`C_Traits.GenerateImportString`, the format the talent window's import and export use), read with no unapplied picks only; it is part of what counts as a change, so swapping a choice node writes a new `TG` even when the points are the same. Seen in game: it is written, for example `CIdBa0K/6fjlwoPQnhZ43PxtUAAAzMjZMzMGmHAAAeA` (a warlock), and a respec step changes its last characters. Empty where the client gives none; lines before this end at configID |
| `TA` | group, nodeID, entryID, rank, oldRank, maxRanks, spellID, tab, why | A talent node's committed rank (`activeRank`) in that group's config. why `s` is a baseline of every node that has a rank, the first time the group is read in the session (oldRank empty); `c` a rank change, or a choice node swapping its entry. A tree with unapplied picks is not read until they are applied. tab is the first of the node's groups that the tree shows as a tab (a `TY` id), the rule the talent frame uses; empty when none is shown. Older versions wrote the node's first group, which is often not a `TY` id. spellID is named by `SN` |
| `TY` | groupID, name | A talent tab's name, once per session. Shown before the first `TG` or `TA` line that uses it |
| `TV` | treeID, classID, nodeCount, hash | The layout of a class talent tree, once per tree per session, after the first talent scan that read every node and before its `TD` lines. nodeCount is the `TD` lines that follow. hash is the 32-bit checksum, in hex, of their fields joined with `|`, so equal layouts have equal hashes. Not written in combat |
| `TD` | treeID, nodeID, posX, posY, type, maxRanks, tab, entries, edges | One visible node of the tree (`isVisible`), read with `GetNodeInfo` as the talent frame reads it. posX and posY are the client's raw values; the frame draws them divided by 10, with y downward. type is the client's node type, tab the node's tab as in `TA`. entries is `entryID:spellID:maxRanks`, comma-joined (a choice node has more than one); edges is `targetNode:type` from `visibleEdges`, comma-joined. spellIDs are named by `SN` |
| `TQ` | kind, a, b | `p` a respec was offered (a the cost in copper, b the client's respec type), `r` the client reset talents (a `1` for a pet's), `i` the client changed the spec (a `1` for a pet's). The ranks that change are `TA` lines |
| `TI` | titleID, title, why | The title shown with your name. title is the client's text with the name as `%s`, empty when none is chosen. why `s` the first read of the session, `c` a change. Learning a title is `NC`; this is choosing one |
| `EQ` | kind, setID, name, items, spec, ignored, result | Equipment sets (the paper doll's manager). kind `b` a set found at login, `c` a set created or changed (name, icon, item count, assigned spec or ignored slots), `x` a set deleted (id and name only), `w` a swap to a set finished (result `1` or `0`; name is empty for a set not seen this session). items counts the set's items, spec is the spec index it is assigned to (empty when none), ignored the number of slots it ignores |
| `PD` | name, level, xp, xpMax, happiness, loyalty, points, used, why | The pet's own numbers (hunter and warlock pets), written when its level, loyalty, happiness or training points change, or when a pet is summoned or found at login (why `s`, else `c`). xp is as of that line: experience alone never writes one. happiness is the client's number (`1` mad, `2` neutral, `3` happy), loyalty its text; both are empty where the client has none. points and used are training points. `PT` is the summon and dismiss |
| `XD` | off, why | Experience gain turned off (`1`) or on (`0`) for the character. why `s` the first read of the session, `c` a change. `GR` has the Forever experience preset |
| `BA` | kind, success, copper, choices | A barber shop change. kind `a` the new appearance was applied, `r` the client's result for the purchase (success `1` or `0`). copper is the price the shop last quoted. choices (on `a`) are the options on the chair, `optionID:choiceID` comma-joined, 60 at most, read while the shop is open. The window opening is `NW` type 62. Not yet seen in game |
| `GA` | mode, why | The client's active game mode number. why `s` the first read of the session, `c` a change |
| `RU` | record, warOn, warOff, warArea, desired, active, faction, flagged, server, realm, rules, why, selfFound, selfFoundAllowed | Every client signal that might name the character's ruleset (Normal, PvP, RP, RP-PvP, Hardcore), read together once per session and again when the client reports a rules change and a value moved. The client has no call that names the ruleset, so this line only records. record is `C_GameRules.GetCurrentGameModeRecordID()`, the id the realm picker switches by (`GA` is the mode enum, which does not tell rulesets apart). warOn and warOff are whether the client allows turning war mode on and off, warArea whether this area allows a toggle (`1` or `0`, empty when the client has no answer). desired and active are the war mode state, faction `Horde` or `Alliance`, flagged the PvP flag. server is the realm id inside the player's GUID (`Player-<server>-<id>`), the one server number the client reports on Forever (the realm id of `S` and `GetRealmID` is 0 there); realm is `GetRealmID`. rules are the names of the client's game rules that are active, comma-joined, 60 at most. why `s` the first read of the session, `c` a change. selfFound is `C_PlayerInfo.IsSelfFoundActive()` and selfFoundAllowed `C_GameRules.IsSelfFoundAllowed()`, `1` or `0`, empty when the client has no such call |
| `CD` | sex, classID, raceID, effectiveLevel, why | Character identity the `S` line leaves out. sex is the client's (`2` male, `3` female), classID and raceID its ids, effectiveLevel the level the client treats you as. why `s` the first read of the session, `c` after a level up when a value moved |
| `SX` | why, key, value | More character numbers, the same shape as `SC` but with its own baseline: the stats Forever's character panel shows that `SC` does not. Keys: `defense` (skill with its modifier), `armorpen`, `spen` (spell penetration), `dmin` and `dmax` (main hand damage), `omin` and `omax` (off hand), `rmin` and `rmax` (ranged), `ilvlall` (average item level with bags), `ilvlpvp`, `ilvlmin` (the lowest equipped item), `blockval` (shield block value), `ohswing` and `rswing` (off-hand and ranged swing seconds), `castregen` (mana per second while casting), `hpregen`, `spregen` (mana per second from spirit), `mhit`, `ohhit`, `rhit` and `sphit` (hit chance in percent, rating and talents together), `rhasteammo` (quiver and ammo ranged haste), `ohexp` and `rexp` (off-hand and ranged expertise), `armormit` (percent of physical damage the armor stops), `spholy`, `spfire`, `spnature`, `spfrost`, `spshadow` and `sparcane` (spell damage by school), `scritholy`, `scritfire`, `scritnature`, `scritfrost`, `scritshadow` and `scritarcane` (spell crit chance by school), and, only while a pet is out, `petstr`, `petagi`, `petsta`, `petint`, `petspi`, `petarmor`, `pethp`, `petmp`, `petap`, `petcrit`, `petscrit`, `pethaste`, `petdmin` and `petdmax`. why: `s` session baseline, `g` gear, `l` level, `t` talents, `o` other. Read 2 seconds after the client reports a change, out of combat only |
| `SB` | kind, bank, line, spells | The spellbook. kind `b` a baseline of everything the book lists (the first read for a character, then once a day), `a` spells added, `x` spells removed since this character's last read, which can include spells learned while the addon was off. bank `p` your book, `t` the current pet's. line is the skill line's name (General, the class, a specialization) or, for the pet, its name. spells is `spellID:rank` comma-joined, the rank read from the spell's subtext (`Rank 3`) and left off when it has none. Forever lists every rank, so a rank up is the new rank's spell added. Only spells count: not future spells, flyouts or pet commands. A pet's book gets a baseline when it is a different pet than the last one read, and no removals when the pet is dismissed. Read 3 seconds after `SPELLS_CHANGED`, a learned spell or a pet change, out of combat. `LS` is the learned-spell event; this is what the book then holds |
| `AB` | slot, kind, id, oldKind, oldId, low, why | An action bar slot (1 to 72: the main bar, its pages and the side bars; the stance and form bars swap with the aura and are not read) changed. kind and id are the client's action type (`spell`, `item`, `macro` with the macro's index, `companion`, `equipmentset`, ...) and what it holds; both are empty when the slot was emptied. oldKind and oldId are what it held before, empty for an empty slot. low is `1` when the spell on the bar is not its highest rank, `0` when it is, empty for anything but a spell. why `s` the first read for the character (every filled slot), `c` a change, `p` the client put a newly learned spell there. Read 4 seconds after the last bar change, out of combat |
| `TB` | npcID, trainerType, name, subText, copper, reqLevel | You asked a trainer to teach a service the client listed as available and that you could pay for. name and subText are the trainer list's own text (a spell and its rank, or a recipe), copper its price, reqLevel the level it needs, trainerType the client's (`0` general, `2` tradeskills, `3` pet). The spell or recipe it taught is the `LS` or `LR` line after it. A purchase the client refused writes nothing here |
| `TC` | npcID, trainerType, name, subText, copper, reqLevel, state, skillLine, skillReq, abilityReqs | One service on a trainer's list (the trainer window's own text, as in `TB`). state: `a` available, `u` unavailable (a requirement is missing), `k` already known. skillReq is `skill:rank`, abilityReqs the abilities it needs joined by ` / `. Written when the window opens or refreshes, once per service per trainer per character and again when its state changes; the window's own filters decide which services are listed, and Scarlet never changes them. The character keeps up to 4000 service keys; past that a service is written once a session |
| `SG` | why, slots, pets, nextCost, list | The hunter's stable as the client shows it. slots is how many stable slots are unlocked, pets how many are stabled, nextCost what the next slot costs (copper), list `slot:level:family:name` for each pet including the current one (slot 1). why `s` the first read of the session, `c` a change. Read after the stable window opens or a pet is swapped |
| `AR` | 1, spellID | Auto repeat (Auto Shot, a wand's Shoot) started. spellID is the book spell that was repeating, empty when none could be found |
| `AR` | 0, spellID, seconds | Auto repeat ended, with how long it ran. A logout while it runs writes no ending line |
| `SO` | 1 or 0, spellID | The client lit a spell's action button for a proc (`1`) or put the glow out (`0`). One line per change, not per refresh. Not yet seen in game |
| `EC` | successful, itemID | An enchant spell finished on an item. successful `1` or `0`. itemID is empty when the client did not say which item. The enchant on an equipped item is `EN` |
| `CL` | kind, owned, total, why, old, detail | A collection's total, from the journals the client keeps (the mount journal, the pet journal, the toy box, heirlooms and the wardrobe). kind: `mount`, `pet`, `toy`, `heirloom`, `appearance`, `set` (transmog sets), `illusion`, `outfit` (transmog outfits made) and `customset`. owned is what the character has, total what the client counts in all (empty for pets, which have no list of what exists; for `outfit` and `customset` the most you may make). A mount counts unless the journal hides it for the character. Toys and heirlooms are read only while their tab's filters are the defaults, since the tab counts what its filters show. why `s` the first read of the session, written when it differs from this character's last line of the day (so each character gets one full set a day), `c` a change after that, with old the owned count before it. detail: for `mount`, `dr<skyriding unlocked 1 or 0>:<skyriding mounts owned>`; for `appearance`, `<TransmogCollectionType>:<owned>` per category that has any, comma-joined. Read a few seconds after the client reports a change, out of combat and outside a pet battle. Collections are the account's, so a change that came from another character shows as `s` the next time this one logs in. Which character got an item is the `NC` and `CA` line in that character's chunk |
| `CA` | kind, id, name, sourceType, source, item, extra | One item added to a collection, with what the client says about it. `NC` is the moment; this is what it was. `mount`: id the mountID, sourceType the journal's source type, source its text (`Drop: ...`), extra the spellID. `pet`: id the speciesID, name the species, sourceType the pet type (`1` humanoid ... `10` mechanical), source its text, extra the level. `toy`: id and item the itemID, extra its quality. `heirloom`: id and item the itemID, extra `new` or `upgrade`. `appearance`: id the sourceID, name and item the item behind it, sourceType the client's source number, extra the `TransmogCollectionType`; `cosmetic` is the same for a cosmetic source. `battleslot`: a pet battle slot unlocked, nothing else. `mountequip`: id the mount equipment now applied, extra `1` or `0` for the client's result. Each item is written once per session, and at most 400 a session; `CL` has the total either way. The kinds with no `NC` line (`appearance`, `cosmetic`, `heirloom`, `battleslot`, `mountequip`) are not written in the first seconds of a session, since the client can announce collected items while logging in; the first `CL` covers them |
| `CX` | kind, id | A pet or companion left the collection. kind `pet` (a pet released; id the speciesID when this session had seen the pet, else empty) or `companion` (unlearned). The new total is the next `CL` |
| `SP` | state, speciesID, name, level, customName | The companion pet that is out (the journal's non-combat pet, not a hunter's or warlock's, which is `PT`). state `1` summoned, `0` dismissed (the one that went away), `s` already out when the session started. customName is the name you gave it |
| `TX` | slot, type, option, transmogID, item, outfitID, cost, discount | The transmog window saved a slot. slot is the client's outfit slot (`0` head, `1` right shoulder, `2` left shoulder, `3` back, `4` chest, `5` tabard, `6` shirt, `7` wrist, `8` hands, `9` waist, `10` legs, `11` feet, `12` main hand, `13` off hand, `14` ranged), type `0` appearance or `1` illusion, option the slot option. transmogID is the appearance source (or illusion) the slot now shows, empty or `0` when it was cleared; item the item behind an appearance. outfitID is the outfit being edited. cost (copper) and discount (`1` when the client had a usable discount) are on the first slot of a save and empty on the rest; the cost is the last pending cost the window showed before the save |
| `TO` | kind, outfitID, name, extra | A transmog outfit. kind `a` the outfit now shown (extra `s` the first read of the session, written when it differs from the last one this character wrote, `c` a change), `n` an outfit created, `s` a custom set created (outfitID is the custom set id) |
| `BT` | `s`, wild, npc, yours, theirs, names | A pet battle began. wild `1` for a wild pet, npc `1` for a trainer. yours and theirs are `speciesID:level:quality` per pet, comma-joined; names are the opposing species' names joined with ` / `. Not yet seen in game |
| `BT` | `x`, speciesID, xp | One of your pets gained experience in the battle |
| `BT` | `l`, speciesID, level | One of your pets reached a level |
| `BT` | `e`, seconds, rounds, result, xp | The battle ended. result `w` you won, `l` you lost, empty when the client did not say; xp is all the experience your pets gained in it. A logout in a battle writes no ending line |
| `GU` | kind, guild, rankIndex, officer, leader, who | Guild membership. kind: `s` your state at the start of the session (guild empty when you are in none), `j` you joined a guild (or it changed), `l` you left (guild is the one you left), `k` your rank, officer or leader flag changed, `i` an invite arrived (who is the inviter), `x` it was withdrawn before you answered, `a` you accepted it, `d` you declined it. rankIndex is the client's number (0 is the guild leader); the rank's name is free text and is not kept. officer and leader are `1` or `0`. Written from the guild events, a few seconds after they settle. Notes, the message of the day and the guild information text are never read |
| `GH` | members, online, onlineOrMobile, why | The guild's head count, written when the roster changes: at once when the member count moved, otherwise at most every five minutes. why is empty. Not written until the client has the roster |
| `FR` | kind, name, level, class, why | The friends list and the ignore list, compared with what this character last wrote. kind: `a` friend added, `r` friend removed, `n` a friend came online, `f` a friend went offline, `i` a player ignored, `u` an ignore removed. level and class (the client's class name) are empty for ignore lines and for removals. why `b` marks the first full list this character ever wrote; later logins write only changes. Friend notes are never read. The first scan of a session writes no removals and no online or offline changes |
| `FC` | friends, friendsOnline, ignored, bnFriends, bnOnline, bnInvites, bnBlocked | List sizes, written on the first scan of a session and then when one changes, at most every five minutes. The Battle.net numbers are counts only: no Battle.net friend, tag or account is named anywhere |
| `GI` | kind, who, roles | Party invites and the group actions you took. kind: `r` an invite reached you (who is the inviter, roles the roles they offered as `t`, `h` and `d`), `x` it was cancelled before you answered, `a` you accepted, `d` you declined, `s` you invited someone, `q` you asked to join someone's group, `k` you removed a member, `p` you gave the lead, `m` you made someone an assistant, `u` you removed an assistant, `c` you converted the group to a raid, `y` back to a party, `l` you left the group, `e` you switched "everyone is an assistant" (who is `1` or `0`). who is the name as the client gave it, which can lack the surname; for a unit such as `target` it is that unit's name. Actions are the ones you take with the client's own buttons, menus and slash commands |
| `GL` | `m`, name, role, leader, assistant, subgroup, guildMate, friend, level, class, online, race, faction, guild | A group member's state, written when the member appears or any of it changes (a role set, a promotion, a level, going offline). name is Name-Surname as `GM` writes it, and your own name for yourself. role `t`, `h`, `d` or empty; leader, assistant, guildMate, friend and online are `1` or `0`; subgroup is the raid group (empty in a party); class is the class file. guildMate and friend come from the client's guild and friend lists. race is the race file, faction `Horde` or `Alliance`, guild the member's guild name; each is empty when the client gives none, and older lines stop after online |
| `GL` | `l`, name, isYou | The group leader changed (or was first seen) |
| `GL` | `s`, raid, crossFaction, full, guildGroup | The kind of group, written when it changes: raid `1` or party `0`; crossFaction and full are `1` or `0`; guildGroup `1` when the client counts it as a guild group |
| `GL` | `j`, category / `x`, category | A group formed around you or you left it. category is the client's group category (1 home party, 2 instance group) |
| `GL` | `p`, name | A role poll started; name is who started it |
| `GL` | `c`, name, by, old, new | A member's role was changed by `by`. old and new are `t`, `h`, `d` or empty |
| `RC` | `s`, initiator, seconds | A ready check started. initiator is your name when you called it; seconds is the time the client gave to answer |
| `RC` | `r`, name, ready, seconds | A member answered, seconds after the start. ready `1` or `0`. Your own answer is written under your own name |
| `RC` | `e`, preempted, seconds, ready, notReady | It ended (preempted `1` when another check replaced it). ready and notReady count the answers seen; members who never answered are in neither |
| `LF` | `b`, groupFinder, dungeonFinder, premade, enabled, why | What the client lets you use, at the start of the session (why `s`) and when the dungeon finder is switched (why `e`). Forever's group finder is the premade list of Blizzard_GroupFinder_VanillaStyle: list a group, browse, whisper a leader. The dungeon finder (queue, proposal, role check) is not in the client; its events are written if a server sends them |
| `LF` | `l` or `u`, activityIDs, activity, autoAccept, private, minItemLevel, seconds, newPlayers | You listed a group (`l`) or changed the listing (`u`). activityIDs are comma-joined (up to 8) and activity names the first. seconds is how long the listing runs. The listing's title, comment and voice chat text are never read |
| `LF` | `r`, why | The listing ended: `x` removed (or gone), `t` it timed out, `f` the group filled |
| `LF` | `s`, category, activities, results, shown | A search finished: the category searched, how many activities were asked for, how many listings matched and how many passed the filters. Listings and their leaders are not read |
| `LF` | `f`, category, activities, reason | A search failed |
| `LF` | `o`, tank, healer, dps | The roles you picked for the finder changed (`1` or `0`) |
| `LF` | `w`, shown, total | A /who search came back with that many names shown and in total. The rows are `WH` |
| `LF` | `d`, what, dungeonID | A dungeon finder step: `p` proposal appeared, `y` accepted by everyone, `n` failed, `r` role check, `c` ready check, `w` completion reward, `o` offered to continue (dungeonID set). Not yet seen in game |
| `IV` | name, level, class, race, faction, guild | You opened another player's inspect window. class and race are the client's file names, faction is Horde or Alliance, guild is the guild's name, empty for none. The gear the client then sends is `IG`. Gear scans by other addons are not recorded |
| `PM` | name, classFile, raceFile, faction, level, guild | Another player you saw on your target, mouseover, a nameplate or in your group. name is Name-Surname; faction `Horde` or `Alliance`; guild is the guild's name (empty for none). Once per player per day per character (the character keeps the day's names, at most 1500, and starts over each day) and at most 3000 lines a session. Guids, chat and notes are not read |
| `AL` | name, level, classID, raceID, type, time, place, itemID, difficultyID, difficultyLevel, pinExpires | A person in the client's recent allies list, with their latest interaction: type is the client's RolodexType, time its epoch seconds, place the location name, the rest context for that interaction. Read only (`C_RecentAllies.GetRecentAllies`; the request function is never called) when the data is ready and a few seconds after the list changes. pinExpires is the epoch seconds when the client stops pinning the ally to the top of the list, empty when not pinned. Written once per ally and again when a newer interaction appears; the character keeps up to 300 allies. The interaction's description, the note and the guid are not read |
| `CT` | type, channel, sentMessages, sentWords, receivedMessages, receivedWords, seconds | Chat activity as counts only, never the text. type: `say`, `yell`, `party`, `raid`, `raidwarning`, `guild`, `officer`, `whisper`, `bnwhisper`, `channel`, `instance`, `emote` (custom /me text), `textemote` (the standard emote messages; words are 0), `community`, `afk` and `dnd` (auto replies you received). channel is the base name of a built-in channel (General, Trade, ...) and `custom` for any other, empty for other types. One line per type with activity, written when a message arrives at least five minutes after the last write and when the world is left; seconds is the time the counts cover. A message you sent counts as sent, every other as received. `WD` and `EM` are separate and unchanged |
| `GPX` | kind, ... | Group, guild and voice activity as counts. `GPX g`, lootDrops, achievements, seconds: the guild-chat notices of a guild member looting something or earning an achievement, counted and never read; written like `CT`. `GPX v`, state, channelType, muted, seconds: voice chat; state `1` joined a voice channel (also the baseline at login), `0` left it (seconds is how long you were in it), `m` the muted state changed; channelType is the client's channel type. `GPX l`, isLeaver: whether the client marks you a dungeon leaver (`1` or `0`). `GPX c`, channels: the chat channels you are in, built-in names (`General`, `Trade`, `LocalDefense`, `WorldDefense`, `LookingForGroup`, `GuildRecruitment`, `Services`, `HardcoreDeaths`) as they are and every other as `custom`, sorted and joined by commas; written when the set changes |
| `DQ` | kind, who | Duel details beyond `DU` and `DW`. kind: `d` a duel to the death was requested (who is the challenger), `f` the duel finished, `o` you left the duel boundary, `i` you came back inside it |
| `CE` | kind, a, b | The calendar. kind: `p` calendar invites waiting for you (a), `a` an event alarm went off (a hour, b minute; the title is not kept), `o` you opened an event (a is the client's calendar type), `n` you started a new event (a `1` for a copy), `i` the open event's invite list is complete (a is its size), `g` the number of guild events (a). Titles, descriptions and invitee names are never read |
| `CM` | kind, clubType, name, a, b | Communities and the community finder. clubType is the client's number: 0 Battle.net community, 1 character community, 2 guild, 3 other. name is kept for types 1 and 2 only; Battle.net communities are left unnamed, as are all member names inside them. Descriptions and messages are never read. kind: `s` one you belong to at the start of the session (a members, b your role), `a` you joined one (a members), `x` you left it, `k` you were removed (a is the client's reason: 1 banned, 2 removed, 3 community deleted), `i` an invitation arrived (a is the inviter's name, types 1 and 2 only; b is `s` for one still waiting at the start of the session), `d` an invitation went away, accepted or not, `r` your role changed (a is 1 owner, 2 leader, 3 moderator, 4 member), `j` a member joined (a is their name, types 1 and 2 only), `q` a member left, `f` you applied through the community finder, `c` you cancelled an application, `u` your applications changed (a is how many are listed), `v` a recruiter invited you (a is how many), `o` you joined one while offline. Member joins and leaves are limited to 30 a minute |
| `CV` | 1, kind, id, cancellable | A cinematic or movie started. kind `c` an in-engine cinematic (cancellable `0` for a vehicle or scene camera; id is empty), `m` a movie (id is the client's movie id). The `cinematic` context tag is on until its end. Not yet seen in game |
| `CV` | 0, kind, id, seconds, how | It ended. how `w` it ran to its end, `c` you skipped it (seen by hooks on the cancel paths and the movie's skip button; a skip they miss reads `w`), `e` the client could not play it. The skip dialog's summary and the subtitles are never read |
| `LL` | seconds | A loading screen, from its start to its end. The one at login starts before the addon loads and has no line |
| `LK` | state | Logging out. `c` the logout countdown started, `q` the client is quitting, `x` the logout was cancelled. A reload has none of them |
| `UE` | kind, errorName, errorType, count | The client showed a UI error. kind `m` the red error line, `p` an error popup. errorName is the client's own name for it (`ERR_OUT_OF_RANGE`), empty when it has none; errorType is its number. The message text is never read. One line per error per 10 seconds, count is how many there were since its last line, and a session writes at most 400 |
| `AO` | kind, name, version, old | The addons loaded this session against what this character last wrote: `s` the first list for a character (a baseline), `a` added, `v` version changed (old is the version before), `x` gone. Blizzard's own addons are left out, and a load-on-demand addon that is not loaded this session is not reported gone. Read 10 seconds after login; 400 lines a session |
| `AO` | `c`, locale | The client language (`enUS`), at the first read and when it changes |
| `AO` | `z`, name | The client said that addon's SavedVariables are too large to save |
| `AX` | type, state | The client restricts what addons can read (this is why some fields elsewhere are `?`). type is the client's AddOnRestrictionType: `1` boss encounter, `2` challenge mode, `3` PvP match, `4` map, `5` chat; combat (`0`) is the `F` line and is not written. state: `1` about to become active, `0` inactive, `2` active. One line per change of state per type, 300 a session |
| `AF` | kind, addon, function, count | An addon's call was blocked (kind `b`) or forbidden (`f`) by the client. Only the addon and function names are kept, never the error text. Written for the first block of an addon and function in a session and again when the count reaches 2, 4, 8, ...; 100 pairs a session |
| `PF` | kind, ... | Performance numbers, taken at events and never on a timer. `PF s`, why, fps, homeMs, worldMs, bandwidthIn, bandwidthOut, cpuBound, appAvgMs, addonAvgMs, peakMs, over10, over50, over100, over500, over1000, encounterAvgMs: the frame rate, latency, bandwidth, whether the CPU limited the frame rate (`1` or `0`) and the client's addon profiler numbers (the average time per frame of the game's interface code and of all addons, the slowest frame in milliseconds, how many frames took over 10, 50, 100, 500 and 1000 milliseconds, and the average over the last boss fight); why: `s` login after 10 seconds, `d` you died, `b` a boss fight ended, `z` a zone change at least 60 seconds after the last `z` line, `e` logout. The profiler fields are empty when the client has it off. `PF t`, why, addons: at login (`s`) and logout (`e`), the 3 addons with the highest average time, as `name:ms` joined by commas |
| `HW` | kind, ... | The machine and setup. `HW d`, physicalWidth, physicalHeight, dpiScale, uiScale, isMac, isHandheld, serverOffsetSeconds, why: the screen, the interface scale, the platform and the seconds the server's clock is ahead of the computer's; why: `s` login, `c` the display size changed, `g` the graphics restarted. `HW i`, gamepadEnabled, gamepadActive, inputStyle, why: the game pad state and the interface style the client uses; why: `s` login, `a` the active game pad changed, `t` the interface style changed. `HW u`, globalMacros, characterMacros, bindings, editLayout, cvars, why: how many macros and key bindings you have (counts, never their text), the active Edit Mode layout (the built-in layout's name, or `account`, `character` or `override` for one you made, never its name) and a few settings as `name=value` joined by commas (`autoLootDefault`, `showSwingTimer`, `cameraDistanceMaxZoomFactor`, `SpellQueueWindow`, `graphicsQuality`); why: `s` login, `c` a change, written 2 seconds after the client reports it |
| `INP` | leftClicks, rightClicks, otherClicks, modPresses, seconds | Counts of the mouse buttons and modifier keys you pressed (never which keys or where). Written when an input arrives at least five minutes after the last write and at logout; seconds is the time the counts cover |
| `ER` | kind, where, count, message, stack | Scarlet itself failed. kind `e` a Lua error, `b` a blocked call, `f` a forbidden call. where is the first Scarlet frame as `File.lua:line`. message is the error text with paths cut to `File.lua:line`, `table: 0x…` and other addresses dropped, tabs and line breaks made spaces, at most 240 characters; for `b` and `f` it is the function name. stack is up to 8 Scarlet frames, `File.lua:line` joined by `<`, innermost first. Only errors with a Scarlet frame are written: other addons' errors and every local value are never read. Written for the first time a where and message are seen in a session and again when the count reaches 2, 4, 8, ...; 30 of them a session |
| `TT` | `t`, hasTicket, tickets, status | Your support ticket changed. The first state of a session is written only when you have a ticket. The wait message, case title and description are never read |
| `TT` | `r`, result, reportType | You sent a report. result is the client's SendReportResult (`0` sent, `1` error, `2` too many reports, `3` to `5` it needs a chat line, voice or a screenshot), reportType its ReportType (`0` chat, `1` in world, `7` group member, `8` friend, `13` PvP ...). Who was reported and the report text are never read |
| `TT` | `i` | You reported the player who invited you. The player is not read |
| `UW` | setID, widgetID, type, shown, summary | A world state widget changed: zone progress, battleground scores, capture bars. Read from the top centre, below-minimap, objective tracker and power bar sets. type is the client's widget type (`StatusBar`, `DoubleStatusBar`, `CaptureBar`, `IconAndText` ...), shown `1` or `0`, summary the widget's text and numbers joined with `\|` (colour codes, textures and links removed; timers and tooltips not read). Widgets tied to a unit are ignored. A widget is written at most once per 10 seconds, only when its summary differs from the last line, and a new world clears what was last written; 150 widgets per world and 600 lines a session |
| `TU` | `t`, index, force | A tutorial hint was triggered (the client's tutorial number), once per hint per session. force `1` when the client showed it regardless of settings |
| `TU` | `l` | You left the tutorial area |
| `PP` | mapID, won | The end-of-match screen appeared for that map. won `1` for a win |
| `RM` | `t`, index, unit | A raid marker you set on a unit, `0` when you cleared it. SetRaidTarget toggles and other addons call it, so the line is written when the client's next marker update shows what the unit carries. unit is the token you used (`target`, `mouseover`, `focus`, `party1` ...), empty for any other. The unit's name is not read. Markers other players set are not recorded |
| `RM` | `w` or `x`, index | You placed (`w`) or removed (`x`) a world marker; written when the client confirms the marker is active or gone, checked 0.5 and 8 seconds after the call (placing waits for a click on the ground), so a marker placed later than that is missed |
| `RA` | kind, branch, done, total, extra | An archaeology dig. kind `s` a survey cast (done and total are the finds completed and needed at the site, extra `1` when the survey found something), `f` a find completed, `d` the dig site finished (branch is the client's research branch id), `a` an artifact solved (extra is its name). Not yet seen in game |
| `SU` | why, kind, id, type | What you are super-tracking. why `s` the first read of the session, `c` a change. kind `q` a quest (id is the questID, a `QN` name), `w` your map waypoint, `c` other tracked content (type is the client's content type, id its id), `n` nothing |
| `TE` | kind, spellID, itemID, fromMap, fromX, fromY, toMap, toX, toY, yards, seconds, how | You were moved without travelling there: a teleport spell, an item (a hearthstone, a trinket, a toy), a portal or a summon. kind: `s` a cast of a spell you know, `i` a cast started by an item you had just used (itemID set, spellID the spell it cast), `m` an accepted summon (no spell), `o` a cast of a spell you do not know, which is what a portal object puts on you. The cause is the cast or the summon acceptance; a cast counts only out of combat, a spell you do not know is skipped when it repeats within 1.5 seconds (the client casts some on its own), and the watch ends 8 seconds after a cast (24 after a summon, longer while a loading screen runs). fromMap, fromX, fromY are where you stood at the cause and toMap, toX, toY where you stood once the move showed, in the `P` units (map coordinates times 10000). how: `m` the map or the instance changed, `d` the same map and instance but more than 100 yards away. yards is the straight distance in the world when both ends are in one instance, empty otherwise. seconds is from the cause to the line. Nothing is written while dead, on a taxi, or when the cast moved you less than that. A hearthstone is spell `8690`, and the bind it returns to is the last `HB`; an accepted summon has an `SM a` line just before it. Not yet seen in game |
| `NP` | kind, id, uiMapID, cellX, cellY, how | A place where a creature or an object was met. kind `n` a creature (id its npcID, named by `N`) or `o` an object (id its objectID, from the guid; an object's name is its `ON` line). how `s` seen on your target, mouseover or a nameplate (pets, guardians and other player-controlled units are skipped), `t` talked to or used (an interaction window opened with it, the same moment as `NW 1`), `l` looted (the source of a loot window, the same moment as `LO`). uiMapID, cellX and cellY are where YOU stood, not where the creature or object was: cells are 0.015 of the map (`x * 10000 / 150`, rounded down), the same as `NS`. One line per cell per npc or object per map and per character: up to 24 cells for one on one map, 4000 npc or object and map pairs kept for the character (past that a cell is written once a session), and at most 1500 lines a session. A cell already written for the thing is not written again with another `how` |
| `QB` | total, ids | The quests the client says this character has completed, from `C_QuestLog.GetAllCompletedQuestIDs`: a lifetime list, whatever Scarlet saw. total is the size of the whole list; ids are questIDs in ascending order joined by commas, at most 400 a line, and a longer list is several `QB` lines in a row with the same total. Written 8 seconds into a session when the character has no baseline yet, or when the client's count differs from the last baseline's total plus the turn-ins (`Q 2`) written since. The count is kept in the character's SavedVariables |
| `EB` | maps | How much of each zone map the character has uncovered: `uiMapID:overlays` joined by commas, where overlays is the number of explored map overlays `C_MapExplorationInfo.GetExploredMapTextures` returns for that zone map (only what is explored is listed, so the full count of a map is the largest seen for it). Maps with none are left out; at most 150 maps a line, more lines follow in a row. Read a few maps a frame after login and written when the list differs from the one this character last wrote. Not yet seen in game |
| `KT` | total, ids | The titles the character knows (`IsTitleKnown` over the client's title list), as ids joined by commas; total is how many it knows. Written 8 seconds into a session when it differs from what this character last wrote. Learning a title while Scarlet runs is `NC`; choosing one is `TI` |
| `IS` | name, instanceID, difficultyID, seconds, locked, extended, raid, maxPlayers, done, total, why | One instance lock from the client's raid info list (`GetSavedInstanceInfo`, after `RequestRaidInfo` answers): instanceID is the instance's map id, empty when the client gives none, seconds is the time until it resets, locked and extended `1` or `0`, raid `1` for a raid, done and total the bosses killed and in the instance. A world boss lock (`GetSavedWorldBossInfo`) is a line with raid `2`: instanceID is then the client's world boss id, locked `1`, and difficultyID, maxPlayers, done and total are empty. why `s` the first read of a session, `c` a lock that is new or whose done moved. A lock that has run out and is not extended is left out. The lock popup on entering is `IL` |
| `WX` | weather, intensity | The weather changed (`WEATHER_CHANGED`): the client's weather type number and its intensity as the client gives it (`C_Weather.GetCurrentWeather`, read when the event fires), written when either changed. Not yet seen in game |
| `RQ` | recipeSpellID, outputItemID, min, max, reagents, optional, type | What a recipe needs, from `C_TradeSkillUI.GetRecipeSchematic`: the item it makes, how many (min to max), and the reagents every craft uses as `itemID:count` joined by commas (a slot that takes one of several items lists the first). optional counts the slots a craft may leave empty; type is the client's TradeskillRecipeType. Written once per recipe per character (the set is kept in the character's SavedVariables, 3000 at most) and again after the client's build changes: for the recipe of a `CB`, and for every recipe the character has learned when its own profession window opens, 20 a frame. A profession another player linked is not walked |
| `SI` | spellID, icon, castMs, minRange, maxRange, costs, passive | What the client says a spell is, from `C_Spell.GetSpellInfo`: icon is the icon's file id, castMs the cast time in milliseconds (`0` instant), the ranges in yards, costs the power it takes as `powerType:cost` joined by commas (`C_Spell.GetSpellPowerCost`), passive `1` or `0`. Written once per spell per character, the first time `SN` names it (the set is kept in the character's SavedVariables, 4000 at most), and again after the client's build changes |
| `SD` | spellID, text | A spell's description as the client words it for this character (`C_Spell.GetSpellDescription`), at most 300 characters. Written with `SI` when the client has the text, else the next session the spell is named; 1500 spells a character at most |
| `EL` | encounterID, itemID, quantity, who, classFile | The client's notice that someone in your group received an item from a boss encounter (`ENCOUNTER_LOOT_RECEIVED`). who is the receiver's Name-Surname, your own name for your loot. `O` and `LT` still record the receipt; this line ties the item to the encounter |
| `AQ` | kind, itemID, price, quantity, listings, itemLevel, suffix | A price the auction house showed you. kind `c` a commodity search (price the lowest unit price in copper, quantity everything on sale, listings the result rows), `i` an item search (price the lowest buyout among the first 50 results, quantity the items those listings with a buyout hold, listings the result rows; no line when none has a buyout), `b` one row of a browse (price the row's lowest price, quantity its total). itemLevel and suffix are the item key's, empty for a commodity. One line per item and kind every 15 minutes at most, 50 rows a browse, and 600 lines a session of which browse rows take 300 at most. Sellers and bidders are not read |
| `HD` | who, level, text | The server's notice that a hardcore character died (`HARDCORE_DEATHS`). who is the Name-Surname in the notice (its player link), level the last whole number in it (the notice ends with the dead character's level); both are empty when the notice has none. text is the notice itself with colour and link codes removed, 400 characters at most (200 in lines before 2026-11-22), and at most 3000 notices are written a session: it is the game's announcement, not something a player wrote. Not yet seen in game |
| `WH` | name, level, classFile, race, zone, guild | One row of a /who result (`C_FriendList.GetWhoInfo`): another player's Name-Surname, level, class file name, race and zone as the client words them, and guild name (empty for none). Once per player per day per character (the day's names are kept with the character, 1500 at most), 50 rows a search. `LF w` counts the search |
| `BO` | name, faction, classFile, killingBlows, honorableKills, deaths, honorGained, damageDone, healingDone, stats | Another player's scoreboard row, read once after the match ends like `BS`. faction `0` Horde, `1` Alliance. stats as in `BS`. At most 80 rows a match. Not yet seen in game |
| `IG` | name, items | The gear of a player you inspected, when the client answers the inspect (`INSPECT_READY`) for the player `IV` just named: `slot:itemID:enchantID:suffixID` joined by commas for each equipment slot (1 to 19) that holds an item. Once per player per session |
| `IH` | name, lifetimeHK, todayHK, rank, rankPoints, rankThreshold, guildMembers, guildAchPoints | The honor and guild numbers of a player you inspected, when the client answers the inspect for the player `IV` just named: their lifetime honorable kills, the kills they made today, their PvP rank and its progress, and the size and achievement points of their guild. Fields the client does not give are empty. Once per player per session |

`I` lines gain where `c` while a profession window is open: reagents used
are negative, items made are positive.

`SC` keys: `str agi sta int spi` (attributes), `armor`, `hp mp` (maximum
health and power), `ap rap` (attack power, ranged), `crit rcrit scrit`
(percent; spell is the best school), `sp heal` (spell power, best school, and
bonus healing), `hit shit exp` (hit and spell hit percent, expertise),
`haste rhaste shaste` (percent), `swing` (main hand seconds), `regen` (mana
per second), `dodge parry block` (percent), `rholy rfire rnature rfrost
rshadow rarcane` (resistances), `ilvl` (equipped average). Stats are read 2
seconds after the client reports a change, and only out of combat, since some
values are hidden in combat.

Readers ignore codes they do not know, so new codes do not break old readers.
Readers also treat fields past the ones they know as absent, so new fields
are only ever appended.

## Context

Every event happens at a time, in a place and in a state. The addon writes
changes of state as their own lines rather than repeating them on every
line; the companion carries them forward and attaches them to each event.

Place: the last `Z` (uiMapID, instanceMapID, instanceType, difficultyID,
zone, subzone) and the last `P` (uiMapID, x, y) before the event. A `P`
follows every `Z`, so the position is on the current map.

State tags, each on or off at any moment:

| Tag | On from | Off at |
| --- | --- | --- |
| `combat` | `F 1` | `F 0` |
| `group` | `GP 1` | `GP 0` |
| `resting` | `RS 1` | `RS 0` |
| `afk` | `AFK 1` | `AFK 0` |
| `dnd` | `DND 1` | `DND 0` |
| `night` | `DLN 0` | `DLN 1` |
| `follow` | `FW 1` | `FW 0` |
| `dead` | `D` | `U` |
| `ghost` | `R` | `U` (or the next `D`) |
| `camp` | `CP 1` | `CP 0` |
| `profession` | `TS 1` | `TS 0` |
| `crafting` | `CB` | `CR`, `CS`, or 10 s after `CB` with neither |
| `taxi` | `T 1` | `T 0` |
| `instance` | `Z` with instanceType other than `none` | the next `Z` with `none` |
| `bg` | `Z` with instanceType `pvp` (a battleground) | the next `Z` with another instanceType |
| `arena` | `Z` with instanceType `arena` | the next `Z` with another instanceType |
| `boss` | `E 1` | `E 0` |
| `saved` | `IL 1` | `IL 0` |
| `window` | `NW 1` | `NW 0` (any number of windows can be open; on while one is). Vendor, bank, guild bank, mailbox and auction house windows are windows, so `VB`, `AU`, `ML`, `BK` and the `I` lines inside them carry it |
| `trade` | `TR 1` | `TR 0` (the trade window is not an NPC window, so it has its own tag) |
| `cinematic` | `CV 1` | `CV 0` (a cinematic or movie is playing) |
| `running`, `walking`, `mounted`, `swimming`, `flying` | `W` time minus its seconds | `W` time |

A session (`S` to `ES`, or to its last line when the game stopped without
one) ends every tag.

Loot rule: the last `LM` line gives the method, threshold, master looter and
group size, and `GP` keeps the size current (`GP 0` is solo). A session
starts with the rule `unknown` and no size until a `GP` or `LM` line says
otherwise; logs from before `LM` existed stay `unknown` with the size from
`GP`. The split key everywhere is method, threshold and group size.

Links between events: `CB` to the `CR`, `CW` and `I c` lines after it (the
recipe); `CB` to the `RD` line beside it (the recipe's difficulty); `QI` to `QK` (its campaign); `BQ` to `BM 1` (the queue that became the match, by map name and time); `BM 1` to `BM 0`, `BM 3` and `BS`, and `BS` to `BN` (stat names by id); `Q 2` to the `QR` line before it (the reward taken); `QD`, `GS` and `GO` to the `NW` window they happened in; `LO` to
the `O` lines after it (the loot source); `K` and `LO` (kind `c`) to the same npcID, for drop rates, and `LW` (kind `c`) the same way; `K`, `LO` and `LW` of one corpse to each other by key, which tells two corpses of one creature apart; `ON` to `NP` kind `o`, `LO` kind `g` and `LW` kind `g` by objectID; `LW` to `LT` by who and itemID (the corpse a member's receipt came from); `LT`, `LD` and `LM` (master) to other players by Name-Surname, as `GM` names them; `O`, `LT` and `LD` to `IQ` (quality) and `IN` by itemID; `II` and `IT` to `IN` and `IQ` by itemID; `G` to `IQ`, `IN` and `II` by itemID, and `GT` to its slot's `G` by slot and itemID; `RW`, `RL` and `LD` to each other by player and itemID (rolls on one item within 60 seconds are one roll); names by id (`K`, `NS` to `N`; `CB`, `C`,
`A`, `TW`, `RD`, `RT` to `SN`; `I`, `O`, `CR`, `G`, `PG` to `IN`; `SR` to `SN`
and `IN`; `CU`, `CW` to `CN`; `SL`, `PS`, `PU`, `PG` to `KN`; `SV` to the `SL` baseline lines after it and to the `KN` categories they name; `WS` to `WN`;
`DR` pos `1` to `K` by corpse key (killerKey), and to `NP` by npcID; `DM`, `DS` to `SN` by spellID, `DM e` and `DX` to `NP` by npcID and `DX` to `DR` (the same death shape); `CF` follows the `F 0` line it summarizes; `LU u` to `IN` by itemID and `LU h` to `EL` by encounterID; `PRK` and `IH` to the `PV` lines; `AC` to `AN`; `AD` to `AC` and `AN` by achievementID; `LA` to `AN` and `AD` by achievementID; `LN` to `SN` by spellID, `LE` to `LN` by nodeID and entryID and to `SN` by spellID, and `LB` to `LV` (the same earned level); `AT` to `AN` and to `CK` by achievementID; `ZP` to the `Z` before it; `TF` to `TN` (flight points by nodeID) and to the `T 1` and `T 0` after it (the flight taken); `MO 1` to its `MO 0` (the mount, by spellID, and the time between them); `SM o` to its `SM a` or `SM x`, and to the `Z` line that follows an accepted summon; `TE m` to the `SM a` before it and `TE i` to `HB` (the bind) for a hearthstone; `NP` to `N` by npcID (kind `n`), `NS` and `NI` for the same npc, and `LO` and `NW` for the same source; `TE` to `SN` by spellID, to `IN` by itemID and to the `Z` and `P` lines around it; `TM 1` to its `TM 0` by type and id; `IB 1` to its `IB 0`; `SB`, `AB`, `AR`, `SO` to `SN` by spellID, `AB` and `EC` to `IN`, `SB` to `LS` (a learned spell is in the next `SB a`), `TB` to `N` and to the `LS` or `LR` after it, `TC` to `N` and to the `TB` that buys it (by npcID, name and subText), `AB` to its slot's earlier `AB`; `TG`, `TA` and `TD` to `TY` (talent tabs by id); `TG` and `TA` to each other by group; `TD` to its `TV` by treeID, to `TA` by nodeID and to `SN` by the spellIDs in entries; `TA` to `SN` by spellID; `EQ w` to the `EQ b` or `EQ c` line for the same setID; `PD` to `PT` (the same pet by name); `SX` to `SC` (the same reasons, the same stats.csv); `SE s`, `SE p` and `SE c` to one scenario by scenarioID; `MO`, `MP` to `SN` by spellID; `CA` to the `NC` line just before it (the same kind) and to `IN` by itemID; `CA mount` to `SN` by the spellID in extra; `TX` to `IN` by itemID, and to `TO` and `CL outfit` by outfitID; `SP`, `CX pet` and `CA pet` to each other by speciesID; `CV 1` to its `CV 0`; `UE` to itself by errorType (the client's name for the error is on every line); `AO v` and `AO x` to the earlier `AO s` or `AO a` for the same addon; `UW` to itself by widgetID; `SU q` to `QN` by questID; `BT x`, `BT l` and `BT e` to the `BT s` before them; `RF`, `RG`, `RV`, `RR` to `FN`; `RR` to `IN` and `SN`; `RF` to `RP` (the same gain, by faction name); `Q`, `QI`, `QP`, `QS`, `QA`, `QD`, `QR`, `QW`, `GS` to `QN`; `GO`, `GS` to `GN`; `QR` to `IN`; `QD`, `NW`, `GS`, `GO` to `N`; `VB`, `AU`, `ML`, `TR`, `EN`, `IU`, `RW`, `BR`, `DI` to `IN`; `VB` and `VS` to `N`; `VS` to `IN` by the itemIDs in its list); `VB` and `AU` to the `I` and `M` lines that follow (what you paid, what arrived); `ML` to the `I` and `M` lines after it; `TR 1` to its `TR 0`; `AU p` to `AU s`, `AU e` and `AU x` by auctionID; `AV` to `AU s` by item name, and with why `t` to the `ML` take next to it; `RW o` to `RW w`, `RW l` and `RL` by itemID; `GM`, `DP`, `ML` and `TR` to other players by Name-Surname; `GL m`, `GL l`, `GL c`, `RC r`, `GI` (from the unit tokens and the names the client gives), `IV`, `PM`, `AL`, `FR` and `CM i` and `j` to other players by name, and `GL m` to `GM` for the same member; `GL l` to the `GL m` that has the leader flag; `RC s` to its `RC r` and `RC e`; `LF l` to its `LF u` and `LF r`; `GU j` to `GU l`; every event to
its session (`S`) and character.

## Corpse key

`K`, `LO` (kinds `c` and `g`) and `LW` end with a corpse key: 10 lowercase hex digits that name one corpse or
object. Every client computes the same key for the same creature or object, with no salt of its own, so the `K`
line of the member who killed it, the `LO` line of each member who opened it and the `LW` lines they sent all
carry one key, and a reader counts the corpse once. This is decision 3 of the loot explorer design (2026-11-22),
taken as the design recommends. The GUID itself is still never stored; the `FT` instanceKey keeps only its server,
instance and zone fields.

The algorithm never changes, because addon versions in one group must agree. Take the GUID string as the client
gives it (`Creature-0-4478-1-77-3456-0000A1B2C3`) and run two accumulators over its bytes, both starting at 0:

```
hi = (hi * 65599 + byte) mod 1048573
lo = (lo * 1000003 + byte) mod 1048571
```

The key is `hi`, then `lo`, each as 5 hex digits padded with zeros (`927b3f99b5` for that GUID). Both moduli are
prime and every product stays below 2^53, so plain Lua 5.1 numbers compute it exactly.

- Only a GUID that starts `Creature-`, `Vehicle-` or `GameObject-` is hashed. A player's GUID never is, so a `K`
  line for a player has no key, and neither has `LO` of kind `i` or `o`: the field is empty.
- The key is 40 bits. Join it together with the creature or object id, never alone.
- The key is the same for every player, so two uploaded characters that carry one key saw the same corpse.
- A creature that respawns gets a new GUID. An object that respawns can keep its GUID, and then its key repeats:
  read the key together with the time, as `again` does (the same key within 5 minutes is one read).
- The message sent to the group is unchanged (version `1`). A receiver hashes the GUID in it and keeps only the
  key.

## Combat log fights

`FT`, `FP`, `FZ`, `FS`, `FE`, `FI`, `FD` and `FA` are written by the companion only, from the combat log file the
game writes with advanced combat logging on (`LG`), the way it writes `KP`. The addon writes none of them, and the
companion keeps them in a derived file of its own beside the exported history without changing an exported line. They
are per-fight totals, never single events. All eight codes are in one sharing group, `combatlog`, which
scarlet-web adds before the companion's `scarlet-part` revision writes the lines (see AGENTS.md for the order). The
owner's call, 2026-12-02: parse and upload everything with combat and the combat log; other players' names are
real, and chat stays out.

The lines of one fight all carry the fight's start as their time, in the order `FT`, `FP`, `FZ`, `FS`, `FE`, `FI`,
`FD`, `FA`. Times are UTC epoch milliseconds, as in every companion line (the log's own time carries an offset in
hours, `-6` for UTC-6, and is converted). Durations are seconds with one decimal, positions are world yards times 10
as in `KP`. The log hides nothing from its own client, so no field is `?`; a value the log does not give is empty.

### Whose session

A log file holds one segment per `COMBAT_LOG_VERSION` line (lines before the first one are not read), and each
segment is written by one client. A segment's time stamp is when the game flushed the line, not when
anything happened: it can be minutes later or earlier than the lines after it. So a line belongs to a segment by its
place in the file, the stamp is never an event time, and no fight is placed by it. A fight never runs across two
segments: a `t` fight ends at its last event before the next `COMBAT_LOG_VERSION` line, and a fight belongs to the
segment of its first event.

A segment is read only when its `COMBAT_LOG_VERSION` line says version `22`, the layout this section documents, and
`ADVANCED_LOG_ENABLED` `1`. Without advanced logging a damage line has no advanced block, so a fight would carry
misses and deaths and no damage; a segment of another version or without advanced logging writes no fight.

The logger of a segment is the first `Player-` unit in it whose unit flags have the affiliation-mine bit (`0x1`) set.
A pet or guardian has another GUID and is never the logger. A fight has the logger its segment shows in its lines up to
the fight's last event; when the segment shows none by then, the fight writes nothing. Segments of one file can have
different loggers. The lines of a fight go to the derived file of the character whose Name-Surname matches that unit,
placed by the fight's start in that character's sessions (`S` and `ES`): the session whose span holds the start,
taking the next `S` as the end of a session with no `ES`. A fight that no session holds is still written and stands
without a session. The logger is not always in the fight: `FP` marks it with `1` only when it took part.

Every line of a fight is decided by the fight's own events and by what the log showed before the fight's last event,
so a log read whole and the same log read in steps give the same lines.

### Combatants

Player names in the log end in the realm style suffix, `Name-Surname-Normal-US`. Name-Surname is the first two parts
of the name split on `-`, so the suffix goes whether or not a region follows `Normal`. A name with fewer than two
parts is kept whole. A player's GUID is `Player-<server>-<8 hex>` and the same player has the same GUID in every
fight and every upload; join players across fights by it, not by name. A fight's name for a player is the first name
the fight's own events give that GUID other than `Unknown`, and empty when they give none.

A pet, guardian or totem counts for its owner. The owner comes from the `ownerGUID` of the advanced block of any
event the pet's GUID is the info unit of, and from `SPELL_SUMMON`; the first line that names an owner for a unit
decides it, and it holds from that line on, never for the lines before it. An owner that is itself owned is followed
up to 3 steps. An event with no known owner is not attributed to anyone. The pet's creature npcID goes in `by`.

### Fights

Encounters come from `ENCOUNTER_START` and `ENCOUNTER_END`, paired by encounterID. Encounters whose spans overlap are
one fight with their IDs comma-joined, because their combat is one stream (two bosses fought together). Everything
else is cut into `t` fights by a gap of quiet: a fight is a run of damage, miss, absorb and death events with a
group-affiliated source or destination (unit flags `& 7` is not 0) where no two neighbours are more than 15 seconds
apart, and no event of it falls inside an encounter's span. A `t` fight is written only when it has an enemy creature
that fought the group (it damaged or missed a group member, or took damage or a miss from one) and at least 6 events;
it starts at its first event and ends at its last. Healing alone never opens a fight. Before the size rule, gaps of 15 and
20 seconds gave 76 and 65 `t` fights in a 4.5 hour dungeon log; 15 was taken so a pull and its cleanup are not joined.

The log writes a creature's `UNIT_DIED` a few milliseconds after the blow that killed it (1 to 70 ms in a dungeon
log), so the last kill of a pull comes after the fight's last event. A `UNIT_DIED` of a hostile creature (an NPC outside the
group) within 1 second after a `t` fight's last event belongs to the fight and moves its end to
the death; it never opens a fight. A `t` fight that has run 30 minutes ends there, and the next event starts another.
An `ENCOUNTER_START` with no `ENCOUNTER_END` within 30 minutes writes no fight.

Only events inside the fight count toward its totals. A player counts as a combatant when the log shows them in the
fight, in the group or not: a player (or the player's pet) that damages an enemy creature the group fought, or takes
damage from one, is in it, and so is a player who heals, absorbs for or is healed in it. Totals `d`, `h`, `a`, `c`
and `FI` are of a player source, `t` and `FD` of a player destination. Take the field layout of the log (version 22) from this table; an
index is the field's position after the event name at 0:

| Event | Fields |
| --- | --- |
| all but `COMBAT_LOG_VERSION`, `ENCOUNTER_*`, `COMBATANT_INFO` | 1 sourceGUID, 2 sourceName, 3 sourceFlags, 4 raidFlags, 5 destGUID, 6 destName, 7 destFlags, 8 raidFlags |
| `SPELL_*`, `RANGE_*` | 9 spellID, 10 name, 11 school; the advanced block starts at 12 for damage, heal, energize, drain and `SPELL_CAST_SUCCESS` |
| `SWING_*` | the advanced block starts at 9 |
| `ENVIRONMENTAL_DAMAGE` | the advanced block starts at 9, then the type (`Falling`) |
| advanced block, 19 fields (this build's count) | 0 infoGUID, 1 ownerGUID (`0000000000000000` for none), 14 positionX, 15 positionY, 16 uiMapID, 18 level; the rest (health, power, armor, absorb, and so on) is not read. The info unit is the destination for most events, the source for `SWING_DAMAGE` and `SPELL_CAST_SUCCESS` |
| damage suffix, counted from the block's first field | 19 amount, 20 base amount, 21 overkill (`-1` for none), 22 school, 23 resisted, 24 blocked, 25 absorbed, 26 critical |
| `ENVIRONMENTAL_DAMAGE` suffix | 19 type (`Falling`), 20 amount, 21 base amount, 22 overkill, 23 school, 24 resisted, 25 blocked, 26 absorbed |
| heal suffix | 19 amount (includes the overheal), 20 base amount, 21 overheal, 22 absorbed, 23 critical |
| `SPELL_MISSED`, `SWING_MISSED` | the miss type, the first field after the prefix (12 and 9) |
| `SPELL_ABSORBED` | 19 fields (the hit was a swing): 9 absorberGUID, 13 shield spellID, 16 absorbed amount. 22 fields (the hit was a spell): 9 its spellID, 12 absorberGUID, 16 shield spellID, 19 absorbed amount. The absorber is the shield's caster |
| `SPELL_INTERRUPT`, `SPELL_DISPEL`, `SPELL_STOLEN` | 9 spellID, 12 the spell interrupted, dispelled or stolen |
| `SPELL_AURA_*` | 9 spellID, 12 `BUFF` or `DEBUFF`, 13 the stack count on `SPELL_AURA_APPLIED_DOSE` |
| `SPELL_SUMMON` | 1 the owner, 5 the pet |
| `ENCOUNTER_START` | 1 encounterID, 2 name, 3 difficultyID, 4 groupSize, 5 instance |
| `ENCOUNTER_END` | 1 encounterID, 2 name, 3 difficultyID, 4 groupSize, 5 success, 6 the fight's length in milliseconds |
| `UNIT_DIED` | 5 destGUID is who died |

Count `SWING_DAMAGE` and never `SWING_DAMAGE_LANDED`: the log writes both for one hit and the pair counts a hit
twice (557,374 against 557,879 summed over a dungeon log). An effective heal is amount minus overheal. Unit flags:
`& 7` is the group (mine, party, raid), `0x400` a player, `0x800` an NPC, `0x1000` a pet, `0x2000` a guardian.

### Fight identity

One fight is seen by every group member who writes a log, and each of them uploads it. To count it once, take the
instance key and the time, never the fight number:

- instanceKey is `server-instanceID-zoneUID`, the third to fifth parts of the GUID of the fight's creatures
  (`Creature-0-<server>-<instanceID>-<zoneUID>-<npcID>-<spawn>`), the value most of the fight's creature events
  carry. Open-world creatures have instanceID `0`, so their key names only the shard: it never separates two fights
  by itself. A dungeon run has its own key, so a second run of one dungeon is another key.
- Encounter fights are the same fight when the instanceKey and the encounterIDs are equal and the starts are within
  30 seconds.
- `t` fights are the same fight when the instanceKey is equal, their spans (start to start plus seconds), widened by
  30 seconds, overlap and they share at least one playerGUID. Two clients cut trash differently, since each logs only
  what is in its range, so one `t` fight can overlap several of another's. A reader merges the overlap, taking each
  player's totals from the upload whose `FS` rows for that player have the largest summed count.
- `fight` is the number inside one upload and is never compared.

### Totals, deaths and auras

`FS` rows are sums, one per kind, player, `by` and spell. `FD` is written for a player's `UNIT_DIED` in a fight; the
last hits are the player's damage-taken events in the 10 seconds before it. `FE` counts creatures, not kills in the
log. `FA` reads the aura events on a player (`SPELL_AURA_APPLIED`, `_REMOVED`, `_APPLIED_DOSE`, `_REFRESH`): the
aura is on from its first applied, dose or refresh event until its removal, and one still on at the end of the log
ends there. Uptime is the part of that inside the fight. An aura only refreshed or stacked in the fight has no apply
in it and is not written, and neither is one that stays on the whole fight from before its start; for an encounter
that aura is in the `auras` of `FZ`, for a `t` fight it is not recorded, since only encounters carry
`COMBATANT_INFO`. At most 20 auras per player are written, longest uptime first, so a long buff list cannot make a
fight huge.

### Size

On a 4.5 hour five-player dungeon log (132,559 lines, 2.6 hours with no 60 second gaps) the fights came to 312 KB of text and 45.8
KB after zstd (level 19), 10 KB per hour of log or 18 KB per hour of play, and 3 % of the log's own zstd size. A 2.6
hour open-world log gave 56.6 KB and 8.8 KB after zstd, 3 KB per hour. `FS` is two thirds of the text, `FA` an
eighth, `FP` a ninth.

## What is sent to your group

Scarlet sends addon messages with the prefix `Scarlet` to the group you are in (`PARTY`, `RAID` or `INSTANCE_CHAT`),
and two kinds also to your guild (`GUILD`). A message is fields joined by `;`:

```
1;<kind>;<field>;...
```

`1` is the message version; a receiver ignores any other. Each kind has its own number of fields and its own shape
for each field. A message with another count or shape is dropped without a line.

| Kind | Message | Sent | Settings |
| --- | --- | --- | --- |
| `L` | `1;L;<guid>;<slots>;<items>;<again>;<late>` | Each time you write an `LO` line of kind `c` or `g` while grouped | `shareLoot` |
| `Q` | `1;Q;<instanceMapID>` | You entered a dungeon or raid while grouped | `shareSquad` |
| `J` | `1;J;<runID>;<instanceMapID>` | Your run token, 5 seconds after you entered, and in answer to a `Q` | `shareSquad` |
| `F` | `1;F;<tier>;<featKey>` | You reached tier Legendary or Scarlet on a feat | `shareSquad`, and `shareGuild` for `GUILD` |
| `P` | `1;P;<instanceMapID>;<seconds>` | You set a best clear time for a dungeon | `shareSquad`, and `shareGuild` for `GUILD` |
| `R` | `1;R;<runID>;<copper>;<interrupts>;<dispels>` | You left the dungeon or raid alive | `shareSquad` |

One row on the Settings page, "Share with Scarlet users", sets three options in `ScarletDB.opt`:

| Choice | `shareLoot` | `shareSquad` | `shareGuild` |
| --- | --- | --- | --- |
| Loot sources (the default) | on | off | off |
| Loot, runs, feats | on | on | off |
| Plus guild feats | on | on | on |
| Off | off | off | off |

- `shareLoot` turns `L` sending and receiving off together.
- `shareSquad` turns `Q`, `J`, `F`, `P` and `R` sending and receiving off together.
- `shareGuild` adds `GUILD` to `F` and `P`, to send and to receive. It does nothing while `shareSquad` is off.

Pausing the recording turns every kind off.

**`L`, the loot window.** guid is the creature's or object's GUID: the receiver reads kind and id from it and uses it
to tell a second read of the same corpse, and never stores it; the line it writes carries the GUID's corpse key. slots,
items and again are the `LO` fields. late is the whole seconds the message waited.

**`Q` and `J`, the run token.** On entering an instance of type `party` or `raid` while grouped, Scarlet sends `Q`
with the instance's `instanceMapID`, then waits 5 seconds for a `J` from a member. It then holds the lowest runID it
heard and writes `RJ` with from `p`; when none came it makes a runID from the client's random numbers and writes `RJ`
with from `s`. It then sends `J` with that runID. A `Q` for the instance you are in, when you hold a token, is
answered with a `J`, at most once every 10 seconds. A later `J` for the same instance with a lower runID (a string
compare) replaces your token, writes `RJ` with from `p` and is not sent again; a higher one is ignored, and so is a
`J` for another instance. The whole group ends with the lowest runID. Dying and releasing out of the instance does
not end the run: returning to the same instance keeps the token and the run's totals. A run ends when you leave
alive, or when you are alive outside the instance after a release. A reload inside the instance asks for the token
again and starts the totals from that point.

**`F`, a feat.** tier is `l` for Legendary (the fourth tier) or `s` for Scarlet (the fifth); lower tiers and the
account's tiers are never sent. featKey is the feat's key in the catalog.

**`P`, a best time.** seconds is the whole seconds of the fastest run of this dungeon that killed enough of its
bosses, the number the Dungeons page shows as the best time. It is sent when a run beats the best you had, the first
one included.

**`R`, your totals for the run.** runID is the run's token. copper is the coin you looted in the run: money you
gained with a loot window open, or within 2 seconds of closing one, leaving out transfers between your characters.
interrupts and dispels are the sums of your `DM` lines of meter `i` and `x` for the fights of the run.

The client refuses addon messages in combat and while chat messaging is restricted. A message then waits in a queue
of at most 40 (the oldest is dropped past that) and the queue is sent one message a second once the restriction
ends. A message that waited more than 5 minutes, or is longer than 255 bytes, is not sent. `GUILD` messages use the
same queue.

A received message from `PARTY`, `RAID` or `INSTANCE_CHAT` counts when its sender is in your group; one from `GUILD`
counts for `F` and `P` only, when `shareGuild` is on and the sender is not you. Every field must have the expected
shape, and the sender must be under the rate limit: 20 messages a minute from one sender, and 1500 a session in all.
Anything else is dropped without a line. What a message does:

- `L` becomes an `LW` line. A member's `LW` lines are that member's claim: they are kept in their own code and never
  merged into `O` or `LO`.
- `Q` and `J` write nothing, but a `J` that replaces your token writes an `RJ` line.
- `F` prints one line in the chat frame after the usual Scarlet tag, `Name-Surname earned <feat name> (Legendary)`, and only when
  "Feat alerts" on the Settings page is not Off. A featKey the catalog does not know is dropped.
- `P` prints one line in the chat frame after the same tag, `Name-Surname set a best time in <dungeon name>: 23:41`.
  A dungeon the catalog does not know is dropped. The same player's `F` or `P` from your group and your guild prints once.
- `R` is kept in memory for the run's recap and never written.

The chat lines wait while you are in combat, in a boss encounter or in a cinematic. `F`, `P` and `R` are members'
claims: no line is written for them, and the sender's name is shown in the chat frame only and is never stored.

When you leave an instance alive that you held a token for, and a member's `R` with that runID arrived, Scarlet
prints a recap to the chat frame 10 seconds later, in 3 or 4 short lines: the coin the group looted (your copper plus
the `R` copper of each member), the highest roll of the run when one was seen (the roll numbers in your `LD` and `RW`
lines, shown as `you` for yours, with a name only when that player is in your group, else "a player"), and the
interrupts and dispels totals (your `DM` sums plus the members') with the member who had most of each. The recap is
not stored.

Nothing else is sent: no position, chat or any other line. A message carries no name; the receiver knows the sender
from the channel. Scarlet makes no web requests; the game client carries the messages to the group and the guild, as
it carries its own loot messages.

## What is never recorded

Chat text, whispers, mail subjects and bodies, auction notification text, the text of UI errors and of other addons' Lua errors (Scarlet's own errors are kept in `ER`, without local values), system messages (but for the server's hardcore death notice, `HD`), subtitles and widget tooltips, support ticket and report text, who a report was about,
account names, and battle.net identifiers. Other players' GUIDs are recorded only in `FP` lines, with the players' names, for the players in a fight the combat log shows (owner's call, 2026-12-02: "I want everything with combat and the combat log parsed and uploaded"). A creature's or object's GUID is not recorded either; its corpse key, a hash of it, is, and the `FT` instanceKey keeps three of its fields. Other players
appear by name in `GM` lines, for the players you group with (owner's call,
2026-11-19), in `ML` lines (the recipient of mail you send, the sender of mail
you take) and in `TR` lines (your trade partner). Loot rolls and receipts name
the group members who made them, in `LT` and `LD` lines (owner's call,
2026-11-20: "track loot rules and droprates/attribution per character in the
group"); loot chat text is read only to fill those fields and is never stored.
The social lines name other players too (owner's call, 2026-11-20: "store it
all it's fine"), by character name only: the inviter in `GI` and `GU`, group
members and ready check answers in `GL` and `RC`, friends and ignored players
in `FR`, a player you inspected in `IV` and the gear they wear in `IG`, the players a /who search lists in `WH`, the other rows of a battleground scoreboard in `BO`, the character a hardcore death notice names in `HD` (owner's call, 2026-11-21: "fine to record others"), the challenger of a to-the-death duel
in `DQ`, and the names in `CM` lines of character communities and guilds.
Never recorded in them: chat text and whispers (chat is counts in `CT`, plus
the few words of `WD`), guild notes, the message of the day and rank names,
calendar titles, community descriptions and messages, group finder titles and
comments, friend notes, and anything from the Battle.net friend list or a
Battle.net community (only counts in `FC` and an unnamed `CM`).
Macro text, key binding strings, the names of custom chat channels (`GPX c` writes `custom`), the text of guild chat
and the names in a guild's loot and achievement notices are never recorded: `HW u` and `INP` hold counts and a few
setting names, `GPX g` counts the notices without reading them. Other players also appear by character name only in
`IH` (the inspected player), `FW` (the player you followed), `DX` (a group member who died and, in PvP, their killer),
`DS` (`targetName` when `targetKind` is `p`), and `DM` (`segmentName` in PvP); a creature in `DR` is its id and corpse
key, never its GUID, and `DM e` writes a creature id or class file rather than a player name.
The receiver of boss loot in your group is named in `EL`, as in `LT`.
Nobody else is named: not auction sellers or bidders, not the roll winners of
other groups. Your own chat is reduced to counts of a few words. The one text
you type that is kept is the note of a pin (`PN`), which you write for the
record; it uploads with the `client` group, which you can turn off.

## Imported history

Imported history is a third kind of record beside lifetime and observed numbers (the data rule of
2026-11-21). The companion reads TradeSkillMaster's saved variables (`TradeSkillMaster.lua`: the sales,
purchases, income and expense accounting and each character's gold log) and its expired and cancelled auctions),
Auctioneer's BeanCounter (`BeanCounter.lua`: `completedAuctions` and `completedBidsBuyouts`) and Mastercraft's
daily history (`Mastercraft.lua`: `history[<GUID>][<day>].g`, the last balance of each day) from every game account
folder, and writes what Scarlet did not record itself as `YG`, `YS`, `YB`, `YM` and `YU` lines.

- A record is dropped when Scarlet has the same thing from its own lines or from history read in earlier: an auction
  sale or purchase that matches an `AV` invoice (item, count, amount within a copper a unit, 48 hours), a purchase that
  matches an `AU y` line, a vendor sale or purchase whose counts match `I` and `VB` lines within a minute, money that
  matches an `M` line within 90 seconds, and a gold point within 15 minutes of a balance Scarlet recorded.
- Mastercraft's day is the PC's local calendar date. Its balance becomes a `YG` line at the last second of that local
  day on the PC's clock, so two PCs write the same line, and is dropped when Scarlet has an `M` balance in that local
  day or another `YG` point falls in it. Its daily skill ranks are not read: a rank is a maximum, and Scarlet's `SK`
  and `SL` lines hold the same ranks (87 of 87 day and profession cells equal on the owner's data).
- TradeSkillMaster writes an expired or cancelled auction when its mail hook takes the returned item, so a mail taken
  another way leaves no row and its counts are a floor. Each row is one `YU` line, keyed by its own item, stack size,
  character and time.
- The companion keeps every imported record it has read in an archive per character, `imports/archive.tsv`, one
  record per line key. A record that leaves the addon's file stays in the archive (Mastercraft keeps 35 days of
  history, TradeSkillMaster 180), an unreadable file adds and removes nothing, and the payload is built from the
  archive with the drop rules above applied on every export.
- Imported records are never added to earned, spent, kills or any other observed number, and no public board reads
  them. They have their own sharing group, `imports`. Addon counts (below) are the one kind of addon data that is
  added to Scarlet's totals (owner, 2026-11-22).
- Per character, `imports/view.json` (the pages' view of the records) and `imports/payloads/import.scl` (the upload
  payload, header `scarletimports	1	<Name-Surname>`, then `<epoch ms>	<code>	<fields...>`) replace themselves on
  every export. `overview.json` and `Digest.lua` carry the view as `imported`: `sources`, `first`, `last`, `sales`,
  `sales_copper`, `buys`, `buys_copper`, `dropped`, `gold` (one point a UTC day), `recent`, `items` and `days`.
- The BeanCounter reader follows the order BeanCounter packs a completed auction in (stack, money, deposit, fee,
  buyout, bid, buyer or seller, time, reason, house); an entry in another layout is counted and left out.

## Addon counts

Other addons count things Scarlet counts too: casts and catches, kills, dungeon runs, experience by level. The
companion writes each additive statement such an addon makes as a `YC` line, group `counts`, so a player's history
from before Scarlet, and from moments Scarlet missed, is added to the same totals (owner, 2026-11-22: "part of our
total scarlet data on the web and in the app", "marked as addon data", "we do not duplicate data"). Which of
Scarlet's metrics each field equals, and how the server keeps a count from being added twice, is scarlet-web's
DESIGN.md, "Addon counts". Non-additive facts (a record weight, a first catch) are never `YC` lines; they stay in the
addon's own group, such as `fishing`.

```
<epoch ms of the window's end>	YC	<origin>	<store>	<scope>	<window>	<kind>	<from>	<to>	<dims>	<amounts>
```

- **origin**: the addon, as a short key: `fl` The Fishing Log, `ff` ForeverFishing, `mc` Mastercraft, `nf`
  NaowhForever, `fdj` ForeverDungeonJournal, `rxp` RXPGuides, `tsm` TradeSkillMaster.
- **store**: tells two histories of one addon apart, and is only a value the addon never rewrites while it keeps its
  records. `fl` and `ff` session lines have an empty store: a session is its character and its end. `mc` `life` lines
  use `life.since` for fishing and an empty store for `herb` and `ore` (Mastercraft's account-wide `nodes`, whose
  oldest time moves when a node is gathered again). `rxp` level lines use the profile's `trackedGuid`. `fdj` run lines
  use `<id>:<created>` of the run, since a run's `id` starts again at 1 when the addon's file is deleted. `nf` boss
  kills have an empty store: a kill is its character, its encounter and its second.
- **scope**: `c`, or `a` for a total the addon keeps for the whole game account. An `a` line names no character and
  no account, and is written with the same text into the payload of every character of that folder the companion
  exports.
- **window**: `event` (`from` = `to`), `session`, `day`, `level` (`from` and `to` are the times the level was
  reached and left; `from` equals `to` when the addon began inside the level, and a level still open is not written)
  or `life` (`from` is the store's start, empty when it has none; `to` is the modification time of
  the saved-variables file).
- **kind**: what is counted: `fishing`, `kill`, `run`, `xp`, `herb`, `ore`, `boss`, and others as integrations add them.
- **from**, **to**: epoch seconds on the addon's clock, as the addon stamped them.
- **dims**: `key=value` pairs joined by `;` (`zone=`, `item=`, `npc=`, `level=`, `quest=`, `instance=`, `encounter=`), or empty. A store writes each
  window once: one line with no dims, or lines split by the same dims that add up to the whole. `fl` and `ff`
  sessions are one line with no dims. RXPGuides writes per level one `kill` line (`level=`) and one `xp` line per
  quest turned in (`level=`, `quest=`, quest XP only); ForeverDungeonJournal one `run` line per closed run
  (`instance=`, the instance map id), never joined by the companion. NaowhForever writes one `boss` line, window
  `event`, per kill time it keeps for a boss (`journalKills[<guid>][<encounterID>].at[i]`, `encounter=`, the
  journal's encounter id, the same id as the `E` and `B` lines), for the character its `charGuid` names.
- **amounts**: `metric=number` pairs joined by `;`, with the addon's own field names mapped to Scarlet's metric names
  (`casts`, `landed`, `items`, `unknown` for fishing; `attempts` for `herb` and `ore`, the gathering attempts of
  Scarlet's `gathers` rows; `kills` for `kill`, `xp` for `xp`, `runs` for `run`, `bosses` for `boss`, always 1). A field DESIGN.md does not map is
  not written: RXPGuides' mob XP and deaths and ForeverDungeonJournal's kills, XP, money and deaths are not, nor NaowhForever's kills past its 10 kept times per
  boss, fight times, records, rare kills, party or loot.

The companion keeps every record it has read in an archive per character, `counts/archive.tsv`, one record per key
(origin, store, scope, window, kind, dims, to, and from for `life`). The archive keeps the addon's own numeric fields
as read, not the mapped amounts; the payload maps them on every export, so a corrected mapping reaches records the
addon has since wiped. A key read again with other values replaces its record. A record that leaves the addon's file
stays in the archive, so an addon that wipes or caps its history takes nothing back. An unreadable file or a missing
table adds nothing and removes nothing. `.bak` files are never read. A `life` total is archived at most once per UTC
day, and only when it changed. Other players' names are dropped before a record enters the archive.

- Per character, `counts/payloads/counts.scl` (header `scarletcounts	1	<Name-Surname>`, then
  `<epoch ms>	YC	<fields...>`) is rebuilt from the archive on every export.

## The Fishing Log

The companion reads The Fishing Log's saved variables and writes what they hold as `J` lines, group `fishing`: the
character's file (`<account>/<realm>/<Name-Surname>/SavedVariables/TheFishingLog.lua`, table `TheFishingLogChar`)
and its game account's file (`<account>/SavedVariables/TheFishingLog.lua`, table `TheFishingLogDB`).

- From the character: the profile (`JP`), the best fish at each spot (`JR`), the journal (`JJ`), each species by zone
  (`JZ`), every fishing session with its waters (`JH`, `JW`), bounty progress, results and standings (`JB`, `JX`,
  `JY`), finds (`JF`), feeding frenzies (`JQ`) and the Higher or Lower game (`JG`).
- From the account, on every character of it that has a file of its own: the shared record book of every spot, all
  time and per season (`JK`), the spots (`JN`), fish names (`JI`), the bounty boards and targets the addon heard
  (`JO`, `JT`), the anglers it met with their factions (`JA`, `JE`), frenzy reports (`JD`), fish schools (`JU`), the
  zone survey (`JV`, `JC`, `JM`), catch skill (`JS`), skill-ups (`JL`) and champions (`JCH`).
- Not read: settings, notices, the addon's sync and migration bookkeeping, its outfit links and its macro backups.
- Every line is a snapshot of what the file holds now. A line has the time of the thing it describes (a catch, a
  session's end, a period's start); a line with no time of its own takes the profile's time (character) or the time
  the account's data was last saved (account). The character's own name stays as it is; other anglers are written
  `First-Last`, with any realm suffix the addon kept removed.
- Per character, `fishing/payloads/fishing.scl` (header `scarletfishing	1	<Name-Surname>`, then
  `<epoch ms>	<code>	<fields...>`) replaces itself on every export, and is removed when the character has no file.
- Every catch with its weight is the addon stream's `fl C` line (ADDONS.md), not a `J` line: The Fishing Log keeps
  only the best of each.

## Companion output

For each character `Name-Surname`, under the output folder:

- `Name-Surname/scarlet.txt`: every exported event, one per line, appended in
  chunk order:

  ```
  2026-11-19 19:02:13.42  kill      Defias Thug (116) by you
  ```

- `Name-Surname/payloads/<firstSeq>-<lastSeq>.scl`: the upload payload for one
  export run. zstd (level 19) of UTF-8 text: one header line
  `scarlet\t1\t<Name-Surname>`, then each event as
  `<epoch ms>\t<code>\t<fields...>`.

`state.json` in the output folder records the last exported `q` per
SavedVariables path.

- `Name-Surname/tables/`: every event in every payload as relational CSV
  (UTF-8, header row, RFC 4180 quoting), rewritten in full on each export:
  - `events.csv`: `ms, session, code, f1 .. f12, map, instance, zone,
    subzone, x, y, tags, loot_rule, loot_threshold, group_size`. tags lists
    the context tags on at that moment, joined by `|`. loot_rule,
    loot_threshold and group_size are the loot rule in force (see Context),
    group_size empty while unknown. f13 and later fields are joined into f12
    by tabs.
  - `sessions.csv`: `session, start_ms, end_ms, ended (1 when ES was seen),
    build, class, race, level_start, level_end, events`.
  - `names.csv`: `kind, id, name`. kind: `n` npc, `s` spell, `i` item,
    `c` currency, `q` quest, `k` skill, `w` statistic, `a` achievement, `o` gossip option, `f` faction, `p` PvP scoreboard stat, `t` flight point, `g` talent tab.
  - `stats.csv`: `ms, session, key, value, reason` from `SC` and `SX`.
  - `statistics.csv`: `ms, session, id, value, number` from `WS`. number is
    the value as an integer (copper for money) when it parses, else empty.
  - `talents.csv`: `ms, session, level, group, node_id, entry_id, spell_id,
    spell, tab_id, tab, rank, old_rank, max_ranks, kind, point_no` from `TA`.
    level is the last `S` or `L` before the line. tab_id is the tab the client
    shows; a line from an addon older than `TV` and `TD` has its tab taken
    from the node's `TD` line when the first group it names is not a `TY` tab.
    kind: `baseline` (the group's ranks as read at the start of a session),
    `pick`, `refund`, `swap` (another entry of a choice node), `unseen` (a
    baseline that differs from the ranks the earlier lines left). point_no is
    the points the group holds after the line, empty on a baseline.
  - `drops.csv`: `npc, npc_name, item, item_name, rule, threshold,
    group_size, kills, looted, drops, quantity, rate`. One row per creature
    and item that dropped at least once, for each loot rule (method,
    threshold, group size) the creature was killed or looted under. kills is
    `K` lines; looted is the first-read `LO` and `LW` lines of kind `c` for
    that creature with an item list (older lines have none and count nowhere;
    a second read of the same corpse, such as skinning, counts nowhere). Only
    corpses you opened, or a group member's Scarlet reported, are seen, so
    rate is drops per corpse looted, under each rule; drops is the corpses
    the item came from; quantity is the total; rate is drops divided by
    looted. A rule with no drop of the item shows drops `0`. Coin and
    currency in a window are not items.
  - `attribution.csv`: `character, rule, threshold, group_size, items,
    quantity, poor, common, uncommon, rare, epic, legendary, unknown,
    rolls_won, rolls_lost, rolls_passed`. One row per player and loot rule.
    items is receipts (`O` for you, `LT` for the others), quantity their
    stack sizes, and the quality columns split items by `IQ` (`legendary`
    includes anything above; `unknown` when no `IQ` line exists for the
    item). Rolls are one per player and item within 60 seconds, from `RL`,
    `RW` and `LD`, and a win or loss closes one, so a second copy of the same
    item is its own roll: won if they won, else lost if they rolled, else passed.
