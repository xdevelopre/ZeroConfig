-- Secure product configuration storage and per-order service delivery.
-- Apply this migration only after the existing ZERO Config store schema.

create table if not exists public.product_configurations (
  product_id uuid primary key references public.products(id) on delete cascade,
  config_format text not null check (config_format in ('uri','json','file')),
  config_text text not null check (length(config_text) between 1 and 131072),
  file_name text,
  ping_ms integer check (ping_ms is null or ping_ms between 1 and 5000),
  updated_at timestamptz not null default now(),
  constraint product_config_file_name_check check (
    (config_format = 'file' and file_name is not null and length(file_name) between 1 and 180)
    or (config_format <> 'file' and file_name is null)
  )
);
alter table public.product_configurations enable row level security;
revoke all on public.product_configurations from anon, public;
grant select, insert, update, delete on public.product_configurations to authenticated;
drop policy if exists product_config_admin_all on public.product_configurations;
create policy product_config_admin_all on public.product_configurations
for all to authenticated using ((select private.is_admin()))
with check ((select private.is_admin()));

create table if not exists public.order_item_deliveries (
  order_item_id uuid primary key references public.store_order_items(id) on delete cascade,
  config_format text check (config_format is null or config_format in ('uri','json','file')),
  config_text text,
  file_name text,
  ping_ms integer check (ping_ms is null or ping_ms between 1 and 5000),
  traffic_total_gb numeric(12,2),
  traffic_remaining_gb numeric(12,2),
  activated_at timestamptz not null default now(),
  expires_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint delivery_config_consistency check (
    (config_format is null and config_text is null)
    or (config_format is not null and config_text is not null and length(config_text) between 1 and 131072)
  ),
  constraint delivery_file_name_consistency check (
    (config_format = 'file' and file_name is not null)
    or (config_format is distinct from 'file' and file_name is null)
  ),
  constraint delivery_traffic_nonnegative check (
    (traffic_total_gb is null or traffic_total_gb >= 0)
    and (traffic_remaining_gb is null or traffic_remaining_gb >= 0)
    and (traffic_total_gb is null or traffic_remaining_gb is null or traffic_remaining_gb <= traffic_total_gb)
  )
);
alter table public.order_item_deliveries enable row level security;
revoke all on public.order_item_deliveries from anon, public;
grant select on public.order_item_deliveries to authenticated;
drop policy if exists order_item_deliveries_admin_read on public.order_item_deliveries;
create policy order_item_deliveries_admin_read on public.order_item_deliveries
for select to authenticated using ((select private.is_admin()));
drop policy if exists order_item_deliveries_customer_read on public.order_item_deliveries;
create policy order_item_deliveries_customer_read on public.order_item_deliveries
for select to authenticated using (
  exists (
    select 1 from public.store_order_items i
    join public.store_orders o on o.id=i.order_id
    where i.id=order_item_deliveries.order_item_id
      and o.user_id=(select auth.uid())
      and o.status in ('paid','fulfilled')
  )
);
create index if not exists order_item_deliveries_expiry_idx on public.order_item_deliveries(expires_at);
create index if not exists store_order_items_order_id_product_id_idx on public.store_order_items(order_id,product_id);

create or replace function private.fulfill_store_order_deliveries()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.status in ('paid','fulfilled') and old.status not in ('paid','fulfilled') then
    insert into public.order_item_deliveries (
      order_item_id,config_format,config_text,file_name,ping_ms,
      traffic_total_gb,traffic_remaining_gb,activated_at,expires_at,updated_at
    )
    select i.id,pc.config_format,pc.config_text,pc.file_name,pc.ping_ms,
      p.traffic_gb,p.traffic_gb,now(),
      case when p.duration_days is not null then now()+make_interval(days=>p.duration_days) else null end,
      now()
    from public.store_order_items i
    left join public.products p on p.id=i.product_id
    left join public.product_configurations pc on pc.product_id=i.product_id
    where i.order_id=new.id and i.product_id is not null
    on conflict(order_item_id) do nothing;
  end if;
  return new;
end;
$function$;
revoke all on function private.fulfill_store_order_deliveries() from public,anon,authenticated;
drop trigger if exists store_order_deliveries_on_paid on public.store_orders;
create trigger store_order_deliveries_on_paid
after update of status on public.store_orders
for each row execute function private.fulfill_store_order_deliveries();

