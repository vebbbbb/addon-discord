// Firebase entry point: two HTTPS functions. All logic is in src/core (platform-neutral); moving
// to another host means writing another small file like this one.
//
//   interactions  -> Discord "Interactions Endpoint URL"
//   upload        -> NAVTOK.exe bot_url (inside each member's personal code)
//
// Parameters (asked by `firebase deploy`, kept in .env.<project>): DISCORD_PUBLIC_KEY, WOWHEAD_BASE,
// UPLOAD_URL (the address of the upload function, known after the first deploy).
// Secret (`firebase functions:secrets:set NAVTOK_UPLOAD_KEY`): signs the personal codes.
import { onRequest } from "firebase-functions/v2/https";
import { defineSecret, defineString, defineInt } from "firebase-functions/params";
import * as logger from "firebase-functions/logger";
import * as http from "./core/http";
import { Store } from "./core/types";

const DISCORD_PUBLIC_KEY = defineString("DISCORD_PUBLIC_KEY");
const WOWHEAD_BASE = defineString("WOWHEAD_BASE", { default: "https://www.wowhead.com/forever" });
// 0 = free, may answer slowly after an idle period; 1 = always warm (costs a few dollars a month)
const MIN_INSTANCES = defineInt("MIN_INSTANCES", { default: 0 });
const UPLOAD_URL = defineString("UPLOAD_URL", { default: "" });
const NAVTOK_UPLOAD_KEY = defineSecret("NAVTOK_UPLOAD_KEY");

const REGION = "europe-west1";

let store: Store | undefined;
function getStore(): Store {
  // loaded on first use: keeps Firestore out of the cold start of a PING
  if (!store) store = new (require("./firestore").FirestoreStore)();
  return store!;
}

function req(r: any): http.Req {
  return { method: r.method, header: (n) => r.get(n) ?? undefined, rawBody: r.rawBody ?? Buffer.alloc(0) };
}

export const interactions = onRequest(
  { region: REGION, invoker: "public", memory: "256MiB", timeoutSeconds: 10, minInstances: MIN_INSTANCES,
    secrets: [NAVTOK_UPLOAD_KEY] },
  async (r, res) => {
    try {
      const out = await http.interactions(req(r), {
        store: getStore(), publicKey: DISCORD_PUBLIC_KEY.value(), uploadKey: NAVTOK_UPLOAD_KEY.value(),
        uploadUrl: UPLOAD_URL.value(), wowhead: WOWHEAD_BASE.value(),
      });
      res.status(out.status).json(out.json);
    } catch (e) {
      logger.error("interaction failed", e);
      res.status(500).json({ error: "internal" });
    }
  },
);

export const upload = onRequest(
  { region: REGION, invoker: "public", memory: "256MiB", timeoutSeconds: 30, secrets: [NAVTOK_UPLOAD_KEY] },
  async (r, res) => {
    try {
      const out = await http.upload(req(r), {
        store: getStore(), publicKey: "", uploadKey: NAVTOK_UPLOAD_KEY.value(), wowhead: "", log: (m) => logger.info(m),
      });
      res.status(out.status).json(out.json);
    } catch (e) {
      logger.error("upload failed", e);
      res.status(500).json({ error: "internal" });
    }
  },
);
