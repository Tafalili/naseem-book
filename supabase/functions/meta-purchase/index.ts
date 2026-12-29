// Meta Conversions API: server-side Purchase for a new order.
// The browser calls this right after submit_order() with its own session (anonymous JWT),
// so the request carries the customer's real User-Agent and IP (Meta requires the user agent
// for website events). Deduplicated against the pixel's Purchase through event_id = order code.
// Secrets: META_CAPI_TOKEN (required), META_PIXEL_ID, META_TEST_EVENT_CODE, SITE_URL (optional).
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const CORS = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, x-client-info, apikey, content-type",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "content-type": "application/json" } });

const sha256 = async (v: string) => {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(v));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  const token = Deno.env.get("META_CAPI_TOKEN");
  if (!token) return json({ skipped: "META_CAPI_TOKEN not set" });

  const auth = req.headers.get("authorization") ?? "";
  const url = Deno.env.get("SUPABASE_URL")!;
  const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { authorization: auth } },
    auth: { persistSession: false },
  });
  // Pass the token explicitly: without a stored session, getUser() ignores a lowercase header.
  const { data: u } = await asUser.auth.getUser(auth.replace(/^Bearer\s+/i, ""));
  if (!u.user) return json({ error: "unauthorized" }, 401);

  let body: { order_code?: string; fbp?: string; fbc?: string; url?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "bad request" }, 400);
  }
  if (!body.order_code) return json({ error: "bad request" }, 400);

  const db = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const { data: o } = await db
    .from("orders")
    .select("order_code,phone,city,total,book_count,item_count,guest_uid,created_at")
    .eq("order_code", body.order_code)
    .eq("guest_uid", u.user.id)
    .maybeSingle();
  // Only the browser session that placed the order, and only for a fresh order.
  if (!o || Date.now() - new Date(o.created_at).getTime() > 60 * 60 * 1000) return json({ error: "not found" }, 404);

  let phone = String(o.phone ?? "").replace(/\D/g, "");
  if (!phone.startsWith("964") && phone.startsWith("0")) phone = "964" + phone.slice(1);
  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim();
  const user: Record<string, unknown> = {
    client_user_agent: req.headers.get("user-agent") ?? "",
    country: [await sha256("iq")],
    external_id: [await sha256(o.guest_uid)],
  };
  if (ip) user.client_ip_address = ip;
  if (phone) user.ph = [await sha256(phone)];
  if (o.city) user.ct = [await sha256(String(o.city).toLowerCase().replace(/[^\p{L}\p{N}]/gu, ""))];
  if (body.fbp) user.fbp = body.fbp;
  if (body.fbc) user.fbc = body.fbc;

  const payload: Record<string, unknown> = {
    data: [{
      event_name: "Purchase",
      event_time: Math.floor(Date.now() / 1000),
      event_id: o.order_code,
      action_source: "website",
      event_source_url: body.url || Deno.env.get("SITE_URL") || undefined,
      user_data: user,
      custom_data: {
        currency: "IQD",
        value: o.total,
        num_items: (o.book_count ?? 0) + (o.item_count ?? 0) || 1,
        order_id: o.order_code,
      },
    }],
  };
  const test = Deno.env.get("META_TEST_EVENT_CODE");
  if (test) payload.test_event_code = test;

  const pixel = Deno.env.get("META_PIXEL_ID") ?? "2622859311567843";
  try {
    const res = await fetch(
      `https://graph.facebook.com/v21.0/${pixel}/events?access_token=${encodeURIComponent(token)}`,
      { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(payload) },
    );
    if (res.ok) return json({ sent: true });
    return json({ sent: false, status: res.status, detail: (await res.text()).slice(0, 300).replace(token, "***") }, 502);
  } catch (e) {
    return json({ sent: false, detail: String(e).replace(token, "***") }, 502);
  }
});
