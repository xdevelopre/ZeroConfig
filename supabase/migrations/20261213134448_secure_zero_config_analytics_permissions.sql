
revoke all on table public.store_analytics_events from public, anon, authenticated;
grant insert on table public.store_analytics_events to anon, authenticated;
grant select on table public.store_analytics_events to authenticated;

revoke all on function public.get_store_analytics_summary() from public, anon;
grant execute on function public.get_store_analytics_summary() to authenticated;
