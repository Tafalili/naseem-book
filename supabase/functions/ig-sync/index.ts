// Pulls recent Instagram conversations into ig_* tables (pg_cron, every minute).
// Works alongside ig-webhook: ig_ingest is idempotent on the message id.
// Read only towards Instagram: nothing is ever sent to a customer.
// Auth: shared secret header, checked against Vault through a service_role-only RPC.
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

type Json = Record<string, unknown>;
type Person = { id?: string; username?: string };
export type Conversation = {
  id: string;
  updated_time: string;
  participants?: { data?: Person[] };
  messages?: { data?: Json[] };
};

const ACCOUNT = Deno.env.get("IG_ACCOUNT_ID") ?? "17841408407903416"; // baby_naseem_book
const BASE = `https://graph.facebook.com/${Deno.env.get("IG_API_VERSION") ?? "v27.0"}`;
const FIELDS = "id,updated_time,participants,messages.limit(20){id,created_time,from,to,message,attachments,shares,story}";

function attachment(a: Json) {
  const img = a.image_data as Json | undefined;
  const vid = a.video_data as Json | undefined;
  const mime = String(a.mime_type ?? "");
  const type = img ? "image" : vid ? "video" : mime.startsWith("audio") ? "audio" : "file";
  return { type, url: (img?.url ?? vid?.url ?? a.file_url ?? null) as string | null };
}

/** Files, shared posts and story replies/mentions. */
export function attachmentsOf(m: Json) {
  const list = (v: unknown) => (v as { data?: Json[] } | undefined)?.data ?? [];
  const out = list(m.attachments).map(attachment);
  for (const s of list(m.shares)) out.push({ type: "share", url: (s.link as string | undefined) ?? null });
  const story = m.story as Record<string, { link?: string } | undefined> | undefined;
  if (story) out.push({ type: "story", url: story.mention?.link ?? story.reply_to?.link ?? null });
  return out;
}

/** One conversation -> ig_ingest items (oldest first) and the customer's name. */
export function toItems(c: Conversation, account: string) {
  const other = c.participants?.data?.find((p) => p.id && p.id !== account);
  const items: Json[] = [];
  let username = other?.username ?? null;
  let igsid = other?.id ?? null;
  for (const m of c.messages?.data ?? []) {
    const from = m.from as Person | undefined;
    const to = ((m.to as { data?: Person[] } | undefined)?.data ?? [])[0];
    const mine = from?.id === account;
    const who = mine ? to : from;
    const id = igsid ?? who?.id;
    if (!m.id || !m.created_time || !id || id === account) continue;
    igsid = id;
    username ??= who?.username ?? null;
    items.push({
      kind: "message",
      igsid: String(id),
      mid: String(m.id),
      direction: mine ? "out" : "in",
      body: typeof m.message === "string" && m.message !== "" ? m.message : null,
      attachments: attachmentsOf(m),
      at: new Date(String(m.created_time).replace(/([+-]\d\d)(\d\d)$/, "$1:$2")).toISOString(),
    });
  }
  return { igsid, username, items: items.reverse() };
}

export async function handler(req: Request): Promise<Response> {
  if (req.method !== "POST") return new Response("method not allowed", { status: 405 });
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const { data: ok } = await db.rpc("order_events_config", {
    p_secret: req.headers.get("x-order-events-secret") ?? "",
  });
  if (!ok) return new Response("forbidden", { status: 403 });
  const token = Deno.env.get("IG_TOKEN")?.trim();
  if (!token) return Response.json({ error: "IG_TOKEN missing" }, { status: 503 });

  const body = await req.json().catch(() => ({}));
  const minutes = Math.min(Math.max(Number(body.minutes) || 15, 1), 60 * 24 * 30);
  const since = Date.now() - minutes * 60_000;

  let after = "";
  let conversations = 0, messages = 0;
  for (let page = 0; page < 20; page++) {
    const q = new URLSearchParams({ platform: "instagram", fields: FIELDS, limit: "20" });
    if (after) q.set("after", after);
    const res = await fetch(`${BASE}/${ACCOUNT}/conversations?${q}`, {
      headers: { authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(25_000),
    });
    const data = await res.json();
    if (data.error) {
      const e = data.error;
      console.error("conversations failed", e.code, e.error_subcode, e.message);
      return Response.json({ error: { code: e.code, sub: e.error_subcode, message: e.message }, conversations, messages }, { status: 502 });
    }
    const list = (data.data ?? []) as Conversation[];
    const fresh = list.filter((c) =>
      new Date(c.updated_time.replace(/([+-]\d\d)(\d\d)$/, "$1:$2")).getTime() >= since
    );
    const parsed = fresh.map((c) => toItems(c, ACCOUNT));
    const items = parsed.flatMap((p) => p.items);
    if (items.length) {
      const { error } = await db.rpc("ig_ingest", { p_items: items });
      if (error) {
        console.error("ig_ingest failed", error.code, error.message);
        return Response.json({ error: "ingest" }, { status: 500 });
      }
    }
    for (const p of parsed) {
      if (p.igsid && p.username) {
        await db.from("ig_contacts").update({ username: p.username }).eq("igsid", p.igsid).is("username", null);
      }
    }
    conversations += fresh.length;
    messages += items.length;
    after = data.paging?.next ? data.paging?.cursors?.after ?? "" : "";
    if (!after || fresh.length < list.length) break; // newest first: the rest is older
  }
  return Response.json({ conversations, messages });
}

if (import.meta.main) Deno.serve(handler);
