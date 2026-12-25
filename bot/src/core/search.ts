// Recipe search over all uploaded characters: "flask titans" finds Flask of the Titans by recipe
// or crafted item name. Every query word must start a word of the name (or appear inside it);
// results are grouped per recipe with everyone who knows it.
import { Character, Profession, Recipe } from "./types";

export interface Crafter {
  char: string;
  class?: string;
  profession: string;
  rank?: number;
  spec?: string;
  at?: number;       // unix seconds the recipe list was read in game
  updatedAt: number; // unix ms of the upload
}

export interface RecipeHit {
  name: string;
  item?: string;
  itemId?: number;
  recipeId: number;
  profession: string;
  score: number;
  crafters: Crafter[];
}

export function normalize(s: string): string {
  return s
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .trim();
}

const STOP = new Set(["of", "the", "a", "an"]);

function words(s: string): string[] {
  return normalize(s).split(" ").filter((w) => w !== "");
}

// 0 = no match; higher = better
export function score(query: string, ...names: (string | undefined)[]): number {
  const q = normalize(query);
  if (!q) return 0;
  const qw = words(q).filter((w) => !STOP.has(w));
  let best = 0;
  for (const name of names) {
    if (!name) continue;
    const n = normalize(name);
    if (n === q) return 100;
    let s = 0;
    if (n.startsWith(q)) s = 60;
    else {
      const nw = words(n);
      const all = qw.length > 0 && qw.every((w) => nw.some((x) => x.startsWith(w)));
      if (all) s = 40 - Math.min(10, nw.length - qw.length);
      else if (n.includes(q)) s = 20;
    }
    best = Math.max(best, s);
  }
  return best;
}

function crafter(c: Character, p: Profession): Crafter {
  return { char: c.char, class: c.class, profession: p.name, rank: p.rank, spec: p.spec, at: p.at, updatedAt: c.updatedAt };
}

const byRank = (a: Crafter, b: Crafter) => (b.rank ?? 0) - (a.rank ?? 0) || a.char.localeCompare(b.char);

// profession: only recipes of that profession ("" = all)
export function searchRecipes(chars: Character[], query: string, limit = 10, profession = ""): RecipeHit[] {
  const hits = new Map<string, RecipeHit>();
  for (const c of chars) {
    for (const p of c.profs) {
      if (profession && p.name !== profession) continue;
      for (const r of p.recipes) {
        const s = score(query, r.n, r.i);
        if (s === 0) continue;
        const key = `${p.name}|${normalize(r.n)}`;
        let h = hits.get(key);
        if (!h) {
          h = { name: r.n, item: r.i, itemId: r.d, recipeId: r.id, profession: p.name, score: s, crafters: [] };
          hits.set(key, h);
        }
        if (!h.crafters.some((x) => x.char === c.char)) h.crafters.push(crafter(c, p));
      }
    }
  }
  return [...hits.values()]
    .map((h) => ({ ...h, crafters: h.crafters.sort(byRank) }))
    .sort((a, b) => b.score - a.score || b.crafters.length - a.crafters.length || a.name.localeCompare(b.name))
    .slice(0, limit);
}

// one recipe with everyone who knows it
export function findRecipe(chars: Character[], profession: string, recipeId: number): RecipeHit | undefined {
  for (const c of chars) {
    const r = c.profs.find((p) => p.name === profession)?.recipes.find((x) => x.id === recipeId);
    if (r) return searchRecipes(chars, r.n, Infinity, profession).find((h) => normalize(h.name) === normalize(r.n));
  }
  return undefined;
}

// recipe names for /recipe autocomplete (unique, best first)
export function suggestRecipes(chars: Character[], query: string, limit = 25): string[] {
  if (!normalize(query)) {
    // nothing typed yet: the recipes most crafters know
    const count = new Map<string, number>();
    for (const c of chars) for (const p of c.profs) for (const r of p.recipes) count.set(r.n, (count.get(r.n) ?? 0) + 1);
    return [...count.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).slice(0, limit).map((e) => e[0]);
  }
  return searchRecipes(chars, query, limit).map((h) => h.name);
}

export function suggestCharacters(chars: Character[], query: string, limit = 25): Character[] {
  const q = normalize(query);
  return chars
    .filter((c) => !q || normalize(c.char).startsWith(q))
    .sort((a, b) => a.char.localeCompare(b.char))
    .slice(0, limit);
}

export function findCharacter(chars: Character[], name: string): Character | undefined {
  const q = normalize(name);
  return chars.find((c) => c.id === name) ?? chars.find((c) => normalize(c.char) === q);
}

// everyone with a profession, best first
export function crafters(chars: Character[], profession: string): { crafter: Crafter; recipes: number }[] {
  const out: { crafter: Crafter; recipes: number }[] = [];
  for (const c of chars) {
    const p = c.profs.find((x) => x.name === profession);
    if (p) out.push({ crafter: crafter(c, p), recipes: p.recipes.length });
  }
  return out.sort((a, b) => byRank(a.crafter, b.crafter));
}

// professions present in the guild with how many characters have each
export function professionCounts(chars: Character[]): { name: string; count: number }[] {
  const m = new Map<string, number>();
  for (const c of chars) for (const p of c.profs) m.set(p.name, (m.get(p.name) ?? 0) + 1);
  return [...m.entries()].map(([name, count]) => ({ name, count })).sort((a, b) => b.count - a.count || a.name.localeCompare(b.name));
}

export type { Recipe };
