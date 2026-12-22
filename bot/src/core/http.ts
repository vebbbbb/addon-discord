// The two HTTP endpoints, independent of the hosting platform:
//   interactions  Discord -> bot (buttons, menus, slash commands)    signed by Discord
//   upload        NAVTOK.exe -> bot (one character's professions)   "Authorization: Bearer <key>"
import { timingSafeEqual } from "node:crypto";
import { Store } from "./types";
import { verifyDiscord } from "./verify";
import { handle } from "./interactions";
import { MAX_BODY, parseUpload } from "./upload";

export interface Req {
  method: string;
  header(name: string): string | undefined;
  rawBody: Buffer;
}

export interface Res {
  status: number;
  json: unknown;
}

export interface Config {
  store: Store;
  publicKey: string;  // Discord application public key (hex)
  uploadKey: string;  // shared with NAVTOK.exe builds (bot_key)
  wowhead: string;
  now?: () => number;
  log?: (msg: string) => void;
}

export async function interactions(req: Req, cfg: Config): Promise<Res> {
  if (req.method !== "POST") return { status: 405, json: { error: "POST only" } };
  const ok = verifyDiscord(cfg.publicKey, req.header("x-signature-ed25519"), req.header("x-signature-timestamp"), req.rawBody);
  if (!ok) return { status: 401, json: { error: "bad signature" } };
  let body: unknown;
  try {
    body = JSON.parse(req.rawBody.toString("utf8"));
  } catch {
    return { status: 400, json: { error: "not JSON" } };
  }
  return { status: 200, json: await handle(body, { store: cfg.store, wowhead: cfg.wowhead }) };
}

function sameKey(a: string, b: string): boolean {
  const x = Buffer.from(a), y = Buffer.from(b);
  return x.length === y.length && x.length > 0 && timingSafeEqual(x, y);
}

export async function upload(req: Req, cfg: Config): Promise<Res> {
  if (req.method !== "POST") return { status: 405, json: { error: "POST only" } };
  const auth = req.header("authorization") ?? "";
  if (!cfg.uploadKey || !sameKey(auth, `Bearer ${cfg.uploadKey}`)) return { status: 401, json: { error: "bad key" } };
  if (req.rawBody.length > MAX_BODY) return { status: 413, json: { error: "too large" } };
  const r = parseUpload(req.rawBody.toString("utf8"), (cfg.now ?? Date.now)());
  if (!r.ok) return { status: 400, json: { error: r.error } };
  if (r.action === "remove") {
    await cfg.store.remove(r.id);
    cfg.log?.(`removed ${r.id} (sharing switched off)`);
    return { status: 200, json: { ok: true, removed: r.id } };
  }
  await cfg.store.put(r.character);
  const n = r.character.profs.reduce((s, p) => s + p.recipes.length, 0);
  cfg.log?.(`stored ${r.character.id}: ${r.character.profs.length} professions, ${n} recipes`);
  return { status: 200, json: { ok: true, id: r.character.id } };
}
