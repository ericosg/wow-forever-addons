# Character Journal

Saves a readable record of your character to disk, so it can be studied outside the game: by you, by a script, or by an assistant you chat with about your character.

It only reads. It has no window, changes nothing in the client, and observes Blizzard's frames through `hooksecurefunc`.

## What is recorded

Written to `WTF\Account\<ACCOUNT>\SavedVariables\CharacterJournal.lua` on every `/reload` and logout, one record per character (keyed by GUID):

| Section | Contents |
|---|---|
| `character` | name, class, race, level, experience, rested experience, money, zone, hearthstone, guild |
| `stats` | primary stats, armor, attack power, damage, crit, dodge, haste, mana regeneration, resistances |
| `equipment` | every worn item with its full tooltip, a stat summary and durability; empty slots |
| `bags` | every carried item; equipment keeps its tooltip and stats |
| `bank` | the same for the bank, as last seen with the bank window open |
| `quests` | the quest log with objectives, complete and failed flags |
| `completed` | every completed quest ID, with titles as the server supplies them |
| `skills`, `reputation`, `spells`, `talents`, `pet`, `currencies` | as shown in the character windows |
| `professions` | every recipe of each profession (known or not, difficulty colour, reagents), as last seen with that profession's window open |
| `journal` | what happened, in order: quests accepted, turned in, abandoned and failed, level ups, deaths, zone changes, sessions, auction purchases and postings, your own notes |
| `loot` | the last 300 lines of loot chat |
| `auction` | the last 15 auction house searches (query and up to 400 rows as shown, with stats and prices), the individual auctions of the last 40 items you opened (buyout, time left, seller) and your own auctions |
| `errors` | the last error of any section that could not be read |

The game keeps no history of abandoned or failed quests, deaths or level-up times, so the journal starts on the day the addon is installed.

## Reading the record

`tools/journal.lua` in this repository prints any part of the record as compact text (Lua 5.1; the binary's download link is in `kb/03-workflow.md`):

```powershell
$env:JOURNAL_SV = "C:\Program Files (x86)\World of Warcraft\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\CharacterJournal.lua"
tools\bin\lua5.1.exe tools\journal.lua summary
tools\bin\lua5.1.exe tools\journal.lua gear
tools\bin\lua5.1.exe tools\journal.lua recipes "mithril"
tools\bin\lua5.1.exe tools\journal.lua ah
```

The commands are listed at the top of the script. Its output is short enough to paste into a conversation with an AI assistant, or an assistant with file access can run it itself; that is what the addon was written for ("which of these auctions is an upgrade for me?", "what can I craft from what is in my bank?").

The file contains your character's name and GUID, and the names of sellers whose auctions you opened. Share its contents with that in mind.

## Slash commands

| Command | Effect |
|---|---|
| `/cj` | Help |
| `/cj status` | What has been recorded, and any section that failed |
| `/cj save` | Read everything again now (it still reaches the disk only on `/reload` or logout) |
| `/cj note <text>` | Add a note to the journal |
| `/cj debug` | Toggle debug output |

## Settings

None. Saved in `CharacterJournalDB`.

## With other addons

Works alone. With AuctionStatFilter installed, a saved search is the list after its stat filter, and the minimums in force are saved with the query.

## Status

Verified in game on 2026-12-03 (build 71139, level 33 hunter, together with AuctionStatFilter, AuctionSuffixPrice and ForeverDevKit; 0 Lua errors and 0 blocked actions across the day's sessions):

- Every section was recorded on the first run: character, stats, 18 equipped items, bags, the bank (three tabs), 33 active and 350 completed quests (347 with titles after one pass), skills, reputation, spells, talents, pet and currencies.
- Professions: five recorded, 275 engineering recipes with known and unknown ones, difficulty and reagents.
- Journal: quest turn-in, deaths, recipes learned, auction purchases and postings, zone changes and sessions were all recorded as they happened, including inside a battleground.
- Auction searches with their query, category, filters and rows.
- 0.2.3 fixes held in a second battleground: four deaths journalled once each, and no other player's loot lines.
- 0.2.4 and 0.2.5 held over an afternoon of searches: each query landed on its own search, also right after a favourites list, and rows survived leaving the Buy tab.
- 0.2.6: worn weapons and auction rows carry damage range and speed (`42 - 79 Damage / Speed 3.00`); a 348-row weapon search was saved complete.
- 0.2.7: opening a browse row saved that item's auction with buyout, time left (`Long`) and seller.
- An abandoned quest was journalled.

Passed the offline gate only:

- 0.2.2: quitting the game keeps the last good record. At a real quit `PLAYER_LOGOUT` fires after the character has left the world, and money and experience read 0.

Not yet seen in game: a quest failing, the character's own auctions (the Auctions tab was not opened), a `/reload` in combat.

Known limits: an auction purchase is journalled without the item's name (the event carries only an auction ID; the loot line that follows names it). Unlearned recipes come without their required skill.
