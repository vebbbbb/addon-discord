// Tiny Discord REST helper for the setup scripts (bot token from the environment).
export function env(name: string): string {
  const v = process.env[name];
  if (!v) {
    console.error(`missing environment variable ${name} (see bot/README.md)`);
    process.exit(1);
  }
  return v;
}

export async function discord(method: string, path: string, body: unknown): Promise<any> {
  const res = await fetch(`https://discord.com/api/v10${path}`, {
    method,
    headers: { Authorization: `Bot ${env("DISCORD_BOT_TOKEN")}`, "Content-Type": "application/json",
      "User-Agent": "DiscordBot (navtok-guild-bot, 1.0)" },
    body: JSON.stringify(body),
  });
  const text = await res.text();
  if (!res.ok) {
    console.error(`Discord answered ${res.status}: ${text}`);
    process.exit(1);
  }
  return text ? JSON.parse(text) : null;
}
