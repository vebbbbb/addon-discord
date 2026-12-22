// Registers /recipe, /professions and /crafters in your server (guild commands appear at once).
//   DISCORD_APP_ID=... DISCORD_GUILD_ID=... DISCORD_BOT_TOKEN=... npm run register
import { COMMANDS } from "../core/interactions";
import { discord, env } from "./discord";

(async () => {
  const out = await discord("PUT", `/applications/${env("DISCORD_APP_ID")}/guilds/${env("DISCORD_GUILD_ID")}/commands`, COMMANDS);
  console.log(`registered: ${out.map((c: any) => "/" + c.name).join(", ")}`);
})();
