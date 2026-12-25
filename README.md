# NAVTOK DISCORD

Your WoW Forever milestones in your guild's Discord, **live, with a screenshot**: epic loot,
level-ups, skill milestones, reputation, deaths, dungeon clears and battleground results. Each
one posts within a couple of seconds, not when you log out.

<sub>Inspired by Dink (RuneLite) and DOINK. NAVTOK posts in real time instead of on `/reload`.</sub>

## Install in 3 steps

1. **Download `NAVTOK.exe`** from the [latest release](../../releases/latest). Your guild officer
   may hand you a guild build instead.
2. **Run it once.** It finds WoW Forever, installs the addon, asks once for your guild's Discord
   webhook link (guild builds skip this question) and adds itself to Windows startup.
3. **Log in to WoW Forever**, or type `/reload` if you were already in game.

That's it. NAVTOK sits in the tray and starts with Windows. You only hear from it if something
breaks, and only once per problem.

> Where do I get the webhook link? In Discord: *Server Settings → Integrations → Webhooks → New
> Webhook → Copy Webhook URL*. Usually your guild officer gives it to you.

## Linux (WoW through Lutris, Steam/Proton, Bottles, Heroic or Wine)

1. Download **`navtok-linux-amd64`** from the [latest release](../../releases/latest) and put it
   somewhere it can stay, e.g. `~/.local/bin/navtok`. Then make it executable:
   `chmod +x ~/.local/bin/navtok`
2. **Run it once in a terminal:** `~/.local/bin/navtok`. It finds WoW inside your Wine/Lutris/
   Steam prefix, installs the addon and asks for the webhook link. If it can't find WoW, run it
   with `--wow "<path to the Forever client folder>"`. It then continues in the background, so
   you can close the terminal. It starts by itself at every login (`~/.config/autostart/navtok.desktop`).
3. **Log in to WoW Forever** (or `/reload`).

Differences from Windows: there is no tray icon, and problems show as desktop notifications.
Update with `navtok --update`: it replaces the program, stops the running background copy, starts the new one and installs the new addon (then type `/reload` in WoW). If an older copy that cannot be stopped automatically is running, it says so: log out and in once (or `pkill navtok` and start it again). Test with `navtok --console --dry-run`.
Settings, state and log live in `~/.config/NAVTOK/`.

## What gets posted

| Event | When |
|---|---|
| Loot | you loot an epic (or better) item, or receive one in a trade. With **master loot** on, items the master looter gives you post from blue up: "Received [Item] (Master Loot)" |
| Need roll | you **win something on a Need roll**: "Won [Item] (Need 87)". Blue or better by default; recipes, patterns and plans always; never runes, essences, gems or lockboxes everyone needs (list in `Data/NeedIgnore.lua`) |
| BoE equipped | you equip a Bind-on-Equip item (blue or better) |
| Gear bought | you buy gear for **Tarnished Undermine Reals**, **Honor** (PvP gear) or from a **reputation vendor** (Alterac Valley, Warsong Gulch, Arathi Basin, ...). Several purchases in a row are one post |
| Weekly | the Dire Maul weekly satchel (Pix Xizzix): the vendor item you got (Gold Nugget 10g ... Gold Ring 100g) with its sell price |
| Recipe | you learn a recipe/pattern/plan **from an item**: Alchemy and Enchanting from green, other professions from blue (trainer recipes are not posted) |
| Quest reward | notable quest turn-ins: **attunements** (Onyxia, Molten Core), **Tier 0.5** upgrade stages, **epic** rewards, blue rewards from **dungeon/raid quests** that your class can equip, and a short allowlist (Carrot on a Stick, ...) |
| Riding | you learn riding (normal mount) or epic riding |
| Profession specialization | you become e.g. a Goblin Engineer, Dragonscale Leatherworker or Weaponsmith |
| Legacy level | your WoW Forever Legacy level goes up |
| Dual spec | you unlock Dual Specialization |
| PvP | your **PvP rank goes up**, **lifetime honorable kill milestones** (100, 250, 500, 1,000 ...), and one **world PvP summary** after a fight ("Veb, Kjell: 9 honorable kills in Hillsbrad" + the players you killed). Never from battlegrounds. |
| Skill | a profession or weapon skill reaches 75 / 150 / 225 / 300 |
| Level | you level up (screenshot catches the level-up glow) |
| Reputation | you reach Friendly, Honored, Revered or Exalted with a faction |
| Death | you die (zone, and the killer when it can be told); **PvP deaths** show as "Killed by \<player\> (PvP)" in red. Every **50th death** (lifetime) and every **50th death to another player** gets an extra line, and from the 3rd death of a session a **flavour line** ("Kjell died for the 5th time this session, are you okay?"). Lines are in `Data/DeathLines.lua`. Deaths can't be switched off. |
| Dungeon / raid | you kill a final boss from NAVTOK's list (instant post). Left without the final boss? When you leave (alive) WoW asks *"Did you complete Blackmaw Hold?"*; **Yes** posts it with the screenshot of your last boss kill. Dying and running back never asks. Runs of the same dungeon in a row are **one post** that is updated after each run (time per run, total, average, fastest); a break of more than an hour starts a new one |
| Raid boss (current tier) | in **Hyjal Summit** and **The Barrow Deeps** every boss kill is one post for the raid: "Defeated Old Gloomlurker - **4/13** bosses in Hyjal Summit", and "Hyjal Summit cleared! (13/13)" for the last one. The count comes from the raid lockout, so bosses killed before you joined count too |
| Rare | you kill a rare or rare-elite mob |
| Battleground | a battleground ends: win or loss, duration, your kills, deaths, honor and current standing with the battleground's faction. Matches played in a row are **one post** that is updated after each match (score, one line per match, totals); a break of more than an hour starts a new one |
| Legacy | you complete a legacy challenge (all 176 from the game data: Classes, Tradeskills, Dungeons, Raids, PvP, Adventure) |

