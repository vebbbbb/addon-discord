// Posts the panel (buttons) in a channel. Pin it afterwards. Run again to post a fresh one.
//   DISCORD_CHANNEL_ID=... DISCORD_BOT_TOKEN=... npm run panel
import { panel } from "../core/render";
import { discord, env } from "./discord";

(async () => {
  const msg = await discord("POST", `/channels/${env("DISCORD_CHANNEL_ID")}/messages`, panel());
  console.log(`panel posted: message ${msg.id} (pin it so it stays at the top)`);
})();
