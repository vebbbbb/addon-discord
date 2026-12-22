// Routes one Discord interaction (already signature-checked) to a response body. Pure: no network,
// no platform code, so it runs the same on Firebase, Cloudflare or anywhere else.
import { PROFESSIONS, Store } from "./types";
import * as R from "./render";
import { crafters, findCharacter, professionCounts, searchRecipes, suggestCharacters, suggestRecipes } from "./search";

export const COMMANDS = [
  {
    name: "recipe",
    description: "Who in the guild can craft this?",
    options: [{ type: 3, name: "name", description: "Recipe or item name", required: true, autocomplete: true, max_length: 60 }],
  },
  {
    name: "professions",
    description: "A character's professions and recipes (or the whole guild)",
    options: [{ type: 3, name: "character", description: "Character name", required: false, autocomplete: true }],
  },
  {
    name: "crafters",
    description: "Everyone with a profession, best first",
    options: [{ type: 3, name: "profession", description: "Profession", required: true,
      choices: PROFESSIONS.map((p) => ({ name: p, value: p })) }],
  },
];

export interface Deps {
  store: Store;
  wowhead: string; // e.g. https://www.wowhead.com/forever
}

type Option = { name: string; value?: string | number; focused?: boolean };

function option(body: any, name: string): string {
  const o = (body.data?.options ?? []).find((x: Option) => x.name === name);
  return o && o.value !== undefined ? String(o.value) : "";
}

function focused(body: any): Option | undefined {
  return (body.data?.options ?? []).find((x: Option) => x.focused);
}

export async function handle(body: any, deps: Deps): Promise<unknown> {
  switch (body?.type) {
    case 1: // PING
      return { type: 1 };
    case 2: // slash command
      return command(body, deps);
    case 3: // button / select
      return component(body, deps);
    case 4: // autocomplete
      return autocomplete(body, deps);
    case 5: // modal submit
      if (body.data?.custom_id === "find_modal") {
        const q = String(body.data.components?.[0]?.components?.[0]?.value ?? "").trim();
        return R.recipeResults(q, searchRecipes(await deps.store.all(), q), deps.wowhead);
      }
      return R.note("Unknown form.");
    default:
      return R.note("Unknown interaction.");
  }
}

async function command(body: any, deps: Deps) {
  const chars = await deps.store.all();
  switch (body.data?.name) {
    case "recipe": {
      const q = option(body, "name");
      return R.recipeResults(q, searchRecipes(chars, q), deps.wowhead);
    }
    case "professions": {
      const name = option(body, "character");
      if (!name) return R.message(R.overview(professionCounts(chars), chars.length));
      const c = findCharacter(chars, name);
      return c ? R.message(R.characterCard(c)) : R.note(`No NAVTOK data for "${name}" yet.`);
    }
    case "crafters": {
      const p = option(body, "profession");
      return R.message(R.crafterList(p, crafters(chars, p)));
    }
  }
  return R.note("Unknown command.");
}

async function component(body: any, deps: Deps) {
  const id: string = body.data?.custom_id ?? "";
  const value: string = body.data?.values?.[0] ?? "";
  if (id === "find") return R.findModal();
  const chars = await deps.store.all();
  if (id === "profs") {
    const counts = professionCounts(chars);
    if (!counts.length) return R.note("Nobody has uploaded professions yet.");
    return R.message({ content: "Which profession?", components: [R.professionSelect(counts)] });
  }
  if (id === "chars") {
    if (!chars.length) return R.note("Nobody has uploaded professions yet.");
    const list = suggestCharacters(chars, "");
    const more = chars.length > 25 ? ` Showing 25 of ${chars.length}: use /professions <name> for the others.` : "";
    return R.message({ content: "Whose professions?" + more, components: [R.characterSelect(list)] });
  }
  if (id === "prof_select") {
    return R.update(R.crafterList(value, crafters(chars, value), R.professionSelect(professionCounts(chars))));
  }
  if (id === "char_select") {
    const c = findCharacter(chars, value);
    return c ? R.update(R.characterCard(c)) : R.note("That character is gone.");
  }
  if (id.startsWith("charprof:")) {
    const c = findCharacter(chars, id.slice("charprof:".length));
    return c ? R.message(R.characterRecipes(c, value)) : R.note("That character is gone.");
  }
  return R.note("This button is from an older version. Use the newest panel or /recipe.");
}

async function autocomplete(body: any, deps: Deps) {
  const f = focused(body);
  const chars = await deps.store.all();
  const q = String(f?.value ?? "");
  let names: string[] = [];
  if (body.data?.name === "recipe") names = suggestRecipes(chars, q);
  if (body.data?.name === "professions") names = suggestCharacters(chars, q).map((c) => c.char);
  return {
    type: 8,
    data: { choices: names.slice(0, 25).map((n) => ({ name: R.clip(n, 100), value: R.clip(n, 100) })) },
  };
}
