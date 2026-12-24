// Personal upload codes. A guild member clicks "Connect NAVTOK" on the panel and gets a code that
// only works for their own characters: "<discord user id>.<HMAC of that id>". Nothing is stored; the
// signing key never leaves the bot. Changing the key makes every code invalid.
import { createHmac, timingSafeEqual } from "node:crypto";

function mac(secret: string, userId: string): string {
  return createHmac("sha256", secret).update(`navtok-member:${userId}`).digest("base64url");
}

export function memberKey(secret: string, userId: string): string {
  return `${userId}.${mac(secret, userId)}`;
}

// "Bearer <member key>" -> the Discord user id, or undefined
export function memberOf(secret: string, authorization: string | undefined): string | undefined {
  const m = /^Bearer (\d{5,25})\.([\w-]{43})$/.exec(authorization ?? "");
  if (!secret || !m) return undefined;
  const a = Buffer.from(m[2]), b = Buffer.from(mac(secret, m[1]));
  return a.length === b.length && timingSafeEqual(a, b) ? m[1] : undefined;
}

// What the member pastes into NAVTOK: the upload address and their key in one piece
// (companion/internal/botsync ParseCode).
export function connectCode(uploadUrl: string, secret: string, userId: string): string {
  return `navtok:${uploadUrl.replace(/^https:\/\//, "").replace(/\/+$/, "")}/${memberKey(secret, userId)}`;
}
