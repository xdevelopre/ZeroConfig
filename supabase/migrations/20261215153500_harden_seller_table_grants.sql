revoke all on table public.seller_accounts, public.seller_upgrade_requests from anon, authenticated;
grant select on table public.seller_accounts, public.seller_upgrade_requests to authenticated;
