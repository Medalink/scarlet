# Scarlet addon

The WoW Forever addon that records what a character does. [README.md](README.md) says what it records and shares.
[docs/FORMAT.md](docs/FORMAT.md) is the line format that the desktop app
([scarlet-app](https://github.com/Medalink/scarlet-app)) and the website
([scarlet-web](https://github.com/Medalink/scarlet-web)) both read: change it before changing any side that reads it.

## Rules

- No unit or feature tests. `ship` runs the gates: LuaLS at Hint level over `addon/` with `.luarc.json`, every
  `addon/Scarlet/*.lua` compiled by `luajit -bl` (Lua 5.1), and the guardrails (`node tools/guardrails/check.mjs`, the
  checks named in Forever API traps below). Run the guardrails before committing.
- A new line code ships in this order: FORMAT.md here first, then its row in scarlet-web's `docs/groups.tsv` at once,
  then the `scarlet-part` revision in scarlet-app. scarlet-web's `part-groups` gate reads FORMAT.md on this repo's
  GitHub main and fails both ways, on a code in no group and on a group code FORMAT.md lacks, so the row never ships
  first. This repo has no such gate: until the row lands, scarlet-web ships that touch `part/` or `docs/groups.tsv` fail.
- Change only the surface the report or design names. A piece several screens share changes for all of them: list its
  users, make the change opt-in for the screen named, and check one other user on the real surface before shipping.
- Agents cannot run the game. On medaviper the game loads `E:/Dev/scarlet/addon/Scarlet` through a junction and the owner
  plays from it: never edit that checkout or switch its branch. Work in a worktree; after a ship, `git -C E:/Dev/scarlet
  pull` brings the change to the game. A change loads on `/reload`; a new file or TOC line loads only after a full client
  restart. Until the owner's next export shows the new lines, the ship note says the change passed static checks only and
  was not seen in game.
- This repo is public. Never commit Blizzard's art. Never put a real player name in the repo, a doc, a screenshot or a
  commit message; examples use `Name-Surname`.
- Never name the owner's local game-file tooling, its folders or its paths in a file, a comment or a commit message. Do
  not name other companies' addons, apps, websites or data services, except the game and its maker (World of Warcraft,
  Blizzard), the addons whose data Scarlet records or reads prices from (`docs/ADDONS.md`, "Imported history" in
  `docs/FORMAT.md`, the Loot HUD's price sources in the README), OpenMap, BugGrabber (Scarlet reads its own errors from
  BugGrabber's announcements), and the sites it publishes to (CurseForge, Wago, GitHub).
- A feature that is off costs nothing: no events, hooks, tickers or frames are built for it until it is turned on. A new
  setting defaults off; an existing setting keeps its default. Enforced by judgment only.
- Land every change with `ship`. Open no pull request and run no push to main by hand.

## Forever API traps

Forever runs the modern client (Interface 16001, Lua 5.1). Check every change against this table. "guardrails" is
`node tools/guardrails/check.mjs`, a `ship` gate. An exception is a comment on the line or the line above,
`-- guardrails-allow: <check> [until YYYY-MM-DD] by <approver>: <reason>`; a tag that is malformed, past its date or
excuses nothing fails the run.

| Rule | Enforced by |
| --- | --- |
| Call the `C_` function a removed or deprecated global points to, with no fallback to the old name (`C_Spell.GetSpellName`, not `GetSpellInfo`). | guardrails `forever-api`, for the names in `tools/guardrails/forever-lacks.txt` (rebuild it with `forever-lacks.mjs` after a client update). A call, an alias, `_G.X`, `_G["X"]` or `hooksecurefunc("X")` fails; a test of the global (`if X then`, `type(X)`) or a local of that name passes. Not seen: `_G[name]` with a computed name; a local declared in another scope of the file counts. |
| Read a replacement's signature in Blizzard's API documentation first: the returns often differ. | judgment only |
| Deprecated globals such as `SendChatMessage` and `DoEmote` are Lua wrappers that call the `C_ChatInfo` function, so hook only the `C_` one. | judgment only |
| Wait for the end of combat with `ns.Defer(key, fn)` (Core.lua), never by registering `PLAYER_REGEN_ENABLED`. A file that registers `PLAYER_REGEN_DISABLED` too, to track combat or record a fight, may register both. | guardrails `regen-deferral`: a `RegisterEvent` argument, a handler-table key or the event name stored anywhere else fails. Not seen: an event name built at runtime; in a file that registers both, every frame passes. |
| Unit, aura, chat and combat values can be secret in instances and fights. Pass each through `issecretvalue()` (Core's `ns.Plain`, or a local `Str`/`Num` like Capture.lua's) before any arithmetic, comparison, `format` or table index. | judgment only |
| Check `InCombatLockdown()` before touching a secure frame or calling `CheckInteractDistance`, which raises the blocked-action popup even inside `pcall`. Check `C_ChatInfo.InChatMessagingLockdown()` before sending chat. | judgment only |
| `UnitName`, `UnitFactionGroup` and `UnitLevel` can be nil at file load on a cold login. Read them in `PLAYER_LOGIN`, `PLAYER_ENTERING_WORLD` or later. | judgment only |
| A world map overlay takes its level from `WorldMapFrame:GetPinFrameLevelsManager()`, never the canvas level plus a constant: Blizzard's pins start near 2000. | judgment only |
| Names are First Surname with a space. `Enum.BagIndex.Keyring` is -1. `GetLootSourceInfo(slot)` returns guid, count pairs. `C_TaxiMap.GetTaxiNodesForMap` reports flight points the character has not found as reachable. | judgment only |
| Change a client setting (CVar) only behind an option whose label names it, and set it back when Scarlet no longer needs it, as `Capture.lua` does with `advancedCombatLogging`. | judgment only |
| An `OnUpdate` handler adds up `elapsed` and works once a step has passed (`DRAG_STEP`), or the code uses `C_Timer.NewTicker`. Addon forums reject a handler that works every frame. | judgment only |

## Fixed data

A coordinate, ID, rate or level written into a table comes from the client at runtime or from a named source, never from
memory. A generated table opens with a source-link block naming the source and the script that built it, as
`DungeonData.lua` does. A number that is not the client's own, such as a measured time or a rate from another version of
the game, is an estimate, and the text the player sees says so.

## Review before shipping UI

Read the change as a hostile reviewer and fix what you find:

- Each number traces to its source, and each estimate says it is one.
- No frame covers the minimap, the quest tracker, the action bars or the chat, and the player can move and hide it.
- A player who never read the code understands each label.
