import { test } from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync, sign } from "node:crypto";
import { Character, Store } from "../src/core/types";
import { parseUpload } from "../src/core/upload";
import * as http from "../src/core/http";
import { handle } from "../src/core/interactions";
import { score, searchRecipes } from "../src/core/search";

class MemStore implements Store {
  m = new Map<string, Character>();
  async all() { return [...this.m.values()]; }
  async put(c: Character) { this.m.set(c.id, c); }
  async remove(id: string) { this.m.delete(id); }
}

const T0 = 1_766_400_000_000;

function uploadBody(char: string, rank: number, recipes: any[], extra: any = {}) {
  return JSON.stringify({ char, realm: "Forever", class: "MAGE", data: { v: 1, share: true,
    profs: [{ name: "Alchemy", rank, max: 300, spec: extra.spec, at: 1_766_000_000, recipes }] } });
}

const TITANS = { id: 17635, n: "Flask of the Titans", i: "Flask of the Titans", d: 13510 };
const WISDOM = { id: 17636, n: "Flask of Distilled Wisdom", i: "Flask of Distilled Wisdom", d: 13511 };

async function guild() {
  const s = new MemStore();
  for (const [c, rank, recipes] of [["Kjell", 285, [TITANS]], ["Rune", 300, [TITANS, WISDOM]], ["Veb", 150, []]] as const) {
    const r = parseUpload(uploadBody(c, rank, [...recipes]), T0);
    assert.ok(r.ok && r.action === "put");
    await s.put((r as any).character);
  }
  return s;
}

const deps = (store: Store) => ({ store, wowhead: "https://www.wowhead.com/forever" });

test("upload: validated, trimmed and capped; sharing off removes the character", async () => {
  const r = parseUpload(JSON.stringify({ char: "Kjell", realm: "Forever", class: "MAGE", hack: 1,
    data: { share: true, profs: [
      { name: "Alchemy", rank: 300, recipes: [{ id: 1, n: "A\u0000\nB" }, { id: 1, n: "dupe" }, { id: -5, n: "bad" }, { id: 2 }] },
      { name: "Necromancy", rank: 300, recipes: [] },
    ] } }), T0);
  assert.ok(r.ok && r.action === "put");
  const c = (r as any).character as Character;
  assert.equal(c.id, "forever-kjell");
  assert.deepEqual(c.profs.map((p) => p.name), ["Alchemy"], "unknown professions dropped");
  assert.deepEqual(c.profs[0].recipes, [{ id: 1, n: "A  B" }], "control characters, duplicates and bad rows dropped");
  assert.equal((c as any).hack, undefined);
  assert.deepEqual(parseUpload(JSON.stringify({ char: "Kjell", data: { share: false } }), T0), { ok: true, action: "remove", id: "forever-kjell" });
  for (const bad of ['{"char":"<@everyone>","data":{"profs":[]}}', "nope", '{"char":"Kjell"}', "[]"]) {
    assert.equal(parseUpload(bad, T0).ok, false, bad);
  }
});

test("upload endpoint: needs the key", async () => {
  const store = new MemStore();
  const cfg = { store, publicKey: "", uploadKey: "s3cret", wowhead: "", now: () => T0 };
  const req = (auth: string, body: string): http.Req => ({ method: "POST", header: (n) => (n === "authorization" ? auth : undefined), rawBody: Buffer.from(body) });
  assert.equal((await http.upload(req("Bearer wrong", uploadBody("Kjell", 1, [])), cfg)).status, 401);
  assert.equal((await http.upload(req("", uploadBody("Kjell", 1, [])), cfg)).status, 401);
  assert.equal((await http.upload(req("Bearer s3cret", "{"), cfg)).status, 400);
  assert.equal((await http.upload(req("Bearer s3cret", uploadBody("Kjell", 250, [TITANS])), cfg)).status, 200);
  assert.equal(store.m.get("forever-kjell")?.profs[0].rank, 250);
  assert.equal((await http.upload({ method: "GET", header: () => undefined, rawBody: Buffer.alloc(0) }, cfg)).status, 405);
});

test("interactions endpoint: Discord's signature is required; PING answers PONG", async () => {
  const { publicKey, privateKey } = generateKeyPairSync("ed25519");
  const pubHex = (publicKey.export({ format: "der", type: "spki" }) as Buffer).subarray(12).toString("hex");
  const body = Buffer.from(JSON.stringify({ type: 1 }));
  const ts = "1766400000";
  const sig = sign(null, Buffer.concat([Buffer.from(ts), body]), privateKey).toString("hex");
  const cfg = { store: new MemStore(), publicKey: pubHex, uploadKey: "", wowhead: "" };
  const req = (s: string | undefined, b = body): http.Req => ({ method: "POST", rawBody: b,
    header: (n) => (n === "x-signature-ed25519" ? s : n === "x-signature-timestamp" ? ts : undefined) });
  assert.deepEqual(await http.interactions(req(sig), cfg), { status: 200, json: { type: 1 } });
  assert.equal((await http.interactions(req(undefined), cfg)).status, 401);
  assert.equal((await http.interactions(req("00".repeat(64)), cfg)).status, 401);
  assert.equal((await http.interactions(req(sig, Buffer.from('{"type":2}')), cfg)).status, 401, "body changed");
});

