// Validates one upload from NAVTOK.exe (companion/internal/botsync) and turns it into a Character.
// Everything from the client is untrusted: unknown fields are dropped, strings are trimmed and
// capped, lists are capped, and anything malformed is refused.
import { Character, PROFESSIONS, Profession, Recipe } from "./types";

export const MAX_BODY = 512 * 1024;
const MAX_RECIPES = 1500;
const MAX_TEXT = 120;

export type UploadResult =
  | { ok: true; action: "put"; character: Character }
  | { ok: true; action: "remove"; id: string }
  | { ok: false; error: string };

function text(v: unknown, max = MAX_TEXT): string | undefined {
  if (typeof v !== "string") return undefined;
  // no control characters (they could break Discord formatting)
  const s = v.replace(/[\u0000-\u001f\u007f]/g, " ").trim();
  return s === "" ? undefined : s.slice(0, max);
}

function int(v: unknown, min = 0, max = 1e9): number | undefined {
  if (typeof v !== "number" || !Number.isFinite(v)) return undefined;
  const n = Math.trunc(v);
  return n >= min && n <= max ? n : undefined;
}

// "Forever-Kjell" -> "forever-kjell"; letters of any language, digits and dashes only
export function characterId(realm: string, char: string): string {
  return `${realm}-${char}`.toLowerCase().replace(/[^\p{L}\p{N}-]+/gu, "");
}

export function parseUpload(raw: string, now: number): UploadResult {
  if (raw.length > MAX_BODY) return { ok: false, error: "too large" };
  let body: any;
  try {
    body = JSON.parse(raw);
  } catch {
    return { ok: false, error: "not JSON" };
  }
  if (typeof body !== "object" || body === null) return { ok: false, error: "not an object" };
  const char = text(body.char, 24);
  const realm = text(body.realm, 40) ?? "Forever";
  if (!char || !/^[\p{L}]{2,24}$/u.test(char)) return { ok: false, error: "bad character name" };
  const id = characterId(realm, char);
  const data = body.data;
  if (typeof data !== "object" || data === null) return { ok: false, error: "no data" };
  if (data.share === false) return { ok: true, action: "remove", id };
  if (!Array.isArray(data.profs)) return { ok: false, error: "no professions" };

  const profs: Profession[] = [];
  for (const p of data.profs.slice(0, PROFESSIONS.length)) {
    const name = text(p?.name, 40);
    if (!name || !PROFESSIONS.includes(name)) continue;
    const recipes: Recipe[] = [];
    const seen = new Set<number>();
    for (const r of Array.isArray(p.recipes) ? p.recipes.slice(0, MAX_RECIPES) : []) {
      const rid = int(r?.id, 1);
      const n = text(r?.n);
      if (!rid || !n || seen.has(rid)) continue;
      seen.add(rid);
      const rec: Recipe = { id: rid, n };
      const i = text(r.i);
      const d = int(r.d, 1);
      if (i) rec.i = i;
      if (d) rec.d = d;
      recipes.push(rec);
    }
    const prof: Profession = { name, recipes };
    const rank = int(p.rank, 0, 1000);
    const max = int(p.max, 0, 1000);
    const spec = text(p.spec, 60);
    const at = int(p.at, 0, 4e9);
    if (rank !== undefined) prof.rank = rank;
    if (max !== undefined) prof.max = max;
    if (spec) prof.spec = spec;
    if (at !== undefined) prof.at = at;
    profs.push(prof);
  }
  const character: Character = { id, char, realm, updatedAt: now, profs };
  const cls = text(body.class, 20);
  if (cls && /^[A-Z]+$/.test(cls)) character.class = cls;
  return { ok: true, action: "put", character };
}
