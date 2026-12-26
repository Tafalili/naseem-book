-- Leaves out customers Instagram already refused since their last message, and shows who got a broadcast.
create index if not exists ig_broadcast_recipients_refused_idx
  on public.ig_broadcast_recipients (igsid) where error = 'window_closed';

create or replace view public.ig_eligible_contacts with (security_invoker = true) as
select c.igsid, c.username, c.display_name, c.tags, c.last_inbound_at,
       c.last_inbound_at + interval '24 hours' as window_closes_at,
       (select max(r.sent_at) from public.ig_broadcast_recipients r
        where r.igsid = c.igsid and r.status = 'sent') as last_broadcast_at
from public.ig_contacts c
where not c.opted_out
  and c.last_inbound_at > now() - interval '23 hours 30 minutes'
  and not exists (
    select 1 from public.ig_broadcast_recipients r
    join public.ig_broadcasts b on b.id = r.broadcast_id
    where r.igsid = c.igsid and r.error = 'window_closed' and b.queued_at > c.last_inbound_at);
