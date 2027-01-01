# All The Things Companion - ATT Compass

**A completionist's guide for WoW Forever.** ATT Compass shows what you still miss and leads you to it with an arrow, zone by zone, until your character or your whole account is 100% complete. It works on top of [ALL THE THINGS](https://www.curseforge.com/wow/addons/all-the-things).

ALL THE THINGS (ATT) knows what there is to collect: quests, appearances (transmog), recipes, mounts, pets, reputations, achievements, flight paths and exploration. ATT Compass turns that into the next step: who to talk to, where they are, and what you get there.

**ATT is required.** Compass reads its data live, so new items and quests show up when ATT is updated.

This is an independent addon. It is not made by the ATT team.

## What it does

- **An arrow that leads you there:** which way, how far, and a picture and the name of who to look for. With Shortest Path Forever it follows the way on foot, around mountains, water and walls. Next to it is the item a quest needs, one click to use it. A small button on your step opens its quest.
- **What a quest really needs:** a key or another item you need on the way comes first, with who has it. Once you carry it, the arrow goes on to where you use it. A disguise or another condition is said before you walk up to somebody, and a dungeon by name, with the arrow to its entrance.
- **Dungeons in as few runs as possible:** one quest is no reason to go in. Compass first leads you to the other quests for that dungeon, then there is one step for all of them. You can always go sooner.
- **Only what you can do now:** a quest that needs another one, a level or an item waits until you have it. So do new quests while your quest log is full, and the panel says how many.
- **Mob drops along the way:** when a mob can drop something you need, you see it while it is around and kill it as you pass. Only what is left at the end of the zone becomes a step of its own.
- **Your steps on screen:** how far the zone is, and every step in order to scroll through. The order stays as shown unless another way is shorter, and where your quests get handed in later is already in it, in grey. Each has its own color and sign for what to do (turn in, kill a rare, buy, explore) and the icons of what you get.
- **Looks in your bags:** what dropped is no longer a step, and Compass reminds you to equip it or sell it to a vendor for its look. At a vendor one button does that, after you have seen the list.
- **Never miss a rare:** when one you still need something from is near, you hear a sound, a large message says which one, and it gets its own box with its portrait. Click it to target and mark it. No sound or message for the ones you are done with.
- **Find who you are looking for:** click the picture next to the arrow, or press a key, to target them and put a mark above their head once they are in range.
- **Errands in other zones:** when a step leads you to another zone, your steps stay with the zone you came from. What you can get there on the spot, like recipes and appearances, comes along. New quests there wait until you do that zone. One click on the line below them switches to the zone you are in.
- **Auction house:** what you have to hand over is a step of its own first: buy it when you are in a city with an auction house, collect it from the mailbox, then hand it in. For anything else that can be traded, right-click a step and choose "I'll buy this one", and it goes away until you have it. Your step says when players can sell you the item, and at the auction house you get a list of what your zone still needs. Compass only searches, you do the buying.
- **What you can do right now:** in boxes above the steps: your step in full, and what else there is to do around it, with what is still missing and who has it. They stay put while you run around there.
- **Guide me through this zone:** one area at a time: everything there, handed in, then on to the next. When the zone is done, what it still has for you elsewhere is planned as one trip, including the quests that opens. A quest with enemies all over the zone waits until you are done near them. A quest with a timer goes before everything else. It waits with quests that need a higher level, more profession skill or another quest first, and when you have to choose something before you get one (armorsmith or weaponsmith), that comes first.
- **Travel help:** when a step is far away, the arrow first leads you to the quickest flight, boat or zeppelin, or says when to use your Hearthstone. On the flight map it points at the place to fly to.
- **Your goal:** finish everything on this character, or everything on your account. The arrow, the route, the lists and the bars follow it. For your account it also shows which of your characters can do what is left. Things for professions a character doesn't have are not part of its numbers, and the tooltip of the progress bar says how many those are.
- **The whole game:** lists of everything here, in all zones and dungeons, with what is done and what is still missing, and a search through all of it.
- **Your way:** skip or hide any step and bring it back later, leave out rares, PvP, Waylaid Crates, dungeon quests, or appearances, recipes, mounts, toys and pets from vendors as a whole (rares you leave out are still pointed out), see your steps on the world map, and choose in the options what is on your screen.

## Even better with

Compass works on its own. These free addons are optional:

- **[Questie](https://www.curseforge.com/wow/addons/questie):** exact spots for more quests, which vendors sell the ordinary armor and weapons you miss, which quest has to come first, what a quest will ask of you, and the arrow follows NPCs that walk around.
- **[Shortest Path Forever](https://www.curseforge.com/wow/addons/shortest-path-forever):** the arrow leads you around mountains, water and walls instead of straight through them, and routes are planned by how far you really walk.

A welcome window shows you once what they add and whether you have them. You find it again with `/compass addons`.

## Commands

| Command | |
|---|---|
| `/compass` | Open or close the window |
| `/compass options` | Open the options |
| `/compass addons` | Show the welcome window: which addons make Compass better, and whether you have them |
| `/compass route` | Start or stop the route through this zone |
| `/compass arrow` | Show or hide the arrow |
| `/compass steps` | Show or hide the steps |
| `/compass stop` | Stop guiding |
| `/compass testrare` | Show the alert for rares, without a rare |
| `/compass scale 1.1` | Resize the window, arrow and steps |
| `/compass unhide` | Bring back everything you hid |
| `/compass reset` | Bring back hidden steps and reset the positions on screen |
| `/compass debug` | Show details for a bug report |

All options are in the game under Options > AddOns > ATT Compass, or behind the cogwheel in the window. There is also a minimap button, and three key bindings under "ATT Compass": open the window, skip a step, and target who the arrow points to.

## Installing by hand

1. Download `ATTCompass-v….zip` from the [latest release](https://github.com/FrederikStenbergPedersen/ATTCompass/releases/latest), not "Source code".
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns`, so that you get a folder called `ATTCompass` there.
3. Install ALL THE THINGS too, and restart the game.

## Good to know

- The arrow only knows the way on foot with Shortest Path Forever installed. In combat it can't look up a new way, so the arrow keeps to the last one.
- Without Shortest Path Forever, routes are planned in straight lines. The distances in the lists always are: they don't know about mountains, water, or floors above and below you.
- The addon's own text is in English only.
- Compass only knows your other characters once you have logged in to them with ATT on.

## Reporting a problem

Please include what `/compass debug` prints, the zone you were in, and your ATT version.

## Licence

[MIT](LICENSE)
