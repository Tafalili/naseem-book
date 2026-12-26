// Sends ONE manual reply from the admin panel to ONE Instagram customer.
//   POST { igsid, text }  ->  { ok: true } | { error, code? }
// The caller must be a signed-in admin (is_admin). Customers who have not written
// in the last 24 hours are refused here, before Meta is called. Never retried
// automatically: "unknown" means the message may have been delivered.
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const cors = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, x-client-info, apikey, content-type",
  "access-control-allow-methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "content-type": "application/json" } });

const ACCOUNT = Deno.env.get("IG_ACCOUNT_ID") ?? "17841408407903416"; // baby_naseem_book
export const MAX_BYTES = 1000; // Meta's limit for text, in UTF-8 bytes
const DAY = 24 * 60 * 60 * 1000;

export function checkText(v: unknown): { text: string } | { error: string } {
  const text = typeof v === "string" ? v.trim() : "";
  if (!text) return { error: "empty" };
  if (new TextEncoder().encode(text).length > MAX_BYTES) return { error: "too_long" };
  return { text };
}

export function windowOpen(lastInbound: string | null, now = Date.now()) {
  return !!lastInbound && now - new Date(lastInbound).getTime() < DAY;
}

/** Meta error -> the panel's error key. */
export function metaError(e: { code?: number; error_subcode?: number }) {
  if (e.error_subcode === 2534022) return "window_closed";
  if (e.code === 190) return "token";
  if (e.code === 551) return "unavailable";
  if (e.code === 4 || e.code === 613) return "rate_limited";
  if (e.code === 3 || e.code === 10 || e.code === 200) return "permission";
  return "rejected";
}

export async function handler(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    auth: { persistSession: false },
  });
  const { data: isAdmin } = await caller.rpc("is_admin");
  if (isAdmin !== true) return json({ error: "forbidden" }, 403);

  const body = await req.json().catch(() => ({}));
  const igsid = String(body?.igsid ?? "");
  const checked = checkText(body?.text);
  if ("error" in checked) return json(checked, 400);
  if (!/^\d{5,30}$/.test(igsid)) return json({ error: "not_found" }, 404);

  const token = Deno.env.get("IG_TOKEN")?.trim();
  if (!token) return json({ error: "token" }, 503);
  const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const { data: contact } = await db.from("ig_contacts").select("last_inbound_at").eq("igsid", igsid).maybeSingle();
  if (!contact) return json({ error: "not_found" }, 404);
  if (!windowOpen(contact.last_inbound_at)) return json({ error: "window_closed" }, 409);

  let mid: string | undefined;
  try {
    const res = await fetch(
      `https://graph.facebook.com/${Deno.env.get("IG_API_VERSION") ?? "v27.0"}/${ACCOUNT}/messages`,
      {
        method: "POST",
        headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
        body: JSON.stringify({ recipient: { id: igsid }, message: { text: checked.text } }),
        signal: AbortSignal.timeout(20_000),
      },
    );
    const data = await res.json();
    if (data?.error) {
      const e = data.error;
      console.error("send refused", e.code, e.error_subcode, e.message);
      return json({ error: metaError(e), code: e.code, sub: e.error_subcode }, 502);
    }
    mid = data?.message_id;
    if (!res.ok || !mid) return json({ error: "unknown" }, 502);
  } catch (e) {
    console.error("send outcome unknown", (e as Error).name);
    return json({ error: "unknown" }, 504);
  }

  // Sent. If saving fails, the webhook or the next sync stores it (same message id).
  const { error } = await db.rpc("ig_ingest", {
    p_items: [{ kind: "message", igsid, mid, direction: "out", body: checked.text, attachments: [], at: new Date().toISOString() }],
  });
  if (error) console.error("sent but not saved", error.code);
  return json({ ok: true });
}

if (import.meta.main) Deno.serve(handler);
