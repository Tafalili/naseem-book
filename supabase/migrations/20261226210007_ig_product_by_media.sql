-- Posts customers share or reply to, and the book each one shows.
create table public.ig_media (
  key text primary key, -- asset_id of the attachment, or the post's short code
  product text not null check (product in ('kids','friends')),
  created_at timestamptz not null default now()
);
alter table public.ig_media enable row level security;
revoke all on public.ig_media from anon, authenticated;
grant select on public.ig_media to authenticated;
create policy ig_media_admin_select on public.ig_media for select to authenticated using ((select public.is_admin()));
insert into public.ig_media (key, product) values
  ('18048688379645076', 'kids'), ('18009054891007968', 'kids'),
  ('18093465431302876', 'friends'), ('DhK3fiygfuq', 'friends');

-- By hand, the customer's words, the ad, the shared post, then the ad's ready-made question.
create or replace function public.ig_product(p_igsid text) returns text language sql stable set search_path to '' as $$
  select coalesce(c.product,
    (select case when m.body ~ '(صديقات|صديقتي|ذكرياتنا الحلوة)' then 'friends' else 'kids' end
     from public.ig_messages m where m.igsid = c.igsid and m.direction = 'in' and m.sent_at > now() - interval '14 days'
       and m.body ~ '(صديقات|صديقتي|ذكرياتنا الحلوة|طفل|بيبي|ابني|بنتي|مولود|سونار)'
     order by m.sent_at desc limit 1),
    (select a.product from public.ig_ads a where a.ad_id = c.source_ad_id),
    (select g.product from public.ig_messages m
       cross join lateral jsonb_array_elements(case when jsonb_typeof(m.attachments) = 'array' then m.attachments else '[]' end) x
       join public.ig_media g on g.key = coalesce(substring(x->>'url' from 'asset_id=([0-9]+)'),
                                                  substring(x->>'url' from 'instagram\.com/(?:p|reel)/([A-Za-z0-9_-]+)'))
     where m.igsid = c.igsid and m.direction = 'in' order by m.sent_at desc limit 1),
    (select a.product from public.ig_messages m join public.ig_ads a
       on a.question = btrim(m.body) and m.sent_at >= a.asked_since
     where m.igsid = c.igsid and m.direction = 'in' order by m.sent_at desc limit 1))
  from public.ig_contacts c where c.igsid = p_igsid;
$$;
