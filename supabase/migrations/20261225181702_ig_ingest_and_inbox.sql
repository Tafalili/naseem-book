-- Stores webhook messages. Idempotent on mid, so Meta's retries are safe.
create function public.ig_ingest(p_items jsonb) returns void
language plpgsql set search_path to '' as $$
declare
  it jsonb;
  v_at timestamptz;
  v_in boolean;
  v_word text;
begin
  for it in select value from jsonb_array_elements(p_items) loop
    if it->>'kind' = 'delete' then
      delete from public.ig_messages where mid = it->>'mid';
      continue;
    end if;
    v_at := (it->>'at')::timestamptz;
    v_in := it->>'direction' = 'in';

    insert into public.ig_contacts as c (igsid, first_inbound_at, last_inbound_at, last_outbound_at, source_ad_id)
    values (it->>'igsid', case when v_in then v_at end, case when v_in then v_at end,
            case when not v_in then v_at end, it->>'ad_id')
    on conflict (igsid) do update set
      first_inbound_at = least(c.first_inbound_at, excluded.first_inbound_at),
      last_inbound_at = greatest(c.last_inbound_at, excluded.last_inbound_at),
      last_outbound_at = greatest(c.last_outbound_at, excluded.last_outbound_at),
      source_ad_id = coalesce(c.source_ad_id, excluded.source_ad_id);

    insert into public.ig_messages (mid, igsid, direction, body, attachments, sent_at)
    values (it->>'mid', it->>'igsid', it->>'direction', it->>'body',
            coalesce(it->'attachments', '[]'::jsonb), v_at)
    on conflict (mid) do nothing;

    -- a customer who writes only the stop word leaves every broadcast
    if found and v_in then
      v_word := lower(btrim(coalesce(it->>'body', ''), E' \t\n\r.!؟?'));
      if v_word in ('إيقاف', 'ايقاف', 'stop', 'unsubscribe') then
        update public.ig_contacts set opted_out = true where igsid = it->>'igsid';
      end if;
    end if;
  end loop;
end $$;
revoke all on function public.ig_ingest(jsonb) from public, anon, authenticated;
grant execute on function public.ig_ingest(jsonb) to service_role;

-- Conversation list for the admin panel (RLS of the base tables applies).
create view public.ig_inbox with (security_invoker = true) as
select c.igsid, c.username, c.display_name, c.tags, c.notes, c.opted_out,
       c.whatsapp, c.whatsapp_opt_in, c.source_ad_id, c.last_inbound_at,
       m.body as last_body, m.direction as last_direction, m.sent_at as last_at,
       coalesce(jsonb_array_length(m.attachments), 0) > 0 as last_has_attachment
from public.ig_contacts c
left join lateral (
  select body, direction, sent_at, attachments
  from public.ig_messages where igsid = c.igsid order by sent_at desc limit 1
) m on true;
revoke all on public.ig_inbox from anon, authenticated;
grant select on public.ig_inbox to authenticated;
