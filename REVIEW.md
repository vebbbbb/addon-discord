# Review: robustness, performance, security (v1.2.0)

A full pass over the addon and the companion. Each finding says what was wrong and what changed.
"Behaviour change" marks anything a player or admin can notice; everything else is internal.

## Summary

| Area | Findings | Fixed |
|---|---|---|
| Companion security | 6 | 6 |
| Companion reliability | 4 | 4 |
| Companion performance | 1 | 1 |
| Addon robustness / taint | 6 | 6 |
| Addon idle cost / SavedVariables | 3 | 3 |
| Tooling / build | 5 | 5 |

The two most important fixes:

* **Released builds used an outdated Go with 17 known vulnerabilities.** CI built NAVTOK.exe with
  Go 1.26.0 (from `go.mod`). govulncheck found 17 standard-library vulnerabilities reachable from
  NAVTOK's code: TLS, certificate checks, the HTTP client, URL parsing and more, fixed in Go
  1.26.1–1.26.11. CI now always builds with the newest 1.26 patch release
  (`go-version: 1.26.x`, `check-latest`), and govulncheck fails the build if this happens again.
  **The next release is the first one built with the fixed Go.**
* **The webhook token could end up in `navtok.log`**. When Discord was
unreachable, the retry log line quoted Go's transport error, which contains the full request URL
(`Post "https://discord.com/api/webhooks/<id>/<token>?wait=true": dial tcp …`). People send
that log file around when asking for help.

## Companion

### Security

1. **Webhook token in logs** (above). Transport errors are now rewritten without the URL
   (`discord.redact`), Discord's error bodies are masked, and as a last line of defence the
   logger masks every `webhooks/<id>/<token>` it sees (`…/webhooks/123/***`).
2. **Posting to any host.** The client posted to whatever `webhook_url` held. It now refuses
   anything but `https://discord.com/api/webhooks/…` or `discordapp.com`, and never follows
   redirects. The `ptb.` and `canary.` hosts are accepted too, because Discord's test clients
   copy webhooks with them. *Behaviour change: a hand-edited non-Discord URL now fails
   permanently instead of posting.*
3. **Mentions and markdown.** `allowed_mentions: {"parse": []}` was already set by `Build`.
   `discord.Sanitize` now enforces it on every message the client sends, whoever built it.
   Titles (item, zone, quest and character names) are now markdown-escaped like descriptions
   already were, battleground stat fields are escaped, and line breaks are removed from names
   in the search line. *Behaviour change: a `*` or `_` in a game name shows literally.*
4. **Discord length limits.** Titles were cut by bytes, which could split a UTF-8 character and
   make Discord reject the post. Sanitize now clips every embed text by characters:
   - title 256, description 4096, field name 256 and value 1024;
   - author 256, footer 2048, content 2000;
   - 25 fields, 6000 characters for the whole embed.
5. **Untrusted files.**
   - Screenshots must be plain files of at most 64 MB.
   - Their dimensions are read before decoding: at most 16384 px per side and 80 MP. This
     refuses decompression bombs, i.e. a tiny file that claims a huge picture.
   - SavedVariables files are capped at 32 MB. They were already parsed, never executed, and the
     parser already limits nesting to depth 64.
   - Symlinks and other non-regular files in the Screenshots folder are ignored.
   - No file name from the game is ever used to build a path we write to: there is no path
     traversal.
6. **Self-update without verification.** `--update` and the tray button replaced the exe with
   whatever was downloaded. Now:
   - the asset must come from `https://github.com/vebbbbb/addon-discord/releases/download/…`;
   - redirects must stay on HTTPS;
   - the download's SHA-256 must match the release's `SHA256SUMS.txt` before anything is
     replaced.

   On any failure the old exe stays. After a successful swap the old one is kept as `.old`
   until the next start.

   *Behaviour change: a release without `SHA256SUMS.txt` can no longer be installed by the
   updater (CI always attaches one).*

Fuzz tests now cover the untrusted parsers: barcode frames, barcode decoding on random and
corrupted pictures, payloads and SavedVariables. They ran 20 s each with no findings and run in
CI on every push. A test checks that a 100,000 × 100,000 "bomb" PNG is refused.

### Reliability

1. **Lost posts after a crash.** The post queue lived only in memory. A crash or restart lost
   whatever was queued, until a later logout brought it back as "(late)". Each queued post is
   now written to `state.json` (`pending`: the event plus the screenshot path) and removed when
   Discord confirms it. At start, leftovers are queued again: the picture is rebuilt from the
   screenshot file, and the dedupe keys prevent double posts.
2. **The same screenshot on two posts.** The late path marked a screenshot "used" only in
   memory, so after a restart it could be attached to a second post. Used screenshots are now
   remembered in `state.json` (`used_shots`, 7 days).
3. **WoW folders created later.** If `WTF\Account` did not exist when NAVTOK started (fresh
   install, never logged in), SavedVariables were never watched until a restart. The folder
   check now retries every minute, and re-creates and re-watches a deleted Screenshots folder.
