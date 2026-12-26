-- One automatic follow-up per customer who asked about the price and went quiet.
-- Off until an admin turns it on. Two texts can alternate so their results can be compared.
create table public.ig_followup_settings (
  id boolean primary key default true check (id),
  enabled boolean not null default false,
  mode text not null default 'ab' check (mode in ('ab','a','b')),
  body_a text not null check (octet_length(btrim(body_a)) between 1 and 1000),
  body_b text not null check (octet_length(btrim(body_b)) between 1 and 1000),
  pause_reason text,
  updated_at timestamptz not null default now()
);
create table public.ig_followups (
  igsid text primary key references public.ig_contacts(igsid) on delete cascade,
  variant text not null check (variant in ('a','b')),
  status text not null default 'sending' check (status in ('sending','sent','failed')),
  error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz
);
alter table public.ig_followup_settings enable row level security;
alter table public.ig_followups enable row level security;
revoke all on public.ig_followup_settings, public.ig_followups from anon, authenticated;
grant select on public.ig_followup_settings, public.ig_followups to authenticated;
create policy ig_followup_settings_admin_select on public.ig_followup_settings for select to authenticated
  using ((select public.is_admin()));
create policy ig_followups_admin_select on public.ig_followups for select to authenticated
  using ((select public.is_admin()));

