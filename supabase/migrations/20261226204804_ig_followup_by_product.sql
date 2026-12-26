-- Which book a customer asked about, and a follow-up text for each.
create table public.ig_ads (
  ad_id text primary key,
  product text check (product in ('kids','friends')),
  question text, -- ready-made question shown in the ad, if it is unique to it
  asked_since timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.ig_ads enable row level security;
revoke all on public.ig_ads from anon, authenticated;
grant select on public.ig_ads to authenticated;
create policy ig_ads_admin_select on public.ig_ads for select to authenticated using ((select public.is_admin()));
insert into public.ig_ads (ad_id, product, question, asked_since) values
  ('120250471877030625', 'kids', 'كم سعر الكتاب مع التوصيل؟', '2026-12-19'),
  ('120250485931640625', 'friends', 'كم سعر الكتاب؟', '2026-12-20');

alter table public.ig_contacts add column product text check (product in ('kids','friends')); -- set by hand
grant update (product) on public.ig_contacts to authenticated;

-- By hand, then the customer's own words, then the ad, then the ad's ready-made question. Null when unknown.
create function public.ig_product(p_igsid text) returns text language sql stable set search_path to '' as $$
  select coalesce(c.product,
    (select case when m.body ~ '(صديقات|صديقتي|ذكرياتنا الحلوة)' then 'friends' else 'kids' end
     from public.ig_messages m where m.igsid = c.igsid and m.direction = 'in' and m.sent_at > now() - interval '14 days'
       and m.body ~ '(صديقات|صديقتي|ذكرياتنا الحلوة|طفل|بيبي|ابني|بنتي|مولود|سونار)'
     order by m.sent_at desc limit 1),
    (select a.product from public.ig_ads a where a.ad_id = c.source_ad_id),
    (select a.product from public.ig_messages m join public.ig_ads a
       on a.question = btrim(m.body) and m.sent_at >= a.asked_since
     where m.igsid = c.igsid and m.direction = 'in' order by m.sent_at desc limit 1))
  from public.ig_contacts c where c.igsid = p_igsid;
$$;
revoke all on function public.ig_product(text) from public, anon;
grant execute on function public.ig_product(text) to authenticated, service_role;

alter table public.ig_followup_settings
  add column friends_on boolean not null default false,
  add column body_friends text not null default 'مرحبا 🌸
سألتونا عن كتاب الصديقات «ذكرياتنا الحلوة»: 18 صفحة تملوها بصوركم وكلماتكم، ونجلده صنع يدوي.
السعر 15 ألف، ومع التوصيل 20 ألف.
هذا شكله: https://naseem.tashahshop.com/p/friends-book
للحجز دزولنا الاسم والرقم والعنوان.' check (octet_length(btrim(body_friends)) between 1 and 1000),
  add column ask_on boolean not null default false,
  add column body_ask text not null default 'مرحبا 🌸
سألتونا عن السعر وحبينا نتأكد: تقصدون كتاب ذكريات الطفل «نسيم» لو كتاب الصديقات؟
جاوبونا بأي واحد وندزلكم كل التفاصيل.' check (octet_length(btrim(body_ask)) between 1 and 1000);
alter table public.ig_followups drop constraint ig_followups_variant_check;
alter table public.ig_followups add constraint ig_followups_variant_check check (variant in ('a','b','f','q'));

create or replace view public.ig_followup_candidates with (security_invoker = true) as
select e.igsid, e.username, e.display_name, e.last_inbound_at,
       public.ig_followup_time(e.last_inbound_at) as due_at,
       public.ig_product(e.igsid) as product
from public.ig_eligible_contacts e
where not exists (select 1 from public.ig_followups f where f.igsid = e.igsid)
  and exists (select 1 from public.ig_messages m where m.igsid = e.igsid and m.direction = 'in'
              and m.sent_at > e.last_inbound_at - interval '3 days' and m.body ~* '(سعر|بيش|بكم|شكد|price)')
  and exists (select 1 from public.ig_messages m where m.igsid = e.igsid and m.direction = 'out'
              and m.broadcast_id is null and m.sent_at > e.last_inbound_at)
  and not exists (select 1 from public.ig_messages m where m.igsid = e.igsid
                  and m.broadcast_id is not null and m.sent_at > e.last_inbound_at)
  and not exists (select 1 from public.ig_messages m where m.igsid = e.igsid
                  and m.sent_at > now() - interval '60 days'
                  and ((m.direction = 'in' and public.ig_has_phone(m.body))
                    or (m.direction = 'out' and m.body ~ '(تم الحجز|تم حجز|تم تثبيت|تم التثبيت|ارسل.{0,3} (ال)?رقم)')));

-- Candidates whose text is switched on.
create view public.ig_followup_ready with (security_invoker = true) as
select c.* from public.ig_followup_candidates c, public.ig_followup_settings s
where s.id and s.enabled
  and (c.product = 'kids' or (c.product = 'friends' and s.friends_on) or (c.product is null and s.ask_on));
revoke all on public.ig_followup_ready from anon, authenticated;

create or replace function public.ig_followup_claim() returns table (igsid text, body text)
language plpgsql set search_path to '' as $$
declare s public.ig_followup_settings; v_to text; v_product text; v text;
begin
  select * into s from public.ig_followup_settings where id and enabled for update;
  if not found then return; end if;
  if extract(hour from now() at time zone 'Asia/Baghdad') not between 10 and 21 then return; end if;
  update public.ig_followups f set status = 'failed', error = 'unknown'
  where f.status = 'sending' and f.created_at < now() - interval '5 minutes';
  select c.igsid, c.product into v_to, v_product from public.ig_followup_ready c
  where c.due_at <= now() order by c.last_inbound_at limit 1;
  if v_to is null then return; end if;
  v := case when v_product = 'friends' then 'f' when v_product is null then 'q'
    when s.mode <> 'ab' then s.mode
    when (select count(*) filter (where variant = 'a' and status <> 'failed')
               > count(*) filter (where variant = 'b' and status <> 'failed') from public.ig_followups) then 'b'
    else 'a' end;
  insert into public.ig_followups (igsid, variant) values (v_to, v);
  return query select v_to, case v when 'a' then s.body_a when 'b' then s.body_b when 'f' then s.body_friends else s.body_ask end;
end $$;

create or replace function public.run_ig_followup() returns void
language plpgsql security definer set search_path to '' as $$
declare secret text;
begin
  if extract(hour from now() at time zone 'Asia/Baghdad') not between 10 and 21 then return; end if;
  if not exists (select 1 from public.ig_followup_ready where due_at <= now()) then return; end if;
  select decrypted_secret into secret from vault.decrypted_secrets where name = 'order_events_secret';
  if secret is null then return; end if;
  perform net.http_post(
    url := 'https://edarzlqkxgobdffcfnpx.supabase.co/functions/v1/ig-broadcast',
    body := '{"followup":true}'::jsonb,
    headers := jsonb_build_object('content-type', 'application/json', 'x-order-events-secret', secret),
    timeout_milliseconds := 5000);
end $$;

create function public.ig_followup_save_products(p_friends_on boolean, p_friends text, p_ask_on boolean, p_ask text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.ig_followup_settings set friends_on = p_friends_on, body_friends = btrim(p_friends),
    ask_on = p_ask_on, body_ask = btrim(p_ask), updated_at = now() where id;
end $$;

create function public.ig_ad_set_product(p_ad text, p_product text) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  insert into public.ig_ads (ad_id, product) values (p_ad, p_product)
  on conflict (ad_id) do update set product = excluded.product, updated_at = now();
end $$;
revoke all on function public.ig_followup_save_products(boolean, text, boolean, text),
  public.ig_ad_set_product(text, text) from public, anon;
grant execute on function public.ig_followup_save_products(boolean, text, boolean, text),
  public.ig_ad_set_product(text, text) to authenticated;

-- Ads customers came from.
create view public.ig_ad_sources with (security_invoker = true) as
select c.source_ad_id as ad_id, a.product, count(*) as contacts, max(c.last_inbound_at) as last_at
from public.ig_contacts c left join public.ig_ads a on a.ad_id = c.source_ad_id
where c.source_ad_id is not null group by 1, 2;
revoke all on public.ig_ad_sources from anon, authenticated;
grant select on public.ig_ad_sources to authenticated;

create or replace view public.ig_inbox with (security_invoker = true) as
select c.igsid, c.username, c.display_name, c.tags, c.notes, c.opted_out,
       c.whatsapp, c.whatsapp_opt_in, c.source_ad_id, c.last_inbound_at,
       m.body as last_body, m.direction as last_direction, m.sent_at as last_at,
       coalesce(jsonb_array_length(m.attachments), 0) > 0 as last_has_attachment,
       c.product
from public.ig_contacts c
left join lateral (
  select body, direction, sent_at, attachments
  from public.ig_messages where igsid = c.igsid order by sent_at desc limit 1
) m on true;