**Guild professions in Discord.** With the guild bot set up (`bot/README.md`), the
#professions channel gets a panel: *Find a recipe*, *Professions* and *Characters*, plus
`/recipe`, `/professions` and `/crafters`. Answers are only visible to the person asking. Your
data comes from NAVTOK, and **only if you opt in**: click *Connect NAVTOK* on
the panel, paste your personal code into NAVTOK (tray → *Connect to guild bot*; Linux:
`navtok --connect <code>`), then tick "Share my professions with the guild bot"
in `/navtok settings` (or `/navtok on profshare`), open each profession window once, then `/reload`
or log out. It counts for all your characters. Until then nothing is sent to the bot; your other
posts are not affected. Switch it off again and the bot forgets your characters.

**Loot audit (off by default).** For master looters: every item you hand out, and items you trade
away while in a group, go to a **separate** Discord channel. NAVTOK asks what each item was for
(**Main spec**, **Off spec** or **Disenchant**); without an answer within 2 minutes it is logged as
"Not marked". To set it up:

1. Create a webhook in the audit channel and paste it under tray → *Loot audit channel...* (Linux:
   `navtok --audit-webhook <url>`, then restart NAVTOK).
2. In WoW: `/navtok on audit` (master loot) and/or `/navtok on audittrade` (trades). Blue or better by
   default: `/navtok set audit green` changes that.

Audit posts have no picture and never go to the normal feed. Items won through *Request roll* are not
logged: the game hands those out itself. NAVTOK still takes a screenshot per entry to send it right
away; the file stays in your Screenshots folder.

One action is one post: when several things happen together (Enchanting 225 completes the
"Expert Enchanter" legacy challenge and raises your Legacy level), NAVTOK waits about 1.5 s and
posts them as one message with one screenshot, for example "Legacy challenge: Expert Enchanter"
with "Legacy level 7 (+1)" underneath.

Chat is hidden for the one frame the screenshot is taken, so whispers never end up in Discord.