4. **Log rotation.** `navtok.log` dropped its older half in place when it reached 1 MB. It now
   rotates to `navtok.log.1`, so one old file is kept. *New file: `navtok.log.1`.*

Unchanged and verified:
- the single-instance lock (Windows mutex, Linux flock);
- 429 handling (`retry_after` plus `Retry-After`, bucket headers);
- exponential backoff from 2 s to 5 min for transient errors;
- the 413 retry without the image;
- the in-memory claim plus persisted posted keys, so nothing is posted twice.

### Performance

The safety-net folder check listed the whole Screenshots folder every 3 s. With 5,000 old
screenshots that cost about 0.3 % CPU while idle. It now only checks the folder's modification
time every 3 s, and lists the folder when that changes, plus once a minute anyway.

Measured with the Linux build against a fake client with 5,000 screenshots (`--dry-run`):

| | before | after |
|---|---|---|
| idle CPU, 120 s | 36 ticks (0.30 %) | 5 ticks (0.04 %) |
| memory (RSS) idle → after ten 4K screenshots → idle again | | 14.4 → 14.5 → 14.7 MB |
| open file handles / threads (whole run) | | 11 / 10, constant |

All 10 screenshots were posted, and memory went back down after each one. Windows was not
measured here; the code paths are the same apart from fsnotify's backend.

## Addon

### Robustness and taint

1. **Unprotected callbacks.** Event handlers and `Init` were already protected, but **timer
   callbacks** (C_Timer) and the three **`hooksecurefunc` hooks** (RollOnLoot, GetQuestReward,
   UseContainerItem) were not. An error there showed a Lua error popup. All of them now go
   through `ns.Safe` / `ns.Hook`.
2. **Errors were invisible.** Errors went only to the debug print. They are now kept in
   `NavtokDiscordDB.errors` (last 50, 300 characters each). *New command: `/navtok errors`
   (`/navtok errors clear`).* The slash command itself is protected too.
3. **Hiding chat in combat.** `SetAlpha` is not restricted, but the frame scan also finds
   addon frames whose names contain "chat", and some of those can be protected.
   - In combat, protected frames are now left alone, and every `SetAlpha` call is protected.
   - The frame scan, which walks every UI frame, is not refreshed in combat.

   *Behaviour change: a protected chat-like frame may now show in a screenshot taken during
   combat.* Hiding was not switched off entirely in combat, because deaths and boss kills
   happen there.
4. **Dialog in combat.** The "Did you complete X?" popup could open while in combat (leaving an
   instance mid-fight). It now waits for `PLAYER_REGEN_ENABLED`. *Behaviour change.*
5. **A stuck capture.** If the screenshot sequence ever stalled, the barcode stayed on screen
   and chat stayed hidden. A watchdog now ends any capture after 3 s, hides the barcode,
   restores chat and records an error. Errors inside the sequence do the same at once.
6. **Taint.** All hooks are `hooksecurefunc` post-hooks, which never taint the hooked
   function. NAVTOK calls no protected API.

   **Found in v1.2.0 (fixed in v1.2.1):** `Commands.lua` assigned the global itself
   (`SlashCmdList = SlashCmdList or {}`). That taints the variable Blizzard's chat code reads for
   every command, so `/run`, `/dump` and macros with protected calls (`/tm` = `SetRaidTarget`)
   were blocked with "NavtokDiscord has been blocked from an action only available to the
   Blizzard UI" (BugGrabber trace: `ADDON_ACTION_FORBIDDEN ... SetRaidTarget()` through
   `ChatFrameEditBox:ParseText`). Now only the key `SlashCmdList.NAVTOK` is added; luacheck
   rejects an assignment of the global and a test reads the sources for it. Rule: add keys to
   Blizzard tables, never assign a Blizzard global.

   The dungeon question no longer uses `StaticPopupDialogs`: it is NAVTOK's own frame
   (`NavtokDiscordAsk`), so no Blizzard popup code is ever touched. Blocked or forbidden actions
   that name NavtokDiscord are recorded in `/navtok errors`.

### Idle cost and SavedVariables

1. **Per-frame work while idle.** The screenshot driver's `OnUpdate` ran every frame forever,
   and so did the fallback timer frame (used when there is no C_Timer). Both frames are now
   hidden while idle and shown only when there is work. A hidden frame gets no `OnUpdate`.
2. **A useless heartbeat.** A 60-second timer stamped `lastSeen`, but SavedVariables are only
   written at logout, reload or exit, where `PLAYER_LOGOUT` already stamps it. A crash writes
   nothing at all. The timer is gone: with no event happening, NAVTOK now runs no code at all.
3. **SavedVariables caps.**

   | Table | Cap | Status |
   |---|---|---|
   | events | 300 per character | unchanged |
   | probe buffer | 1,000 lines, now also 500 characters per line | changed |
   | errors | 50 | new |
   | loot memory | 24 h | unchanged |
   | battleground keys | capped | unchanged |
   | session decks | size of the line pools | unchanged |
   | counters | a few numbers per character | unchanged |

