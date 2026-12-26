-- Broadcasts: an admin starts one with an explicit recipient list; ig-broadcast sends it slowly.
-- Each recipient is attempted at most once. Eligibility is checked at start and again before each send.
alter table public.ig_broadcasts add column lease_until timestamptz, add column pause_reason text;

create function public.ig_broadcast_start(p_id uuid, p_name text, p_body text, p_recipients text[])
returns integer language plpgsql security definer set search_path to '' as $$
declare n integer;
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('ig_broadcast_start'));
  -- same id again (double click, lost answer): nothing new is queued
  if exists (select 1 from public.ig_broadcasts where id = p_id) then
    select count(*) into n from public.ig_broadcast_recipients where broadcast_id = p_id;
    return n;
  end if;
  if coalesce(btrim(p_body), '') = '' or octet_length(btrim(p_body)) > 1000 then raise exception 'bad_text'; end if;
  if exists (select 1 from public.ig_broadcasts where status in ('queued','sending','paused')) then
    raise exception 'busy';
  end if;
  insert into public.ig_broadcasts (id, name, body, status, created_by, queued_at)
  values (p_id, p_name, btrim(p_body), 'sending', auth.uid(), now());
  insert into public.ig_broadcast_recipients (broadcast_id, igsid)
  select p_id, e.igsid from public.ig_eligible_contacts e where e.igsid = any (p_recipients);
  get diagnostics n = row_count;
  if n = 0 then raise exception 'no_recipients'; end if;
  perform public.run_ig_broadcast();
  return n;
end $$;

create function public.ig_broadcast_stop(p_id uuid) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.ig_broadcasts set status = 'cancelled', finished_at = now()
  where id = p_id and status in ('queued','sending','paused');
  if found then
    update public.ig_broadcast_recipients set status = 'skipped', error = 'stopped'
    where broadcast_id = p_id and status = 'pending';
  end if;
end $$;

create function public.ig_broadcast_resume(p_id uuid) returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.ig_broadcasts set status = 'sending', pause_reason = null, lease_until = null
  where id = p_id and status = 'paused';
  if found then perform public.run_ig_broadcast(); end if;
end $$;

-- One worker at a time.
create function public.ig_broadcast_lease() returns uuid
language sql set search_path to '' as $$
  update public.ig_broadcasts set lease_until = now() + interval '100 seconds'
  where id = (select id from public.ig_broadcasts
              where status = 'sending' and (lease_until is null or lease_until < now())
              order by queued_at limit 1 for update skip locked)
  returning id;
$$;

-- The next recipient, or no row when finished, paused or stopped.
create function public.ig_broadcast_claim(p_id uuid) returns table (igsid text, body text)
language plpgsql set search_path to '' as $$
declare v_body text; v_to text;
begin
  select b.body into v_body from public.ig_broadcasts b where b.id = p_id and b.status = 'sending' for update;
  if not found then return; end if;
  -- a worker that died mid-send: the outcome is unknown, so never send again
  update public.ig_broadcast_recipients r set status = 'failed', error = 'unknown'
  where r.broadcast_id = p_id and r.status = 'sending';
  update public.ig_broadcast_recipients r set status = 'skipped', error = 'not_eligible'
  where r.broadcast_id = p_id and r.status = 'pending'
    and not exists (select 1 from public.ig_eligible_contacts e where e.igsid = r.igsid);
  update public.ig_broadcast_recipients r set status = 'sending', attempts = r.attempts + 1
  where r.broadcast_id = p_id and r.igsid = (
    select x.igsid from public.ig_broadcast_recipients x join public.ig_contacts c on c.igsid = x.igsid
    where x.broadcast_id = p_id and x.status = 'pending' order by c.last_inbound_at limit 1)
  returning r.igsid into v_to;
  if v_to is null then
    update public.ig_broadcasts b set status = 'done', finished_at = now(), lease_until = null where b.id = p_id;
    return;
  end if;
  return query select v_to, v_body;
end $$;

-- p_pause: Meta refused for a reason that would hit everyone; the recipient stays pending.
create function public.ig_broadcast_result(p_id uuid, p_igsid text, p_mid text, p_error text, p_pause boolean)
returns void language plpgsql set search_path to '' as $$
begin
  update public.ig_broadcast_recipients set
    status = case when p_mid is not null then 'sent' when p_pause then 'pending' else 'failed' end,
    error = p_error, sent_at = case when p_mid is not null then now() end
  where broadcast_id = p_id and igsid = p_igsid and status = 'sending';
  if p_mid is not null then
    perform public.ig_ingest(jsonb_build_array(jsonb_build_object('kind','message','igsid',p_igsid,'mid',p_mid,
      'direction','out','body',(select body from public.ig_broadcasts where id = p_id),'at',now())));
    update public.ig_messages set broadcast_id = p_id where mid = p_mid;
  elsif p_pause then
    update public.ig_broadcasts set status = 'paused', pause_reason = p_error, lease_until = null
    where id = p_id and status = 'sending';
    -- stopped while this send was in flight
    update public.ig_broadcast_recipients r set status = 'skipped', error = 'stopped'
    where r.broadcast_id = p_id and r.igsid = p_igsid and r.status = 'pending'
      and exists (select 1 from public.ig_broadcasts b where b.id = p_id and b.status = 'cancelled');
  end if;
end $$;

create function public.run_ig_broadcast() returns void
language plpgsql security definer set search_path to '' as $$
declare secret text;
begin
  if not exists (select 1 from public.ig_broadcasts where status = 'sending'
                 and (lease_until is null or lease_until < now())) then return; end if;
  select decrypted_secret into secret from vault.decrypted_secrets where name = 'order_events_secret';
  if secret is null then return; end if;
  perform net.http_post(
    url := 'https://edarzlqkxgobdffcfnpx.supabase.co/functions/v1/ig-broadcast',
    body := '{}'::jsonb,
    headers := jsonb_build_object('content-type', 'application/json', 'x-order-events-secret', secret),
    timeout_milliseconds := 5000);
end $$;

revoke all on function public.ig_broadcast_start(uuid, text, text, text[]), public.ig_broadcast_stop(uuid),
  public.ig_broadcast_resume(uuid), public.ig_broadcast_lease(), public.ig_broadcast_claim(uuid),
  public.ig_broadcast_result(uuid, text, text, text, boolean), public.run_ig_broadcast()
  from public, anon, authenticated;
grant execute on function public.ig_broadcast_start(uuid, text, text, text[]), public.ig_broadcast_stop(uuid),
  public.ig_broadcast_resume(uuid) to authenticated;
grant execute on function public.ig_broadcast_lease(), public.ig_broadcast_claim(uuid),
  public.ig_broadcast_result(uuid, text, text, text, boolean) to service_role;

select cron.schedule('ig-broadcast', '* * * * *', 'select public.run_ig_broadcast()');
