# All The Things Companion - ATT Compass

A simple "what do I do next?" window and arrow for **WoW Forever**, on top of [ALL THE THINGS](https://www.curseforge.com/wow/addons/all-the-things).

ALL THE THINGS (ATT) knows everything there is to collect. ATT Compass turns that into the next step: who to talk to, where they are, and what you get there.

**ATT is required.** Compass reads its data live, so new items and quests show up when ATT is updated. Questie is optional: when it is installed, Compass also uses its positions, and it knows where NPCs that walk around go, so the arrow can lead you along their way. [Shortest Path Forever](https://www.curseforge.com/wow/addons/shortest-path-forever) is optional too: with it, the arrow follows the way on foot around mountains, water and walls.

This is an independent addon. It is not made by the ATT team.

## What it does

- **What's next:** the steps you can do now in your zone, best first.
- **Guide me through this zone:** the arrow leads you from step to step through the whole zone, one area at a time: everything there, handed in, then on to the next. A quest with enemies all over the zone waits until you are done near them.
- **An arrow that keeps it simple:** which way, how far, and a picture of who to look for.
- **Your steps on screen:** how far the zone is, every step of the route to scroll through, with a color and sign for what to do (turn in, buy, kill a rare) and the icons of what you get, and above it in boxes what you can do right now: which quest to pick up, which recipe to buy, and what else is close by, with what is still missing and who has it.
- **Next to the arrow:** the item a quest needs, one click to use it.
- **Travel help:** flight paths you know, boats and zeppelins.
- **Goals:** choose what you want to finish, everything on this character or everything on your account. The arrow, the route, the lists and the bars follow it. For your account it also shows which of your characters can do what is left.
- **Search** through everything you are missing, in every zone and dungeon.
- Skip or hide any step, and bring it back later.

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
| `/compass scale 1.1` | Resize the window, arrow and steps |
| `/compass unhide` | Bring back everything you hid |
| `/compass reset` | Bring back hidden steps and reset the positions on screen |
| `/compass debug` | Show details for a bug report |

All options are in the game under Options > AddOns > ATT Compass, or behind the cogwheel in the window. There is also a minimap button, and two key bindings under "ATT Compass".

## Installing by hand

1. Download `ATTCompass-v….zip` from the [latest release](https://github.com/FrederikStenbergPedersen/ATTCompass/releases/latest), not "Source code".
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns`, so that you get a folder called `ATTCompass` there.
3. Install ALL THE THINGS too, and restart the game.

## Good to know

- The arrow only knows the way on foot with Shortest Path Forever installed. In combat it can't look up a new way, so the arrow keeps to the last one.
- The order of a route, and the distances in the lists, are always straight lines. They don't know about mountains, water, or floors above and below you.
- The addon's own text is in English only.
- Compass only knows your other characters once you have logged in to them with ATT on.

## Reporting a problem

Please include what `/compass debug` prints, the zone you were in, and your ATT version.

## Licence

[MIT](LICENSE)
