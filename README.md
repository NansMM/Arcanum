# Arcanum

An Arcane Mage HUD for World of Warcraft: Forever. It shows your procs, your Arcane Blast charges, your Heating Up stacks, your active buffs and your pre-combat reminders around your character, so you can read them without looking away from the fight.

![Preview of the Arcanum HUD](docs/preview.png)

*Preview built from the addon's own textures: the character is a silhouette, icons are flat colors, and plain arcs stand in for the rune arcs, which are a game image. Left: the Arcane Fire peak, with everything up at once. Right: out of combat, with three reminders. In game: `/arc demo`.*

## What it shows

- **Left: Clearcasting. Right: Missile Barrage.** Each proc is a large **rune arc**, the one Blizzard painted for the Arcane Missiles proc alert: purple for Missile Barrage, tinted blue for Clearcasting. The arc is the timer: it empties from top to bottom as the proc runs out, with the seconds left inside its curve. For the last three seconds the whole arc turns white and the number grows. No proc, nothing on that side. When the proc fires, a light wave leaves the arc.
- **Above: Arcane Blast charges**, only while you have some. One crystal per charge; at four charges, the maximum, they brighten. Below them, a bar empties over the 18 seconds of the charge window, with the seconds left; it turns red when the window is about to close.
- **Above the charges: your active buffs.** Presence of Mind, ringed in green, reminds you that your next spell is instant; Eureka, ringed in gold, and Arcane Power, ringed in purple, show their time left. One active: centered; several: side by side.
- **Below: Heating Up**, if you know Pyroblast. One fire crystal per stack, lying in a third arc that empties from left to right with the seconds left. At three stacks the arc turns gold and a sound plays. A Fire Blast at three stacks restarts the timer.
- **Below, out of combat: reminders**, when there is no Heating Up. The icon of whatever is missing before you pull: Arcane Intellect, your armor, and what is left to conjure: water, food, mana gem. Only conjured items count (bought water does not excuse you from conjuring), and for the gem it is the best one you can conjure that is expected. Nothing missing, nothing shown. While resting in a city, reminders wait until you leave or target an enemy.

The HUD is centered on the screen, where your character stands. The "Spread" setting (or `/arc spread 150`) moves the zones closer or further; `/arc lock` lets you drag the whole thing.

Arcanum only displays. It does not advise a rotation and never casts anything.

## Settings

`/arc` opens a picture of the HUD: click a zone to set it up, or the character for the whole HUD (size, spread, sounds). The picture follows your changes.

- Each zone has its own size, and can be hidden.
- Clearcasting, Missile Barrage and Heating Up each have a shape: the **arc** (default), the spell's **icon** with its time left, or **both**. Their light wave and their sound are set there too.
- Arcane Blast charges: with or without the bar of the 18 seconds.
- Active buffs and reminders: each one can be turned off on its own.

## Sounds

A sound plays when a proc fires, and at three stacks of Heating Up. They are game sounds: the Arcane Missiles sound for Missile Barrage, the Clearcasting spell sound for Clearcasting, Flamestrike for Heating Up. `/arc sounds` plays them.

You can pick others in the settings (`/arc`): click the proc on the picture, its sound's name is between two arrows. An arrow moves to the next sound and plays it; clicking the name replays it. The list offers "No sound", about twenty game sounds (raid warning, ready check, level up, quest complete, alarm clock…) and the **game voice**, which says the name of the proc with WoW's text-to-speech, if a voice is installed on your computer. A sound your client cannot play is skipped.

For a sound that is not in the list: `/arc sound 888` plays the sound with that id, `/arc sound barrage 888` picks it for Missile Barrage (`clear` for Clearcasting, `heat` for Heating Up), `/arc sound barrage none` silences it, `/arc sound barrage` goes back to the default. Ids can be found in Wowhead's sound database (the number in the page address). You can also drop your own `.ogg` files in `Arcanum\Sounds` (see the README in that folder).

## Languages

Arcanum follows your game client's language. English is built in and French is fully translated; other clients show English. Spell names always come from the game itself, so procs and reminders work in every language.

Commands are English, and the French ones still work (`/arc verrou`, `/arc taille`, `/arc ecart`, `/arc sons`, `/arc son`).

## Installation

1. Download `Arcanum-x.y.z-forever.zip` from the latest release, or grab the `Arcanum` folder.
2. Put the `Arcanum` folder in `World of Warcraft\_forever_\Interface\AddOns`.
3. Start the game. If Arcanum is flagged "out of date" in the addon list, tick **Load out of date AddOns**.

With WowUp, add the repository URL (`https://github.com/NansMM/Arcanum`) under *Get Addons > Install from URL*.

Arcanum only wakes up on a mage. After an update that adds files, quit and restart the game: a `/reload` does not see them.

## Commands

| Command | Effect |
|---|---|
| `/arc` | Settings, zone by zone (what is shown, shape, size, sound). The same settings are in the game's Options > AddOns list |
| `/arc demo` | The HUD plays a full cycle without fighting (works on any class) |
| `/arc lock` | Move the HUD, then lock it in place |
| `/arc scale 120` | HUD size, in percent (60 to 180) |
| `/arc spread 150` | Distance between your character and the zones (80 to 320) |
| `/arc decor` | Switch the procs between rune arcs and spell icons |
| `/arc sounds` | Play the sound of each proc |
| `/arc sound 3071` | Play a game sound; `/arc sound barrage 3071` picks it for a proc (`clear`, `barrage` or `heat`), `/arc sound barrage voice` has the game voice say it, `/arc sound barrage none` silences it |
| `/arc macro` | Create the burst macro (Eureka + Presence of Mind + Arcane Wrath) with the exact names the game gives the spells |
| `/arc diag` | A report to copy: spells found, signals read, latest state changes |
| `/arc reset` | Restore the default settings |

## How it sees procs in combat

Forever hides auras from addons during combat. Arcanum relies on what stays readable:

- **Blizzard's Cooldown Manager** first, when it is on screen (`/console cooldownViewerEnabled 1` turns it on, `/cdm` sets it up; the mage's procs are in its Tracked Buffs by default). It tells when a proc arrives, starts over, gains a stack or ends. How many stacks there are and how long they last stay hidden: Arcanum counts them. `/arc` says whether it is on, and the signals below take over when it is not;
- **your own casts**: each Arcane Blast adds a charge, during the 18 seconds of the window opened by the first one;
- **the mana cost the game announces**: free Arcane Missiles means Missile Barrage, everything free means Clearcasting, and the cost of Arcane Blast (+100 % per charge) gives the exact number of charges;
- **the cast time of Pyroblast**, which each stack of Heating Up shortens; Fire Blast restarts the timer at three stacks;
- **the glow on action buttons**.

Out of combat it reads the real auras again and learns the actual durations and costs.

## Development

- `python tools/test/run_tests.py` runs a simulated mage under Forever's rules: hidden auras and secret values in combat, readable spell costs and casts. It needs the `lupa` module (`pip install lupa`).
- `python tools/make_media.py` regenerates the textures, `python tools/preview.py` the preview `docs/preview.png`.
- Releasing: add a `## X.Y.Z` section to `CHANGELOG.md`, then `python tools/release.py X.Y.Z`. The script bumps the version, runs the tests, creates the `vX.Y.Z` tag and pushes; GitHub Actions publishes the release (`Arcanum-X.Y.Z-forever.zip` and `release.json` for WowUp).
- Adding a language: copy `Arcanum/Locales/frFR.lua`, change the locale code, translate the right-hand sides, and add the file to `Arcanum/Arcanum.toc`.