**Groups:** the NAVTOK addons in a party/raid/battleground talk to each other, so a boss, a rare,
a dungeon summary, a battleground result or a world PvP fight is posted **once for the group**
(with the group's names), not once per player. Deaths are always posted for everyone.

**Searching the channel:** every post has a small grey line like `Kjell · death`. Search Discord for
`Kjell death`, `Kjell pvp`, `Kjell need`, `Kjell level` and so on.

## In-game commands

| Command | |
|---|---|
| `/navtok` | status, what is posted, and the list of commands |
| `/navtok settings` | window with tabs: **Posts** (what is posted), **Rules** (minimum rarity, level interval, profession milestones), **Guild** (profession sharing, loot audit) and **Screenshot** (chat, barcode corner, test post). Point at a setting to see what it does |
| `/navtok off <type>` / `on <type>` | e.g. `/navtok off rare` (types: loot, need, equip, buy, weekly, recipe, level, skill, reputation, dungeon, raidboss, bg, rare, legacy, quest, riding, dualspec, profspec, pvp, audit, audittrade) |
| `/navtok errors` | the last errors NAVTOK caught (send these when something does not post) |
| `/navtok set <name> <value>` | `loot epic`, `need green`, `boe rare`, `recipe green`, `audit rare`, `skills 75,150,225,300`, `levels 5` |
| `/navtok test <type>` | post a fake event (marked TEST). Types: audit, bg, death, dungeon, equip, legacy, level, loot, buy, pvp, quest, rare, recipe, reputation, skill, unlock, weekly |
| `/navtok position tl\|tr\|bl\|br` | move the barcode to another screen corner (default top-right) |
| `/navtok chat on\|off` | hide chat in screenshots (default on) |
| `/navtok done` | ask "dungeon complete?" for a run you left by dying (no popup appears then) |
| `/navtok mode screenshot\|band` | how events reach NAVTOK: screenshots (default) or plan B band capture (also set `plan_b_band_capture` in the companion) |
| `/navtok perf` | NAVTOK's CPU use per frame and its busiest game events (send this with an FPS complaint) |
| `/navtok debug` | debug messages |
| `/navtok probe` | diagnostics for testers (see VERIFY.md) |
| `/navtok probe quest` | prints quest ID, title, tag and reward IDs at every quest turn-in (for the data files) |

Tray menu: **Last post**, **Send test**, **Check for updates**, **Connect to guild bot**, **Loot audit channel**, **Open log**, **Quit**.
**Check for updates** downloads the newest NAVTOK from GitHub (new final bosses, fixes) and
restarts it; type `/reload` in WoW afterwards.

## How it works

WoW addons can't use the internet, and they can only save data to disk on `/reload` or logout.
So when something happens, the addon draws a small black-and-white barcode in a screen corner
for a single frame, takes a screenshot and hides the barcode again. WoW saves the screenshot
straight away. NAVTOK spots the new file, reads the barcode, cuts it out of the picture and
posts the picture to Discord.

If a barcode can't be read, the event is still in the addon's saved data. NAVTOK posts it after
your next `/reload` or logout, marked *(late)*. Nothing is ever posted twice.

## Privacy and safety

* NAVTOK talks to **one** address: your Discord webhook. It sends no telemetry and opens no
  ports. GitHub is contacted only when you click **Check for updates** (or switch on
  `self_update`).
* It never reads game memory, never injects anything and never sends keys or clicks to the
  game. It only reads the screenshots WoW saves and the addon's own saved data.
* It writes files only to `%LOCALAPPDATA%\NAVTOK` (settings, posted-event list and a log capped
  at 1 MB), plus the addon folder in WoW.

## Settings (optional)

`%LOCALAPPDATA%\NAVTOK\config.json`:

| key | default | |
|---|---|---|
| `webhook_url` | | your Discord webhook |
| `wow_clients` | auto | WoW Forever client folder(s) |
| `delete_screenshots_after_post` | `false` | remove the screenshot once it is posted |
| `skip_test_events` | `false` | don't post `/navtok test` events |
| `barcode_removal` | `crop` | `crop`, `fill` or `none` |
| `max_image_width` / `jpeg_quality` | `1920` / `85` | |
| `plan_b_band_capture` / `band_corner` | `false` / `top-right` | fallback mode, see VERIFY.md item 1 |
| `self_update` | `false` | also check GitHub Releases automatically at start (the tray button always works) |
| `autostart` | `true` | start with Windows |

Command line: `NAVTOK.exe --setup` (enter the webhook again), `--uninstall`, `--dry-run`
(print posts instead of sending them), `--decode <screenshot.jpg>`, `--console`.

## Release announcements in Discord (for the guild officer)

Every release published on GitHub can be announced in a Discord channel automatically (version,
release notes, download links, "click Check for updates"):
1. In Discord, create a webhook for the channel that should get the announcements.
2. In GitHub: **Settings -> Secrets and variables -> Actions -> New repository secret**, name
   `DISCORD_RELEASE_WEBHOOK`, value = that webhook link.
3. Publish releases on the **Releases** page. What you write in the release description is posted.

## For developers

See [CLAUDE.md](CLAUDE.md) for the architecture, [docs/barcode.md](docs/barcode.md) for the
barcode format and [VERIFY.md](VERIFY.md) for what still has to be confirmed in the Forever
beta.

```bash
luajit addon/tests/run.lua          # addon tests (WoW API stubs)
go test ./...                        # companion tests
./scripts/build.sh v1.0.0            # dist/NAVTOK.exe + addon zip
go run ./companion/cmd/fakeshot -dir /tmp/wow/_forever_/Screenshots -type bg
```

## License

[MIT](LICENSE)
