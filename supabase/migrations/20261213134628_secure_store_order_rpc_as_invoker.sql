
alter function public.create_store_order(jsonb,text,text) security invoker;

create or replace function public.log_store_order_analytics()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.store_analytics_events(event_type,page_path,product_id,visitor_id,created_at)
  values ('order_created','/order-created',null,null,new.created_at);
  return new;
end;
$$;

revoke all on function public.log_store_order_analytics() from public, anon, authenticated;
