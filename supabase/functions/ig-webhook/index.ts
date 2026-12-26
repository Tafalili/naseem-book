// Instagram webhook (Meta -> here): stores incoming and outgoing DMs in ig_* tables.
// Receive only: this function never sends anything to a customer.
// Auth: Meta's X-Hub-Signature-256 over the raw body (verify_jwt is off).
// Meta setup: "Instagram API with Unified Login" (graph.facebook.com, system user token).
// Secrets: IG_VERIFY_TOKEN, IG_APP_SECRET (App settings > Basic), IG_TOKEN (optional, for usernames).
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

type Row = Record<string, unknown>;

// Only this account's messages are stored (baby_naseem_book).
const ACCOUNT = Deno.env.get("IG_ACCOUNT_ID") ?? "17841408407903416";

export type Item =
  | { kind: "delete"; mid: string }
  | {
    kind: "message";
    igsid: string;
    mid: string;
    direction: "in" | "out";
    body: string | null;
    attachments: { type: string; url: string | null }[];
    ad_id: string | null;
    at: string;
  };

export async function validSignature(raw: Uint8Array<ArrayBuffer>, header: string | null, secret: string) {
  const m = /^sha256=([0-9a-f]{64})$/i.exec(header ?? "");
  if (!m || !secret) return false;
  const sig = new Uint8Array(m[1].match(/../g)!.map((h) => parseInt(h, 16)));
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"],
  );
  return await crypto.subtle.verify("HMAC", key, sig, raw); // constant time
}

function when(ts: unknown): string {
  let n = Number(ts);
  if (!Number.isFinite(n) || n <= 0) return new Date().toISOString();
  if (n < 1e12) n *= 1000; // seconds
  return new Date(Math.min(n, Date.now())).toISOString(); // never in the future
}

/** Turns one webhook body into the rows to store. */
export function parse(payload: Row, account = ""): Item[] {
  if (payload?.object !== "instagram") return [];
  const out: Item[] = [];
  for (const entry of (payload.entry as Row[] | undefined) ?? []) {
    if (account && String(entry.id) !== account) continue; // another account of the same app
    const events = [
      ...((entry.messaging as Row[] | undefined) ?? []),
      ...((entry.changes as Row[] | undefined) ?? [])
        .filter((c) => c.field === "messages")
        .map((c) => c.value as Row),
    ];
    for (const e of events) {
      const msg = e?.message as Row | undefined;
      const mid = msg?.mid;
      if (!msg || typeof mid !== "string" || mid === "random_mid") continue; // reads, reactions, dashboard test
      if (msg.is_deleted) {
        out.push({ kind: "delete", mid });
        continue;
      }
      const from = (e.sender as Row | undefined)?.id;
      const to = (e.recipient as Row | undefined)?.id;
      if (msg.is_self || !from || !to || from === to) continue;
      const echo = msg.is_echo === true;
      const ref = (msg.referral ?? e.referral) as Row | undefined;
      out.push({
        kind: "message",
        igsid: String(echo ? to : from),
        mid,
        direction: echo ? "out" : "in",
        body: typeof msg.text === "string" ? msg.text : null,
        attachments: ((msg.attachments as Row[] | undefined) ?? []).map((a) => ({
          type: String(a.type ?? "file"),
          url: ((a.payload as Row | undefined)?.url as string | undefined) ?? null,
        })),
        ad_id: !echo && ref?.ad_id ? String(ref.ad_id) : null,
        at: when(e.timestamp),
      });
    }
  }
  return out;
}

// deno-lint-ignore no-explicit-any
async function fillUsernames(db: any, ids: string[], token: string) {
  const { data } = await db.from("ig_contacts").select("igsid").in("igsid", ids).is("username", null);
  const base = `https://graph.facebook.com/${Deno.env.get("IG_API_VERSION") ?? "v27.0"}/`;
  for (const { igsid } of data ?? []) {
    try {
      const res = await fetch(`${base}${encodeURIComponent(igsid)}?fields=name,username`, {
        headers: { authorization: `Bearer ${token}` },
        signal: AbortSignal.timeout(8000),
      });
      if (!res.ok) {
        console.warn("profile lookup failed", res.status);
        continue;
      }
      const p = await res.json();
      if (p.username) {
        await db.from("ig_contacts").update({ username: p.username, display_name: p.name ?? null }).eq("igsid", igsid);
      }
    } catch (e) {
      console.warn("profile lookup error", (e as Error).name);
    }
  }
}

export async function handler(req: Request): Promise<Response> {
  if (req.method === "GET") {
    const q = new URL(req.url).searchParams;
    const expected = Deno.env.get("IG_VERIFY_TOKEN");
    if (!expected) return new Response("not configured", { status: 503 });
    const ok = q.get("hub.mode") === "subscribe" && q.get("hub.verify_token") === expected;
    return ok
      ? new Response(q.get("hub.challenge") ?? "", { headers: { "content-type": "text/plain" } })
      : new Response("forbidden", { status: 403 });
  }
  if (req.method !== "POST") return new Response("method not allowed", { status: 405 });

  const secret = Deno.env.get("IG_APP_SECRET");
  if (!secret) return new Response("not configured", { status: 503 });
  const raw = new Uint8Array(await req.arrayBuffer());
  if (!(await validSignature(raw, req.headers.get("x-hub-signature-256"), secret))) {
    return new Response("forbidden", { status: 403 });
  }

  let items: Item[];
  try {
    items = parse(JSON.parse(new TextDecoder().decode(raw)), ACCOUNT);
  } catch {
    return new Response("bad request", { status: 400 });
  }
  if (!items.length) return new Response("ok");

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const { error } = await db.rpc("ig_ingest", { p_items: items });
  if (error) {
    console.error("ig_ingest failed", error.code, error.message);
    return new Response("error", { status: 500 }); // Meta retries; ingest is idempotent
  }

  const token = Deno.env.get("IG_TOKEN");
  const ids = [...new Set(items.flatMap((i) => (i.kind === "message" ? [i.igsid] : [])))];
  if (token && ids.length) {
    // deno-lint-ignore no-explicit-any
    (globalThis as any).EdgeRuntime?.waitUntil(fillUsernames(db, ids, token));
  }
  return new Response("ok");
}

if (import.meta.main) Deno.serve(handler);