insert into public.ig_followup_settings (body_a, body_b) values (
'مرحبا 🌸
سألتونا عن كتاب نسيم، وهذا محتواه من جوه:
https://www.instagram.com/stories/highlights/18070207001289918/
تحبون يكون اسم طفلكم على الواجهة؟ دزولنا الاسم ونكمل وياكم.',
'مرحبا 🌸
عرض خاص الكم لحد باچر: كتاب نسيم 18 ألف بدل 20، واسم طفلكم على الواجهة مجاني.
يعني 23 ألف مع التوصيل بدل 27.
للحجز دزولنا اسم الطفل والرقم والعنوان.');

create function public.ig_has_phone(t text) returns boolean language sql immutable set search_path to '' as $$
  select regexp_replace(translate(coalesce(t, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'), '[^0-9]', '', 'g')
         ~ '7[0-9]{9}';
$$;

-- About 20 hours after the last message, between 10:00 and 22:00 in Baghdad,
-- and always before the 24-hour window closes.
create function public.ig_followup_time(t timestamptz) returns timestamptz
language plpgsql stable set search_path to '' as $$
declare
  l timestamp := (t + interval '20 hours') at time zone 'Asia/Baghdad';
  h integer := extract(hour from l);
  o timestamp;
begin
  if h between 10 and 21 then return t + interval '20 hours'; end if;
  o := l::date + case when h >= 22 then 1 else 0 end + time '10:00';
  if o <= (t + interval '23 hours 15 minutes') at time zone 'Asia/Baghdad' then
    return o at time zone 'Asia/Baghdad';
  end if;
  return (o - interval '13 hours') at time zone 'Asia/Baghdad'; -- 21:00 the evening before
end $$;

create view public.ig_followup_candidates with (security_invoker = true) as
select e.igsid, e.username, e.display_name, e.last_inbound_at,
       public.ig_followup_time(e.last_inbound_at) as due_at
from public.ig_eligible_contacts e
where not exists (select 1 from public.ig_followups f where f.igsid = e.igsid)
  -- asked about the price
  and exists (select 1 from public.ig_messages m where m.igsid = e.igsid and m.direction = 'in'
              and m.sent_at > e.last_inbound_at - interval '3 days' and m.body ~* '(سعر|بيش|بكم|شكد|price)')
  -- someone answered after the last message
  and exists (select 1 from public.ig_messages m where m.igsid = e.igsid and m.direction = 'out'
              and m.broadcast_id is null and m.sent_at > e.last_inbound_at)
  -- no broadcast since then
  and not exists (select 1 from public.ig_messages m where m.igsid = e.igsid
                  and m.broadcast_id is not null and m.sent_at > e.last_inbound_at)
  -- not booked: no phone from the customer, no confirmation from the team
  and not exists (select 1 from public.ig_messages m where m.igsid = e.igsid
                  and m.sent_at > now() - interval '60 days'
                  and ((m.direction = 'in' and public.ig_has_phone(m.body))
                    or (m.direction = 'out' and m.body ~ '(تم الحجز|تم حجز|تم تثبيت|تم التثبيت|ارسل.{0,3} (ال)?رقم)')))
  -- the texts are about the baby book
  and not exists (select 1 from public.ig_messages m where m.igsid = e.igsid
                  and m.sent_at > e.last_inbound_at - interval '3 days' and m.body ~ '(صديقات|ذكرياتنا الحلوة)');

create view public.ig_followup_stats with (security_invoker = true) as
select f.variant,
  count(*) filter (where f.status = 'sent') as sent,
  count(*) filter (where f.status = 'failed') as failed,
  count(*) filter (where f.status = 'sent' and exists (select 1 from public.ig_messages m
    where m.igsid = f.igsid and m.direction = 'in' and m.sent_at > f.sent_at)) as replied,
  count(*) filter (where f.status = 'sent' and exists (select 1 from public.ig_messages m
    where m.igsid = f.igsid and m.direction = 'in' and m.sent_at > f.sent_at and public.ig_has_phone(m.body))) as phones
from public.ig_followups f group by f.variant;
revoke all on public.ig_followup_candidates, public.ig_followup_stats from anon, authenticated;
grant select on public.ig_followup_candidates, public.ig_followup_stats to authenticated;

create function public.ig_followup_save(p_enabled boolean, p_mode text, p_a text, p_b text) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.ig_followup_settings set enabled = p_enabled, mode = p_mode, body_a = btrim(p_a), body_b = btrim(p_b),
    pause_reason = null, updated_at = now() where id;
end $$;

-- Reserves the next customer before sending, so nobody can get two.
create function public.ig_followup_claim() returns table (igsid text, body text)
language plpgsql set search_path to '' as $$
declare s public.ig_followup_settings; v_to text; v text;
begin
  select * into s from public.ig_followup_settings where id and enabled for update;
  if not found then return; end if;
  if extract(hour from now() at time zone 'Asia/Baghdad') not between 10 and 21 then return; end if;
  update public.ig_followups f set status = 'failed', error = 'unknown'
  where f.status = 'sending' and f.created_at < now() - interval '5 minutes';
  select c.igsid into v_to from public.ig_followup_candidates c where c.due_at <= now() order by c.last_inbound_at limit 1;
  if v_to is null then return; end if;
  v := case when s.mode <> 'ab' then s.mode
    when (select count(*) filter (where variant = 'a' and status <> 'failed')
               > count(*) filter (where variant = 'b' and status <> 'failed') from public.ig_followups) then 'b'
    else 'a' end;
  insert into public.ig_followups (igsid, variant) values (v_to, v);
  return query select v_to, case v when 'a' then s.body_a else s.body_b end;
end $$;

create function public.ig_followup_result(p_igsid text, p_body text, p_mid text, p_error text, p_pause boolean)
returns void language plpgsql set search_path to '' as $$
begin
  if p_mid is not null then
    update public.ig_followups set status = 'sent', sent_at = now() where igsid = p_igsid;
    perform public.ig_ingest(jsonb_build_array(jsonb_build_object('kind','message','igsid',p_igsid,'mid',p_mid,
      'direction','out','body',p_body,'at',now())));
  elsif p_pause then -- nothing was sent: free the customer
    delete from public.ig_followups where igsid = p_igsid;
    if p_error <> 'rate_limited' then
      update public.ig_followup_settings set enabled = false, pause_reason = p_error where id;
    end if;
  else
    update public.ig_followups set status = 'failed', error = p_error where igsid = p_igsid;
  end if;
end $$;

create function public.run_ig_followup() returns void
language plpgsql security definer set search_path to '' as $$
declare secret text;
begin
  if not exists (select 1 from public.ig_followup_settings where id and enabled) then return; end if;
  if extract(hour from now() at time zone 'Asia/Baghdad') not between 10 and 21 then return; end if;
  if not exists (select 1 from public.ig_followup_candidates where due_at <= now()) then return; end if;
  select decrypted_secret into secret from vault.decrypted_secrets where name = 'order_events_secret';
  if secret is null then return; end if;
  perform net.http_post(
    url := 'https://edarzlqkxgobdffcfnpx.supabase.co/functions/v1/ig-broadcast',
    body := '{"followup":true}'::jsonb,
    headers := jsonb_build_object('content-type', 'application/json', 'x-order-events-secret', secret),
    timeout_milliseconds := 5000);
end $$;

revoke all on function public.ig_followup_save(boolean, text, text, text), public.ig_followup_claim(),
  public.ig_followup_result(text, text, text, text, boolean), public.run_ig_followup(),
  public.ig_followup_time(timestamptz), public.ig_has_phone(text) from public, anon, authenticated;
grant execute on function public.ig_followup_save(boolean, text, text, text),
  public.ig_followup_time(timestamptz), public.ig_has_phone(text) to authenticated;
grant execute on function public.ig_followup_claim(), public.ig_followup_result(text, text, text, text, boolean),
  public.ig_followup_time(timestamptz), public.ig_has_phone(text) to service_role;

select cron.schedule('ig-followup', '*/5 * * * *', 'select public.run_ig_followup()');
