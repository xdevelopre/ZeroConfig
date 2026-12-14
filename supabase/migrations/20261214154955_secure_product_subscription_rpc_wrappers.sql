
create or replace function public.admin_replace_product_configurations(p_product_id uuid,p_configurations jsonb)
returns integer language plpgsql security definer set search_path=''
as $$ begin return private.admin_replace_product_configurations(p_product_id,p_configurations); end $$;
create or replace function public.admin_issue_order_item_subscriptions(p_order_item_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$ begin return private.admin_issue_order_item_subscriptions(p_order_item_id); end $$;
create or replace function public.admin_add_order_item_subscription(
  p_order_item_id uuid,p_config_format text,p_config_text text,p_file_name text default null,p_ping_ms integer default null
) returns uuid language plpgsql security definer set search_path=''
as $$ begin return private.admin_add_order_item_subscription(p_order_item_id,p_config_format,p_config_text,p_file_name,p_ping_ms); end $$;
revoke all on function public.admin_replace_product_configurations(uuid,jsonb) from public,anon;
revoke all on function public.admin_issue_order_item_subscriptions(uuid) from public,anon;
revoke all on function public.admin_add_order_item_subscription(uuid,text,text,text,integer) from public,anon;
grant execute on function public.admin_replace_product_configurations(uuid,jsonb) to authenticated;
grant execute on function public.admin_issue_order_item_subscriptions(uuid) to authenticated;
grant execute on function public.admin_add_order_item_subscription(uuid,text,text,text,integer) to authenticated;
notify pgrst,'reload schema';
