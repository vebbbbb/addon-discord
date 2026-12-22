// Discord message bodies. Every reply is ephemeral ("only you can see this") except the panel.
// Game text is markdown-escaped and nothing can ping anyone (allowed_mentions parse []).
import { Character } from "./types";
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

export function recipeResults(query: string, hits: RecipeHit[], wowhead: string) {
  if (hits.length === 0) {
    return message({
      embeds: [{
        title: clip(`Nobody found for "${query}"`, 256),
        description: "No uploaded recipe matches. Crafters show up after they open that profession window once " +
          "with NAVTOK running (and /reload or log out).",
        color: COLOR,
      }],
    });
  }
  const fields = hits.map((h) => {
    const link = h.itemId ? `[${md(h.item ?? h.name)}](${wowhead}/item=${h.itemId})` : `[${md(h.name)}](${wowhead}/spell=${h.recipeId})`;
    const shown = h.crafters.slice(0, 6).map(crafterLine);
    if (h.crafters.length > 6) shown.push(`…and ${h.crafters.length - 6} more`);
    return { name: clip(`${h.name} (${h.profession})`, 256), value: clip(`${link}\n${shown.join("\n")}`, 1024) };
  });
  return message({ embeds: [{ title: clip(`Who can craft "${query}"`, 256), color: COLOR, fields }] });
}

export function crafterList(profession: string, list: { crafter: Crafter; recipes: number }[], select?: unknown) {
  const lines = list.map(({ crafter, recipes }) => `${crafterLine(crafter)} · ${recipes} recipes`);
  const description = lines.length ? clip(lines.join("\n"), 4000) : "Nobody with NAVTOK has this profession yet.";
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

// the public panel posted once in the channel (scripts/panel.ts)
export function panel() {
  return {
    embeds: [{
      title: "Guild professions",
      description:
        "Find out who can craft what. Answers are only visible to you.\n\n" +
        "🔍 **Find a recipe**: search by recipe or item name\n" +
        "🔨 **Professions**: everyone with a profession, best first\n" +
        "👤 **Characters**: one character's professions and recipes\n\n" +
        "Also: `/recipe`, `/professions`, `/crafters`. Your own data comes from NAVTOK: open each " +
        "profession window once, then /reload or log out.",
      color: COLOR,
    }],
    components: [{
      type: 1,
      components: [
        { type: 2, style: 1, custom_id: "find", label: "Find a recipe", emoji: { name: "🔍" } },
        { type: 2, style: 2, custom_id: "profs", label: "Professions", emoji: { name: "🔨" } },
        { type: 2, style: 2, custom_id: "chars", label: "Characters", emoji: { name: "👤" } },
      ],
    }],
    allowed_mentions: NO_PINGS,
  };
}

export function findModal() {
  return {
    type: 9,
    data: {
      custom_id: "find_modal",
      title: "Find a recipe",
      components: [{
        type: 1,
        components: [{ type: 4, custom_id: "q", style: 1, label: "Recipe or item name", placeholder: "e.g. flask titans",
          min_length: 2, max_length: 60, required: true }],
      }],
    },
  };
}
