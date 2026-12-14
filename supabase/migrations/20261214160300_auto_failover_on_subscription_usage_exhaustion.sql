
create or replace function private.activate_next_subscription_on_usage_change()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
begin
  if new.status='active'
     and (
       (new.traffic_remaining_gb is not null and new.traffic_remaining_gb<=0)
       or (new.expires_at is not null and new.expires_at<=now())
     ) then
    perform private.sync_order_item_subscription_chain(new.order_item_id);
  end if;
  return new;
end;
$$;

revoke all on function private.activate_next_subscription_on_usage_change() from public,anon,authenticated;
drop trigger if exists order_item_subscription_usage_failover on public.order_item_subscriptions;
create trigger order_item_subscription_usage_failover
after update of traffic_remaining_gb,expires_at on public.order_item_subscriptions
for each row
when (
  new.status='active'
  and (
    (new.traffic_remaining_gb is not null and new.traffic_remaining_gb<=0)
    or (new.expires_at is not null and new.expires_at<=now())
  )
)
execute function private.activate_next_subscription_on_usage_change();

notify pgrst,'reload schema';