Hot events were checked and left alone. For ordinary units the rare check on `UNIT_HEALTH` and
nameplate events returns after two or three cheap API calls.

## New behaviour from this round (requested)

* **Merging** (Core.lua + Merge.lua): events from one action become one post.
  - Waits 1.5 s, +0.5 s per extra event, at most 2.5 s.
  - Rank, highest first:
    1. legacy challenge;
    2. attunement;
    3. tier 0.5;
    4. dungeon / raid boss;
    5. battleground;
    6. world PvP;
    7. rare;
    8. quest;
    9. profession spec, riding, dual spec;
    10. loot;
    11. BoE equipped;
    12. recipe;
    13. level;
    14. skill;
    15. reputation;
    16. standalone legacy level.

    PvP, rare, unlocks, equip and recipe were not in the requested list; this is where they
    were placed.
  - A tradeskill challenge implies the skill-up, a class challenge the level, and a reputation
    challenge the standing.
  - Legacy level-ups fold into the challenge post ("Legacy level 7 (+1)"). A level-up arriving
    up to 10 s after a challenge post is not posted on its own.
  - Several Need wins at the same moment become one post (best item first, the rest as lines).
  - Deaths, candidate screenshots and `/navtok test` are never delayed.
  - Events still waiting at logout are logged and posted "(late)".
  - *Behaviour change: posts other than deaths arrive about 1.5 s later.*
* **Barcode payload:** every type gains a trailing `more` field (extra lines), legacy gains
  `llvl`/`lup`, and unlock gains `from`. Trailing empty fields are now left out of the payload,
  which saves bytes; old and new decoders read both forms. `more` loses whole lines first when
  the 96 bytes are tight.
* **Need wins:**
  - The default is now rare (blue) or better. Existing installs with `needMinQuality = 0`
    are moved to 3 once (`settingsVersion` 2); choosing 0 again later is kept.
  - Items on `Data/NeedIgnore.lua` are never posted: runes, orbs, essences, gems, lockboxes
    and junkboxes, matched by item ID, then name, then name part. All IDs were checked against
    Forever's item table.
  - Recipes, patterns, plans, schematics, formulas and manuals are posted at any quality.
  - Items on `NeedAllow` are posted at any quality.
  - `/navtok probe loot` prints `roll [id] = true, -- Name (quality q) -> decision` for every
    item rolled on, ready to paste into the data file.

## Tooling (CI)

Added to the `test` job:
- `luacheck` with `.luacheckrc`, which lists every WoW global the addon uses, so a misspelt API
  name fails CI;
- `staticcheck` (Linux and Windows builds);
- `govulncheck`;
- `go test -race -short`;
- four 20-second fuzz runs.

Results here:
- luacheck: 0 warnings (8 small ones fixed);
- staticcheck: 0 findings (one intentional unused variable annotated);
- race detector: clean;
- addon tests: 128, all passing in classic and Forever mode.

- govulncheck in CI: 17 findings with Go 1.26.0 (see the top of this file); "No vulnerabilities
  found" with the newest Go 1.26 patch release.

### Performance in busy dungeons (found after "fps drops in Scholomance")

* UPDATE_FACTION: every kill that gives reputation (Argent Dawn in Scholomance and Stratholme) fired a full
  scan of the faction list (a table per faction) - several times a second in a pull. Now at most one scan
  every 2 s (`N.SCAN_DELAY`).
* UNIT_HEALTH / UNIT_FLAGS reached the addon for every unit (nameplates, party, pets). Now registered with
  `RegisterUnitEvent` for target and mouseover only (`ns.OnUnit`); rares killed on a nameplate are caught by
  their experience message.
* The frame scan that finds chat addon windows walked every frame of the UI (a closure per frame) once a
  minute: now once every 10 minutes and without the closure.
* BAG_UPDATE_DELAYED (every loot) and SKILL_LINES_CHANGED (every skill-up) scans are debounced (1 s).
* The companion runs at below-normal priority, so decoding a screenshot never competes with the game.
* `/navtok perf`: the client's own add-on profiler numbers for NAVTOK plus the busiest events.
* Barcode drawing: the 1599 modules are positioned once and afterwards only shown/hidden when they differ
  from the last barcode (about 850 widget calls per screenshot instead of about 3700).
* Rare kills: one API call (UnitClassification) decides for every nameplate / mouseover unit; the
  NAME_PLATE_UNIT_REMOVED handler is gone.
* Measured (Linux, 4000 screenshots in the folder): companion idle 0% CPU and 14 MB; one screenshot costs about
  80-100 ms CPU and a peak of 17.6 MB. Addon handlers in the stub world: 1-3 microseconds per event with
  no garbage for the busiest ones (the real cost is the client API calls behind them: see `/navtok perf`).
