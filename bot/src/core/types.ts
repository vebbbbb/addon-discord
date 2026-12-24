// The data model shared by every part of the bot. A Character is what one NAVTOK.exe uploads for
// one WoW character (addon/NavtokDiscord/Professions.lua -> companion/internal/botsync).

export interface Recipe {
  id: number;        // recipe (spell) id
  n: string;         // recipe name
  i?: string;        // crafted item name
  d?: number;        // crafted item id
}

export interface Profession {
  name: string;      // "Alchemy"
  rank?: number;     // skill level
  max?: number;      // max skill level
  spec?: string;     // "Goblin Engineer"
  at?: number;       // unix seconds: when the recipe list was last read in game
  recipes: Recipe[];
}

export interface Character {
  id: string;        // store key: "forever-kjell"
  char: string;      // "Kjell"
  realm: string;
  class?: string;    // "MAGE"
  updatedAt: number; // unix ms of the last upload
  owner?: string;    // Discord user id that shared it; only they can change or remove it
  profs: Profession[];
}

// Professions with recipes to search: the buttons on the panel (at most 20: four rows of five).
export const CRAFTING = [
  "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Leatherworking", "Tailoring", "Cooking", "First Aid", "Mining",
];

// Storage behind the bot (Firestore today; anything with these four calls works).
export interface Store {
  all(): Promise<Character[]>;
  get(id: string): Promise<Character | undefined>;
  put(c: Character): Promise<void>;
  remove(id: string): Promise<void>;
}

export const PROFESSIONS = [
  "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Herbalism", "Leatherworking", "Mining",
  "Skinning", "Tailoring", "Jewelcrafting", "Inscription", "Cooking", "First Aid", "Fishing",
];
