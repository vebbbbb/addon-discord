// Store on Firestore: one document per character in the "characters" collection. Reads are
// cached for a minute per instance (a guild has tens of characters; every click would otherwise
// read them all).
import { getApps, initializeApp } from "firebase-admin/app";
import { Firestore, getFirestore } from "firebase-admin/firestore";
import { Character, Store } from "./core/types";

export class FirestoreStore implements Store {
  private db: Firestore;
  private cache?: { at: number; chars: Character[] };
  constructor(private ttlMs = 60_000) {
    if (getApps().length === 0) initializeApp();
    this.db = getFirestore();
  }
  private col() {
    return this.db.collection("characters");
  }
  async all(): Promise<Character[]> {
    if (this.cache && Date.now() - this.cache.at < this.ttlMs) return this.cache.chars;
    const snap = await this.col().get();
    const chars = snap.docs.map((d) => d.data() as Character);
    this.cache = { at: Date.now(), chars };
    return chars;
  }
  async get(id: string): Promise<Character | undefined> {
    return (await this.col().doc(id).get()).data() as Character | undefined;
  }
  async put(c: Character): Promise<void> {
    await this.col().doc(c.id).set(c);
    this.cache = undefined;
  }
  async remove(id: string): Promise<void> {
    await this.col().doc(id).delete();
    this.cache = undefined;
  }
}