test("/recipe: who can craft it, best first, only visible to the asker, no pings", async () => {
  const res: any = await handle({ type: 2, data: { name: "recipe", options: [{ name: "name", value: "flask titans" }] } }, deps(await guild()));
  assert.equal(res.type, 4);
  assert.equal(res.data.flags, 64);
  assert.deepEqual(res.data.allowed_mentions, { parse: [] });
  const f = res.data.embeds[0].fields;
  assert.equal(f[0].name, "Flask of the Titans (Alchemy)");
  assert.match(f[0].value, /item=13510/);
  assert.ok(f[0].value.indexOf("Rune") < f[0].value.indexOf("Kjell"), "higher skill first");
  const none: any = await handle({ type: 2, data: { name: "recipe", options: [{ name: "name", value: "thunderfury" }] } }, deps(await guild()));
  assert.match(none.data.embeds[0].title, /Nobody found/);
});

test("autocomplete: recipe names and character names", async () => {
  const s = await guild();
  const r: any = await handle({ type: 4, data: { name: "recipe", options: [{ name: "name", value: "flask", focused: true }] } }, deps(s));
  assert.equal(r.type, 8);
  assert.deepEqual(r.data.choices.map((c: any) => c.name).sort(), ["Flask of Distilled Wisdom", "Flask of the Titans"]);
  const c: any = await handle({ type: 4, data: { name: "professions", options: [{ name: "character", value: "ru", focused: true }] } }, deps(s));
  assert.deepEqual(c.data.choices.map((x: any) => x.name), ["Rune"]);
});

test("panel: buttons, modal, menus and the recipe list", async () => {
  const s = await guild();
  const d = deps(s);
  const modal: any = await handle({ type: 3, data: { custom_id: "find" } }, d);
  assert.equal(modal.type, 9);
  const found: any = await handle({ type: 5, data: { custom_id: "find_modal", components: [{ components: [{ custom_id: "q", value: "wisdom" }] }] } }, d);
  assert.equal(found.data.embeds[0].fields[0].name, "Flask of Distilled Wisdom (Alchemy)");
  const profs: any = await handle({ type: 3, data: { custom_id: "profs" } }, d);
  assert.equal(profs.data.flags, 64);
  assert.equal(profs.data.components[0].components[0].options[0].value, "Alchemy");
  const list: any = await handle({ type: 3, data: { custom_id: "prof_select", values: ["Alchemy"] } }, d);
  assert.equal(list.type, 7, "updates the private message in place");
  const lines = list.data.embeds[0].description.split("\n");
  assert.match(lines[0], /Rune/);
  assert.match(lines[2], /Veb/);
  const chars: any = await handle({ type: 3, data: { custom_id: "chars" } }, d);
  assert.equal(chars.data.components[0].components[0].options.length, 3);
  const card: any = await handle({ type: 3, data: { custom_id: "char_select", values: ["forever-rune"] } }, d);
  assert.equal(card.data.embeds[0].title, "Rune");
  assert.equal(card.data.embeds[0].fields[0].name, "Alchemy 300/300");
  const recipes: any = await handle({ type: 3, data: { custom_id: "charprof:forever-rune", values: ["Alchemy"] } }, d);
  assert.match(recipes.data.embeds[0].description, /Flask of the Titans/);
  const old: any = await handle({ type: 3, data: { custom_id: "something-old" } }, d);
  assert.match(old.data.content, /older version/);
});

test("game text is escaped", async () => {
  const s = new MemStore();
  const r = parseUpload(uploadBody("Kjell", 300, [{ id: 9, n: "Potion *of* [Doom](x)" }]), T0);
  await s.put((r as any).character);
  const res: any = await handle({ type: 2, data: { name: "professions", options: [{ name: "character", value: "kjell" }] } }, deps(s));
  const rec: any = await handle({ type: 3, data: { custom_id: "charprof:forever-kjell", values: ["Alchemy"] } }, deps(s));
  assert.equal(res.data.embeds[0].title, "Kjell");
  assert.match(rec.data.embeds[0].description, /Potion \\\*of\\\* \\\[Doom\\\]\\\(x\\\)/);
});

test("search: exact beats prefix beats words; accents and punctuation ignored", () => {
  assert.ok(score("flask of the titans", "Flask of the Titans") > score("flask", "Flask of the Titans"));
  assert.ok(score("flask", "Flask of the Titans") > score("titans", "Flask of the Titans"));
  assert.ok(score("titan flask", "Flask of the Titans") > 0);
  assert.ok(score("eletrum", "Electrum") === 0);
  assert.ok(score("mithril", "Mithríl Bar!") > 0);
  const chars: Character[] = [{ id: "x", char: "X", realm: "F", updatedAt: T0, profs: [{ name: "Alchemy", recipes: [TITANS, WISDOM] }] }];
  assert.equal(searchRecipes(chars, "flask")[0].crafters.length, 1);
});
