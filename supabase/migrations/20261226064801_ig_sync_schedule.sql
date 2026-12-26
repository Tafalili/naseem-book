-- Every minute: conversations active in the last 15 minutes. Hourly: a full day, to close gaps.
select cron.schedule('ig-sync', '* * * * *', 'select public.run_ig_sync(15)');
select cron.schedule('ig-sync-day', '7 * * * *', 'select public.run_ig_sync(1500)');
