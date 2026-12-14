
grant usage on schema private to authenticated;
grant execute on function private.admin_replace_product_configurations(uuid,jsonb) to authenticated;
grant execute on function private.admin_issue_order_item_subscriptions(uuid) to authenticated;
grant execute on function private.admin_add_order_item_subscription(uuid,text,text,text,integer) to authenticated;

create or replace function public.admin_replace_product_configurations(p_product_id uuid,p_configurations jsonb)
returns integer language sql security invoker set search_path=''
as $$ select private.admin_replace_product_configurations(p_product_id,p_configurations); $$;
create or replace function public.admin_issue_order_item_subscriptions(p_order_item_id uuid)
returns integer language sql security invoker set search_path=''
as $$ select private.admin_issue_order_item_subscriptions(p_order_item_id); $$;
create or replace function public.admin_add_order_item_subscription(
  p_order_item_id uuid,p_config_format text,p_config_text text,p_file_name text default null,p_ping_ms integer default null
) returns uuid language sql security invoker set search_path=''
as $$ select private.admin_add_order_item_subscription(p_order_item_id,p_config_format,p_config_text,p_file_name,p_ping_ms); $$;

create or replace function private.sync_my_order_item_subscriptions()
returns void
language plpgsql
security definer
set search_path=''
as $$
declare r record;
begin
  if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
  for r in
    select i.id from public.store_order_items i
    join public.store_orders o on o.id=i.order_id
    where o.user_id=(select auth.uid()) and o.status in ('paid','fulfilled')
      and exists(select 1 from public.order_item_subscriptions s where s.order_item_id=i.id)
  loop
    perform private.sync_order_item_subscription_chain(r.id);
  end loop;
end;
$$;
revoke all on function private.sync_my_order_item_subscriptions() from public,anon;
grant execute on function private.sync_my_order_item_subscriptions() to authenticated;

create or replace function public.sync_my_order_item_subscriptions()
returns void language sql security invoker set search_path=''
as $$ select private.sync_my_order_item_subscriptions(); $$;

revoke all on function public.admin_replace_product_configurations(uuid,jsonb) from public,anon;
revoke all on function public.admin_issue_order_item_subscriptions(uuid) from public,anon;
revoke all on function public.admin_add_order_item_subscription(uuid,text,text,text,integer) from public,anon;
revoke all on function public.sync_my_order_item_subscriptions() from public,anon;
grant execute on function public.admin_replace_product_configurations(uuid,jsonb) to authenticated;
grant execute on function public.admin_issue_order_item_subscriptions(uuid) to authenticated;
grant execute on function public.admin_add_order_item_subscription(uuid,text,text,text,integer) to authenticated;
grant execute on function public.sync_my_order_item_subscriptions() to authenticated;

notify pgrst,'reload schema';
