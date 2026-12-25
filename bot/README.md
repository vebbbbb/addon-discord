# NAVTOK guild bot

A Discord bot that answers "who in the guild can craft this?". People click buttons on a pinned
panel or use slash commands, and the answers are **only visible to the person who asked**.

* 🔍 **Find a recipe**: click a profession, type part of a recipe or item name, and see every character that
  knows it, best skill first. `/recipe flask titans` searches all professions at once.
* 🔨 **Professions** (or `/crafters Alchemy`): everyone with a profession.
* 👤 **Characters** (or `/professions Kjell`): one character's professions, specialization and
  full recipe list.

The data comes from NAVTOK itself. The addon records each character's professions, and the
recipes it knows whenever that profession window is opened. NAVTOK.exe uploads changes after a
`/reload` or logout. **Sharing is opt-in**: nothing is uploaded until a player ticks "Share my
professions with the guild bot" in `/navtok settings` (or types `/navtok on profshare`). Switching
it off again makes the bot forget that player's characters.

## How it runs

Two Firebase Cloud Functions (region `europe-west1`) and a Firestore collection `characters`:

| function | called by | protected by |
|---|---|---|
| `interactions` | Discord (button clicks, menus, slash commands) | Discord's Ed25519 signature |
| `upload` | NAVTOK.exe (one character's professions) | a personal code per member |

All logic is in `src/core` and knows nothing about Firebase. `src/firebase.ts` and
`src/firestore.ts` are the only Firebase files, so moving to Cloudflare, a VPS or anything else
means rewriting those two small files.

### Personal codes

A member clicks **Connect NAVTOK** on the panel and gets a private code to paste into NAVTOK once
(tray → *Connect to guild bot*, or `navtok --connect <code>` on Linux). The code holds the upload
address and the member's Discord user ID, signed with `NAVTOK_UPLOAD_KEY`. Nothing secret is in the
public download.

* The first member to share a character owns it (`owner` in Firestore, their Discord user ID). Nobody
  else can change or remove it. If someone claimed a name that is not theirs, delete that document in the
  Firestore console.
* A code keeps working after someone leaves the server. To make **all** codes invalid, set a new
  `NAVTOK_UPLOAD_KEY` and deploy; everyone then has to connect again.

## Setup (about 20 minutes, once)

You need Node.js 22 and the Firebase CLI: `npm install -g firebase-tools`, then `firebase login`.

### 1. Discord application

1. Go to https://discord.com/developers/applications and click **New Application**
   (e.g. "NAVTOK").
2. **General Information**: copy the **Application ID** and the **Public Key**.
3. **Bot**: click **Reset Token** and copy the token. Keep it secret; it is only used by the two
   setup commands below and is never deployed.
4. **OAuth2 → URL Generator**: tick the scopes `bot` and `applications.commands`, and the
   permissions *View Channels*, *Send Messages* and *Embed Links*. Open the generated URL and
   add the bot to your server.

### 2. Firebase project

Use a **separate project** for the bot, so it can never touch your other apps' data or database
rules, and vice versa. It can share your existing billing account.

1. https://console.firebase.google.com → **Add project** (e.g. `navtok-guild`).
2. Upgrade it to the **Blaze** plan (Cloud Functions need it). Usage stays far inside the free
   allowance. Set a budget alert of a few euros under *Usage and billing* to be safe.
3. **Build → Firestore Database → Create database**: *production mode* (clients can read
   nothing; the functions use admin access), location `europe-west1`.
4. In this folder:

   ```bash
   cp .firebaserc.example .firebaserc   # then put your project id in it
   npm install
   ```

### 3. Upload key and deploy

```bash
openssl rand -hex 24                                   # make a random key, copy it
firebase functions:secrets:set NAVTOK_UPLOAD_KEY       # paste the key (it signs the personal codes)
npm run deploy
```

The first deploy asks for `DISCORD_PUBLIC_KEY` (paste the Public Key from step 1), `WOWHEAD_BASE`
(press Enter), `UPLOAD_URL` (press Enter for now) and `MIN_INSTANCES` (press Enter for 0). The answers
are saved in `.env.<project>`. At the end it prints two URLs, one for `interactions` and one for
`upload`. Put the `upload` one in `.env.<project>` as `UPLOAD_URL=https://...` and run
`npm run deploy` again: it becomes part of the personal codes.

### 4. Connect Discord

1. Developer Portal → **General Information → Interactions Endpoint URL**: paste the
   `interactions` URL and click **Save**. Discord tests it right away; an error here means the
   Public Key does not match.
2. Register the slash commands in your server. You get the server ID by turning on Developer
   Mode (Discord settings → Advanced), then right-clicking the server → Copy Server ID.

   ```bash
   DISCORD_APP_ID=... DISCORD_GUILD_ID=... DISCORD_BOT_TOKEN=... npm run register
   ```

3. Post the panel in the channel you want (right-click the channel → Copy Channel ID), then pin
   it:

   ```bash
   DISCORD_CHANNEL_ID=... DISCORD_BOT_TOKEN=... npm run panel
   ```

### 5. Let players connect

Publish a NAVTOK release that has *Connect to guild bot* in the tray menu (newer than v1.2.3). The
repository needs no bot secrets. Each player who wants to share:

1. updates (tray → Check for updates, then `/reload`),
2. clicks **Connect NAVTOK** on the panel and pastes the code into NAVTOK (tray → *Connect to guild bot*),
3. types `/navtok on profshare` in WoW, opens each profession window once, and types `/reload`.

When a new version of the bot has other buttons, the first click on the old panel replaces it with the new one.
For a change of text only, run `npm run panel` with `DISCORD_MESSAGE_ID=...` as well.

## If answers are slow

Discord gives the bot 3 seconds. After a long idle period a function needs a moment to start (a
"cold start"). If a click ever shows "This interaction failed", run `npm run deploy` again and
answer `1` for `MIN_INSTANCES`. One copy then always stays warm, which costs a few dollars a
month. If you would rather not pay that, the bot can be moved to Cloudflare Workers, which has
no cold starts (see "How it runs").

## Development

```bash
npm test      # builds and runs test/*.test.ts (no Firebase needed)
```

* `src/core/upload.ts`: validates uploads. They are untrusted: names, sizes and lists are
  checked, and unknown professions and fields are dropped.
* `src/core/search.ts`: recipe search (recipe or item name, partial words, accents ignored).
* `src/core/render.ts`: the Discord messages. Every reply is ephemeral, game text is
  markdown-escaped, and `allowed_mentions` is empty, so nothing can ever ping anyone.
* `src/core/interactions.ts`: the commands, buttons, menus and the modal.
