-- Calls the ig-sync Edge Function (secret from Vault).
create or replace function public.run_ig_sync(p_minutes integer default 15) returns void
language plpgsql security definer set search_path to '' as $$
declare secret text;
begin
  select decrypted_secret into secret from vault.decrypted_secrets where name = 'order_events_secret';
  if secret is null then return; end if;
  perform net.http_post(
    url := 'https://edarzlqkxgobdffcfnpx.supabase.co/functions/v1/ig-sync',
    body := jsonb_build_object('minutes', p_minutes),
    headers := jsonb_build_object('content-type', 'application/json', 'x-order-events-secret', secret),
    timeout_milliseconds := 60000);
end $$;
revoke all on function public.run_ig_sync(integer) from public, anon, authenticated;
