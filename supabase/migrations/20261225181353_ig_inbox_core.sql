create table public.ig_contacts (
  igsid text primary key,
  username text,
  display_name text,
  first_inbound_at timestamptz,
  last_inbound_at timestamptz,
  last_outbound_at timestamptz,
  source_ad_id text,
  tags text[] not null default '{}',
  notes text,
  opted_out boolean not null default false,
  whatsapp text,
  whatsapp_opt_in boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint ig_contacts_whatsapp_consent check (not whatsapp_opt_in or whatsapp is not null)
);
create index ig_contacts_last_inbound_idx on public.ig_contacts (last_inbound_at desc nulls last);
create index ig_contacts_tags_idx on public.ig_contacts using gin (tags);
create trigger ig_contacts_updated_at before update on public.ig_contacts
  for each row execute function public.tg_set_updated_at();

create table public.ig_broadcasts (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 120),
  body text not null check (char_length(btrim(body)) between 1 and 1000),
  tag_filter text[] not null default '{}',
  status text not null default 'draft'
    check (status in ('draft','queued','sending','done','paused','cancelled')),
  created_by uuid default auth.uid(),
  queued_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger ig_broadcasts_updated_at before update on public.ig_broadcasts
  for each row execute function public.tg_set_updated_at();

create table public.ig_broadcast_recipients (
  broadcast_id uuid not null references public.ig_broadcasts(id) on delete cascade,
  igsid text not null references public.ig_contacts(igsid) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending','sending','sent','failed','skipped')),
  attempts smallint not null default 0,
  error text,
  sent_at timestamptz,
  primary key (broadcast_id, igsid)
);
create index ig_broadcast_recipients_igsid_idx on public.ig_broadcast_recipients (igsid);
create index ig_broadcast_recipients_pending_idx on public.ig_broadcast_recipients (broadcast_id) where status = 'pending';

create table public.ig_messages (
  id uuid primary key default gen_random_uuid(),
  mid text unique,
  igsid text not null references public.ig_contacts(igsid) on delete cascade,
  direction text not null check (direction in ('in','out')),
  body text,
  attachments jsonb not null default '[]'::jsonb,
  broadcast_id uuid references public.ig_broadcasts(id) on delete set null,
  sent_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index ig_messages_thread_idx on public.ig_messages (igsid, sent_at desc);
create index ig_messages_broadcast_idx on public.ig_messages (broadcast_id) where broadcast_id is not null;

create table public.ig_contact_orders (
  igsid text not null references public.ig_contacts(igsid) on delete cascade,
  order_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (igsid, order_id)
);
create index ig_contact_orders_order_idx on public.ig_contact_orders (order_id);
comment on column public.ig_contact_orders.order_id is 'Logical reference to public.orders.id; no FK so the shop schema stays untouched.';

create view public.ig_eligible_contacts with (security_invoker = true) as
select igsid, username, display_name, tags, last_inbound_at,
       last_inbound_at + interval '24 hours' as window_closes_at
from public.ig_contacts
where not opted_out
  and last_inbound_at > now() - interval '23 hours 30 minutes';

alter table public.ig_contacts enable row level security;
alter table public.ig_messages enable row level security;
alter table public.ig_broadcasts enable row level security;
alter table public.ig_broadcast_recipients enable row level security;
alter table public.ig_contact_orders enable row level security;

revoke all on public.ig_contacts, public.ig_messages, public.ig_broadcasts,
  public.ig_broadcast_recipients, public.ig_contact_orders, public.ig_eligible_contacts
  from anon, authenticated;

grant select on public.ig_contacts, public.ig_messages, public.ig_broadcasts,
  public.ig_broadcast_recipients, public.ig_contact_orders, public.ig_eligible_contacts
  to authenticated;
grant update (tags, notes, opted_out, whatsapp, whatsapp_opt_in) on public.ig_contacts to authenticated;
grant insert (name, body, tag_filter), update (name, body, tag_filter), delete on public.ig_broadcasts to authenticated;
grant insert (igsid, order_id), delete on public.ig_contact_orders to authenticated;

create policy ig_contacts_admin_select on public.ig_contacts for select to authenticated
  using ((select public.is_admin()));
create policy ig_contacts_admin_update on public.ig_contacts for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));
create policy ig_messages_admin_select on public.ig_messages for select to authenticated
  using ((select public.is_admin()));
create policy ig_broadcasts_admin_select on public.ig_broadcasts for select to authenticated
  using ((select public.is_admin()));
create policy ig_broadcasts_admin_insert on public.ig_broadcasts for insert to authenticated
  with check ((select public.is_admin()) and status = 'draft');
create policy ig_broadcasts_admin_update on public.ig_broadcasts for update to authenticated
  using ((select public.is_admin()) and status = 'draft')
  with check ((select public.is_admin()) and status = 'draft');
create policy ig_broadcasts_admin_delete on public.ig_broadcasts for delete to authenticated
  using ((select public.is_admin()) and status = 'draft');
create policy ig_broadcast_recipients_admin_select on public.ig_broadcast_recipients for select to authenticated
  using ((select public.is_admin()));
create policy ig_contact_orders_admin_select on public.ig_contact_orders for select to authenticated
  using ((select public.is_admin()));
create policy ig_contact_orders_admin_insert on public.ig_contact_orders for insert to authenticated
  with check ((select public.is_admin()));
create policy ig_contact_orders_admin_delete on public.ig_contact_orders for delete to authenticated
  using ((select public.is_admin()));
