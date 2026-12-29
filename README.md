<p align="center">
  <img src=".github/logo.png" alt="K-Maxing" width="200">
</p>

<h1 align="center">K-Maxing</h1>

<p align="center">
  <i>Everyone wants Balenciaga. It is not given to all.</i><br>
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download the latest release</b></a> &nbsp;·&nbsp; <a href="#with-wowup-recommended"><b>Install with WowUp</b></a>
</p>

---

## Installing

### With WowUp (recommended)

[WowUp](https://wowup.io) installs the addon for you and keeps it up to date.

1. Open WowUp and pick **WoW Forever** in the game dropdown at the top left.
2. Click **Get Addons** on the left, then **Install from URL** at the top right.
3. Paste `https://github.com/Emu-Soft/K-Maxing` into the box and click **Import**.
4. Restart the game (a `/reload` isn't enough the first time).

<img src=".github/wowup-install-steps.png" alt="WowUp: pick WoW Forever, click Get Addons, then Install from URL, paste the link and click Import">

From then on, WowUp shows an update whenever a new version is released.

### Manually

1. Download the **K-Maxing** zip from the [latest release](../../releases/latest).
2. Unzip it. You'll get a folder called `K-Maxing`.
3. Put that folder in your WoW: Forever `Interface\AddOns` folder. The folder name must stay exactly `K-Maxing`.
4. Restart the game (a `/reload` isn't enough the first time).

To update, replace the `K-Maxing` folder with the one from the newest release. Your settings are kept.

## What it does

In a 5-player dungeon or a raid, the moment you become the **#1 damage dealer** on Forever's built-in damage meter:

- **The music starts.** Your own soundtrack plays for as long as you hold the top spot.
- **The logo appears** and pulses to the beat, with a glow that strobes through neon colours. The louder the track gets, the bigger and faster it goes.
- **A timer counts** how long you've been #1, to the thousandth of a second.

Lose the top spot for more than a moment and the timer freezes in red while the music fades out. Still #1 when the fight ends? It freezes in green instead.

**Avada Balenciaga:** when anyone takes #1 from you, you'll see *"<name> has stolen your Balenciaga"*, with a sound to match. Forever's damage meter hides names from addons in combat, but its class column stays readable, so K-Maxing names the one player in your group with that class. With two of the same class, the game draws the meter's own hidden name. So the banner works mid-fight, dungeon lockdown included. If the meter shows no name or class at all, a K-Maxing user who took #1 tells the group themselves; if the game holds that message back until the fight is over, there is no banner.

### Good to know
- It only works **inside 5-player dungeons and raids**. To keep it to dungeons, untick **Also run in raids** in the options or type `/kmax raids off`.
- **In raids** the banner names the thief from the raid list when they are the only one of their class there. Otherwise the game draws the meter's own hidden name, as it does in a dungeon.
- **Details! users:** with Details! installed, K-Maxing follows your open Details window when it shows this fight's Damage Done or DPS, so the #1 it reacts to is the one you see. Any other Details view (healing, Overall, an older fight) falls back to Forever's own damage meter, as it does without Details.
- K-Maxing users in your group find each other automatically when you zone in or someone joins. Players on 1.0.1 or older aren't recognised.
- The soundtrack plays through the game's **Music** channel. If your music is muted, you won't hear it.

## Commands

| Command | What it does |
|---|---|
| `/kmax` | Open the options. |
| `/kmax fake <name>` | Testing: pretend `<name>` runs K-Maxing and claims #1 every time you lose it. Only used when the meter gives no name, e.g. with `/kmax lose`. `/kmax fake off` stops it. |
| `/kmax lose [name]` | Testing: in a dungeon or raid fight while you're #1, pretend someone passed you on the meter, until combat ends. With a name, the banner names them. Without one, the meter seems to give no name, so `/kmax fake <name>` can try the backup path. `/kmax lose off` stops it early. |
| `/kmax raids on` / `off` | Run in raids too (the default), or only in 5-player dungeons. |
| `/kmax debug` | Print each step of working out who took #1 (which meter it reads, lost #1, sends, claims). Type it again to turn it off. |
| `/bmdiag` | Print what K-Maxing can see of the damage meter. Handy when it isn't triggering: run it mid-fight in a dungeon or raid. |

## Options (`/kmax`)

- **Fonts** for the timer and the "stolen" banner. Fonts from LibSharedMedia are listed too, if you have an addon that provides it.
- **Size sliders** for the timer and the banner.
- **Previews:** show the timer, show the banner, or run a 3-second "get stolen" test.
- **Also run in raids:** on by default. Untick it to keep K-Maxing to 5-player dungeons.
- **Unlock Frames:** drag the logo, timer and banner wherever you like. They snap to each other, and holding **Alt** snaps them to the centre of the screen.

## Credits

The music was made with AI.
