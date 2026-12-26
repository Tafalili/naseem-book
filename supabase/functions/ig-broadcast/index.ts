// Sends the running broadcast, one customer at a time (called by run_ig_broadcast),
// or the automatic follow-ups that are due (called by run_ig_followup, body {followup:true}).
// Recipients come only from ig_broadcast_claim, which re-checks the 24-hour window and
// opt-out before every send. A refusal that would hit everyone pauses the broadcast.
// A send with no clear answer is marked failed and never repeated.
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const ACCOUNT = Deno.env.get("IG_ACCOUNT_ID") ?? "17841408407903416"; // baby_naseem_book
const URL_ = `https://graph.facebook.com/${Deno.env.get("IG_API_VERSION") ?? "v27.0"}/${ACCOUNT}/messages`;
const RUN_MS = 50_000; // the lease lasts 100 s; one send takes 20 s at most
const GAP_MS = 2_000;

export type Outcome = { mid: string | null; error: string | null; pause: boolean };

/** What Meta's answer means for this recipient and for the rest of the broadcast. */
export function outcome(ok: boolean, data: Record<string, unknown> | null): Outcome {
  const e = data?.error as { code?: number; error_subcode?: number } | undefined;
  if (!e) {
    const mid = data?.message_id;
    return ok && typeof mid === "string"
      ? { mid, error: null, pause: false }
      : { mid: null, error: "unknown", pause: false };
  }
  const fail = (error: string, pause = false) => ({ mid: null, error, pause });
  if (e.error_subcode === 2534022) return fail("window_closed");
  if (e.code === 551) return fail("unavailable");
  if (e.code === 190) return fail("token", true);
  if (e.code === 4 || e.code === 613) return fail("rate_limited", true);
  if (e.code === 3 || e.code === 10 || e.code === 200) return fail(`permission ${e.code}`, true);
  return fail(`rejected ${e.code ?? ""}`.trim());
}

async function send(token: string, igsid: string, text: string): Promise<Outcome> {
  try {
    const res = await fetch(URL_, {
      method: "POST",
      headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
      body: JSON.stringify({ recipient: { id: igsid }, message: { text } }),
      signal: AbortSignal.timeout(20_000),
    });
    return outcome(res.ok, await res.json());
  } catch {
    return { mid: null, error: "unknown", pause: false };
  }
}

// deno-lint-ignore no-explicit-any
async function work(db: any, token: string) {
  const { data: id, error } = await db.rpc("ig_broadcast_lease");
  if (error || !id) return;
  const end = Date.now() + RUN_MS;
  let sent = 0, failed = 0;
  while (Date.now() < end) {
    const { data, error: claimError } = await db.rpc("ig_broadcast_claim", { p_id: id });
    if (claimError) {
      console.error("claim failed", claimError.code);
      break;
    }
    const next = data?.[0];
    if (!next) break;
    const r = await send(token, next.igsid, next.body);
    if (r.mid) sent++;
    else failed++;
    const { error: saveError } = await db.rpc("ig_broadcast_result", {
      p_id: id, p_igsid: next.igsid, p_mid: r.mid, p_error: r.error, p_pause: r.pause,
    });
    if (saveError) {
      console.error("result not saved", saveError.code); // the row stays "sending" and is never sent again
      break;
    }
    if (r.pause) break;
    await new Promise((done) => setTimeout(done, GAP_MS));
  }
  await db.from("ig_broadcasts").update({ lease_until: null }).eq("id", id);
  console.log("broadcast run", id, "sent", sent, "failed", failed);
}

/** Automatic follow-ups: one per customer, reserved in the database before it is sent. */
// deno-lint-ignore no-explicit-any
async function followUp(db: any, token: string) {
  const end = Date.now() + RUN_MS;
  let sent = 0, failed = 0;
  while (Date.now() < end) {
    const { data, error } = await db.rpc("ig_followup_claim");
    if (error) {
      console.error("follow-up claim failed", error.code);
      break;
    }
    const next = data?.[0];
    if (!next) break;
    const r = await send(token, next.igsid, next.body);
    if (r.mid) sent++;
    else failed++;
    const { error: saveError } = await db.rpc("ig_followup_result", {
      p_igsid: next.igsid, p_body: next.body, p_mid: r.mid, p_error: r.error, p_pause: r.pause,
    });
    if (saveError) {
      console.error("follow-up result not saved", saveError.code); // reserved, so never sent again
      break;
    }
    if (r.pause) break;
    await new Promise((done) => setTimeout(done, GAP_MS));
  }
  console.log("follow-up run sent", sent, "failed", failed);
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
  const job = (body?.followup === true ? followUp(db, token) : work(db, token)).catch((e) => console.error("broadcast failed", (e as Error).name));
  // deno-lint-ignore no-explicit-any
  (globalThis as any).EdgeRuntime?.waitUntil(job);
  return Response.json({ started: true }, { status: 202 });
}

if (import.meta.main) Deno.serve(handler);
