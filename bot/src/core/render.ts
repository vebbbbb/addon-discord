// Discord message bodies. Every reply is ephemeral ("only you can see this") except the panel.
// Game text is markdown-escaped and nothing can ping anyone (allowed_mentions parse []).
import { Character, CRAFTING } from "./types";
import { Crafter, RecipeHit } from "./search";

export const EPHEMERAL = 64;
export const COLOR = 0x5865f2;
const NO_PINGS = { parse: [] as string[] };

export function md(s: string): string {
  return s.replace(/([\\*_~`|>\[\]()#])/g, "\\$1");
}

export function clip(s: string, n: number): string {
  const r = [...s];
  return r.length <= n ? s : r.slice(0, n - 1).join("") + "…";
}

const ago = (ms: number) => `<t:${Math.floor(ms / 1000)}:R>`;

function rankText(c: { rank?: number; max?: number }): string {
  if (c.rank === undefined) return "";
  return c.max ? `${c.rank}/${c.max}` : `${c.rank}`;
}

function crafterLine(c: Crafter): string {
  const parts = [`**${md(c.char)}**`, `${c.profession} ${rankText(c)}`.trim()];
  if (c.spec) parts.push(md(c.spec));
  parts.push(`updated ${ago(c.updatedAt)}`);
  return parts.join(" · ");
}

export function message(data: Record<string, unknown>, ephemeral = true) {
  return { type: 4, data: { ...data, flags: ephemeral ? EPHEMERAL : undefined, allowed_mentions: NO_PINGS } };
}

export function update(data: Record<string, unknown>) {
  return { type: 7, data: { ...data, allowed_mentions: NO_PINGS } };
}

export function note(text: string) {
  return message({ content: clip(text, 2000) });
}

function recipeLink(h: RecipeHit, wowhead: string): string {
  return h.itemId ? `[${md(h.item ?? h.name)}](${wowhead}/item=${h.itemId})` : `[${md(h.name)}](${wowhead}/spell=${h.recipeId})`;
}

// Joins as many parts as fit in max characters; the rest becomes "…and N more".
export function fit(parts: string[], sep: string, max: number): string {
  const all = parts.join(sep);
  if (all.length <= max) return all;
  let out = "";
  for (let i = 0; i < parts.length; i++) {
    const next = out + (i ? sep : "") + parts[i];
    const left = parts.length - i - 1;
    const room = left > 0 ? max - `${sep}…and ${parts.length} more`.length : max;
    if (next.length > room) return `${out}${i ? sep : ""}…and ${parts.length - i} more`;
    out = next;
  }
  return out;
}

// one recipe with every character that knows it
export function recipeCard(h: RecipeHit, wowhead: string) {
  const n = h.crafters.length;
  return {
    embeds: [{
      title: clip(`${h.name} (${h.profession})`, 256),
      description: `${recipeLink(h, wowhead)} · ${n} ${n === 1 ? "character" : "characters"}\n\n` + fit(h.crafters.map(crafterLine), "\n", 3500),
      color: COLOR,
    }],
    components: [] as unknown[],
  };
}

// One match: everyone who knows it. Several: the names per recipe, and a menu to open one of them.
export function recipeResults(query: string, hits: RecipeHit[], wowhead: string, profession = "") {
  const again = profession ? [{
    type: 1,
    components: [{ type: 2, style: 2, custom_id: `find:${profession}`, label: `Search ${profession} again`, emoji: { name: "🔍" } }],
  }] : [];
  if (hits.length === 0) {
    return {
      embeds: [{
        title: clip(`Nobody found for "${query}"${profession ? ` in ${profession}` : ""}`, 256),
        description: "No uploaded recipe matches. Crafters show up after they click **Connect NAVTOK** " +
          "on the panel and follow the steps.",
        color: COLOR,
      }],
      components: again,
    };
  }
  if (hits.length === 1) return { ...recipeCard(hits[0], wowhead), components: again };
  // Discord allows 6000 characters per message in embeds: 10 recipes x (100 + 400) stays below
  const fields = hits.map((h) => ({
    name: clip(`${h.name} (${h.profession})`, 100),
    value: fit(h.crafters.map((c) => `**${md(c.char)}**${c.rank === undefined ? "" : ` ${c.rank}`}`), ", ", 400),
  }));
  const pick = {
    type: 1,
    components: [{
      type: 3,
      custom_id: "recipe_pick",
      placeholder: "Show everyone with…",
      options: hits.map((h) => ({
        label: clip(h.name, 100), value: `${h.profession}|${h.recipeId}`,
        description: `${h.profession} · ${h.crafters.length} in the guild`,
      })),
    }],
  };
  return { embeds: [{ title: clip(`Who can craft "${query}"`, 256), color: COLOR, fields }], components: [pick, ...again] };
}

export function crafterList(profession: string, list: { crafter: Crafter; recipes: number }[], select?: unknown) {
  const lines = list.map(({ crafter, recipes }) => `${crafterLine(crafter)} · ${recipes} recipes`);
  const description = lines.length ? clip(lines.join("\n"), 4000) : "Nobody shares this profession yet. Click **Connect NAVTOK** on the panel to be the first.";
  return { embeds: [{ title: `${profession} in the guild`, description, color: COLOR }], components: select ? [select] : [] };
}

export function professionSelect(counts: { name: string; count: number }[], customId = "prof_select") {
  return {
    type: 1,
    components: [{
      type: 3,
      custom_id: customId,
      placeholder: "Choose a profession",
      options: counts.slice(0, 25).map((c) => ({ label: c.name, value: c.name, description: `${c.count} in the guild` })),
    }],
  };
}

export function characterSelect(chars: Character[]) {
  return {
    type: 1,
    components: [{
      type: 3,
      custom_id: "char_select",
      placeholder: "Choose a character",
      options: chars.slice(0, 25).map((c) => ({
        label: clip(c.char, 100),
        value: clip(c.id, 100),
        description: clip(c.profs.map((p) => `${p.name} ${rankText(p)}`.trim()).join(", ") || "no professions", 100),
      })),
    }],
  };
}

export function characterCard(c: Character) {
  const fields = c.profs.map((p) => ({
    name: clip(`${p.name} ${rankText(p)}`.trim(), 256),
    value: clip([p.spec ? md(p.spec) : null, `${p.recipes.length} recipes`, p.at ? `read in game ${ago(p.at * 1000)}` : null]
      .filter(Boolean).join(" · "), 1024),
    inline: true,
  }));
  const withRecipes = c.profs.filter((p) => p.recipes.length > 0);
  const components = withRecipes.length ? [{
    type: 1,
    components: [{
      type: 3,
      custom_id: clip(`charprof:${c.id}`, 100),
      placeholder: "Show the recipes of…",
      options: withRecipes.map((p) => ({ label: p.name, value: p.name, description: `${p.recipes.length} recipes` })),
    }],
  }] : [];
  return {
    embeds: [{
      title: clip(c.char, 256),
      description: fields.length ? `Updated ${ago(c.updatedAt)}` : "No professions uploaded.",
      color: COLOR,
      fields,
    }],
    components,
  };
}

export function characterRecipes(c: Character, profession: string) {
  const p = c.profs.find((x) => x.name === profession);
  const names = (p?.recipes ?? []).map((r) => r.n).sort((a, b) => a.localeCompare(b));
  let description = "";
  let shown = 0;
  for (const n of names) {
    const line = `• ${md(n)}\n`;
    if (description.length + line.length > 3900) break;
    description += line;
    shown++;
  }
  if (shown < names.length) description += `…and ${names.length - shown} more (use /recipe to search)`;
  return {
    embeds: [{ title: clip(`${c.char}: ${profession} ${p ? rankText(p) : ""}`.trim(), 256), description: description || "No recipes.", color: COLOR }],
  };
}

export function overview(counts: { name: string; count: number }[], total: number) {
  const description = counts.length
    ? counts.map((c) => `**${c.name}**: ${c.count}`).join("\n")
    : "Nobody has uploaded professions yet.";
  return {
    embeds: [{ title: `Guild professions (${total} characters)`, description, color: COLOR }],
    components: counts.length ? [professionSelect(counts)] : [],
  };
}

function professionButtons() {
  const rows = [];
  for (let i = 0; i < CRAFTING.length; i += 5) {
    rows.push({
      type: 1,
      components: CRAFTING.slice(i, i + 5).map((p) => ({ type: 2, style: 1, custom_id: `find:${p}`, label: p })),
    });
  }
  return rows;
}

// the public panel posted once in the channel (scripts/panel.ts)
export function panel() {
  return {
    embeds: [{
      title: "Guild professions",
      description:
        "Find out who can craft what. Answers are only visible to you.\n\n" +
        "🔍 **Find a recipe**: click a profession, then type a recipe or item name\n" +
        "🔨 **Professions**: everyone with a profession, best first\n" +
        "👤 **Characters**: one character's professions and recipes\n\n" +
        "Also: `/recipe`, `/professions`, `/crafters`.\n\n" +
        "**Want to be on the list?** Click **Connect NAVTOK**. Nothing is shared until you do.",
      color: COLOR,
    }],
    components: [...professionButtons(), {
      type: 1,
      components: [
        { type: 2, style: 2, custom_id: "profs", label: "Professions", emoji: { name: "🔨" } },
        { type: 2, style: 2, custom_id: "chars", label: "Characters", emoji: { name: "👤" } },
        { type: 2, style: 3, custom_id: "connect", label: "Connect NAVTOK", emoji: { name: "🔗" } },
      ],
    }],
    allowed_mentions: NO_PINGS,
  };
}

// the private answer to "Connect NAVTOK"
export function connectCard(code: string) {
  return {
    embeds: [{
      title: "Connect NAVTOK",
      description:
        "1. Copy your personal code:\n```\n" + code + "\n```\n" +
        "2. Right-click the NAVTOK icon next to the Windows clock, choose **Connect to guild bot** and paste it. " +
        "(Linux: `navtok --connect <code>`)\n" +
        "3. In WoW, type `/navtok on profshare`, open each of your profession windows once, then `/reload`.\n\n" +
        "The code belongs to you: don't share it. To stop sharing, type `/navtok off profshare` and `/reload`.",
      color: COLOR,
    }],
  };
}

export function findModal(profession: string) {
  return {
    type: 9,
    data: {
      custom_id: `find_modal:${profession}`,
      title: clip(`Find a recipe: ${profession}`, 45),
      components: [{
        type: 1,
        components: [{ type: 4, custom_id: "q", style: 1, label: "Recipe or item name", placeholder: "Part of the name is enough",
          min_length: 2, max_length: 60, required: true }],
      }],
    },
  };
}
