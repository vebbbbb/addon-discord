// Discord signs every interaction with Ed25519 (X-Signature-Ed25519 over timestamp + raw body).
// Requests that fail the check must get 401 (Discord tests this when the URL is saved).
import { createPublicKey, verify, KeyObject } from "node:crypto";

const SPKI_PREFIX = Buffer.from("302a300506032b6570032100", "hex"); // DER header of an Ed25519 key

const cache = new Map<string, KeyObject>();

function key(hex: string): KeyObject {
  let k = cache.get(hex);
  if (!k) {
    k = createPublicKey({ key: Buffer.concat([SPKI_PREFIX, Buffer.from(hex, "hex")]), format: "der", type: "spki" });
    cache.set(hex, k);
  }
  return k;
}

export function verifyDiscord(publicKeyHex: string, signatureHex: string | undefined, timestamp: string | undefined,
  rawBody: Buffer): boolean {
  if (!publicKeyHex || !signatureHex || !timestamp || !/^[0-9a-f]{128}$/i.test(signatureHex)) return false;
  try {
    return verify(null, Buffer.concat([Buffer.from(timestamp, "utf8"), rawBody]), key(publicKeyHex), Buffer.from(signatureHex, "hex"));
  } catch {
    return false;
  }
}