create or replace function private.admin_update_order_item_delivery(
  p_order_item_id uuid,p_traffic_remaining_gb numeric default null,p_ping_ms integer default null
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare v_total numeric; v_current numeric; v_remaining numeric;
begin
  if not coalesce(private.is_admin(),false) then
    raise exception 'Administrator access required' using errcode='42501';
  end if;
  if p_order_item_id is null then raise exception 'Order item is required'; end if;
  select traffic_total_gb,traffic_remaining_gb into v_total,v_current
  from public.order_item_deliveries where order_item_id=p_order_item_id;
  if not found then raise exception 'Delivery is not activated yet'; end if;
  v_remaining:=coalesce(p_traffic_remaining_gb,v_current);
  if v_remaining is not null and (v_remaining<0 or (v_total is not null and v_remaining>v_total)) then
    raise exception 'Remaining traffic must be between zero and total traffic';
  end if;
  if p_ping_ms is not null and p_ping_ms not between 1 and 5000 then
    raise exception 'Ping must be between 1 and 5000 milliseconds';
  end if;
  update public.order_item_deliveries
  set traffic_remaining_gb=v_remaining,ping_ms=coalesce(p_ping_ms,ping_ms),updated_at=now()
  where order_item_id=p_order_item_id;
  insert into public.admin_audit_logs(actor_id,action,entity,entity_id,details)
  values ((select auth.uid()),'delivery.metrics_update','order_item',p_order_item_id::text,
    jsonb_build_object('traffic_remaining_gb',v_remaining,'ping_ms',p_ping_ms));
end;
$function$;
grant usage on schema private to authenticated;
revoke all on function private.admin_update_order_item_delivery(uuid,numeric,integer) from public,anon;
grant execute on function private.admin_update_order_item_delivery(uuid,numeric,integer) to authenticated;
create or replace function public.admin_update_order_item_delivery(
  p_order_item_id uuid,p_traffic_remaining_gb numeric default null,p_ping_ms integer default null
)
returns void language sql security invoker set search_path = ''
as $function$ select private.admin_update_order_item_delivery(p_order_item_id,p_traffic_remaining_gb,p_ping_ms); $function$;
revoke all on function public.admin_update_order_item_delivery(uuid,numeric,integer) from public,anon;
grant execute on function public.admin_update_order_item_delivery(uuid,numeric,integer) to authenticated;

-- The customer-facing create-order RPC is SECURITY DEFINER only to snapshot private
-- configuration metadata indirectly at payment time; it still binds every order to auth.uid().
create or replace function public.create_store_order(p_items jsonb,p_contact text,p_note text default '')
returns table(order_id uuid,tracking_code text,total_minor bigint,currency text)
language plpgsql security definer set search_path = ''
as $function$
declare
 v_order public.store_orders%rowtype; v_item jsonb; v_product public.products%rowtype;
 v_qty integer; v_total bigint:=0; v_currency text; v_config jsonb; v_price bigint; v_item_currency text;
begin
 if (select auth.uid()) is null then raise exception 'Authentication required'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 or jsonb_array_length(p_items)>50 then raise exception 'Cart is empty or too large'; end if;
 if length(trim(coalesce(p_contact,'')))<5 then raise exception 'A valid contact is required'; end if;
 for v_item in select value from jsonb_array_elements(p_items) loop
  v_qty:=greatest(1,least(20,coalesce((v_item->>'quantity')::integer,1)));
  if coalesce(v_item->>'kind','product')='custom' then
   v_config:=coalesce(v_item->'configuration','{}'::jsonb);
   select x.price_minor,x.currency into v_price,v_item_currency from public.calculate_custom_config_price(v_config) x;
   if v_price is null then raise exception 'Custom configuration is unavailable'; end if;
  else
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid and is_active;
   if not found then raise exception 'A product is unavailable'; end if;
   if v_product.stock is not null and v_product.stock<v_qty then raise exception 'Insufficient stock'; end if;
   v_price:=v_product.price_minor;v_item_currency:=v_product.currency;
  end if;
  v_total:=v_total+(v_price*v_qty);
  if v_currency is null then v_currency:=v_item_currency;
  elsif v_currency<>v_item_currency then raise exception 'Mixed currencies are not allowed'; end if;
 end loop;
 insert into public.store_orders(user_id,contact,customer_note,currency,total_minor)
 values((select auth.uid()),trim(p_contact),left(coalesce(p_note,''),2000),coalesce(v_currency,'USD'),v_total) returning * into v_order;
 for v_item in select value from jsonb_array_elements(p_items) loop
  v_qty:=greatest(1,least(20,coalesce((v_item->>'quantity')::integer,1)));
  if coalesce(v_item->>'kind','product')='custom' then
   v_config:=coalesce(v_item->'configuration','{}'::jsonb);
   select x.price_minor,x.currency into v_price,v_item_currency from public.calculate_custom_config_price(v_config) x;
   insert into public.store_order_items(order_id,title_snapshot,quantity,unit_price_minor,configuration)
   values(v_order.id,'Custom configuration',v_qty,v_price,v_config||jsonb_build_object('currency',v_item_currency));
  else
   select * into v_product from public.products where id=(v_item->>'product_id')::uuid and is_active;
   insert into public.store_order_items(order_id,product_id,title_snapshot,quantity,unit_price_minor,configuration)
   values(v_order.id,v_product.id,v_product.title,v_qty,v_product.price_minor,'{}'::jsonb);
  end if;
 end loop;
 return query select v_order.id,v_order.tracking_code,v_order.total_minor,v_order.currency;
end;
$function$;
revoke all on function public.create_store_order(jsonb,text,text) from public,anon;
grant execute on function public.create_store_order(jsonb,text,text) to authenticated;
