# WoW Reimagined Client Patch

Keeps your WoW Reimagined client up to date, then starts the game.

This is only for the WoW Reimagined realm. The regular realm has its own patcher.

## Setup

1. Make a copy of your WoW folder and name the copy exactly `wow reimagined`
2. Download **ReimaginedPatcher.bat** and **reimagined-patcher.ps1** from this page
3. Put both in the `wow reimagined` folder, next to `Wow.exe`
4. Double-click **ReimaginedPatcher.bat** every time you want to play

## What it changes in that folder

- Installs the game patches in `Data` and the server addons in `Interface\AddOns`
- Replaces the Talented addon with this realm's version, where you pick your three talent trees
- Removes the regular realm's patcher (`WoWPatcher.bat` and `patcher.ps1`)
- Removes the BotPanel and DungeonClear addons, because this realm has no bots

Your other addons are left alone. It refuses to run in a folder with any other
name, so it cannot change your regular client.

It also updates itself. If the update server cannot be reached, the game starts
with the files you have.
